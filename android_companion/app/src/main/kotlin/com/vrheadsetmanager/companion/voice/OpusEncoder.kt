package com.vrheadsetmanager.companion.voice

import android.media.MediaCodec
import android.media.MediaFormat

/** Mono voice to Opus, one packet per 20 ms block (Android's software encoder). One thread only. */
class OpusEncoder(private val sampleRate: Int, bitrate: Int) {
    private val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
    private val info = MediaCodec.BufferInfo()

    init {
        try {
            val f = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, sampleRate, 1)
            f.setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            f.setInteger(MediaFormat.KEY_COMPLEXITY, COMPLEXITY)
            codec.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
        } catch (t: Throwable) { codec.release(); throw t }
    }

    /** Encodes [pcm]; [timeUs] comes back with the packet it belongs to. */
    fun encode(pcm: ShortArray, timeUs: Long, onPacket: (ByteArray, Long) -> Unit) {
        val i = codec.dequeueInputBuffer(WAIT_US)
        if (i >= 0) {
            val b = codec.getInputBuffer(i)!!
            b.clear()
            b.order(java.nio.ByteOrder.nativeOrder()).asShortBuffer().put(pcm)
            codec.queueInputBuffer(i, 0, pcm.size * 2, timeUs, 0)
        }
        var wait = WAIT_US
        while (true) {
            val o = codec.dequeueOutputBuffer(info, wait)
            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) continue
            if (o < 0) return
            val packet = if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0 || info.size == 0) null
                else ByteArray(info.size).also { codec.getOutputBuffer(o)!!.apply { position(info.offset) }.get(it) }
            val at = info.presentationTimeUs
            codec.releaseOutputBuffer(o, false)
            if (packet != null) { onPacket(packet, at); wait = 0 }
        }
    }

    fun release() {
        try { codec.stop() } catch (_: Throwable) {}
        try { codec.release() } catch (_: Throwable) {}
    }

    private companion object {
        const val COMPLEXITY = 5
        const val WAIT_US = 10_000L
    }
}
