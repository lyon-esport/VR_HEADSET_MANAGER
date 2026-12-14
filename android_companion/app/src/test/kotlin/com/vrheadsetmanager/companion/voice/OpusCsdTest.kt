package com.vrheadsetmanager.companion.voice

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OpusCsdTest {
    private fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

    @Test
    fun opusHeadLayoutStereo() {
        val expected = "OpusHead".toByteArray(Charsets.US_ASCII) + bytes(
            1,              // version
            2,              // channels
            0x38, 0x01,     // pre-skip 312, little-endian
            0x80, 0xBB, 0x00, 0x00, // input sample rate 48000
            0x00, 0x00,     // output gain
            0x00,           // mapping family 0
        )
        assertEquals(19, expected.size)
        assertArrayEquals(expected, OpusCsd.opusHead(2))
    }

    @Test
    fun opusHeadChannelCountAndRange() {
        assertEquals(1, OpusCsd.opusHead(1)[9].toInt())
        assertTrue(runCatching { OpusCsd.opusHead(3) }.isFailure)
        assertTrue(runCatching { OpusCsd.opusHead(0) }.isFailure)
    }

    @Test
    fun preSkipAndPreRollNanosAreLittleEndianLongs() {
        assertEquals(6_500_000L, OpusCsd.preSkipNs())
        assertArrayEquals(bytes(0xA0, 0x2E, 0x63, 0, 0, 0, 0, 0), OpusCsd.nanosLe(OpusCsd.preSkipNs()))
        assertArrayEquals(bytes(0x00, 0xB4, 0xC4, 0x04, 0, 0, 0, 0), OpusCsd.nanosLe(OpusCsd.SEEK_PRE_ROLL_NS))
    }

    @Test
    fun swapBytes16TurnsNetworkOrderIntoLittleEndian() {
        val src = bytes(0xFF, 0, 0x12, 0x34, 0x7F)
        val dst = ByteArray(8)
        val n = Pcm.swapBytes16(src, 0, 5, dst) // odd trailing byte is dropped
        assertEquals(4, n)
        assertArrayEquals(bytes(0, 0xFF, 0x34, 0x12), dst.copyOf(4))
    }

    @Test
    fun swapBytes16HonoursOffset() {
        val dst = ByteArray(2)
        assertEquals(2, Pcm.swapBytes16(bytes(9, 9, 1, 2), 2, 2, dst))
        assertArrayEquals(bytes(2, 1), dst)
    }

    @Test
    fun remixBetweenMonoAndStereo() {
        val dst = ByteArray(16)
        assertEquals(8, Pcm.remix(bytes(1, 0, 2, 0), 4, 1, 2, dst))
        assertArrayEquals(bytes(1, 0, 1, 0, 2, 0, 2, 0), dst.copyOf(8))
        // (100 + 300) / 2 = 200, little-endian
        assertEquals(2, Pcm.remix(bytes(100, 0, 0x2C, 0x01), 4, 2, 1, dst))
        assertArrayEquals(bytes(200, 0), dst.copyOf(2))
    }

    @Test
    fun chimeIsTwoTonesAtMinusTwelveDbfs() {
        val pcm = Chime.generate(48_000, 1)
        assertEquals(2 * 3360 * 2, pcm.size)
        var peak = 0
        for (i in pcm.indices step 2) {
            val s = (pcm[i].toInt() and 0xFF) or (pcm[i + 1].toInt() shl 8)
            peak = maxOf(peak, Math.abs(s))
        }
        assertTrue("peak $peak", peak in 7_000..8_300)
        assertEquals(pcm.size * 2, Chime.generate(48_000, 2).size)
        // fade in: the very first sample is silent
        assertEquals(0, pcm[0].toInt())
        assertEquals(0, pcm[1].toInt())
    }
}
