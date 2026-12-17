package com.vrheadsetmanager.companion.voice

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.log10
import kotlin.math.sin

class G722Test {
    private val frame = 320

    private fun tone(hz: Double, samples: Int) = ShortArray(samples) { (8000 * sin(2 * PI * hz * it / 16000)).toInt().toShort() }

    private fun code(codec: G722, pcm: ShortArray) = (pcm.indices step frame).map { codec.encode(pcm.copyOfRange(it, it + frame)) }

    private fun decode(codec: G722, packets: List<ByteArray>): ShortArray {
        val out = ShortArray(packets.size * frame)
        val b = ByteArray(frame * 2)
        packets.forEachIndexed { n, p ->
            codec.decode(p, 0, p.size, b)
            for (i in 0 until frame) out[n * frame + i] = ((b[2 * i + 1].toInt() shl 8) or (b[2 * i].toInt() and 255)).toShort()
        }
        return out
    }

    /** Best signal to noise ratio over the delays of the two filter banks, and that delay in samples. */
    private fun snr(a: ShortArray, b: ShortArray): Pair<Double, Int> = (0..40).map { lag ->
        var s = 0.0; var e = 0.0
        for (i in 1600 until a.size - 40) { val x = a[i].toDouble(); val d = x - b[i + lag]; s += x * x; e += d * d }
        10 * log10(s / e) to lag
    }.maxByOrNull { it.first }!!

    @Test
    fun codesATwentyMsFrameInto160Bytes() = assertEquals(160, G722().encode(ShortArray(frame)).size)

    @Test
    fun soundSurvivesWithLessThanTwoMsOfDelay() {
        for (hz in doubleArrayOf(300.0, 1000.0, 2500.0)) {
            val pcm = tone(hz, 16000)
            val (db, lag) = snr(pcm, decode(G722(), code(G722(), pcm)))
            assertTrue("$hz Hz: $db dB", db > 20)
            assertTrue("delay $lag samples", lag < 32)
        }
    }

    @Test
    fun resetStartsAfresh() {
        val pcm = tone(700.0, 3200)
        val used = G722().also { code(it, tone(1900.0, 3200)); it.reset() }
        code(used, pcm).zip(code(G722(), pcm)).forEach { (a, b) -> assertArrayEquals(b, a) }
    }
}
