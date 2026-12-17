package com.vrheadsetmanager.companion.voice

/**
 * G.722 at 64 kbit/s (ITU-T G.722, sub-band ADPCM): 16 kHz mono, one byte for two samples, about 1.5 ms of delay.
 * One object codes or decodes one stream. The same code is in the mixer of the server (voice_mixer.cs).
 */
class G722 {
    private class Band(val firstDet: Int) {
        var s = 0; var sz = 0; var nb = 0; var det = firstDet
        val r = IntArray(3); val a = IntArray(3); val ap = IntArray(3); val p = IntArray(3)
        val d = IntArray(7); val b = IntArray(7); val bp = IntArray(7)
        fun reset() {
            s = 0; sz = 0; nb = 0; det = firstDet
            for (x in arrayOf(r, a, ap, p, d, b, bp)) x.fill(0)
        }
    }

    private val low = Band(32)
    private val high = Band(8)
    private val x = IntArray(24)

    /** As new: done by both ends at the first packet after a silence. */
    fun reset() { low.reset(); high.reset(); x.fill(0) }

    fun encode(pcm: ShortArray): ByteArray {
        val out = ByteArray(pcm.size / 2)
        for (n in out.indices) {
            System.arraycopy(x, 2, x, 0, 22)
            x[22] = pcm[2 * n].toInt(); x[23] = pcm[2 * n + 1].toInt()
            var odd = 0; var even = 0
            for (i in 0 until 12) { odd += x[2 * i] * QMF[i]; even += x[2 * i + 1] * QMF[11 - i] }
            var e = sat(((even + odd) shr 14) - low.s)
            var w = if (e >= 0) e else -(e + 1)
            var i = 1
            while (i < 30 && w >= (Q6[i] * low.det) shr 12) i++
            val il = if (e < 0) ILN[i] else ILP[i]
            stepLow(il shr 2)
            e = sat(((even - odd) shr 14) - high.s)
            w = if (e >= 0) e else -(e + 1)
            val mih = if (w >= (564 * high.det) shr 12) 2 else 1
            val ih = if (e < 0) IHN[mih] else IHP[mih]
            stepHigh(ih)
            out[n] = ((ih shl 6) or il).toByte()
        }
        return out
    }

    /** Writes [length] * 4 bytes of little-endian PCM to [out]. */
    fun decode(data: ByteArray, at: Int, length: Int, out: ByteArray) {
        for (n in 0 until length) {
            val code = data[at + n].toInt() and 255
            val lo = (low.s + ((low.det * QM6[code and 63]) shr 15)).coerceIn(-16384, 16383)
            stepLow((code and 63) shr 2)
            val hi = (high.s + ((high.det * QM2[code shr 6]) shr 15)).coerceIn(-16384, 16383)
            stepHigh(code shr 6)
            System.arraycopy(x, 2, x, 0, 22)
            x[22] = lo + hi; x[23] = lo - hi
            var a = 0; var b = 0
            for (i in 0 until 12) { b += x[2 * i] * QMF[i]; a += x[2 * i + 1] * QMF[11 - i] }
            a = sat(a shr 11); b = sat(b shr 11)
            val o = n * 4
            out[o] = a.toByte(); out[o + 1] = (a shr 8).toByte(); out[o + 2] = b.toByte(); out[o + 3] = (b shr 8).toByte()
        }
    }

    private fun stepLow(ril: Int) {
        val d = (low.det * QM4[ril]) shr 15
        scale(low, WL[RL42[ril]], 18432, 8)
        adapt(low, d)
    }

    private fun stepHigh(ih: Int) {
        val d = (high.det * QM2[ih]) shr 15
        scale(high, WH[RH2[ih]], 22528, 10)
        adapt(high, d)
    }

    private fun scale(b: Band, add: Int, max: Int, shift: Int) {
        b.nb = (((b.nb * 127) shr 7) + add).coerceIn(0, max)
        val w1 = (b.nb shr 6) and 31
        val w2 = shift - (b.nb shr 11)
        b.det = (if (w2 < 0) ILB[w1] shl -w2 else ILB[w1] shr w2) shl 2
    }

    private fun adapt(b: Band, d: Int) {
        b.d[0] = d; b.r[0] = sat(b.s + d); b.p[0] = sat(b.sz + d)
        val s0 = b.p[0] shr 15; val s1 = b.p[1] shr 15; val s2 = b.p[2] shr 15
        var w1 = sat(b.a[1] shl 2)
        val w2 = minOf(if (s0 == s1) -w1 else w1, 32767)
        b.ap[2] = ((w2 shr 7) + (if (s0 == s2) 128 else -128) + ((b.a[2] * 32512) shr 15)).coerceIn(-12288, 12288)
        w1 = if (s0 == s1) 192 else -192
        val w3 = sat(15360 - b.ap[2])
        b.ap[1] = sat(w1 + ((b.a[1] * 32640) shr 15)).coerceIn(-w3, w3)
        w1 = if (d == 0) 0 else 128
        val sd = d shr 15
        for (i in 1..6) b.bp[i] = sat((if ((b.d[i] shr 15) == sd) w1 else -w1) + ((b.b[i] * 32640) shr 15))
        for (i in 6 downTo 1) { b.d[i] = b.d[i - 1]; b.b[i] = b.bp[i] }
        for (i in 2 downTo 1) { b.r[i] = b.r[i - 1]; b.p[i] = b.p[i - 1]; b.a[i] = b.ap[i] }
        val sp = sat(((b.a[1] * sat(b.r[1] + b.r[1])) shr 15) + ((b.a[2] * sat(b.r[2] + b.r[2])) shr 15))
        var sz = 0
        for (i in 6 downTo 1) sz += (b.b[i] * sat(b.d[i] + b.d[i])) shr 15
        b.sz = sat(sz)
        b.s = sat(sp + b.sz)
    }

    private companion object {
        fun sat(v: Int) = v.coerceIn(-32768, 32767)
        val Q6 = intArrayOf(0, 35, 72, 110, 150, 190, 233, 276, 323, 370, 422, 473, 530, 587, 650, 714, 786, 858, 940, 1023, 1121, 1219, 1339, 1458, 1612, 1765, 1980, 2195, 2557, 2919, 0, 0)
        val ILN = intArrayOf(0, 63, 62, 31, 30, 29, 28, 27, 26, 25, 24, 23, 22, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 0)
        val ILP = intArrayOf(0, 61, 60, 59, 58, 57, 56, 55, 54, 53, 52, 51, 50, 49, 48, 47, 46, 45, 44, 43, 42, 41, 40, 39, 38, 37, 36, 35, 34, 33, 32, 0)
        val WL = intArrayOf(-60, -30, 58, 172, 334, 538, 1198, 3042)
        val RL42 = intArrayOf(0, 7, 6, 5, 4, 3, 2, 1, 7, 6, 5, 4, 3, 2, 1, 0)
        val ILB = intArrayOf(2048, 2093, 2139, 2186, 2233, 2282, 2332, 2383, 2435, 2489, 2543, 2599, 2656, 2714, 2774, 2834, 2896, 2960, 3025, 3091, 3158, 3228, 3298, 3371, 3444, 3520, 3597, 3676, 3756, 3838, 3922, 4008)
        val QM4 = intArrayOf(0, -20456, -12896, -8968, -6288, -4240, -2584, -1200, 20456, 12896, 8968, 6288, 4240, 2584, 1200, 0)
        val QM6 = intArrayOf(-136, -136, -136, -136, -24808, -21904, -19008, -16704, -14984, -13512, -12280, -11192, -10232, -9360, -8576, -7856, -7192, -6576, -6000, -5456, -4944, -4464, -4008, -3576, -3168, -2776, -2400, -2032, -1688, -1360, -1040, -728, 24808, 21904, 19008, 16704, 14984, 13512, 12280, 11192, 10232, 9360, 8576, 7856, 7192, 6576, 6000, 5456, 4944, 4464, 4008, 3576, 3168, 2776, 2400, 2032, 1688, 1360, 1040, 728, 432, 136, -432, -136)
        val QM2 = intArrayOf(-7408, -1616, 7408, 1616)
        val QMF = intArrayOf(3, -11, 12, 32, -210, 951, 3876, -805, 362, -156, 53, -11)
        val IHN = intArrayOf(0, 1, 0)
        val IHP = intArrayOf(0, 3, 2)
        val WH = intArrayOf(0, -214, 798)
        val RH2 = intArrayOf(2, 1, 2, 1)
    }
}
