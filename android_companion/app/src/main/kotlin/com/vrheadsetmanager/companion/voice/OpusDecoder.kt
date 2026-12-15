package com.vrheadsetmanager.companion.voice

import android.media.MediaCodec
import android.media.MediaFormat
import java.nio.ByteBuffer

/**
 * Opus decoding through the platform MediaCodec ("audio/opus"), in synchronous mode: one RTP
 * payload (one Opus packet, RFC 7587) per input buffer, PTS taken from the RTP timestamp.
 *
 * MediaCodec wants the OpusHead out of band, which RTP does not carry, so [OpusCsd] builds it.
 * Output is always 48 kHz 16-bit PCM; if the codec reports another channel count than configured
 * the PCM is remixed so the AudioTrack never sees a mismatch.
 *
 * The constructor throws when the codec is missing or refuses the format; the caller reports that.
 */
class OpusDecoder(override val channels: Int) : PcmDecoder {
    override val sampleRate: Int = OpusCsd.SAMPLE_RATE
    override var avgDecodeMs = 0.0
        private set

    private val codec: MediaCodec
    private val info = MediaCodec.BufferInfo()
    private var outputChannels = channels
    private var scratch = ByteArray(MIN_SCRATCH)
    private var remixed = ByteArray(0)

    init {
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, sampleRate, channels).apply {
            setByteBuffer("csd-0", ByteBuffer.wrap(OpusCsd.opusHead(channels)))
            setByteBuffer("csd-1", ByteBuffer.wrap(OpusCsd.nanosLe(OpusCsd.preSkipNs())))
            setByteBuffer("csd-2", ByteBuffer.wrap(OpusCsd.nanosLe(OpusCsd.SEEK_PRE_ROLL_NS)))
        }
        val c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
        try {
            c.configure(format, null, null, 0)
            c.start()
        } catch (t: Throwable) {
            c.release()
            throw t
        }
        codec = c
    }

    override fun decode(packet: RtpPacket, sink: PcmSink) {
        if (packet.payloadLength <= 0) return
        val t0 = System.nanoTime()
        val index = codec.dequeueInputBuffer(INPUT_TIMEOUT_US)
        if (index >= 0) {
            val input = codec.getInputBuffer(index)
            // An unusable slot is still queued (empty) so the codec never runs out of input buffers.
            val length = if (input != null && packet.payloadLength <= input.capacity()) {
                input.clear()
                input.put(packet.data, packet.payloadOffset, packet.payloadLength)
                packet.payloadLength
            } else {
                0
            }
            val ptsUs = packet.timestamp * 1_000_000L / sampleRate
            codec.queueInputBuffer(index, 0, length, ptsUs, 0)
        }
        // else: the codec is backed up; this packet is dropped rather than adding latency.
        drain(sink)
        avgDecodeMs += ((System.nanoTime() - t0) / 1e6 - avgDecodeMs) * 0.1
    }

    private fun drain(sink: PcmSink) {
        var timeoutUs = FIRST_OUTPUT_TIMEOUT_US
        while (true) {
            val index = codec.dequeueOutputBuffer(info, timeoutUs)
            timeoutUs = 0
            when {
                index >= 0 -> {
                    if (info.size > 0) deliver(codec.getOutputBuffer(index), sink)
                    codec.releaseOutputBuffer(index, false)
                }
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED ->
                    outputChannels = codec.outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT, channels)
                index == MediaCodec.INFO_TRY_AGAIN_LATER -> return
                // INFO_OUTPUT_BUFFERS_CHANGED and other codes: nothing to do, ask again.
            }
        }
    }

    private fun deliver(buffer: ByteBuffer?, sink: PcmSink) {
        if (buffer == null) return
        if (scratch.size < info.size) scratch = ByteArray(info.size)
        buffer.position(info.offset)
        buffer.limit(info.offset + info.size)
        buffer.get(scratch, 0, info.size)
        if (outputChannels == channels || outputChannels !in 1..2) {
            sink.onPcm(scratch, info.size)
        } else {
            val capacity = info.size * 2
            if (remixed.size < capacity) remixed = ByteArray(capacity)
            sink.onPcm(remixed, Pcm.remix(scratch, info.size, outputChannels, channels, remixed))
        }
    }

    override fun release() {
        try { codec.stop() } catch (_: Throwable) {}
        try { codec.release() } catch (_: Throwable) {}
    }

    private companion object {
        const val INPUT_TIMEOUT_US = 20_000L
        const val FIRST_OUTPUT_TIMEOUT_US = 5_000L
        const val MIN_SCRATCH = 8 * 1024
    }
}
