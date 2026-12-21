package com.vrheadsetmanager.companion.voice

import android.content.Context
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.SystemClock
import android.util.Log
import com.vrheadsetmanager.companion.BootReceiver
import com.vrheadsetmanager.companion.SelfAdb
import com.vrheadsetmanager.companion.TelemetryCollector
import com.vrheadsetmanager.companion.TelemetryReporter
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/** Result of [VoiceManager.play]. */
sealed interface PlayOutcome {
    class Started(val session: Map<String, Any?>, val created: Boolean) : PlayOutcome

    /** [httpCode] is the status the HTTP API answers with (409 = no VRHM server host known). */
    class Refused(val httpCode: Int, val message: String) : PlayOutcome
}

/**
 * Owns every voice session of the process: one per RTSP path (so one per operator talking), mixed
 * by Android. Each session keeps its own threads; the manager adds three things:
 *
 *  - one audio focus request (GAIN_TRANSIENT_MAY_DUCK) held while at least one session that asked
 *    for ducking is actually playing, abandoned when the last one stops or goes quiet;
 *  - safety limits, checked once a second: a session is stopped after [idleSec] without a packet
 *    (once it has played) or after its maxSec cap, so a forgotten stream cannot play for ever;
 *  - the once-per-second stats log line of the playing sessions.
 *
 * All entry points are cheap and non-blocking, so they are safe on the HTTP server threads.
 */
object VoiceManager {
    private const val TAG = "VRHMVoice"

    /** Push to talk on / off for this headset (default on). Device-protected prefs, like the other switches. */
    const val PREF_VOICE_ENABLED = "voice_enabled"

    /** HTTP status of a play refused because push to talk is off here: the PC maps it to its own text. */
    const val HTTP_VOICE_OFF = 403

    /** Seconds without any RTP packet after which a session that has played is stopped. */
    @Volatile var idleSec = 30

    private val lock = Any()
    private val sessions = LinkedHashMap<String, VoiceSession>()
    private var appContext: Context? = null
    private var focusRequest: AudioFocusRequest? = null
    private var focusState = "none"
    private var ticker: ScheduledExecutorService? = null

    /**
     * Starts playing [request], or updates the live session of the same path (chime, duck, jitter,
     * maxSec) without interrupting it. A different URL, transport or capture policy replaces it.
     */
    fun play(context: Context, request: VoicePlayRequest): PlayOutcome {
        if (!isEnabled(context)) return PlayOutcome.Refused(HTTP_VOICE_OFF, "push to talk is off on this headset")
        val url = request.resolveUrl(reportHost(context))
            ?: return PlayOutcome.Refused(409, "no VRHM server host known (not reporting yet); pass \"url\" explicitly")
        synchronized(lock) {
            appContext = context.applicationContext
            val existing = sessions[request.path]
            if (existing != null && existing.isActive &&
                existing.url == url && existing.transport == request.transport && existing.allowCapture == request.allowCapture &&
                existing.conference == request.conference
            ) {
                existing.update(request)
                applyVolumeLocked()
                updateSessionsLocked()
                return PlayOutcome.Started(existing.snapshot(), created = false)
            }
            existing?.stop()
            val session = VoiceSession(request.path, url, request) { onSessionChanged() }
            sessions[request.path] = session
            applyVolumeLocked()
            session.start()
            ensureTicker()
            updateFocusLocked()
            return PlayOutcome.Started(session.snapshot(), created = true)
        }
    }

    private fun prefs(context: Context) =
        SelfAdb.dpCtx(context.applicationContext).getSharedPreferences(BootReceiver.PREFS_NAME, Context.MODE_PRIVATE)

    fun isEnabled(context: Context): Boolean = prefs(context).getBoolean(PREF_VOICE_ENABLED, true)

    /**
     * Turns push to talk on or off for this headset: off stops every voice at once and refuses the next
     * ones. Called by the switch of the app, POST /voice/enabled and the telemetry answer of the PC.
     */
    fun setEnabled(context: Context, enabled: Boolean) {
        val changed = isEnabled(context) != enabled
        prefs(context).edit().putBoolean(PREF_VOICE_ENABLED, enabled).apply()
        if (!enabled) { stopAll(); MicPublisher.stop("push to talk off") }
        if (changed) Log.i(TAG, "push to talk " + if (enabled) "on" else "off")
        TelemetryCollector.voiceEnabledChanged(enabled)
    }

    /** Stops one path; returns whether there was one. */
    /** Plays one voice more quietly (a loop was heard), then gives its level back slowly. False: not playing. */
    fun reduce(path: String, db: Float, holdMs: Long): Boolean = synchronized(lock) {
        val session = sessions[path] ?: return false
        session.reduction.set(db, holdMs, SystemClock.elapsedRealtime())
        true
    }

    fun stop(path: String): Boolean = synchronized(lock) {
        val session = sessions.remove(path) ?: return false
        session.stop()
        afterRemovalLocked()
        true
    }

    /** Stops everything; returns how many sessions there were. */
    fun stopAll(): Int = synchronized(lock) {
        val all = sessions.values.toList()
        sessions.clear()
        all.forEach { it.stop() }
        afterRemovalLocked()
        all.size
    }

    fun status(): Map<String, Any?> = synchronized(lock) {
        pruneLocked(SystemClock.elapsedRealtime())
        linkedMapOf(
            "sessions" to sessions.values.map { it.snapshot() },
            "focus" to focusState,
        )
    }

    /** Host of the VRHM server this Companion reports telemetry to, or null when none is configured. */
    fun reportHost(context: Context): String? {
        val url = SelfAdb.dpCtx(context).getSharedPreferences(BootReceiver.PREFS_NAME, Context.MODE_PRIVATE)
            .getString(TelemetryReporter.PREF_REPORT_URL, "").orEmpty()
        return try {
            android.net.Uri.parse(url).host?.takeIf { it.isNotBlank() }
        } catch (_: Exception) {
            null
        }
    }

    private fun onSessionChanged() = synchronized(lock) { updateFocusLocked(); updateSessionsLocked() }

    /** An announcement silences the other voices while it plays, an operator lowers the conference. [lock] held. */
    private fun updateSessionsLocked() {
        val live = sessions.values.filter { it.isActive }
        val announcement = live.any { it.exclusive && it.state == VoiceSession.State.PLAYING }
        val operator = live.any { !it.conference && it.state == VoiceSession.State.PLAYING }
        live.forEach { it.silenced = announcement && !it.exclusive; it.lowered = operator && it.conference }
    }

    private fun afterRemovalLocked() {
        updateFocusLocked()
        updateSessionsLocked()
        applyVolumeLocked()
        if (sessions.values.none { it.isActive }) stopTickerLocked() // failed ones are dropped by status() later
    }

    /** Keeps every live voice at or above its minimum volume; a failed one no longer counts. Call with [lock] held. */
    private fun applyVolumeLocked() {
        val ctx = appContext ?: return
        val live = sessions.values.filter { it.isActive }
        if (live.isEmpty()) VoiceVolume.talkEnded(ctx)
        else live.sortedByDescending { it.minVolumePct }.forEach { it.boostDb = VoiceVolume.apply(ctx, it.minVolumePct) }
    }

    /** Drops stopped sessions, and failed ones once they have been shown for a while. Call with [lock] held. */
    private fun pruneLocked(now: Long) {
        sessions.values.removeAll { VoiceRetention.expired(it.state, it.endedAt, now) }
    }

    private fun ensureTicker() {
        if (ticker != null) return
        ticker = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "vrhm-voice-tick").apply { isDaemon = true } }
            .also { it.scheduleWithFixedDelay({ tick() }, 1, 1, TimeUnit.SECONDS) }
    }

    private fun stopTickerLocked() {
        ticker?.shutdownNow()
        ticker = null
    }

    private fun tick() {
        try {
            synchronized(lock) {
                val now = SystemClock.elapsedRealtime()
                val iter = sessions.values.iterator()
                while (iter.hasNext()) {
                    val s = iter.next()
                    if (s.isActive) {
                        s.limitReason(now, idleSec)?.let { why ->
                            Log.i(TAG, "[${s.path}] auto-stop: $why")
                            s.stop()
                        }
                    }
                    s.logStats()
                }
                pruneLocked(now)
                afterRemovalLocked()
            }
        } catch (t: Throwable) {
            Log.w(TAG, "tick failed: $t") // a scheduled task that throws is never run again
        }
    }

    /**
     * Focus changes imposed by the system. A permanent loss means our request is gone: forget it so
     * the status is true and a new request can be made (immediately, if a session still wants it).
     * Transient losses are only recorded; the grant is still ours and comes back on its own.
     */
    private fun onFocusChange(change: Int) {
        synchronized(lock) {
            Log.i(TAG, "audio focus change $change")
            when (change) {
                AudioManager.AUDIOFOCUS_LOSS -> {
                    focusRequest?.let { stale ->
                        appContext?.getSystemService(AudioManager::class.java)?.abandonAudioFocusRequest(stale)
                    }
                    focusRequest = null
                    focusState = "lost"
                    updateFocusLocked()
                }
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK ->
                    if (focusRequest != null) focusState = "lost transiently"
                AudioManager.AUDIOFOCUS_GAIN ->
                    if (focusRequest != null) focusState = "granted"
            }
        }
    }

    /** Holds the one focus request while some ducking session is playing. Call with [lock] held. */
    private fun updateFocusLocked() {
        val ctx = appContext ?: return
        val audio = ctx.getSystemService(AudioManager::class.java) ?: return
        val playing = sessions.values.filter { it.wantsDuck }
        val wanted = playing.isNotEmpty()
        // An announcement asks the game to be silent, not only lower (the game decides what it does with it).
        val gain = if (playing.any { it.exclusive }) AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE else AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
        var held = focusRequest
        if (wanted && held != null && held.focusGain != gain) {
            audio.abandonAudioFocusRequest(held)
            focusRequest = null; held = null
        }
        if (wanted && held == null) {
            val request = AudioFocusRequest.Builder(gain)
                .setAudioAttributes(VoiceAudio.attributes(allowCapture = false))
                .setOnAudioFocusChangeListener(::onFocusChange)
                .build()
            val result = audio.requestAudioFocus(request)
            if (result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                focusRequest = request
                focusState = "granted"
            } else {
                focusState = "denied ($result)"
            }
            Log.i(TAG, "audio focus request -> $focusState")
        } else if (!wanted && held != null) {
            audio.abandonAudioFocusRequest(held)
            focusRequest = null
            focusState = "none"
            Log.i(TAG, "audio focus abandoned")
        }
    }
}

/** Pure rules for which sessions count and how long a finished one stays listed (no Android classes: unit tested). */
internal object VoiceRetention {
    /** A failed session stays in /voice/status this long so the PC can show why, then it goes away. */
    const val ERROR_KEEP_MS = 60_000L

    /** Connecting, waiting or playing: drives volume, focus and the ticker. */
    fun isActive(state: VoiceSession.State): Boolean =
        state != VoiceSession.State.STOPPED && state != VoiceSession.State.ERROR

    /** Whether a session in [state], ended at [endedAt] (elapsed ms, 0 = running), should be removed at [now]. */
    fun expired(state: VoiceSession.State, endedAt: Long, now: Long): Boolean = when (state) {
        VoiceSession.State.STOPPED -> true
        VoiceSession.State.ERROR -> now - endedAt >= ERROR_KEEP_MS
        else -> false
    }
}
