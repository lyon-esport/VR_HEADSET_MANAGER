package com.vrheadsetmanager.companion.voice

import android.os.SystemClock
import android.util.Log
import java.util.concurrent.atomic.AtomicBoolean

/**
 * One played RTSP path: [RtspClient] (own thread) -> [JitterBuffer] -> decoder -> [VoiceOutput],
 * the last two on the session's playout thread.
 *
 * The RTSP thread only queues packets; decoding and the blocking AudioTrack write happen on the
 * playout thread, so network reads never wait on audio. The decoder and the AudioTrack are created
 * on the playout thread once the SDP names the codec, and released there when the session ends.
 *
 * A session that ends in [State.ERROR] (unsupported codec, decoder failure, authentication) stays
 * visible in the status for [VoiceRetention.ERROR_KEEP_MS] (or until it is replaced or stopped); network trouble never causes ERROR, it
 * just keeps retrying in [State.WAITING_FOR_STREAM].
 */
class VoiceSession(
    val path: String,
    val url: String,
    request: VoicePlayRequest,
    /** Called (from session threads) whenever [state] changes. */
    private val onStateChanged: () -> Unit,
) {
    enum class State { CONNECTING, WAITING_FOR_STREAM, PLAYING, ERROR, STOPPED }

    @Volatile var state = State.CONNECTING
        private set
    val transport = request.transport
    val allowCapture = request.allowCapture
    @Volatile var chime = request.chime
        private set
    @Volatile var duck = request.duck
        private set
    @Volatile var minVolumePct = request.minVolumePct
        private set
    @Volatile var exclusive = request.exclusive
        private set
    /** Silent while an announcement plays. Set by [VoiceManager]. */
    @Volatile var silenced = false
    val conference = request.conference
    /** A conference is lower while an operator talks. Set by [VoiceManager]. */
    @Volatile var lowered = false
    @Volatile private var soundAt = 0L
    /** The game must be lowered: always for an operator, only while somebody speaks for a conference. */
    val wantsDuck: Boolean
        get() = duck && state == State.PLAYING && (!conference || SystemClock.elapsedRealtime() - soundAt < SPEECH_HOLD_MS)
    val reduction = VoiceReduction()
    private var gainDb = 0f
    @Volatile private var maxSec = request.maxSec

    val isActive: Boolean get() = VoiceRetention.isActive(state)
    /** When the session stopped or failed (elapsed realtime), 0 while it runs. */
    @Volatile var endedAt = 0L
        private set

    private val jitter = JitterBuffer()
    private val client = RtspClient(url, transport, ClientEvents())
    private val running = AtomicBoolean(false)
    private val playThread = Thread({ playLoop() }, "vrhm-voice-play")

    @Volatile private var media: SdpMedia? = null
    private val stateLock = Any()

    /** A chime is due before the next voice: set at creation and by every repeated play request. */
    @Volatile private var needChime = request.chime
    @Volatile private var lastError = ""
    @Volatile private var decoderMs = 0.0
    @Volatile private var queuedMs = 0
    @Volatile private var underruns = 0

    private val startedAtEpoch = System.currentTimeMillis()
    @Volatile private var capStartedAt = SystemClock.elapsedRealtime()
    @Volatile private var firstAudioAtEpoch = 0L
    @Volatile private var lastPacketAt = 0L
    /** Peak of the PCM written to the output over the last [LEVEL_WINDOW_MS] (0..32767) and when it was taken. */
    @Volatile private var levelPeak = 0
    /** Gain of the voice in dB, set by [VoiceVolume]. */
    @Volatile var boostDb = 0f
    @Volatile private var levelAt = 0L
    private var windowPeak = 0
    private var windowStart = 0L

    init {
        applyJitter(request.jitterMs)
    }

    fun start() {
        if (!running.compareAndSet(false, true)) return
        Log.i(TAG, "[$path] start url=$url transport=${transport.label} chime=$chime duck=$duck capture=$allowCapture")
        client.start()
        playThread.start()
    }

    /** Ends the session without blocking; the threads release their resources as they exit. */
    fun stop() {
        if (!terminate(State.STOPPED)) return
        Log.i(TAG, "[$path] stopped")
        onStateChanged()
    }

    /** Applies the options that can change on a live session (a repeated play request). */
    fun update(request: VoicePlayRequest) {
        chime = request.chime
        needChime = request.chime // the operator pressed again: chime before the next voice
        duck = request.duck
        minVolumePct = request.minVolumePct
        exclusive = request.exclusive
        maxSec = request.maxSec
        capStartedAt = SystemClock.elapsedRealtime() // a repeated play request extends the cap
        request.jitterMs?.let { applyJitter(it) }
        onStateChanged()
    }

    /** Why the session should be stopped now (hard cap or silence after it played), or null. */
    fun limitReason(nowElapsed: Long, idleSec: Int): String? {
        if (nowElapsed - capStartedAt > maxSec * 1000L) return "maxSec ($maxSec s) reached"
        val last = lastPacketAt
        if (last != 0L && nowElapsed - last > idleSec * 1000L) return "no packet for $idleSec s"
        return null
    }

    /** The once-per-second stats line, only while playing. */
    fun logStats() {
        if (state != State.PLAYING) return
        val s = jitter.stats()
        Log.i(TAG, "[$path] stats transport=${transport.label} codec=${media?.label} pkts=${s.received} lost=${s.lost} " +
            "late=${s.late} dup=${s.duplicates} dropped=${s.overflowDropped} absorbed=${s.graceAbsorbed} drained=${s.drained} startTrim=${s.startTrim} resync=${s.resyncs} depth=${s.depthMs}ms " +
            "dec=${"%.2f".format(decoderMs)}ms track=${queuedMs}ms underruns=$underruns reduction=${reduction.at(SystemClock.elapsedRealtime()).toInt()}dB")
    }

    fun snapshot(): Map<String, Any?> {
        val s = jitter.stats()
        val now = SystemClock.elapsedRealtime()
        val m = media
        return linkedMapOf(
            "path" to path,
            "url" to url,
            "state" to state.name,
            "transport" to transport.label,
            "codec" to m?.label,
            "channels" to m?.decodeChannels,
            "packets" to s.received,
            "lost" to s.lost,
            "late" to s.late,
            "duplicates" to s.duplicates,
            "overflowDropped" to s.overflowDropped,
            "graceAbsorbed" to s.graceAbsorbed,
            "drained" to s.drained,
            "startTrim" to s.startTrim,
            "resyncs" to s.resyncs,
            "malformed" to client.malformedPackets,
            "jitterDepthMs" to s.depthMs,
            "jitterTargetMs" to jitter.targetMs,
            "decoderMs" to Math.round(decoderMs * 100) / 100.0,
            "audioQueueMs" to queuedMs,
            "underruns" to underruns,
            "startedAt" to startedAtEpoch,
            "firstAudioAt" to firstAudioAtEpoch.takeIf { it != 0L },
            "lastPacketAgoMs" to lastPacketAt.takeIf { it != 0L }?.let { now - it },
            "levelDb" to levelDb(now),
            "chime" to chime,
            "duck" to duck,
            "minVolumePct" to minVolumePct,
            "boostDb" to boostDb,
            "reductionDb" to Math.round(reduction.at(SystemClock.elapsedRealtime())),
            "exclusive" to exclusive,
            "silenced" to silenced,
            "conference" to conference,
            "lowered" to lowered,
            "allowCapture" to allowCapture,
            "maxSec" to maxSec,
            "lastError" to lastError.ifEmpty { null },
        )
    }

    /**
     * Output level in dBFS (-90..0) of the voice played over the last ~LEVEL_WINDOW_MS ms, or null when
     * nothing was played recently. Lets the server tell "heard" from "connected but silent".
     */
    private fun levelDb(now: Long): Double? {
        val at = levelAt
        if (at == 0L || now - at > LEVEL_STALE_MS) return null
        val peak = levelPeak
        if (peak <= 0) return -90.0
        val db = 20.0 * Math.log10(peak / 32767.0)
        return Math.round(maxOf(-90.0, db) * 10) / 10.0
    }

    private fun hasSound(data: ByteArray, length: Int): Boolean {
        for (i in 0 until length) if (data[i].toInt() != 0) return true
        return false
    }

    /** Tracks the peak of 16-bit little-endian PCM, published once per window (playout thread). */
    private fun measureLevel(data: ByteArray, length: Int) {
        if (conference && hasSound(data, length)) {
            val before = soundAt
            soundAt = SystemClock.elapsedRealtime()
            if (soundAt - before >= SPEECH_HOLD_MS) onStateChanged() // speech begins; the tick of VoiceManager sees its end
        }
        var peak = windowPeak
        var i = 0
        while (i + 1 < length) {
            val s = ((data[i].toInt() and 0xFF) or (data[i + 1].toInt() shl 8)).toShort().toInt()
            val a = if (s < 0) -s else s
            if (a > peak) peak = a
            i += 2
        }
        val now = SystemClock.elapsedRealtime()
        if (windowStart == 0L) windowStart = now
        windowPeak = peak
        if (now - windowStart >= LEVEL_WINDOW_MS) {
            levelPeak = minOf(peak, 32767)
            levelAt = now
            windowPeak = 0
            windowStart = now
        }
    }

    /** The gain: minimum volume, sound loop, announcement; never a jump (6 dB a packet). */
    private fun shape(data: ByteArray, length: Int) {
        val wanted = if (silenced) SILENT_DB else boostDb + reduction.at(SystemClock.elapsedRealtime()) + (if (lowered) LOWERED_DB else 0f)
        gainDb += (wanted - gainDb).coerceIn(-GAIN_STEP_DB, GAIN_STEP_DB)
        if (silenced && gainDb <= SILENT_DB) java.util.Arrays.fill(data, 0, length, 0) else VoiceVolume.amplify(data, length, gainDb)
    }

    private fun applyJitter(targetMs: Int?) {
        val target = targetMs ?: JitterBuffer.DEFAULT_TARGET_MS
        jitter.setDepth(target, maxOf(JitterBuffer.DEFAULT_MAX_MS, target * 3))
    }

    /**
     * Ends the session in [final] and stops the threads' work. Returns false when it was not
     * running (already stopped or failed). The running flag and the state are changed under
     * [stateLock], so once this returns no [transition] can move the state again.
     */
    private fun terminate(final: State): Boolean {
        synchronized(stateLock) {
            if (!running.compareAndSet(true, false)) return false
            state = final
            endedAt = SystemClock.elapsedRealtime()
        }
        client.stop()
        jitter.close()
        return true
    }

    private fun fail(message: String) {
        lastError = message
        if (!terminate(State.ERROR)) return
        Log.e(TAG, "[$path] error: $message")
        onStateChanged()
    }

    /** Moves to [next] unless the session has ended; callbacks of a stopped session are ignored. */
    private fun transition(next: State) {
        val previous = synchronized(stateLock) {
            if (!running.get() || state == next) return
            state.also { state = next }
        }
        Log.i(TAG, "[$path] $previous -> $next")
        onStateChanged()
    }

    private inner class ClientEvents : RtspClient.Listener {
        override fun onState(state: RtspClient.State, detail: String?) {
            when (state) {
                RtspClient.State.CONNECTING -> transition(State.CONNECTING)
                RtspClient.State.WAITING_FOR_STREAM -> transition(State.WAITING_FOR_STREAM)
                RtspClient.State.PLAYING -> transition(State.PLAYING)
                RtspClient.State.STOPPED -> Unit
            }
        }

        override fun onMedia(media: SdpMedia): String? {
            if (!media.isOpus && !media.isL16 && !media.isG722) return "unsupported codec ${media.label} (need opus, G722 or L16)"
            jitter.configure(media.clockRate, FRAME_MS_GUESS)
            this@VoiceSession.media = media
            return null
        }

        override fun onStreamStart() {
            // The chime is not re-armed here: a reconnect after a stall is not a new key-press.
            jitter.reset()
        }

        override fun onRtp(packet: RtpPacket) {
            if (packet.payloadType != media?.payloadType) return
            lastPacketAt = SystemClock.elapsedRealtime()
            jitter.offer(packet)
        }

        override fun onError(message: String, fatal: Boolean) {
            if (fatal) {
                fail(message)
            } else if (message != lastError) {
                lastError = message
                Log.w(TAG, "[$path] $message (retrying)")
            }
        }
    }

    /** The decoder and AudioTrack for one stream format. */
    private inner class Pipeline(val media: SdpMedia) {
        val decoder: PcmDecoder = when {
            media.isOpus -> OpusDecoder(media.decodeChannels)
            media.isG722 -> G722Decoder()
            else -> L16Decoder(media.clockRate, media.channels.coerceIn(1, 2))
        }
        val output: VoiceOutput = try {
            VoiceOutput(decoder.sampleRate, decoder.channels, allowCapture) { !running.get() }
        } catch (t: Throwable) {
            decoder.release()
            throw t
        }
        val sink = PcmSink { data, length -> shape(data, length); measureLevel(data, length); output.write(data, length) }

        fun release() {
            decoder.release()
            output.release()
        }
    }

    private fun playLoop() {
        var pipeline: Pipeline? = null
        try {
            while (running.get()) {
                val m = media
                if (m == null) { Thread.sleep(MEDIA_POLL_MS); continue }
                var current = pipeline
                if (current == null || current.media != m) {
                    current?.release()
                    pipeline = null
                    current = buildPipeline(m) ?: return
                    pipeline = current
                }
                when (val out = jitter.take(TAKE_TIMEOUT_MS)) {
                    is JitterBuffer.Output.Packet -> play(out.packet, current)
                    is JitterBuffer.Output.Lost ->
                        current.output.writeSilence((minOf(out.frames, MAX_SILENCE_FRAMES) * jitter.frameDurationMs).toInt())
                    JitterBuffer.Output.Empty -> Unit
                }
                decoderMs = current.decoder.avgDecodeMs
                queuedMs = current.output.queuedMs()
                underruns = current.output.underruns
            }
        } catch (t: Throwable) {
            if (running.get()) fail("playback failed: ${t.message ?: t.javaClass.simpleName}")
        } finally {
            pipeline?.release()
        }
    }

    /** Creates the decoder and output for [m]; on failure reports the error in the status and returns null. */
    private fun buildPipeline(m: SdpMedia): Pipeline? = try {
        Pipeline(m).also { Log.i(TAG, "[$path] audio ${m.label} -> ${it.output.sampleRate} Hz x ${it.output.channels}") }
    } catch (t: Throwable) {
        val what = if (m.isOpus) "Opus decoder" else "audio output"
        fail("$what unavailable: ${t.message ?: t.javaClass.simpleName}")
        null
    }

    private fun play(packet: RtpPacket, pipeline: Pipeline) {
        if (needChime) {
            needChime = false
            pipeline.output.writeChime()
            // The voice kept arriving during the chime: skip that backlog instead of staying late.
            jitter.trimToTarget()
        }
        pipeline.decoder.decode(packet, pipeline.sink)
        if (firstAudioAtEpoch == 0L) {
            firstAudioAtEpoch = System.currentTimeMillis()
            Log.i(TAG, "[$path] first audio after ${firstAudioAtEpoch - startedAtEpoch} ms")
        }
    }

    private companion object {
        const val TAG = "VRHMVoice"
        const val SILENT_DB = -60f
        const val LOWERED_DB = -12f
        const val SPEECH_HOLD_MS = 1_500L
        const val GAIN_STEP_DB = 6f
        const val FRAME_MS_GUESS = 20
        const val MAX_SILENCE_FRAMES = 10
        const val TAKE_TIMEOUT_MS = 100L
        const val MEDIA_POLL_MS = 20L
        const val LEVEL_WINDOW_MS = 200L
        const val LEVEL_STALE_MS = 1000L
    }
}
