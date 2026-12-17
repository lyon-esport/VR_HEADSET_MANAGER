package com.vrheadsetmanager.companion.voice

/**
 * Tells speech from silence, one block of sound at a time (free of Android classes).
 *
 * The noise floor follows the quiet moments: down at once, up slowly. A block [OPEN_DB] above it opens the
 * gate immediately, so nothing is added to the delay; the gate closes [hangoverMs] after the last loud block,
 * which keeps word endings and short pauses. Nothing under [ABSOLUTE_MIN_DB] is speech: the echo removal of the
 * headset leaves about -73 dB of the voices it plays, above a floor it just pushed down to -90.
 */
class SpeechGate(private val blockMs: Int, private val hangoverMs: Int = 400) {
    private var floor = Float.NaN
    private var quietMs = 0
    var isOpen = false; private set
    val floorDb: Float get() = if (floor.isNaN()) MIN_DB else floor

    fun offer(levelDb: Float): Boolean {
        val level = maxOf(levelDb, MIN_DB)
        // Sustained speech must not become the floor: it rises much slower while the gate is open.
        floor = when {
            floor.isNaN() || level < floor -> level
            else -> minOf(level, floor + (if (isOpen) RISE_OPEN_DB_PER_SEC else RISE_DB_PER_SEC) * blockMs / 1000f)
        }
        if (level > floor + OPEN_DB && level > ABSOLUTE_MIN_DB) { isOpen = true; quietMs = 0 }
        else if (isOpen) { quietMs += blockMs; if (quietMs >= hangoverMs) isOpen = false }
        return isOpen
    }

    companion object {
        const val MIN_DB = -90f
        const val OPEN_DB = 9f
        const val ABSOLUTE_MIN_DB = -66f
        const val RISE_DB_PER_SEC = 3f
        const val RISE_OPEN_DB_PER_SEC = 0.5f
    }
}
