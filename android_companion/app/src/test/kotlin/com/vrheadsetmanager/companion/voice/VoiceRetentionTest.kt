package com.vrheadsetmanager.companion.voice

import com.vrheadsetmanager.companion.voice.VoiceSession.State
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceRetentionTest {
    @Test
    fun onlyLiveStatesAreActive() {
        assertTrue(VoiceRetention.isActive(State.CONNECTING))
        assertTrue(VoiceRetention.isActive(State.WAITING_FOR_STREAM))
        assertTrue(VoiceRetention.isActive(State.PLAYING))
        assertFalse(VoiceRetention.isActive(State.ERROR))
        assertFalse(VoiceRetention.isActive(State.STOPPED))
    }

    @Test
    fun stoppedSessionIsDroppedAtOnce() {
        assertTrue(VoiceRetention.expired(State.STOPPED, endedAt = 1_000, now = 1_000))
    }

    @Test
    fun failedSessionStaysListedForTheKeepTime() {
        val end = 50_000L
        assertFalse(VoiceRetention.expired(State.ERROR, end, end))
        assertFalse(VoiceRetention.expired(State.ERROR, end, end + VoiceRetention.ERROR_KEEP_MS - 1))
        assertTrue(VoiceRetention.expired(State.ERROR, end, end + VoiceRetention.ERROR_KEEP_MS))
    }

    @Test
    fun liveSessionsAreNeverDropped() {
        for (s in listOf(State.CONNECTING, State.WAITING_FOR_STREAM, State.PLAYING)) {
            assertFalse(VoiceRetention.expired(s, 0, Long.MAX_VALUE / 2))
        }
    }
}
