package com.vrheadsetmanager.companion

import android.content.Context
import android.os.PowerManager
import android.provider.Settings
import com.google.gson.Gson
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import com.vrheadsetmanager.companion.voice.PlayOutcome
import com.vrheadsetmanager.companion.voice.MicPublisher
import com.vrheadsetmanager.companion.voice.RtspPublisher
import com.vrheadsetmanager.companion.voice.VoiceManager
import com.vrheadsetmanager.companion.voice.VoicePaths
import com.vrheadsetmanager.companion.voice.VoicePlayRequest
import fi.iki.elonen.NanoHTTPD

/**
 * Embedded HTTP server (NanoHTTPD) on [port] (default 8765).
 *
 * Auth: every endpoint except GET /health requires header X-VRHM-Token. With no token provisioned
 * the API fails closed (401); the first token is set over adb only (CmdReceiver settoken), and
 * POST /token is rotation (needs the current token).
 *
 * Endpoints:
 *   GET  /health       -> {"ok":true,"version":"<versionName>","versionCode":n}
 *   GET  /info         -> full device state JSON
 *   GET  /apps         -> list of installed third-party apps
 *   POST /adb/enable   -> {"enable":true|false}  - toggle ADB WiFi immediately
 *   POST /settings     -> {"auto_adb_wifi":bool, "brightness":0-100, "keep_awake":bool}
 *   POST /wake         -> {"acquire":true|false}  - FULL_WAKE_LOCK for demo mode (max 30 min)
 *   POST /voice/play   -> {"path":"ptt/op-x","url"?,"rtspPort"?,"transport"?:"tcp|udp","chime"?,"duck"?,
 *                          "allowCapture"?,"jitterMs"?,"maxSec"?,"minVolumePct"?:0-100,"exclusive"?,"conference"?}  - play an RTSP voice path (409: no VRHM host known)
 *   POST /voice/stop   -> {"path":"..."}  - stop one path; path absent or "*" stops all
 *                          (403: push to talk is off on this headset)
 *   POST /voice/enabled -> {"enabled":true|false} - push to talk on / off for this headset; answers {"enabled":bool}
 *   POST /voice/reduce  -> {"path":"ptt/...","db":-20,"holdMs":15000} - this voice quieter on this headset, then slowly back
 *   GET  /voice/status -> {"sessions":[...],"focus":"...","version":"...","enabled":bool}
 */
class HttpApiServer(port: Int, private val context: Context) : NanoHTTPD(port) {

    private val gson = Gson()
    private var screenWakeLock: PowerManager.WakeLock? = null

    override fun serve(session: IHTTPSession): Response {
        return try {
            // Only GET /health is open. Everything else needs the token; with NO token set the API
            // fails closed (initial provisioning is over adb only: CmdReceiver settoken).
            if (!(session.method == Method.GET && session.uri == "/health")) {
                if (!TokenConfig.hasToken(context)) {
                    android.util.Log.w("VRHMApi", session.method.toString() + " " + session.uri + " refused: no token provisioned")
                    return jsonError(401, "no token provisioned (set it over adb)")
                }
                if (!TokenConfig.matches(context, session.headers["x-vrhm-token"])) return jsonError(401, "bad or missing token")
            }
            when {
                session.method == Method.GET  && session.uri == "/health"     -> serveHealth()
                session.method == Method.GET  && session.uri == "/info"       -> serveInfo()
                session.method == Method.GET  && session.uri == "/apps"       -> serveApps()
                session.method == Method.GET  && session.uri == "/status"     -> serveStatus()
                session.method == Method.GET  && session.uri == "/key"        -> serveKey()
                session.method == Method.GET  && session.uri == "/voice/status" -> serveVoiceStatus()
                session.method == Method.POST -> servePost(session)
                else -> newFixedLengthResponse(Response.Status.NOT_FOUND, MIME_PLAINTEXT, "Not found")
            }
        } catch (e: Exception) {
            jsonError(500, e.message ?: "Internal error")
        }
    }

    /** Token already checked by [serve]. */
    private fun servePost(session: IHTTPSession): Response {
        return when (session.uri) {
            "/adb/enable"   -> serveAdbEnable(session)
            "/settings"     -> serveSettings(session)
            "/wake"         -> serveWake(session)
            "/adb/mode"     -> serveAdbMode(session)
            "/adb/force"    -> serveAdbForce(session)
            "/adb/boot"     -> serveAdbBoot(session)
            "/approve"      -> serveApprove(session)
            "/approve/trust" -> serveApproveTrust(session)
            "/token"        -> serveToken(session)
            "/voice/play"   -> serveVoicePlay(session)
            "/voice/stop"   -> serveVoiceStop(session)
            "/voice/enabled" -> serveVoiceEnabled(session)
            "/voice/reduce" -> serveVoiceReduce(session)
            "/voice/mic/start" -> serveMicStart(session)
            "/voice/mic/stop" -> jsonOk(mapOf("stopped" to MicPublisher.stop()))
            else -> newFixedLengthResponse(Response.Status.NOT_FOUND, MIME_PLAINTEXT, "Not found")
        }
    }

    /** The JSON body as an object; an empty body counts as {} (routes with required fields still answer 400). */
    private fun bodyObj(session: IHTTPSession): JsonObject {
        val body = readBody(session)
        return if (body.isBlank()) JsonObject() else JsonParser.parseString(body).asJsonObject
    }

    private fun serveStatus(): Response {
        val m = LinkedHashMap<String, Any?>(AdbBootManager.status(context))
        m["autoApprove"] = ApproveConfig.autoApprove(context)
        m["trustedCount"] = ApproveConfig.trustedFingerprints(context).size
        m["autoEnabled"] = AdbBootManager.autoEnabled(context)
        m["keepAwake"] = KeepAwake.status(context)
        m["voiceEnabled"] = VoiceManager.isEnabled(context)
        m["watchdog"] = OnDeviceWatchdog.status()
        m["tokenSet"] = TokenConfig.hasToken(context)
        val tp = SelfAdb.dpCtx(context).getSharedPreferences(BootReceiver.PREFS_NAME, Context.MODE_PRIVATE)
        val rUrl = tp.getString(TelemetryReporter.PREF_REPORT_URL, "") ?: ""
        m["reportUrl"] = rUrl
        m["reporting"] = rUrl.isNotBlank()
        m["reportIntervalSec"] = tp.getInt(TelemetryReporter.PREF_REPORT_INTERVAL, 1)
        m["reporter"] = TelemetryReporter.Status.asMap()
        m["components"] = CompanionService.componentsStatus()
        ProbeEngine.status().let { m["shell"] = it["shell"]; m["probes"] = it["probes"]; m["probeCatalog"] = it["probeCatalog"] }
        val cap = LinkedHashMap<String, Any?>(
            TelemetryCollector.liveCapabilities(5) ?: linkedMapOf<String, Any?>(
                "family" to (if (AdbBootManager.isPico()) "pico" else {
                    val s = ((android.os.Build.MANUFACTURER ?: "") + " " + (android.os.Build.BRAND ?: "")).lowercase()
                    if (s.contains("oculus") || s.contains("meta")) "meta" else "other"
                }),
                "brand" to android.os.Build.MANUFACTURER, "model" to android.os.Build.MODEL,
                "appVersion" to BuildConfig.VERSION_NAME, "versionCode" to BuildConfig.VERSION_CODE,
                "hasTls" to !AdbBootManager.isPico(), "canSelfAdb" to !AdbBootManager.isPico(),
                "canReadControllers" to false, "canForeground" to "none", "canThermal" to "battery",
                "canSourceW" to false, "canBattW" to false, "serialSource" to DeviceInfo.serialSource(context),
                "keepAwake" to KeepAwake.status(context), "watchdog" to OnDeviceWatchdog.status(), "keepaliveSec" to 5
            )
        )
        cap["a11yBound"] = TelemetryCollector.a11yConnected
        cap["a11yEvents"] = TelemetryCollector.a11yEvents
        m["cap"] = cap
        return jsonOk(m)
    }

    private fun serveKey(): Response =
        try { jsonOk(mapOf("fingerprint" to SelfAdb.get(context).fingerprint())) }
        catch (e: Throwable) { jsonError(500, e.message ?: "key error") }

    private fun serveAdbMode(session: IHTTPSession): Response {
        return try {
            val j = bodyObj(session)
            val mode = BootMode.valueOf(j.get("mode")?.asString?.uppercase() ?: "")
            if (j.has("port")) {
                val p = j.get("port").asInt
                if (p in 1024..65535) AdbBootManager.setClassicPort(context, p)
            }
            AdbBootManager.setBootMode(context, mode)
            jsonOk(AdbBootManager.status(context))
        } catch (e: Exception) { jsonError(400, "bad mode or body") }
    }

    private fun serveAdbForce(session: IHTTPSession): Response {
        return try {
            val mode = (bodyObj(session).get("mode")?.asString ?: "").uppercase()
            when (mode) {
                "CLASSIC" -> AdbBootManager.forceClassicNow(context)
                "TLS" -> AdbBootManager.forceTlsNow(context)
                else -> return jsonError(400, "mode must be CLASSIC or TLS")
            }
            jsonOk(mapOf("mode" to mode))
        } catch (e: Exception) { jsonError(400, "bad body") }
    }

    private fun serveAdbBoot(session: IHTTPSession): Response {
        return try {
            val en = bodyObj(session).get("enabled")!!.asBoolean
            SelfAdb.dpCtx(context).getSharedPreferences(BootReceiver.PREFS_NAME, Context.MODE_PRIVATE)
                .edit().putBoolean(BootReceiver.PREF_AUTO_ADB, en).apply()
            OnDeviceWatchdog.syncAsync(context)
            if (en) AdbBootManager.applyAsync(context)
            jsonOk(mapOf("autoEnabled" to en))
        } catch (e: Exception) { jsonError(400, "bad body") }
    }

    private fun serveApprove(session: IHTTPSession): Response {
        return try {
            val en = bodyObj(session).get("enabled")!!.asBoolean
            ApproveConfig.setAutoApprove(context, en)
            jsonOk(mapOf("autoApprove" to en))
        } catch (e: Exception) { jsonError(400, "bad body") }
    }

    private fun serveApproveTrust(session: IHTTPSession): Response {
        return try {
            val j = bodyObj(session)
            if (j.get("clear")?.asBoolean == true) ApproveConfig.clearTrusted(context)
            if (j.has("set") && j.get("set").isJsonArray) {
                ApproveConfig.setTrusted(context, j.getAsJsonArray("set").map { it.asString })
            }
            if (j.has("add")) ApproveConfig.addTrusted(context, j.get("add").asString)
            jsonOk(mapOf("trusted" to ApproveConfig.trustedFingerprints(context)))
        } catch (e: Exception) { jsonError(400, "bad body") }
    }

    /** Token ROTATION only: the caller already proved the current token (checked in [serve]). */
    private fun serveToken(session: IHTTPSession): Response {
        return try {
            val t = bodyObj(session).get("token")!!.asString
            if (!TokenConfig.setToken(context, t)) return jsonError(400, "empty token")
            jsonOk()
        } catch (e: Exception) { jsonError(400, "bad body") }
    }

    /** Starts (or updates) a voice session. Returns at once: the RTSP connect happens on the session's own thread. */
    private fun serveVoicePlay(session: IHTTPSession): Response {
        val request = try {
            VoicePlayRequest.fromJson(bodyObj(session))
        } catch (e: IllegalArgumentException) {
            return jsonError(400, e.message ?: "bad request")
        } catch (e: Exception) {
            return jsonError(400, "bad body")
        }
        return when (val outcome = VoiceManager.play(context, request)) {
            is PlayOutcome.Started -> jsonOk(mapOf("created" to outcome.created, "session" to outcome.session))
            is PlayOutcome.Refused -> jsonError(outcome.httpCode, outcome.message)
        }
    }

    private fun serveVoiceStop(session: IHTTPSession): Response {
        val path = try {
            val p = bodyObj(session).get("path")
            if (p == null || p.isJsonNull) "*" else p.asString.trim()
        } catch (e: Exception) {
            return jsonError(400, "bad body")
        }
        if (path == "*") return jsonOk(mapOf("stopped" to VoiceManager.stopAll()))
        if (!VoicePaths.isValid(path)) return jsonError(400, "invalid path")
        return jsonOk(mapOf("stopped" to if (VoiceManager.stop(path)) 1 else 0))
    }

    private fun serveVoiceEnabled(session: IHTTPSession): Response {
        val on = try {
            bodyObj(session).get("enabled")?.takeIf { it.isJsonPrimitive && it.asJsonPrimitive.isBoolean }?.asBoolean
        } catch (e: Exception) { null } ?: return jsonError(400, "enabled (true or false) required")
        VoiceManager.setEnabled(context, on)
        return jsonOk(mapOf("enabled" to on))
    }

    /** Body: path, db (0 or lower), holdMs. Lowers one voice on this headset only, then gives it back slowly. */
    private fun serveVoiceReduce(session: IHTTPSession): Response {
        val path: String; val db: Float; val hold: Long
        try {
            val b = bodyObj(session)
            path = b.get("path").asString.trim(); db = b.get("db").asFloat; hold = b.get("holdMs")?.asLong ?: 15_000L
        } catch (e: Exception) { return jsonError(400, "path and db required") }
        if (!VoicePaths.isValid(path) || db.isNaN()) return jsonError(400, "invalid path or db")
        return jsonOk(mapOf("playing" to VoiceManager.reduce(path, db, hold)))
    }

    /** Body: path (mic/<headset>), rtspPort, speechOnly (default true), codec (opus | g722, default opus), blockMs
     *  (10 | 20, default 20; 10 only with g722). 409 with the reason when it cannot start. */
    private fun serveMicStart(session: IHTTPSession): Response {
        val path: String?; val port: Int; val speechOnly: Boolean; val format: RtspPublisher.Format; val blockMs: Int
        try {
            val b = bodyObj(session)
            path = b.get("path")?.asString; port = b.get("rtspPort")?.asInt ?: VoicePlayRequest.DEFAULT_RTSP_PORT
            speechOnly = b.get("speechOnly")?.asBoolean ?: true
            format = RtspPublisher.Format.valueOf((b.get("codec")?.asString ?: "opus").uppercase())
            blockMs = b.get("blockMs")?.asInt ?: com.vrheadsetmanager.companion.voice.MicCapture.BLOCK_MS
        } catch (e: Exception) { return jsonError(400, "bad body") }
        if (path == null || !VoicePaths.isValid(path) || port !in 1..65535) return jsonError(400, "valid path and rtspPort required")
        MicPublisher.start(context, path, port, speechOnly, format, blockMs)?.let { return jsonError(409, it) }
        return jsonOk(mapOf("mic" to MicPublisher.status(context)))
    }

    private fun serveVoiceStatus(): Response {
        val m = LinkedHashMap<String, Any?>(VoiceManager.status())
        m["version"] = BuildConfig.VERSION_NAME
        m["enabled"] = VoiceManager.isEnabled(context)
        m["mic"] = MicPublisher.status(context)
        return jsonOk(m)
    }

    // Open endpoint: alive + version + the host:port of the VRHM server it reports to (no path, no
    // token), so another VRHM server can say WHICH server owns this companion.
    private fun serveHealth(): Response {
        val rUrl = SelfAdb.dpCtx(context).getSharedPreferences(BootReceiver.PREFS_NAME, Context.MODE_PRIVATE)
            .getString(TelemetryReporter.PREF_REPORT_URL, "") ?: ""
        val reportHost = try {
            val u = android.net.Uri.parse(rUrl)
            val h = u.host
            if (h.isNullOrEmpty()) "" else h + ":" + (if (u.port > 0) u.port else if (u.scheme == "https") 443 else 80)
        } catch (e: Exception) { "" }
        return newFixedLengthResponse(Response.Status.OK, "application/json",
            """{"ok":true,"version":"${BuildConfig.VERSION_NAME}","versionCode":${BuildConfig.VERSION_CODE},"reportHost":"$reportHost","components":${CompanionService.componentsHealthJson()}}""")
    }

    private fun serveInfo() =
        newFixedLengthResponse(Response.Status.OK, "application/json", DeviceInfo.getInfo(context))

    private fun serveApps() =
        newFixedLengthResponse(Response.Status.OK, "application/json", DeviceInfo.getInstalledApps(context))

    private fun serveAdbEnable(session: IHTTPSession): Response {
        val body = readBody(session)
        val enable = try { JsonParser.parseString(body).asJsonObject.get("enable")?.asBoolean ?: true } catch (_: Exception) { true }
        if (AdbBootManager.isPico()) return jsonError(400, "not supported on Pico")
        return try {
            // adb_wifi_enabled is a GLOBAL setting on Horizon (Settings.Secure reverts); the watchdog
            // keeps it on via Settings.Global too.
            Settings.Global.putInt(context.contentResolver, "adb_wifi_enabled", if (enable) 1 else 0)
            jsonOk(mapOf("adb_wifi_enabled" to enable))
        } catch (_: SecurityException) {
            jsonError(403, "WRITE_SECURE_SETTINGS not granted - run: adb shell pm grant com.vrheadsetmanager.companion android.permission.WRITE_SECURE_SETTINGS")
        }
    }

    private fun serveSettings(session: IHTTPSession): Response {
        val body = readBody(session)
        return try {
            val json = JsonParser.parseString(body).asJsonObject
            // device-protected prefs: the boot path (BootReceiver / AdbBootManager) reads it there
            val prefs = SelfAdb.dpCtx(context).getSharedPreferences(BootReceiver.PREFS_NAME, Context.MODE_PRIVATE)

            if (json.has("auto_adb_wifi")) {
                prefs.edit().putBoolean(BootReceiver.PREF_AUTO_ADB, json["auto_adb_wifi"].asBoolean).apply(); OnDeviceWatchdog.syncAsync(context)
            }
            if (json.has("keep_awake")) {
                KeepAwake.setEnabled(context, json["keep_awake"].asBoolean)
            }
            if (json.has("brightness")) {
                val pct = json["brightness"].asInt.coerceIn(0, 100)
                try { Settings.System.putInt(context.contentResolver, Settings.System.SCREEN_BRIGHTNESS, pct * 255 / 100) } catch (_: Exception) {}
            }
            // Telemetry report target (ADR-0042): where to POST telemetry, and how often.
            var reportChanged = false
            if (json.has("report_url")) {
                // "" disables reporting; anything else must be http(s) with a host.
                val url = json["report_url"].asString.trim()
                if (url.isNotEmpty() && !TelemetryReporter.isValidReportUrl(url)) {
                    return jsonError(400, "report_url must be http or https with a host")
                }
                prefs.edit().putString(TelemetryReporter.PREF_REPORT_URL, url).apply()
                reportChanged = true
            }
            if (json.has("report_interval_sec")) {
                val iv = json["report_interval_sec"].asInt.coerceIn(1, 3600)
                prefs.edit().putInt(TelemetryReporter.PREF_REPORT_INTERVAL, iv).apply()
                reportChanged = true
            }
            if (reportChanged) TelemetryReporter.notifySettingsChanged()
            jsonOk()
        } catch (e: Exception) {
            jsonError(400, e.message ?: "Bad request")
        }
    }

    private fun serveWake(session: IHTTPSession): Response {
        val body = readBody(session)
        val acquire = try { JsonParser.parseString(body).asJsonObject.get("acquire")?.asBoolean ?: true } catch (_: Exception) { true }
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        if (acquire) {
            if (screenWakeLock?.isHeld != true) {
                screenWakeLock = pm.newWakeLock(
                    PowerManager.FULL_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
                    "VRHM:DemoWakeLock"
                ).also { it.acquire(30 * 60 * 1000L) }
            }
        } else {
            if (screenWakeLock?.isHeld == true) screenWakeLock?.release()
            screenWakeLock = null
        }
        return jsonOk(mapOf("wake_held" to (screenWakeLock?.isHeld == true)))
    }

    private fun readBody(session: IHTTPSession): String {
        val map = HashMap<String, String>()
        session.parseBody(map)
        return map["postData"] ?: ""
    }

    private fun jsonOk(extra: Map<String, Any?> = emptyMap()): Response {
        val data = mutableMapOf<String, Any?>("ok" to true)
        data.putAll(extra)
        return newFixedLengthResponse(Response.Status.OK, "application/json", gson.toJson(data))
    }

    private fun jsonError(code: Int, message: String): Response {
        val status = when (code) {
            400 -> Response.Status.BAD_REQUEST
            401 -> Response.Status.UNAUTHORIZED
            403 -> Response.Status.FORBIDDEN
            404 -> Response.Status.NOT_FOUND
            409 -> Response.Status.CONFLICT
            else -> Response.Status.INTERNAL_ERROR
        }
        return newFixedLengthResponse(status, "application/json",
            """{"ok":false,"error":${gson.toJson(message)}}""")
    }
}
