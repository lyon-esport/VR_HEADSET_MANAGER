package com.vrheadsetmanager.companion.voice

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.SystemClock
import java.io.IOException

/** The audio attributes shared by the AudioTrack and the audio focus request. */
object VoiceAudio {
    /**
     * Navigation-guidance usage with speech content: it ducks game audio instead of replacing it.
     * Unless [allowCapture] is set the audio is excluded from playback capture (scrcpy --audio-dup,
     * screen recording), so the operator's voice does not end up in spectator streams.
     */
    fun attributes(allowCapture: Boolean): AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .setAllowedCapturePolicy(if (allowCapture) AudioAttributes.ALLOW_CAPTURE_BY_ALL else AudioAttributes.ALLOW_CAPTURE_BY_NONE)
        .build()
}

/**
 * Low-latency 16-bit PCM output on one AudioTrack. The buffer is [BUFFER_MULTIPLE] times the
 * minimum size so the queue (and thus latency) stays small. Writes are non-blocking and retried
 * while the buffer is full, which paces the playout thread at real time without ever blocking
 * for long. Used from one thread only.
 */
class VoiceOutput(
    val sampleRate: Int,
    val channels: Int,
    allowCapture: Boolean,
    /** Polled while a write waits for buffer space; true abandons the write (session stopping). */
    private val shouldAbort: () -> Boolean = { false },
) {
    private val track: AudioTrack
    private val bytesPerFrame = 2 * channels
    private var framesWritten = 0L

    init {
        val mask = if (channels == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
        val minBuffer = AudioTrack.getMinBufferSize(sampleRate, mask, AudioFormat.ENCODING_PCM_16BIT)
        check(minBuffer > 0) { "AudioTrack does not support ${sampleRate} Hz x $channels (code $minBuffer)" }
        track = AudioTrack.Builder()
            .setAudioAttributes(VoiceAudio.attributes(allowCapture))
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(mask)
                    .build()
            )
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            .setBufferSizeInBytes(minBuffer * BUFFER_MULTIPLE)
            .build()
        if (track.state != AudioTrack.STATE_INITIALIZED) {
            track.release()
            throw IllegalStateException("AudioTrack failed to initialise")
        }
        track.play()
    }

    /**
     * Writes [length] bytes of little-endian PCM, waiting while the buffer is full (this paces the
     * caller at real time). The wait is bounded: it gives up quietly as soon as [shouldAbort]
     * says so, and fails when the track accepts nothing for [WRITE_STALL_MS].
     */
    fun write(data: ByteArray, length: Int) {
        var offset = 0
        var deadline = SystemClock.elapsedRealtime() + WRITE_STALL_MS
        try {
            while (offset < length && !shouldAbort()) {
                val n = track.write(data, offset, length - offset, AudioTrack.WRITE_NON_BLOCKING)
                if (n < 0) throw IOException("AudioTrack.write failed ($n)")
                if (n > 0) {
                    offset += n
                    deadline = SystemClock.elapsedRealtime() + WRITE_STALL_MS
                } else if (SystemClock.elapsedRealtime() > deadline) {
                    throw IOException("AudioTrack accepted no data for $WRITE_STALL_MS ms")
                } else {
                    Thread.sleep(WRITE_RETRY_MS)
                }
            }
        } finally {
            framesWritten += offset / bytesPerFrame
        }
    }

    fun writeSilence(ms: Int) {
        val frames = sampleRate * ms.coerceIn(0, MAX_SILENCE_MS) / 1000
        if (frames > 0) write(ByteArray(frames * bytesPerFrame), frames * bytesPerFrame)
    }

    fun writeChime() {
        val pcm = Chime.generate(sampleRate, channels)
        write(pcm, pcm.size)
    }

    /** Audio queued but not yet played, in ms: what a new sample waits behind (an estimate). */
    fun queuedMs(): Int {
        val head = track.playbackHeadPosition.toLong() and 0xFFFFFFFFL
        val queued = (framesWritten - head).coerceAtLeast(0)
        return (queued * 1000 / sampleRate).toInt()
    }

    val underruns: Int get() = track.underrunCount

    /** Stops at once, discarding what is still queued. */
    fun release() {
        try { track.pause(); track.flush() } catch (_: Throwable) {}
        try { track.release() } catch (_: Throwable) {}
    }

    private companion object {
        const val BUFFER_MULTIPLE = 2
        const val MAX_SILENCE_MS = 200
        const val WRITE_STALL_MS = 1_000L
        const val WRITE_RETRY_MS = 3L
    }
}
