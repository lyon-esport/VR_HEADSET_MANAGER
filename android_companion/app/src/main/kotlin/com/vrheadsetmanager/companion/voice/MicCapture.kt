package com.vrheadsetmanager.companion.voice

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTimestamp
import android.media.MediaRecorder
import android.os.Process
import android.os.SystemClock
import android.util.Log
import kotlin.math.log10

/**
 * The headset microphone as 16 kHz mono 16-bit blocks of [blockMs] ms (default [BLOCK_MS]; 10 ms for a Listen in
 * G.722, which has no frame of its own: each block is one packet, so a shorter block is a shorter delay), on its
 * own thread.
 *
 * Needs RECORD_AUDIO (granted over adb). Android hands out silence instead of sound to an app that is not
 * visible, unless a bound accessibility service lends it the right, which ApproveService does. [silenced]
 * tells whether that happens. VOICE_COMMUNICATION makes the headset remove its own speaker sound.
 */
class MicCapture(
    private val context: Context,
    private val source: Int = MediaRecorder.AudioSource.VOICE_COMMUNICATION,
    val blockMs: Int = BLOCK_MS,
    /** Called on the capture thread when it ends, after the last [onBlock] (releases what [onBlock] created). */
    private val onEnd: () -> Unit = {},
    private val onBlock: (ShortArray, Long) -> Unit,
) {
    private val blockSize = RATE * blockMs / 1000
    @Volatile private var running = false
    private var thread: Thread? = null
    private var record: AudioRecord? = null
    @Volatile var levelDb = -90f; private set
    @Volatile var error: String? = null; private set
    /** Age of the oldest sample of a block when it is handed over, read once a second; -1 = unknown. */
    @Volatile var delayMs = -1; private set

    val isRunning: Boolean get() = running && thread?.isAlive == true

    /** True when Android gives silence instead of the microphone; null when it does not say. */
    val silenced: Boolean?
        get() = try {
            val id = record?.audioSessionId
            context.getSystemService(AudioManager::class.java).activeRecordingConfigurations
                .firstOrNull { it.clientAudioSessionId == id }?.isClientSilenced
        } catch (_: Throwable) { null }

    fun start() {
        if (isRunning) return
        running = true
        thread = Thread({ loop() }, "vrhm-mic").apply { isDaemon = true; start() }
    }

    fun stop() {
        running = false
        thread?.join(500)
        thread = null
    }

    @SuppressLint("MissingPermission")
    private fun loop() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        try {
            val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            check(min > 0) { "no $RATE Hz microphone ($min)" }
            val b = AudioRecord.Builder().setAudioSource(source).setBufferSizeInBytes(maxOf(min, BLOCK * 2 * 4)).setAudioFormat(
                AudioFormat.Builder().setSampleRate(RATE).setChannelMask(AudioFormat.CHANNEL_IN_MONO).setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()
            )
            // This source is private by default: the voice chat of the game would get silence meanwhile.
            if (android.os.Build.VERSION.SDK_INT >= 30) b.setPrivacySensitive(false)
            val r = b.build()
            record = r
            check(r.state == AudioRecord.STATE_INITIALIZED) { "microphone refused" }
            r.startRecording()
            val block = ShortArray(blockSize)
            val stamp = AudioTimestamp()
            var total = 0L
            while (running) {
                var got = 0
                while (running && got < blockSize) {
                    val n = r.read(block, got, blockSize - got)
                    check(n >= 0) { "microphone read failed ($n)" }
                    got += n
                }
                if (got < blockSize) break
                var sum = 0.0
                for (s in block) sum += s.toDouble() * s
                levelDb = (10 * log10(sum / blockSize / (32768.0 * 32768.0) + 1e-9)).toFloat()
                total += blockSize
                if (total % RATE == 0L && r.getTimestamp(stamp, AudioTimestamp.TIMEBASE_MONOTONIC) == AudioRecord.SUCCESS) {
                    val firstSampleNs = stamp.nanoTime - (stamp.framePosition - (total - blockSize)) * 1_000_000_000L / RATE
                    delayMs = ((System.nanoTime() - firstSampleNs) / 1_000_000L).toInt()
                }
                onBlock(block, SystemClock.elapsedRealtime())
            }
        } catch (t: Throwable) {
            error = t.message ?: t.toString()
            Log.w(TAG, "microphone: $t")
        } finally {
            running = false
            try { record?.stop() } catch (_: Throwable) {}
            try { record?.release() } catch (_: Throwable) {}
            record = null
            try { onEnd() } catch (t: Throwable) { Log.w(TAG, "microphone end: $t") }
        }
    }

    companion object {
        private const val TAG = "VRHMVoice"
        const val RATE = 16_000
        const val BLOCK_MS = 20
        const val BLOCK = RATE * BLOCK_MS / 1000
        /** Block lengths a caller may ask for. */
        val BLOCK_MS_ALLOWED = setOf(10, 20)
    }
}
