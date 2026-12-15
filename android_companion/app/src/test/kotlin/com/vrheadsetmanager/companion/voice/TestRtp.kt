package com.vrheadsetmanager.companion.voice

/** Builds raw RTP packets for the tests. */
object TestRtp {
    fun build(
        seq: Int = 1,
        timestamp: Long = 960,
        ssrc: Long = 0x11223344,
        payload: ByteArray = byteArrayOf(1, 2, 3, 4),
        payloadType: Int = 111,
        marker: Boolean = false,
        csrcCount: Int = 0,
        /** Header extension length in 32-bit words, or -1 for none. */
        extensionWords: Int = -1,
        padding: Int = 0,
        version: Int = 2,
    ): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val b0 = (version shl 6) or (if (padding > 0) 0x20 else 0) or (if (extensionWords >= 0) 0x10 else 0) or csrcCount
        out.write(b0)
        out.write((if (marker) 0x80 else 0) or payloadType)
        out.write(seq shr 8); out.write(seq)
        for (shift in intArrayOf(24, 16, 8, 0)) out.write((timestamp shr shift).toInt())
        for (shift in intArrayOf(24, 16, 8, 0)) out.write((ssrc shr shift).toInt())
        repeat(csrcCount * 4) { out.write(0xAA) }
        if (extensionWords >= 0) {
            out.write(0xBE); out.write(0xDE)
            out.write(extensionWords shr 8); out.write(extensionWords)
            repeat(extensionWords * 4) { out.write(0xEE) }
        }
        out.write(payload)
        if (padding > 0) {
            repeat(padding - 1) { out.write(0) }
            out.write(padding)
        }
        return out.toByteArray()
    }

    fun packet(seq: Int, ssrc: Long = 1, payload: ByteArray = byteArrayOf(9)): RtpPacket =
        RtpPacket.parse(build(seq = seq and 0xFFFF, timestamp = (seq.toLong() * 960) and 0xFFFFFFFFL, ssrc = ssrc, payload = payload))!!
}
