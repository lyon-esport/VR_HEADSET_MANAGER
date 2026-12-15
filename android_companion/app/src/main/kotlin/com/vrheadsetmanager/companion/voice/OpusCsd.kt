package com.vrheadsetmanager.companion.voice

import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Codec-specific data for Android's "audio/opus" MediaCodec. RTP carries no in-band OpusHead
 * (RFC 7587), so the three CSD buffers are synthesised here (see the MediaCodec Opus CSD layout):
 * csd-0 the OpusHead, csd-1 the codec delay (pre-skip) in ns, csd-2 the seek pre-roll in ns.
 */
object OpusCsd {
    const val SAMPLE_RATE = 48_000
    const val PRE_SKIP_SAMPLES = 312
    const val SEEK_PRE_ROLL_NS = 80_000_000L
    const val OPUS_HEAD_SIZE = 19

    /** RFC 7845 section 5.1 identification header, mapping family 0. */
    fun opusHead(
        channels: Int,
        preSkip: Int = PRE_SKIP_SAMPLES,
        inputSampleRate: Int = SAMPLE_RATE,
    ): ByteArray {
        require(channels in 1..2) { "mapping family 0 supports 1 or 2 channels" }
        return ByteBuffer.allocate(OPUS_HEAD_SIZE).order(ByteOrder.LITTLE_ENDIAN)
            .put("OpusHead".toByteArray(Charsets.US_ASCII))
            .put(1.toByte())                    // version
            .put(channels.toByte())
            .putShort(preSkip.toShort())
            .putInt(inputSampleRate)
            .putShort(0)                        // output gain
            .put(0.toByte())                    // channel mapping family
            .array()
    }

    /** Pre-skip converted to nanoseconds at 48 kHz (312 samples = 6.5 ms). */
    fun preSkipNs(preSkip: Int = PRE_SKIP_SAMPLES): Long = preSkip * 1_000_000_000L / SAMPLE_RATE

    /** [ns] as the 8-byte little-endian long MediaCodec expects for csd-1 and csd-2. */
    fun nanosLe(ns: Long): ByteArray = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(ns).array()
}
