package com.vrheadsetmanager.companion.voice

/** Receives decoded little-endian 16-bit PCM; [data] is only valid during the call. */
fun interface PcmSink {
    fun onPcm(data: ByteArray, length: Int)
}

/** Turns the payload of one RTP packet into PCM. Used from the playout thread only. */
interface PcmDecoder {
    val sampleRate: Int
    val channels: Int

    /** Smoothed time spent in [decode], in milliseconds. */
    val avgDecodeMs: Double

    fun decode(packet: RtpPacket, sink: PcmSink)

    fun release()
}

/** G.722 of a conference: starts afresh at each marker, like the mixer; a packet of zeros is silence. */
class G722Decoder : PcmDecoder {
    override val sampleRate = 16_000
    override val channels = 1
    override var avgDecodeMs = 0.0
        private set
    private val codec = G722()
    private var scratch = ByteArray(0)

    override fun decode(packet: RtpPacket, sink: PcmSink) {
        val t0 = System.nanoTime()
        val size = packet.payloadLength * 4
        if (scratch.size < size) scratch = ByteArray(size)
        val end = packet.payloadOffset + packet.payloadLength
        if ((packet.payloadOffset until end).all { packet.data[it].toInt() == 0 }) scratch.fill(0, 0, size)
        else {
            if (packet.marker) codec.reset()
            codec.decode(packet.data, packet.payloadOffset, packet.payloadLength, scratch)
        }
        sink.onPcm(scratch, size)
        avgDecodeMs += ((System.nanoTime() - t0) / 1e6 - avgDecodeMs) * 0.1
    }

    override fun release() = Unit
}

/** RFC 3551 L16: big-endian 16-bit PCM, converted to the little-endian AudioTrack expects. */
class L16Decoder(override val sampleRate: Int, override val channels: Int) : PcmDecoder {
    override var avgDecodeMs = 0.0
        private set
    private var scratch = ByteArray(0)

    override fun decode(packet: RtpPacket, sink: PcmSink) {
        val t0 = System.nanoTime()
        if (scratch.size < packet.payloadLength) scratch = ByteArray(packet.payloadLength)
        val n = Pcm.swapBytes16(packet.data, packet.payloadOffset, packet.payloadLength, scratch)
        if (n > 0) sink.onPcm(scratch, n)
        avgDecodeMs += ((System.nanoTime() - t0) / 1e6 - avgDecodeMs) * 0.1
    }

    override fun release() = Unit
}
