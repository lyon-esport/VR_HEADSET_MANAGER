package com.vrheadsetmanager.companion.voice

/**
 * How much one voice is lowered because it came back into the microphone of its talker: the headset is next to
 * them. Asked for by the server, kept for a while, then given back at [RECOVER_DB_PER_SEC]; asking for 0 gives
 * it back at once. Free of Android classes; the caller gives the time.
 */
class VoiceReduction {
    private var db = 0f
    private var until = 0L

    @Synchronized
    fun set(wanted: Float, holdMs: Long, now: Long) {
        db = wanted.coerceIn(MAX_DB, 0f)
        until = now + holdMs.coerceIn(0, MAX_HOLD_MS)
    }

    /** Gain in dB at [now], 0 or lower. */
    @Synchronized
    fun at(now: Long): Float = if (now <= until) db else minOf(0f, db + (now - until) * RECOVER_DB_PER_SEC / 1000f)

    companion object {
        const val MAX_DB = -40f
        const val MAX_HOLD_MS = 60_000L
        const val RECOVER_DB_PER_SEC = 2f
    }
}
