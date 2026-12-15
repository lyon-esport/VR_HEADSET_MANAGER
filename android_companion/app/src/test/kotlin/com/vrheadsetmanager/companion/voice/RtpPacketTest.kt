package com.vrheadsetmanager.companion.voice

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RtpPacketTest {
    private fun payloadOf(p: RtpPacket) = p.data.copyOfRange(p.payloadOffset, p.payloadOffset + p.payloadLength)

    @Test
    fun parsesPlainPacket() {
        val raw = TestRtp.build(seq = 0xFFFE, timestamp = 0xFFFFFF00L, ssrc = 0xDEADBEEFL, payloadType = 111, marker = true,
            payload = byteArrayOf(10, 20, 30))
        val p = RtpPacket.parse(raw)!!
        assertEquals(111, p.payloadType)
        assertTrue(p.marker)
        assertEquals(0xFFFE, p.sequence)
        assertEquals(0xFFFFFF00L, p.timestamp)
        assertEquals(0xDEADBEEFL, p.ssrc)
        assertEquals(12, p.payloadOffset)
        assertArrayEquals(byteArrayOf(10, 20, 30), payloadOf(p))
    }

    @Test
    fun skipsCsrcList() {
        val p = RtpPacket.parse(TestRtp.build(csrcCount = 3, payload = byteArrayOf(7, 8)))!!
        assertEquals(12 + 12, p.payloadOffset)
        assertArrayEquals(byteArrayOf(7, 8), payloadOf(p))
    }

    @Test
    fun skipsHeaderExtension() {
        val p = RtpPacket.parse(TestRtp.build(csrcCount = 1, extensionWords = 2, payload = byteArrayOf(5)))!!
        assertEquals(12 + 4 + 4 + 8, p.payloadOffset)
        assertArrayEquals(byteArrayOf(5), payloadOf(p))
    }

    @Test
    fun stripsPadding() {
        val p = RtpPacket.parse(TestRtp.build(payload = byteArrayOf(1, 2, 3), padding = 4))!!
        assertArrayEquals(byteArrayOf(1, 2, 3), payloadOf(p))
    }

    @Test
    fun honoursLengthArgument() {
        val raw = TestRtp.build(payload = byteArrayOf(1, 2, 3, 4)) + ByteArray(50)
        val p = RtpPacket.parse(raw, 16)!!
        assertEquals(4, p.payloadLength)
    }

    @Test
    fun acceptsEmptyPayload() {
        assertEquals(0, RtpPacket.parse(TestRtp.build(payload = ByteArray(0)))!!.payloadLength)
    }

    @Test
    fun rejectsMalformedPackets() {
        assertNull("too short", RtpPacket.parse(ByteArray(11)))
        assertNull("empty", RtpPacket.parse(ByteArray(0)))
        assertNull("version 1", RtpPacket.parse(TestRtp.build(version = 1)))
        assertNull("version 0", RtpPacket.parse(TestRtp.build(version = 0)))
        assertNull("CSRC past end", RtpPacket.parse(TestRtp.build(csrcCount = 15, payload = ByteArray(0)).copyOf(20)))
        assertNull("extension header cut", RtpPacket.parse(TestRtp.build(extensionWords = 0, payload = ByteArray(0)).copyOf(14)))
        assertNull("extension past end", RtpPacket.parse(TestRtp.build(extensionWords = 100, payload = ByteArray(0)).copyOf(30)))
        assertNull("zero padding count", RtpPacket.parse(TestRtp.build(payload = byteArrayOf(1, 2)).also { it[0] = (it[0].toInt() or 0x20).toByte(); it[it.size - 1] = 0 }))
        assertNull("padding larger than payload", RtpPacket.parse(TestRtp.build(payload = byteArrayOf(1, 2)).also { it[0] = (it[0].toInt() or 0x20).toByte(); it[it.size - 1] = 9 }))
        assertNull("length beyond buffer", RtpPacket.parse(ByteArray(12), 20))
    }

    @Test
    fun wellFormedHeaderOnlyIsNotNull() {
        assertNotNull(RtpPacket.parse(TestRtp.build(payload = ByteArray(0))))
        assertFalse(RtpPacket.parse(TestRtp.build())!!.marker)
    }
}
