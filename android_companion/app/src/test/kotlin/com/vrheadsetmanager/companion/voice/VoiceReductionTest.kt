package com.vrheadsetmanager.companion.voice

import org.junit.Assert.assertEquals
import org.junit.Test

class VoiceReductionTest {
    @Test fun heldThenGivenBackSlowly() {
        val r = VoiceReduction()
        assertEquals(0f, r.at(0), 0f)
        r.set(-20f, 5_000, 1_000)
        assertEquals(-20f, r.at(1_000), 0f)
        assertEquals(-20f, r.at(6_000), 0f)
        assertEquals(-10f, r.at(11_000), 0.01f)
        assertEquals(0f, r.at(16_000), 0.01f)
        assertEquals(0f, r.at(60_000), 0f)
    }

    @Test fun limitsAndImmediateRelease() {
        val r = VoiceReduction()
        r.set(-90f, 5_000, 0); assertEquals(VoiceReduction.MAX_DB, r.at(10), 0f)
        r.set(6f, 5_000, 20); assertEquals(0f, r.at(30), 0f)
        r.set(-20f, 5_000, 40); r.set(0f, 0, 50); assertEquals(0f, r.at(50), 0f)
    }
}
