package com.vrheadsetmanager.companion.voice

/**
 * One parsed RTP packet (RFC 3550 section 5.1). The payload is not copied: it is the
 * [payloadLength] bytes of [data] starting at [payloadOffset], so the caller must not reuse [data].
 */
class RtpPacket(
    val marker: Boolean,
    val payloadType: Int,
    /** 16-bit sequence number, 0..65535. */
    val sequence: Int,
    /** 32-bit RTP timestamp as an unsigned value. */
    val timestamp: Long,
    /** 32-bit synchronisation source as an unsigned value. */
    val ssrc: Long,
    val data: ByteArray,
    val payloadOffset: Int,
    val payloadLength: Int,
) {
    companion object {
        const val HEADER_SIZE = 12

        /**
         * Parses the first [length] bytes of [buf]. Returns null for anything that is not a well
         * formed version 2 packet: too short, wrong version, CSRC list or header extension running
         * past the end, or an impossible padding count.
         */
        fun parse(buf: ByteArray, length: Int = buf.size): RtpPacket? {
            if (length < HEADER_SIZE || length > buf.size) return null
            val b0 = buf[0].toInt() and 0xFF
            if (b0 ushr 6 != 2) return null
            val hasPadding = b0 and 0x20 != 0
            val hasExtension = b0 and 0x10 != 0
            val csrcCount = b0 and 0x0F
            val b1 = buf[1].toInt() and 0xFF
            val sequence = u16(buf, 2)
            val timestamp = u32(buf, 4)
            val ssrc = u32(buf, 8)

            var offset = HEADER_SIZE + csrcCount * 4
            if (offset > length) return null
            if (hasExtension) {
                if (offset + 4 > length) return null
                offset += 4 + u16(buf, offset + 2) * 4
                if (offset > length) return null
            }
            var end = length
            if (hasPadding) {
                val padding = buf[length - 1].toInt() and 0xFF
                if (padding == 0 || offset + padding > length) return null
                end -= padding
            }
            return RtpPacket(
                marker = b1 and 0x80 != 0,
                payloadType = b1 and 0x7F,
                sequence = sequence,
                timestamp = timestamp,
                ssrc = ssrc,
                data = buf,
                payloadOffset = offset,
                payloadLength = end - offset,
            )
        }

        private fun u16(b: ByteArray, o: Int): Int =
            ((b[o].toInt() and 0xFF) shl 8) or (b[o + 1].toInt() and 0xFF)

        private fun u32(b: ByteArray, o: Int): Long =
            (u16(b, o).toLong() shl 16) or u16(b, o + 2).toLong()
    }
}
