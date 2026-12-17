package com.vrheadsetmanager.companion.voice

import java.util.TreeMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * Re-orders RTP packets by 16-bit sequence number (with wraparound) and releases them in order to
 * one consumer thread, while the network thread keeps calling [offer].
 *
 * Playout rules:
 *  - After a start or [reset], nothing is released until the buffered audio reaches [targetMs] (or
 *    the oldest packet has waited that long), which absorbs the initial jitter.
 *  - A packet that is next in sequence is released at once.
 *  - On a gap, the buffer waits up to [targetMs] for the missing packet, then reports it as lost
 *    ([Output.Lost]) and carries on.
 *  - Duplicates and packets older than the playout point are dropped and counted.
 *  - Start-up grace: for [STARTUP_GRACE_MS] after the first packet (RTSP PLAY burst, decoder and
 *    AudioTrack still starting) the depth may exceed [maxMs] up to a larger cap ([graceCapMs]) without
 *    dropping; those packets are counted as "absorbed". Afterwards the excess is drained gently by
 *    dropping one frame every [DRAIN_EVERY_FRAMES] arrivals while depth > target + [DRAIN_SLACK_MS],
 *    so latency converges to the target without an audible hard cut.
 *  - Outside start-up, depth never exceeds [maxMs]: beyond it the oldest packets are dropped
 *    (latency over fidelity). The grace cap bounds memory in every case.
 *  - A new SSRC, or a sequence jump too big to be reordering, resynchronises the buffer.
 *
 * Depth is measured in milliseconds as buffered packets times the frame duration, which is learnt
 * from RTP timestamp steps (default 20 ms: one Opus frame). No Android classes are used.
 */
class JitterBuffer(
    targetMs: Int = DEFAULT_TARGET_MS,
    maxMs: Int = DEFAULT_MAX_MS,
    clockRate: Int = 48_000,
    defaultFrameMs: Int = 20,
    private val clock: () -> Long = { System.nanoTime() / 1_000_000L },
) {
    sealed interface Output {
        /** Nothing to play right now. */
        object Empty : Output

        class Packet(val packet: RtpPacket) : Output

        /** [frames] packets never arrived: the consumer should play silence for them. */
        class Lost(val frames: Int) : Output
    }

    data class Stats(
        val received: Long,
        val lost: Long,
        val late: Long,
        val duplicates: Long,
        /** Packets dropped because the buffer exceeded its maximum depth. */
        val overflowDropped: Long,
        val resyncs: Long,
        val depthMs: Int,
        /** Packets held above [maxMs] during the start-up grace instead of being dropped. */
        val graceAbsorbed: Long = 0,
        /** Frames dropped by the gradual post-start-up drain toward the target. */
        val drained: Long = 0,
        /** Frames skipped by [trimToTarget] before the first voice frame (after the start chime); inaudible. */
        val startTrim: Long = 0,
    )

    private class Entry(val packet: RtpPacket, val arrivedMs: Long)

    private val lock = ReentrantLock()
    private val changed = lock.newCondition()
    private val queue = TreeMap<Long, Entry>()

    private var clockRate = clockRate
    private var frameMs = defaultFrameMs.toDouble()
    @Volatile var targetMs = targetMs
        private set
    @Volatile var maxMs = maxMs
        private set

    private var closed = false
    private var initialized = false
    private var started = false
    private var ssrc = 0L
    private var expectedExt = 0L
    private var lastExt = Long.MIN_VALUE
    private var lastTimestamp = 0L

    private var received = 0L
    private var lost = 0L
    private var late = 0L
    private var duplicates = 0L
    private var overflowDropped = 0L
    private var resyncs = 0L
    private var graceAbsorbed = 0L
    private var drained = 0L
    private var startTrim = 0L
    private var graceUntilMs = Long.MIN_VALUE
    private var startupExcess = false
    private var drainCounter = 0

    /** Frame duration currently assumed, in ms. */
    val frameDurationMs: Double get() = lock.withLock { frameMs }

    val depthMs: Int get() = lock.withLock { depthLocked() }

    fun configure(clockRate: Int, frameMs: Int) = lock.withLock {
        this.clockRate = clockRate
        this.frameMs = frameMs.toDouble()
    }

    fun setDepth(targetMs: Int, maxMs: Int) = lock.withLock {
        this.targetMs = targetMs
        this.maxMs = maxOf(maxMs, targetMs)
        enforceMaxLocked(clock())
        changed.signalAll()
    }

    /** Queues [p]. Returns false when it was discarded (late, duplicate or buffer closed). */
    fun offer(p: RtpPacket, nowMs: Long = clock()): Boolean = lock.withLock {
        if (closed) return false
        received++
        if (initialized && p.ssrc != ssrc) resyncLocked()
        if (!initialized) {
            initialized = true
            ssrc = p.ssrc
            expectedExt = p.sequence.toLong()
            graceUntilMs = nowMs + STARTUP_GRACE_MS
        } else {
            val diff = seqDiff(p.sequence, expectedExt)
            if (diff < -MAX_MISORDER || diff > MAX_DROPOUT) {
                resyncLocked()
                initialized = true
                ssrc = p.ssrc
                expectedExt = p.sequence.toLong()
                graceUntilMs = nowMs + STARTUP_GRACE_MS
            } else if (diff < 0) {
                late++
                return false
            }
        }
        val ext = expectedExt + seqDiff(p.sequence, expectedExt)
        if (queue.containsKey(ext)) {
            duplicates++
            return false
        }
        if (learnFrameDuration(ext, p.timestamp) && queue.isEmpty()) started = false // after a pause: build the cushion again
        queue[ext] = Entry(p, nowMs)
        enforceMaxLocked(nowMs)
        drainLocked(nowMs)
        changed.signalAll()
        true
    }

    /** Releases the next packet, a loss report, or [Output.Empty]. Never blocks. */
    fun poll(nowMs: Long = clock()): Output = lock.withLock { pollLocked(nowMs) }

    /** Like [poll] but waits up to [timeoutMs] for something to become available. */
    fun take(timeoutMs: Long): Output = lock.withLock {
        val deadline = clock() + timeoutMs
        var result: Output = Output.Empty
        var waiting = true
        while (waiting) {
            val now = clock()
            result = if (closed) Output.Empty else pollLocked(now)
            val remaining = deadline - now
            if (closed || result !== Output.Empty || remaining <= 0) {
                waiting = false
            } else {
                changed.await(minOf(remaining, untilNextDeadlineLocked(now)), TimeUnit.MILLISECONDS)
            }
        }
        result
    }

    /** Drops the oldest packets until the depth is back at the target (after the start chime); counted as [Stats.startTrim], not as overflow. */
    fun trimToTarget() = lock.withLock {
        while (queue.size > 1 && depthLocked() > targetMs) dropOldestLocked(trim = true)
    }

    /** Forgets the stream (new RTSP session) but keeps the counters. */
    fun reset() = lock.withLock {
        queue.clear()
        initialized = false
        started = false
        lastExt = Long.MIN_VALUE
        resetStartupLocked()
    }

    /** Wakes a blocked [take] for good. */
    fun close() = lock.withLock {
        closed = true
        queue.clear()
        changed.signalAll()
    }

    fun stats(): Stats = lock.withLock {
        Stats(received, lost, late, duplicates, overflowDropped, resyncs, depthLocked(), graceAbsorbed, drained, startTrim)
    }

    private fun pollLocked(now: Long): Output {
        val first = queue.firstEntry() ?: return Output.Empty
        if (!started) {
            if (depthLocked() < targetMs && now - first.value.arrivedMs < targetMs) return Output.Empty
            started = true
        }
        if (first.key == expectedExt) {
            queue.pollFirstEntry()
            expectedExt++
            return Output.Packet(first.value.packet)
        }
        if (now - first.value.arrivedMs >= targetMs) {
            val missing = (first.key - expectedExt).toInt()
            lost += missing
            expectedExt = first.key
            return Output.Lost(missing)
        }
        return Output.Empty
    }

    private fun untilNextDeadlineLocked(now: Long): Long {
        val first = queue.firstEntry() ?: return Long.MAX_VALUE
        return maxOf(1L, first.value.arrivedMs + targetMs - now)
    }

    private fun depthLocked(): Int = (queue.size * frameMs).toInt()

    /** Depth cap in force at [now]: the larger grace cap while starting up or while draining a start-up excess. */
    private fun capMsLocked(now: Long): Int = if (inGraceLocked(now) || (startupExcess && now < graceUntilMs + DRAIN_WINDOW_MS)) graceCapMs else maxMs

    /** Hard bound on depth: drops the oldest packets above the cap in force. */
    private fun enforceMaxLocked(now: Long) {
        val cap = capMsLocked(now)
        while (queue.size > 1 && depthLocked() > cap) dropOldestLocked(drain = false)
        if (depthLocked() <= maxMs) {
            startupExcess = false
        } else if (inGraceLocked(now)) {
            startupExcess = true
            graceAbsorbed++
        }
    }

    /**
     * After the start-up grace: while the depth is more than [DRAIN_SLACK_MS] above the target, drops
     * one frame every [DRAIN_EVERY_FRAMES] arrivals so the latency converges smoothly.
     */
    private fun drainLocked(now: Long) {
        if (inGraceLocked(now) || queue.size <= 1 || depthLocked() <= targetMs + DRAIN_SLACK_MS) {
            drainCounter = 0
            return
        }
        if (++drainCounter >= DRAIN_EVERY_FRAMES) {
            drainCounter = 0
            dropOldestLocked(drain = true)
            if (depthLocked() <= maxMs) startupExcess = false
        }
    }

    private fun inGraceLocked(now: Long): Boolean = now < graceUntilMs

    private fun resetStartupLocked() {
        graceUntilMs = Long.MIN_VALUE
        startupExcess = false
        drainCounter = 0
    }

    /** Absolute depth ceiling during start-up, in ms: bounds memory while the burst is absorbed. */
    private val graceCapMs: Int
        get() = maxOf(maxMs, minOf(maxMs * GRACE_CAP_FACTOR, GRACE_CAP_MAX_MS))

    private fun dropOldestLocked(drain: Boolean = false, trim: Boolean = false) {
        val oldest = queue.pollFirstEntry() ?: return
        if (trim) startTrim++ else if (drain) drained++ else overflowDropped++
        if (oldest.key > expectedExt) lost += oldest.key - expectedExt
        expectedExt = oldest.key + 1
    }

    private fun resyncLocked() {
        queue.clear()
        initialized = false
        started = false
        lastExt = Long.MIN_VALUE
        resetStartupLocked()
        resyncs++
    }

    /** Returns true when the sender paused before this packet (no packet lost, but the time jumped). */
    private fun learnFrameDuration(ext: Long, timestamp: Long): Boolean {
        var paused = false
        if (ext == lastExt + 1) {
            val step = (timestamp - lastTimestamp) and 0xFFFFFFFFL
            if (step in 1..clockRate * MAX_FRAME_MS / 1000) frameMs = step * 1000.0 / clockRate
            else paused = step in 1..0x7FFFFFFFL
        }
        lastExt = ext
        lastTimestamp = timestamp
        return paused
    }

    companion object {
        const val DEFAULT_TARGET_MS = 40
        /** A longer step between two packets is a pause of the sender, not a frame. */
        const val MAX_FRAME_MS = 120L
        const val DEFAULT_MAX_MS = 120

        /** Start-up grace after the first packet, absorbing the RTSP PLAY burst. */
        const val STARTUP_GRACE_MS = 1_000L

        /** During grace the depth cap is maxMs times this factor, limited to [GRACE_CAP_MAX_MS]. */
        const val GRACE_CAP_FACTOR = 4
        const val GRACE_CAP_MAX_MS = 500

        /** After grace, excess above target + this slack is drained, one frame per [DRAIN_EVERY_FRAMES]. */
        const val DRAIN_SLACK_MS = 20
        const val DRAIN_EVERY_FRAMES = 2

        /** The raised cap is only honoured this long after the grace ends; past it, [maxMs] is a hard limit again. */
        const val DRAIN_WINDOW_MS = 3_000L

        /** RFC 3550 appendix A.1 limits: farther than this is a new stream, not reordering. */
        private const val MAX_DROPOUT = 3000
        private const val MAX_MISORDER = 100

        /** Signed distance from [expectedExt] to the 16-bit [seq], in -32768..32767. */
        internal fun seqDiff(seq: Int, expectedExt: Long): Int = ((seq - expectedExt.toInt()) shl 16) shr 16
    }
}
