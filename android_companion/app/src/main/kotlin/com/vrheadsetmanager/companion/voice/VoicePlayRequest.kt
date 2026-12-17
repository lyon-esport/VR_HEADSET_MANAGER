package com.vrheadsetmanager.companion.voice

import com.google.gson.JsonObject

object VoicePaths {
    private val VALID = Regex("^[A-Za-z0-9._/-]{1,128}$")

    /** A MediaMTX path such as `ptt/op-manu`: restricted charset, no `..`. */
    fun isValid(path: String?): Boolean = path != null && VALID.matches(path) && !path.contains("..")

    fun isValidUrl(url: String): Boolean = try { RtspUrl.parse(url); true } catch (_: IllegalArgumentException) { false }

    /** `rtsp://host:port/path`, with IPv6 literals bracketed. */
    fun buildUrl(host: String, port: Int, path: String): String {
        val h = if (host.contains(':') && !host.startsWith("[")) "[$host]" else host
        return "rtsp://$h:$port/${path.trimStart('/')}"
    }
}

/** A validated request to play one RTSP path. The constructor throws IllegalArgumentException when invalid. */
data class VoicePlayRequest(
    val path: String,
    /** Full rtsp:// URL; when null it is built from the VRHM server host, [rtspPort] and [path]. */
    val url: String? = null,
    val rtspPort: Int = DEFAULT_RTSP_PORT,
    val transport: RtspTransport = RtspTransport.TCP,
    val chime: Boolean = false,
    val duck: Boolean = true,
    val allowCapture: Boolean = false,
    /** Jitter buffer target in ms; null = [JitterBuffer.DEFAULT_TARGET_MS]. */
    val jitterMs: Int? = null,
    /** Hard cap on the session length, in seconds. */
    val maxSec: Int = DEFAULT_MAX_SEC,
    /** The voice is never quieter than this percentage of the volume range; 0 = follow the game volume. */
    val minVolumePct: Int = 0,
    /** Announcement: the other voices are silent while this one plays. */
    val exclusive: Boolean = false,
    /** Conference: lowers the game only while somebody speaks, and is lowered itself while an operator talks. */
    val conference: Boolean = false,
) {
    init {
        require(VoicePaths.isValid(path)) { "invalid path (allowed: letters, digits . _ / -, max 128, no '..')" }
        require(url == null || VoicePaths.isValidUrl(url)) { "url must be a valid rtsp:// URL" }
        require(rtspPort in 1..65535) { "rtspPort must be 1..65535" }
        require(jitterMs == null || jitterMs in 0..MAX_JITTER_MS) { "jitterMs must be 0..$MAX_JITTER_MS" }
        require(maxSec in 1..MAX_MAX_SEC) { "maxSec must be 1..$MAX_MAX_SEC" }
        require(minVolumePct in 0..100) { "minVolumePct must be 0..100" }
    }

    /** The URL to play, or null when none was given and [host] (the VRHM server) is unknown. */
    fun resolveUrl(host: String?): String? = url ?: host?.takeIf { it.isNotBlank() }?.let { VoicePaths.buildUrl(it, rtspPort, path) }

    companion object {
        const val DEFAULT_RTSP_PORT = 8554
        const val DEFAULT_MAX_SEC = 600
        const val MAX_MAX_SEC = 86_400
        const val MAX_JITTER_MS = 500

        /** Reads the /voice/play body. Missing optional fields take their defaults. */
        fun fromJson(j: JsonObject): VoicePlayRequest {
            val d = VoicePlayRequest("x")
            return VoicePlayRequest(
                path = j.str("path") ?: throw IllegalArgumentException("path is required"),
                url = j.str("url")?.takeIf { it.isNotBlank() },
                rtspPort = j.int("rtspPort") ?: d.rtspPort,
                transport = j.str("transport")?.let { RtspTransport.parse(it) ?: throw IllegalArgumentException("transport must be tcp or udp") } ?: d.transport,
                chime = j.bool("chime") ?: d.chime,
                duck = j.bool("duck") ?: d.duck,
                allowCapture = j.bool("allowCapture") ?: d.allowCapture,
                jitterMs = j.int("jitterMs"),
                maxSec = j.int("maxSec") ?: d.maxSec,
                minVolumePct = j.int("minVolumePct") ?: d.minVolumePct,
                exclusive = j.bool("exclusive") ?: d.exclusive,
                conference = j.bool("conference") ?: d.conference,
            )
        }

        private fun JsonObject.field(key: String) = get(key)?.takeIf { !it.isJsonNull }

        private fun JsonObject.str(key: String): String? = field(key)?.let {
            if (!it.isJsonPrimitive) throw IllegalArgumentException("$key must be a string")
            it.asString.trim()
        }

        private fun JsonObject.int(key: String): Int? = field(key)?.let {
            if (!it.isJsonPrimitive) throw IllegalArgumentException("$key must be a number")
            it.asString.trim().toIntOrNull() ?: throw IllegalArgumentException("$key must be an integer")
        }

        private fun JsonObject.bool(key: String): Boolean? = field(key)?.let {
            if (!it.isJsonPrimitive) throw IllegalArgumentException("$key must be true or false")
            when (it.asString.lowercase()) {
                "true" -> true
                "false" -> false
                else -> throw IllegalArgumentException("$key must be true or false")
            }
        }
    }
}
