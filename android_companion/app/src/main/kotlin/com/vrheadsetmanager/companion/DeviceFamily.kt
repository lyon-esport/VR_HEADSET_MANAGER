package com.vrheadsetmanager.companion

import android.os.Build

/**
 * Headset family from the Build fields: "pico", "meta" or "other" (same rule as the PC's
 * Get-HeadsetBrandFamily). The String overloads hold the rule and are unit-tested; the
 * no-argument ones read this device once.
 * Example: if (DeviceFamily.isPico) return
 */
object DeviceFamily {
    fun isPico(brand: String?, manufacturer: String?, model: String?): Boolean =
        "${brand ?: ""} ${manufacturer ?: ""} ${model ?: ""}".lowercase().let { it.contains("pico") || it.contains("pvr") }

    fun family(brand: String?, manufacturer: String?, model: String?): String {
        if (isPico(brand, manufacturer, model)) return "pico"
        val s = "${manufacturer ?: ""} ${brand ?: ""}".lowercase()
        return if (s.contains("oculus") || s.contains("meta")) "meta" else "other"
    }

    /** This device is a Pico (no wireless-debugging self-ADB there, ADR-0038). */
    val isPico: Boolean by lazy { isPico(Build.BRAND, Build.MANUFACTURER, Build.MODEL) }

    /** Family of this device: pico / meta / other. */
    val current: String by lazy { family(Build.BRAND, Build.MANUFACTURER, Build.MODEL) }
}
