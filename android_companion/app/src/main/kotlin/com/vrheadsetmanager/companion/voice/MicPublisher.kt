package com.vrheadsetmanager.companion.voice

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.SystemClock
import android.util.Log

/**
 * Sends the headset microphone to the VRHM server while somebody listens: [MicCapture] -> [SpeechGate] ->
 * [OpusEncoder] or [G722] -> [RtspPublisher]. With the gate, silence costs one packet every [KEEPALIVE_BLOCKS] blocks
 * (the stream stays alive) and [PRE_ROLL] blocks from before the voice are sent first, so no syllable is cut.
 * Block length: 20 ms, or 10 ms on request for G.722 (the server asks it for a Listen: 10 ms less delay). Opus stays
 * at 20 ms (Android's encoder makes 20 ms packets) and so does a conference (the mixer reads 20 ms packets).
 */
object MicPublisher {
    private const val TAG = "VRHMVoice"
    private const val BITRATE = 24_000
    private const val PRE_ROLL = 2
    private const val KEEPALIVE_BLOCKS = 20

    private class Run(val path: String, val gated: Boolean, val format: RtspPublisher.Format, val blockMs: Int) {
        val startedAt = SystemClock.elapsedRealtime()
        val gate = SpeechGate(blockMs)
        lateinit var mic: MicCapture
        lateinit var rtsp: RtspPublisher
        var encoder: OpusEncoder? = null
        private val g722 = G722()
        var blocks = 0L
        @Volatile var encoderDelayMs = 0L
        @Volatile var onlyZeros = true
        private val held = ArrayDeque<Pair<ShortArray, Long>>()
        private var sinceSent = 0
        private var silentBefore = true

        fun onBlock(pcm: ShortArray) {
            val index = blocks++
            if (onlyZeros && pcm.any { it.toInt() != 0 }) onlyZeros = false
            val open = gate.offer(mic.levelDb) || !gated
            if (open) {
                while (held.isNotEmpty()) held.removeFirst().let { send(it.first, it.second) }
                send(pcm, index)
                return
            }
            held.addLast(pcm.copyOf() to index)
            if (held.size > PRE_ROLL) held.removeFirst()
            silentBefore = true
            if (++sinceSent >= KEEPALIVE_BLOCKS) { send(pcm, index); held.clear(); silentBefore = true }
        }

        /** Mic thread only, once no block can come any more: the encoder lives and dies on that thread. */
        fun releaseEncoder() {
            encoder?.release()
            encoder = null
        }

        private fun send(pcm: ShortArray, index: Long) {
            sinceSent = 0
            if (format == RtspPublisher.Format.G722) {
                // A keepalive is zeros, so the mixer knows that nobody speaks.
                val voice = gate.isOpen || !gated
                if (voice && silentBefore) g722.reset() // the mixer does the same at the marker
                rtsp.send(if (voice) g722.encode(pcm) else ByteArray(pcm.size / 2), index * pcm.size / 2, voice && silentBefore)
                silentBefore = !voice
                return
            }
            val enc = encoder ?: OpusEncoder(MicCapture.RATE, BITRATE).also { encoder = it }
            enc.encode(pcm, index * blockMs * 1000L) { opus, us -> encoderDelayMs = index * blockMs - us / 1000; rtsp.send(opus, us * 48 / 1000, silentBefore); silentBefore = false }
        }
    }

    @Volatile private var run: Run? = null
    val isOn: Boolean get() = run != null
    private var lastEnd = ""

    fun hasPermission(ctx: Context) = ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    /** Starts sending to [path] of the server, or keeps the stream that already does. Returns null, or why not. */
    @Synchronized
    fun start(ctx: Context, path: String, rtspPort: Int, gated: Boolean, format: RtspPublisher.Format = RtspPublisher.Format.OPUS, blockMsWanted: Int = MicCapture.BLOCK_MS): String? {
        val blockMs = if (format == RtspPublisher.Format.G722 && blockMsWanted in MicCapture.BLOCK_MS_ALLOWED) blockMsWanted else MicCapture.BLOCK_MS
        if (!VoiceManager.isEnabled(ctx)) return "push to talk is off on this headset"
        if (!hasPermission(ctx)) return "microphone permission missing"
        val host = VoiceManager.reportHost(ctx) ?: return "no VRHM server host known"
        run?.let { if (it.path == path && it.gated == gated && it.format == format && it.blockMs == blockMs && it.mic.isRunning) return null }
        stop("replaced")
        com.vrheadsetmanager.companion.CompanionService.microphoneInUse(true)
        val r = Run(path, gated, format, blockMs)
        r.mic = MicCapture(ctx.applicationContext, blockMs = blockMs, onEnd = { r.releaseEncoder() }) { pcm, _ -> r.onBlock(pcm) }
        r.rtsp = RtspPublisher(VoicePaths.buildUrl(host, rtspPort, path), format) { why -> Thread { stop("server lost: $why", r) }.start() }
        run = r
        lastEnd = ""
        r.rtsp.start()
        r.mic.start()
        Log.i(TAG, "microphone -> $path${if (gated) " (speech only)" else ""} ${format.name} ${blockMs} ms")
        return null
    }

    @Synchronized
    fun stop(why: String = "stopped"): Boolean {
        val r = run ?: return false
        stop(why, r)
        return true
    }

    @Synchronized
    private fun stop(why: String, r: Run) {
        if (run !== r) return
        run = null
        lastEnd = why
        r.mic.stop()
        r.rtsp.stop()
        // The encoder is released by the mic thread itself as it ends (onEnd), never from here.
        com.vrheadsetmanager.companion.CompanionService.microphoneInUse(false)
        Log.i(TAG, "microphone off ($why), ${r.rtsp.sent} packets sent, ${r.rtsp.dropped} dropped, capture ${r.mic.delayMs} ms, encoder ${r.encoderDelayMs} ms")
    }

    @Synchronized
    fun status(ctx: Context): Map<String, Any?> {
        val r = run ?: return mapOf("active" to false, "permission" to hasPermission(ctx), "lastEnd" to lastEnd)
        return linkedMapOf(
            "active" to r.mic.isRunning, "permission" to true, "path" to r.path, "codec" to r.format.name.lowercase(), "blockMs" to r.blockMs, "speechOnly" to r.gated, "connected" to r.rtsp.connected,
            "blocks" to r.blocks, "packets" to r.rtsp.sent, "dropped" to r.rtsp.dropped,
            "levelDb" to Math.round(r.mic.levelDb), "floorDb" to Math.round(r.gate.floorDb), "speaking" to r.gate.isOpen,
            // Nothing but zeros = Android gives no sound, whatever it says in "silenced".
            "silenced" to (r.mic.silenced == true || (r.onlyZeros && r.blocks * r.blockMs >= 1000)),
            "captureDelayMs" to r.mic.delayMs, "encoderDelayMs" to r.encoderDelayMs,
            "heard" to !r.onlyZeros,
            "ageMs" to SystemClock.elapsedRealtime() - r.startedAt, "error" to (r.mic.error ?: r.rtsp.lastError),
        )
    }
}
