package com.vrheadsetmanager.companion

import android.content.Context
import android.content.SharedPreferences

/**
 * One way to open the app's SharedPreferences: always in device-protected storage
 * (readable at boot before the first unlock), always through the application context.
 * Example: Prefs.of(ctx).getString(TelemetryReporter.PREF_REPORT_URL, "")
 */
object Prefs {
    fun of(ctx: Context, name: String = BootReceiver.PREFS_NAME): SharedPreferences =
        SelfAdb.dpCtx(ctx.applicationContext).getSharedPreferences(name, Context.MODE_PRIVATE)
}
