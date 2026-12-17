package com.vrheadsetmanager.companion.voice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SpeechGateTest {
    @Test fun opensOnTheFirstLoudBlockAndHoldsThePauses() {
        val g = SpeechGate(20, 400)
        repeat(50) { assertFalse(g.offer(-88f)) }
        assertTrue(g.offer(-60f))
        repeat(19) { assertTrue(g.offer(-88f)) }
        assertFalse(g.offer(-88f))
    }

    @Test fun whatTheEchoRemovalLeavesIsNotSpeech() {
        val g = SpeechGate(20)
        repeat(200) { assertFalse(g.offer(if (it % 5 < 3) -72f else -90f)) }
    }

    @Test fun steadyNoiseBecomesTheFloor() {
        val g = SpeechGate(20)
        repeat(50) { g.offer(-70f) }
        repeat(50) { assertFalse(g.offer(-66f)) }
        assertTrue(g.offer(-50f))
    }

    @Test fun longSpeechKeepsTheGateOpen() {
        val g = SpeechGate(20)
        repeat(50) { g.offer(-85f) }
        repeat(1500) { assertTrue(g.offer(if (it % 10 < 7) -45f else -80f)) }
    }

    @Test fun rtpFrameIsReadBackByTheParser() {
        val f = RtspPublisher.frame(0, 65535, 0xFFFFFFF0L, 7, true, byteArrayOf(1, 2, 3))
        val m = RtspMessageReader(f.inputStream()).read() as RtspMessage.Interleaved
        val p = RtpPacket.parse(m.payload)!!
        assertEquals(65535, p.sequence); assertEquals(0xFFFFFFF0L, p.timestamp); assertTrue(p.marker)
        assertEquals(96, p.payloadType); assertEquals(3, p.payloadLength)
    }
}
