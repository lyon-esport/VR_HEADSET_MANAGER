package com.vrheadsetmanager.companion.voice

import com.vrheadsetmanager.companion.voice.JitterBuffer.Output
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class JitterBufferTest {
    private fun buffer(target: Int = 40, max: Int = 120) = JitterBuffer(targetMs = target, maxMs = max)

    private fun JitterBuffer.drainSeqs(now: Long): List<Int> {
        val seqs = ArrayList<Int>()
        while (true) {
            val out = poll(now)
            if (out is Output.Packet) seqs += out.packet.sequence else break
        }
        return seqs
    }

    @Test
    fun reordersPackets() {
        val b = buffer()
        b.offer(TestRtp.packet(100), 0)
        b.offer(TestRtp.packet(102), 5)
        b.offer(TestRtp.packet(101), 10)
        assertEquals(listOf(100, 101, 102), b.drainSeqs(10))
        assertEquals(0L, b.stats().lost)
    }

    @Test
    fun holdsBackUntilTargetDepthThenReleasesImmediately() {
        val b = buffer()
        b.offer(TestRtp.packet(1), 0)
        assertSame(Output.Empty, b.poll(10))           // 20 ms buffered < 40 ms target
        b.offer(TestRtp.packet(2), 20)
        assertEquals(listOf(1, 2), b.drainSeqs(20))    // 40 ms reached
        b.offer(TestRtp.packet(3), 40)
        assertEquals(listOf(3), b.drainSeqs(40))       // running: no more holding back
    }

    @Test
    fun aLonePacketIsReleasedOnceItWaitedTheTarget() {
        val b = buffer()
        b.offer(TestRtp.packet(1), 0)
        assertSame(Output.Empty, b.poll(39))
        assertEquals(1, (b.poll(40) as Output.Packet).packet.sequence)
    }

    @Test
    fun dropsDuplicates() {
        val b = buffer()
        assertTrue(b.offer(TestRtp.packet(100), 0))
        assertTrue(b.offer(TestRtp.packet(101), 1))
        assertFalse(b.offer(TestRtp.packet(101), 2))
        assertEquals(1L, b.stats().duplicates)
        assertEquals(listOf(100, 101), b.drainSeqs(2))
    }

    @Test
    fun dropsLatePackets() {
        val b = buffer()
        b.offer(TestRtp.packet(100), 0)
        b.offer(TestRtp.packet(101), 1)
        assertEquals(listOf(100, 101), b.drainSeqs(1))
        assertFalse(b.offer(TestRtp.packet(99), 2))     // behind the playout point
        assertFalse(b.offer(TestRtp.packet(101), 3))    // already played
        assertEquals(2L, b.stats().late)
        assertEquals(0, b.stats().depthMs)
    }

    @Test
    fun waitsForAGapThenReportsLoss() {
        val b = buffer()
        b.offer(TestRtp.packet(100), 0)
        b.offer(TestRtp.packet(101), 0)
        assertEquals(listOf(100, 101), b.drainSeqs(0))
        b.offer(TestRtp.packet(104), 30)                // 102 and 103 are missing
        assertSame(Output.Empty, b.poll(60))            // waited 30 ms < 40 ms
        val lost = b.poll(70) as Output.Lost            // waited 40 ms
        assertEquals(2, lost.frames)
        assertEquals(2L, b.stats().lost)
        assertEquals(listOf(104), b.drainSeqs(70))
    }

    @Test
    fun aMissingPacketArrivingInTimeIsNotLost() {
        val b = buffer()
        b.offer(TestRtp.packet(100), 0)
        b.offer(TestRtp.packet(101), 0)
        b.drainSeqs(0)
        b.offer(TestRtp.packet(103), 30)
        assertSame(Output.Empty, b.poll(40))
        b.offer(TestRtp.packet(102), 45)
        assertEquals(listOf(102, 103), b.drainSeqs(45))
        assertEquals(0L, b.stats().lost)
    }

    @Test
    fun handlesSequenceWraparound() {
        val b = buffer()
        b.offer(TestRtp.packet(65534), 0)
        b.offer(TestRtp.packet(1), 2)
        b.offer(TestRtp.packet(65535), 3)
        b.offer(TestRtp.packet(0), 4)
        assertEquals(listOf(65534, 65535, 0, 1), b.drainSeqs(4))
        assertEquals(0L, b.stats().lost)
        assertEquals(0L, b.stats().late)
    }

    @Test
    fun lossAcrossWraparound() {
        val b = buffer()
        b.offer(TestRtp.packet(65534), 0)
        b.offer(TestRtp.packet(65535), 0)
        b.drainSeqs(0)
        b.offer(TestRtp.packet(2), 10)                  // 0 and 1 missing
        val lost = b.poll(50) as Output.Lost
        assertEquals(2, lost.frames)
    }

    @Test
    fun startupBurstIsAbsorbedWithoutDroppingThenBoundedByTheGraceCap() {
        val b = buffer(target = 40, max = 120)
        for (seq in 100..109) b.offer(TestRtp.packet(seq), 0)   // 200 ms, above max but inside grace
        var s = b.stats()
        assertEquals(200, s.depthMs)
        assertEquals(0L, s.overflowDropped)
        assertTrue(s.graceAbsorbed > 0)
        for (seq in 110..199) b.offer(TestRtp.packet(seq), 0)   // way past the grace cap (480 ms)
        s = b.stats()
        assertEquals(480, s.depthMs)                            // memory stays bounded
        assertEquals(76L, s.overflowDropped)
        assertEquals(0L, s.lost)
    }

    @Test
    fun burstAtStartThenSteadyArrivalsDropsNothingAndConvergesToTarget() {
        val b = buffer(target = 40, max = 120)
        var seq = 100
        for (i in 0 until 20) b.offer(TestRtp.packet(seq++), 0)  // PLAY burst: 400 ms
        var played = 0
        var depthAt2s = -1
        var t = 0L
        while (t <= 3_000) {
            if (t > 0) b.offer(TestRtp.packet(seq++), t)         // steady 20 ms arrivals
            if (b.poll(t) is Output.Packet) played++             // consumer plays one frame per tick
            if (t == 2_000L) depthAt2s = b.depthMs
            t += 20
        }
        val s = b.stats()
        assertEquals(0L, s.overflowDropped)
        assertEquals(0L, s.lost)
        assertTrue(s.graceAbsorbed > 0)
        assertTrue(s.drained > 0)
        assertTrue("depth at 2 s was $depthAt2s", depthAt2s <= 40 + JitterBuffer.DRAIN_SLACK_MS + 20)
        assertTrue("final depth ${s.depthMs}", s.depthMs <= 40 + JitterBuffer.DRAIN_SLACK_MS + 20)
        assertTrue(played > 140)
    }

    @Test
    fun sustainedOverloadAfterStartupStaysBoundedByMax() {
        val b = buffer(target = 40, max = 120)
        var seq = 1
        b.offer(TestRtp.packet(seq++), 0)
        // Nothing is consumed; packets keep arriving every 20 ms for 5 s.
        var t = 20L
        var peak = 0
        while (t <= 5_000) {
            b.offer(TestRtp.packet(seq++), t)
            peak = maxOf(peak, b.depthMs)
            t += 20
        }
        assertTrue("peak $peak", peak <= 480)
        val s = b.stats()
        assertTrue(s.overflowDropped > 0 || s.drained > 0)
        assertTrue("final ${s.depthMs}", s.depthMs <= 120)
    }

    @Test
    fun chimeTrimAtStartIsCountedAsStartTrimNotDropped() {
        // Real path: PLAY burst, playout starts, the chime blocks the consumer while voice keeps arriving,
        // then trimToTarget runs before the first voice frame.
        val b = buffer(target = 40, max = 120)
        var seq = 1
        for (i in 0 until 3) b.offer(TestRtp.packet(seq++), 0)
        assertTrue(b.poll(0) is Output.Packet)               // playout started, chime begins
        var t = 20L
        while (t <= 300) { b.offer(TestRtp.packet(seq++), t); t += 20 }   // arrivals during the chime
        b.trimToTarget()
        val s = b.stats()
        assertEquals(0L, s.overflowDropped)
        assertTrue(s.startTrim > 0)
        assertEquals(40, s.depthMs)
        assertEquals(0L, s.lost)
    }

    @Test
    fun trimToTargetKeepsTheNewest() {
        val b = buffer()
        for (seq in 1..5) b.offer(TestRtp.packet(seq), 0)
        b.trimToTarget()
        assertEquals(40, b.depthMs)
        assertEquals(listOf(4, 5), b.drainSeqs(0))
    }

    @Test
    fun resyncsOnSsrcChange() {
        val b = buffer()
        b.offer(TestRtp.packet(100, ssrc = 1), 0)
        b.offer(TestRtp.packet(101, ssrc = 1), 0)
        b.offer(TestRtp.packet(5000, ssrc = 2), 10)
        assertEquals(1L, b.stats().resyncs)
        assertEquals(listOf(5000), b.drainSeqs(60))
    }

    @Test
    fun resyncsOnBigSequenceJump() {
        val b = buffer()
        b.offer(TestRtp.packet(100), 0)
        b.offer(TestRtp.packet(20_000), 5)
        assertEquals(1L, b.stats().resyncs)
        assertEquals(listOf(20_000), b.drainSeqs(100))
        assertEquals(0L, b.stats().lost)
    }

    @Test
    fun resetForgetsTheStreamButKeepsCounters() {
        val b = buffer()
        b.offer(TestRtp.packet(100), 0)
        b.offer(TestRtp.packet(100), 0)
        b.reset()
        assertEquals(0, b.depthMs)
        b.offer(TestRtp.packet(7), 100)                 // accepted as the start of a new stream
        assertEquals(listOf(7), b.drainSeqs(200))
        assertEquals(1L, b.stats().duplicates)
        assertEquals(3L, b.stats().received)
    }

    @Test
    fun learnsFrameDurationFromTimestamps() {
        val b = JitterBuffer(clockRate = 48_000)
        // 480 samples per packet = 10 ms
        for (seq in 1..3) {
            b.offer(RtpPacket.parse(TestRtp.build(seq = seq, timestamp = seq * 480L))!!, 0)
        }
        assertEquals(10.0, b.frameDurationMs, 0.001)
        assertEquals(30, b.depthMs)
    }

    @Test
    fun takeReturnsEmptyAfterTimeoutAndWhenClosed() {
        val b = buffer()
        assertSame(Output.Empty, b.take(10))
        b.close()
        assertSame(Output.Empty, b.take(1000))
        assertFalse(b.offer(TestRtp.packet(1), 0))
    }

    @Test
    fun aPauseOfTheSenderBuildsTheCushionAgain() {
        val b = buffer()
        fun at(seq: Int, frame: Long, now: Long) = b.offer(RtpPacket.parse(TestRtp.build(seq = seq, timestamp = frame * 960L))!!, now)
        at(1, 0, 0); at(2, 1, 20)
        assertEquals(listOf(1, 2), b.drainSeqs(20))
        at(3, 50, 1000)                                // next words, one second later
        assertSame(Output.Empty, b.poll(1010))
        at(4, 51, 1020)
        assertEquals(listOf(3, 4), b.drainSeqs(1020))
        assertEquals(20.0, b.frameDurationMs, 0.001)   // the pause is not a frame
        assertEquals(0L, b.stats().lost)
    }
}
