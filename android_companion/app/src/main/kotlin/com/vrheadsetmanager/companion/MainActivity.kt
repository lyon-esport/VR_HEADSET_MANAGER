package com.vrheadsetmanager.companion

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.Switch
import android.widget.TextView
import com.vrheadsetmanager.companion.voice.VoiceManager

/**
 * Companion main screen ("Spatial" design, one page): ADB over WiFi + VRHM server status on top,
 * boot behaviour and the OpenHaptic Bridge link below. Settings apply as soon as they change:
 * there is no separate "apply" step, only Enable / Disable ADB over WiFi.
 */
class MainActivity : Activity() {

    private lateinit var tvVersion: TextView
    private lateinit var ivAdbOrb: ImageView
    private lateinit var tvAdbState: TextView
    private lateinit var tvEngine: TextView
    private lateinit var btnEnableAdb: Button
    private lateinit var ivServerOrb: ImageView
    private lateinit var tvServerState: TextView
    private lateinit var tvServer: TextView
    private lateinit var btnModeTls: Button
    private lateinit var btnModeClassic: Button
    private lateinit var rowPort: LinearLayout
    private lateinit var etPort: EditText
    private lateinit var switchAutoAdb: Switch
    private lateinit var switchKeepAwake: Switch
    private lateinit var switchVoice: Switch
    private lateinit var tvStatus: TextView
    private lateinit var btnGrantSettings: Button
    private lateinit var tvHint: TextView
    private lateinit var tvOhbState: TextView
    private lateinit var tvOhbBody: TextView
    private lateinit var btnOpenOhb: Button

    private val ui = Handler(Looper.getMainLooper())
    private val refresh = object : Runnable {
        override fun run() { updateUi(); ui.postDelayed(this, REFRESH_MS) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        tvVersion        = findViewById(R.id.tv_version)
        ivAdbOrb         = findViewById(R.id.iv_adb_orb)
        tvAdbState       = findViewById(R.id.tv_adb_state)
        tvEngine         = findViewById(R.id.tv_engine)
        btnEnableAdb     = findViewById(R.id.btn_enable_adb)
        ivServerOrb      = findViewById(R.id.iv_server_orb)
        tvServerState    = findViewById(R.id.tv_server_state)
        tvServer         = findViewById(R.id.tv_server)
        btnModeTls       = findViewById(R.id.btn_mode_tls)
        btnModeClassic   = findViewById(R.id.btn_mode_classic)
        rowPort          = findViewById(R.id.row_port)
        etPort           = findViewById(R.id.et_port)
        switchAutoAdb    = findViewById(R.id.switch_auto_adb)
        switchKeepAwake  = findViewById(R.id.switch_keep_awake)
        switchVoice      = findViewById(R.id.switch_voice)
        tvStatus         = findViewById(R.id.tv_status)
        btnGrantSettings = findViewById(R.id.btn_grant_settings)
        tvHint           = findViewById(R.id.tv_hint)
        tvOhbState       = findViewById(R.id.tv_ohb_state)
        tvOhbBody        = findViewById(R.id.tv_ohb_body)
        btnOpenOhb       = findViewById(R.id.btn_open_ohb)

        tvStatus.text = "HTTP :${CompanionService.HTTP_PORT}  ·  UDP :${CompanionService.UDP_PORT}"

        // master on/off is stored in device-protected prefs so the boot path reads the same value
        val prefs = SelfAdb.dpCtx(this).getSharedPreferences(BootReceiver.PREFS_NAME, MODE_PRIVATE)
        switchAutoAdb.isChecked = prefs.getBoolean(BootReceiver.PREF_AUTO_ADB, true)
        switchAutoAdb.setOnCheckedChangeListener { _, checked ->
            prefs.edit().putBoolean(BootReceiver.PREF_AUTO_ADB, checked).apply(); OnDeviceWatchdog.syncAsync(this)
            if (checked) AdbBootManager.applyAsync(this)
            updateUi()
        }

        switchKeepAwake.isChecked = KeepAwake.isEnabled(this)
        switchKeepAwake.setOnCheckedChangeListener { _, checked -> KeepAwake.setEnabled(this, checked) }

        switchVoice.isChecked = VoiceManager.isEnabled(this)
        switchVoice.setOnCheckedChangeListener { _, checked ->
            if (checked != VoiceManager.isEnabled(this)) VoiceManager.setEnabled(this, checked)
        }

        // Boot mode: a tap stores the mode and applies it (setBootMode runs applyAsync itself).
        btnModeTls.setOnClickListener { selectMode(BootMode.TLS) }
        btnModeClassic.setOnClickListener { selectMode(BootMode.CLASSIC) }

        // Classic port: saved and applied when the operator confirms it or leaves the field.
        etPort.setText(AdbBootManager.getClassicPort(this).toString())
        etPort.setOnEditorActionListener { _, action, _ ->
            if (action == EditorInfo.IME_ACTION_DONE) { savePort(); etPort.clearFocus() }
            false
        }
        etPort.setOnFocusChangeListener { _, hasFocus -> if (!hasFocus) savePort() }

        btnEnableAdb.setOnClickListener { toggleAdb() }

        btnGrantSettings.setOnClickListener {
            startActivity(Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
            })
        }

        btnOpenOhb.setOnClickListener {
            packageManager.getLaunchIntentForPackage(OHB_PACKAGE)?.let { startActivity(it) }
        }

        startForegroundService(Intent(this, CompanionService::class.java))
    }

    override fun onResume() {
        super.onResume()
        ui.post(refresh)
    }

    override fun onPause() {
        ui.removeCallbacks(refresh)
        super.onPause()
    }

    private fun selectMode(mode: BootMode) {
        if (mode == AdbBootManager.getBootMode(this)) return
        if (mode == BootMode.CLASSIC) savePort(apply = false)
        AdbBootManager.setBootMode(this, mode)
        updateUi()
    }

    private fun savePort(apply: Boolean = true) {
        val port = etPort.text.toString().toIntOrNull()
        if (port == null || port !in 1024..65535) {
            etPort.setText(AdbBootManager.getClassicPort(this).toString())
            return
        }
        if (port == AdbBootManager.getClassicPort(this)) return
        AdbBootManager.setClassicPort(this, port)
        if (apply && AdbBootManager.getBootMode(this) == BootMode.CLASSIC) AdbBootManager.applyAsync(this)
    }

    /** Enable: bring ADB up in the selected boot mode now. Disable: turn wireless debugging off. */
    private fun toggleAdb() {
        if (AdbBootManager.isPico()) {
            tvHint.visibility = View.VISIBLE
            tvHint.text = "Not supported on Pico."
            return
        }
        if (!hasSecureSettings()) {
            tvHint.visibility = View.VISIBLE
            tvHint.text = getString(R.string.hint_grant_adb)
            return
        }
        if (adbEnabled()) {
            try { Settings.Global.putInt(contentResolver, "adb_wifi_enabled", 0) } catch (_: SecurityException) {}
        } else {
            savePort(apply = false)
            when (AdbBootManager.getBootMode(this)) {
                BootMode.CLASSIC -> AdbBootManager.forceClassicNow(this)
                else -> AdbBootManager.forceTlsNow(this)
            }
        }
        updateUi()
    }

    private fun adbEnabled(): Boolean =
        try { Settings.Global.getInt(contentResolver, "adb_wifi_enabled", 0) == 1 } catch (_: Exception) { false }

    private fun hasSecureSettings(): Boolean =
        checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) == PackageManager.PERMISSION_GRANTED

    // host:port of a report URL ("http://192.168.1.37:80/api/..." -> "192.168.1.37:80"); the default
    // port of the scheme is shown too, so the operator sees which of two servers it is. "" when invalid.
    private fun serverHostPort(url: String): String {
        return try {
            val u = Uri.parse(url)
            val host = u.host ?: return ""
            val port = if (u.port > 0) u.port else if (u.scheme == "https") 443 else 80
            "$host:$port"
        } catch (_: Exception) { "" }
    }

    @Suppress("DEPRECATION")
    private fun wifiIp(): String = try {
        val ipInt = (applicationContext.getSystemService(WIFI_SERVICE) as WifiManager).connectionInfo.ipAddress
        if (ipInt == 0) "" else "${ipInt and 0xFF}.${(ipInt shr 8) and 0xFF}.${(ipInt shr 16) and 0xFF}.${(ipInt shr 24) and 0xFF}"
    } catch (_: Exception) { "" }

    private fun ago(ms: Long): String {
        val s = (ms / 1000).coerceAtLeast(0)
        return when {
            s < 90 -> "${s} s ago"
            s < 5400 -> "${s / 60} min ago"
            else -> "${s / 3600} h ago"
        }
    }

    private fun updateUi() {
        // The VRHM server can switch push to talk too: follow it.
        val voiceOn = VoiceManager.isEnabled(this)
        if (switchVoice.isChecked != voiceOn) switchVoice.isChecked = voiceOn

        val ip = wifiIp()
        tvVersion.text = listOfNotNull(
            Build.MODEL,
            ip.takeIf { it.isNotEmpty() },
            "v${BuildConfig.VERSION_NAME} (build ${BuildConfig.VERSION_CODE})"
        ).joinToString("  ·  ")

        // ADB over WiFi
        val adbOn = adbEnabled()
        val st = AdbBootManager.status(this)
        val mode = AdbBootManager.getBootMode(this)
        val lc = st["lastConnect"] as? Map<*, *>
        val conn = if (lc?.get("ok") == true) "connected (${lc["transport"]})" else "not connected"
        ivAdbOrb.setBackgroundResource(if (adbOn) R.drawable.sp_orb_ok else R.drawable.sp_orb_off)
        tvAdbState.text = if (adbOn) "Enabled" else "Disabled"
        tvEngine.text = "mode=${st["bootMode"]}  ·  port ${st["classicPort"]}  ·  $conn"
        btnEnableAdb.text = getString(if (adbOn) R.string.btn_disable_adb else R.string.btn_enable_adb)
        btnEnableAdb.setBackgroundResource(if (adbOn) R.drawable.sp_btn_off else R.drawable.sp_btn_ok)

        // VRHM server: the report URL it was attached with, and whether reports still get through.
        val rUrl = SelfAdb.dpCtx(this).getSharedPreferences(BootReceiver.PREFS_NAME, MODE_PRIVATE)
            .getString(TelemetryReporter.PREF_REPORT_URL, "") ?: ""
        val hostPort = serverHostPort(rUrl)
        val lastOk = TelemetryReporter.Status.lastPushOk
        val sinceOk = System.currentTimeMillis() - lastOk
        val staleMs = maxOf(SERVER_STALE_MIN_MS, TelemetryReporter.Status.keepaliveSec * 3_000L)
        val serverOk = hostPort.isNotEmpty() && lastOk > 0 && sinceOk <= staleMs
        ivServerOrb.setBackgroundResource(if (serverOk) R.drawable.sp_orb_ok else R.drawable.sp_orb_warn)
        tvServerState.text = when {
            hostPort.isEmpty() -> "Not attached"
            serverOk -> "Connected"
            else -> "Not connected"
        }
        tvServer.text = when {
            hostPort.isEmpty() -> "Waiting for a VRHM server to adopt this headset"
            lastOk > 0 -> "$hostPort  ·  last report ${ago(sinceOk)}"
            else -> "$hostPort  ·  no report yet"
        }

        // Boot behaviour
        val classic = mode == BootMode.CLASSIC
        btnModeTls.setBackgroundResource(if (!classic) R.drawable.sp_bg_seg_on else R.drawable.sp_bg_seg_off)
        btnModeTls.setTextColor(getColor(if (!classic) R.color.sp_ink else R.color.sp_text))
        btnModeClassic.setBackgroundResource(if (classic) R.drawable.sp_bg_seg_on else R.drawable.sp_bg_seg_off)
        btnModeClassic.setTextColor(getColor(if (classic) R.color.sp_ink else R.color.sp_text))
        rowPort.visibility = if (classic) View.VISIBLE else View.GONE

        // Permissions: the grant button and the adb hint only show while something is missing.
        val canWrite = Settings.System.canWrite(this)
        val secure = hasSecureSettings()
        btnGrantSettings.visibility = if (canWrite) View.GONE else View.VISIBLE
        if (secure) tvHint.visibility = View.GONE
        else { tvHint.visibility = View.VISIBLE; tvHint.text = getString(R.string.hint_grant_adb) }

        // OpenHaptic Bridge
        val ohbVersion = try {
            packageManager.getPackageInfo(OHB_PACKAGE, 0).versionName ?: "?"
        } catch (_: PackageManager.NameNotFoundException) { null }
        val ohbLaunch = ohbVersion != null && packageManager.getLaunchIntentForPackage(OHB_PACKAGE) != null
        tvOhbState.text = if (ohbVersion != null) "Installed  ·  v$ohbVersion" else "Not installed"
        tvOhbBody.text = getString(if (ohbVersion != null) R.string.ohb_installed_body else R.string.ohb_missing_body)
        btnOpenOhb.visibility = if (ohbLaunch) View.VISIBLE else View.GONE
    }

    companion object {
        const val OHB_PACKAGE = "fr.lyonesport.openhaptic"
        private const val REFRESH_MS = 2_000L
        private const val SERVER_STALE_MIN_MS = 15_000L
    }
}
