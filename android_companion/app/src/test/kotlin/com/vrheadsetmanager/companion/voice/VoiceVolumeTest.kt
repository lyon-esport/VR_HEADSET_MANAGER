package com.vrheadsetmanager.companion.voice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceVolumeTest {
    /** Quest 3 curve: about 3 dB a step, 0 is mute. */
    private val db = { i: Int -> if (i == 0) Float.NEGATIVE_INFINITY else -45f + 3f * i }
    private fun plan(pct: Int, cur: Int) = VoiceVolume.plan(pct, cur, 15, db)

    @Test fun loudEnoughChangesNothing() {
        assertEquals(VoiceVolume.Plan(8, 0f), plan(50, 8))
        assertEquals(VoiceVolume.Plan(15, 0f), plan(50, 15))
        assertEquals(VoiceVolume.Plan(0, 0f), plan(0, 0))
    }
    @Test fun aBitLowOnlyAmplifiesTheVoice() {
        assertEquals(VoiceVolume.Plan(7, 3f), plan(50, 7))
        assertEquals(VoiceVolume.Plan(6, 6f), plan(50, 6))
    }
    @Test fun veryLowOrMutedAlsoRaisesTheVolume() {
        assertEquals(VoiceVolume.Plan(6, 6f), plan(50, 2))
        assertEquals(VoiceVolume.Plan(6, 6f), plan(50, 0))
    }
    @Test fun unknownCurveRaisesToTheMinimum() =
        assertEquals(8, VoiceVolume.plan(50, 2, 15) { if (it == 8) 0f else Float.NaN }.index)

    private fun amp(v: Int, boost: Float): Int {
        val b = byteArrayOf(v.toByte(), (v shr 8).toByte())
        VoiceVolume.amplify(b, 2, boost)
        return ((b[0].toInt() and 0xFF) or (b[1].toInt() shl 8)).toShort().toInt()
    }
    @Test fun amplifyIsLinearThenRoundsOff() {
        assertEquals(2818.0, amp(1000, 9f).toDouble(), 3.0)
        assertEquals(-2818.0, amp(-1000, 9f).toDouble(), 3.0)
        assertEquals(1000, amp(1000, 0f))
        assertTrue(amp(32767, 9f) in 30000..32767)
        assertTrue(amp(-32768, 9f) in -32767..-30000)
    }
}
