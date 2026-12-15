package com.vrheadsetmanager.companion.voice

import kotlin.math.PI
import kotlin.math.sin

/** Helpers for 16-bit PCM byte buffers. No Android classes. */
object Pcm {
    /**
     * Copies [length] bytes (rounded down to whole samples) from [src] to [dst] swapping each
     * 16-bit sample, i.e. network-order L16 <-> little-endian PCM. Returns the bytes written.
     */
    fun swapBytes16(src: ByteArray, srcOffset: Int, length: Int, dst: ByteArray): Int {
        val n = length and 1.inv()
        var i = 0
        while (i < n) {
            dst[i] = src[srcOffset + i + 1]
            dst[i + 1] = src[srcOffset + i]
            i += 2
        }
        return n
    }

    /** Converts little-endian 16-bit PCM between 1 and 2 channels. Returns the bytes written to [dst]. */
    fun remix(src: ByteArray, length: Int, fromChannels: Int, toChannels: Int, dst: ByteArray): Int {
        if (fromChannels == toChannels) {
            System.arraycopy(src, 0, dst, 0, length)
            return length
        }
        var out = 0
        if (fromChannels == 1 && toChannels == 2) {
            var i = 0
            while (i + 1 < length) {
                dst[out++] = src[i]; dst[out++] = src[i + 1]
                dst[out++] = src[i]; dst[out++] = src[i + 1]
                i += 2
            }
        } else if (fromChannels == 2 && toChannels == 1) {
            var i = 0
            while (i + 3 < length) {
                val avg = (sample(src, i) + sample(src, i + 2)) / 2
                dst[out++] = avg.toByte(); dst[out++] = (avg shr 8).toByte()
                i += 4
            }
        } else {
            throw IllegalArgumentException("unsupported remix $fromChannels -> $toChannels")
        }
        return out
    }

    private fun sample(b: ByteArray, o: Int): Int = (b[o].toInt() and 0xFF) or (b[o + 1].toInt() shl 8)
}

/** The short two-tone notification played before a voice when the play request asks for a chime. */
object Chime {
    private const val FIRST_HZ = 660.0
    private const val SECOND_HZ = 880.0
    private const val TONE_MS = 70
    private const val FADE_MS = 8

    /** Linear amplitude of -12 dBFS. */
    private const val AMPLITUDE = 0.2512 * 32767

    /** Little-endian 16-bit PCM, [channels] interleaved, ~140 ms. */
    fun generate(sampleRate: Int, channels: Int): ByteArray {
        val toneFrames = sampleRate * TONE_MS / 1000
        val fadeFrames = sampleRate * FADE_MS / 1000
        val out = ByteArray(toneFrames * 2 * channels * 2)
        var pos = 0
        for (tone in 0 until 2) {
            val hz = if (tone == 0) FIRST_HZ else SECOND_HZ
            for (i in 0 until toneFrames) {
                val fade = minOf(1.0, minOf(i, toneFrames - 1 - i).toDouble() / fadeFrames)
                val v = (sin(2 * PI * hz * i / sampleRate) * fade * AMPLITUDE).toInt()
                repeat(channels) {
                    out[pos++] = v.toByte()
                    out[pos++] = (v shr 8).toByte()
                }
            }
        }
        return out
    }
}
