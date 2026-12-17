package com.vrheadsetmanager.companion.voice

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.util.Log
import com.vrheadsetmanager.companion.BootReceiver
import com.vrheadsetmanager.companion.SelfAdb
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.tanh

/**
 * Keeps the operator voice at least as loud as a volume of N % when the player turned the sound down.
 *
 * On a Quest every usable stream follows the one volume of the headset (checked by recording the
 * speakers), so the voice itself is amplified first, up to [MAX_BOOST_DB]: the game does not change.
 * Only when that is not enough the headset volume is raised by the missing part while somebody talks,
 * then put back. The level to put back is also stored, for a process that dies during a talk.
 */
object VoiceVolume {
    private const val TAG = "VRHMVoice"
    private const val PREF_RESTORE = "voice_volume_restore"
    const val MAX_BOOST_DB = 6f
    private const val KNEE = 0.5f
    private var before = -1
    private var raisedTo = -1

    /** [index]: volume needed during the talk (never lower than the current one); [boostDb]: voice gain. */
    data class Plan(val index: Int, val boostDb: Float)

    /** Pure: smallest volume that reaches the level of [minPct] with at most [MAX_BOOST_DB] of voice gain. */
    fun plan(minPct: Int, current: Int, max: Int, db: (Int) -> Float): Plan {
        val wanted = (minPct.coerceIn(0, 100) * max + 99) / 100
        if (current >= wanted) return Plan(current, 0f)
        var index = current
        while (index < wanted && !(db(wanted) - db(index) <= MAX_BOOST_DB)) index++
        return Plan(index, (db(wanted) - db(index)).coerceIn(0f, MAX_BOOST_DB))
    }

    /** Amplifies (or lowers, when negative) 16-bit little-endian PCM in place; peaks are rounded off instead of clipped. */
    fun amplify(data: ByteArray, length: Int, boostDb: Float) {
        if (boostDb == 0f) return
        val gain = 10f.pow(boostDb / 20f) / 32768f
        var i = 0
        while (i + 1 < length) {
            val x = ((data[i].toInt() and 0xFF) or (data[i + 1].toInt() shl 8)).toShort() * gain
            val a = abs(x)
            val y = if (a <= KNEE) a else KNEE + (1f - KNEE) * tanh((a - KNEE) / (1f - KNEE))
            val s = ((if (x < 0) -y else y) * 32767f).toInt()
            data[i] = s.toByte()
            data[i + 1] = (s shr 8).toByte()
            i += 2
        }
    }

    /** Called when a talk starts and once a second while it lasts. Returns the voice gain to use, in dB. */
    @Synchronized
    fun apply(ctx: Context, minPct: Int): Float = try {
        val am = ctx.getSystemService(AudioManager::class.java)
        val current = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        if (raisedTo >= 0 && current != raisedTo) forget(ctx) // the player used the buttons: theirs to keep
        val p = plan(minPct, current, am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)) {
            am.getStreamVolumeDb(AudioManager.STREAM_MUSIC, it, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        }
        if (p.index > current) {
            if (before < 0) { before = current; prefs(ctx).edit().putInt(PREF_RESTORE, current).commit() }
            am.setStreamVolume(AudioManager.STREAM_MUSIC, p.index, 0)
            raisedTo = p.index
            Log.i(TAG, "volume $current -> ${p.index} while an operator talks (minimum $minPct %)")
        }
        p.boostDb
    } catch (t: Throwable) {
        Log.w(TAG, "voice volume not set: $t")
        0f
    }

    /** The last talk ended: the volume goes back, unless the player changed it meanwhile. */
    @Synchronized
    fun talkEnded(ctx: Context) {
        if (before < 0) return
        try {
            val am = ctx.getSystemService(AudioManager::class.java)
            if (am.getStreamVolume(AudioManager.STREAM_MUSIC) == raisedTo) {
                am.setStreamVolume(AudioManager.STREAM_MUSIC, before, 0)
                Log.i(TAG, "volume back to $before")
            }
        } catch (t: Throwable) {
            Log.w(TAG, "volume not put back: $t")
        }
        forget(ctx)
    }

    /** At service start: puts back the volume of a talk that was cut by the end of the process. */
    @Synchronized
    fun recover(ctx: Context) {
        val saved = prefs(ctx).getInt(PREF_RESTORE, -1)
        if (saved < 0 || before >= 0) return
        try { ctx.getSystemService(AudioManager::class.java).setStreamVolume(AudioManager.STREAM_MUSIC, saved, 0) } catch (_: Throwable) {}
        Log.i(TAG, "volume back to $saved (talk cut by a restart)")
        forget(ctx)
    }

    private fun forget(ctx: Context) {
        before = -1; raisedTo = -1
        prefs(ctx).edit().remove(PREF_RESTORE).apply()
    }

    private fun prefs(ctx: Context) =
        SelfAdb.dpCtx(ctx.applicationContext).getSharedPreferences(BootReceiver.PREFS_NAME, Context.MODE_PRIVATE)
}
