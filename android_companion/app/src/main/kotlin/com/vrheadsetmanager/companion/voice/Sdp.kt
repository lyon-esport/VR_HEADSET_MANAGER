package com.vrheadsetmanager.companion.voice

/** The audio media description of an SDP (RFC 4566) that the voice player cares about. */
data class SdpMedia(
    val payloadType: Int,
    /** Upper-cased encoding name from a=rtpmap, e.g. "OPUS" or "L16"; empty when unknown. */
    val codec: String,
    val clockRate: Int,
    /** Channel count from a=rtpmap (1 when omitted). */
    val channels: Int,
    val fmtp: String?,
    /** Raw a=control value (media level, falling back to session level), or null. */
    val control: String?,
) {
    val isOpus: Boolean get() = codec == "OPUS"
    val isL16: Boolean get() = codec == "L16"
    val isG722: Boolean get() = codec == "G722"

    /**
     * Channels the decoder should produce. RFC 7587 always advertises Opus as /2; an explicit
     * `sprop-stereo=0` in the fmtp means the sender is mono, so a mono output is enough.
     */
    val decodeChannels: Int
        get() = when {
            isOpus && fmtp?.contains("sprop-stereo=0") == true -> 1
            else -> channels.coerceIn(1, 2)
        }

    /** "opus/48000/2" style label for status output. */
    val label: String get() = if (codec.isEmpty()) "pt$payloadType" else "${codec.lowercase()}/$clockRate/$channels"
}

object Sdp {
    /** Parses the first `m=audio` section of [text]; null when there is none. */
    fun parseAudio(text: String): SdpMedia? {
        var sessionControl: String? = null
        var inSession = true
        var inAudio = false
        var seenAudio = false
        var payloadType = -1
        var rtpmap: String? = null
        var fmtp: String? = null
        var mediaControl: String? = null

        for (raw in text.split('\n')) {
            val line = raw.trim()
            if (line.length < 2 || line[1] != '=') continue
            val value = line.substring(2)
            when (line[0]) {
                'm' -> {
                    inSession = false
                    inAudio = false
                    if (seenAudio) break // only the first audio section
                    val parts = value.trim().split(Regex("\\s+"))
                    if (parts.firstOrNull() == "audio" && parts.size >= 4) {
                        payloadType = parts[3].toIntOrNull() ?: return null
                        inAudio = true
                        seenAudio = true
                    }
                }
                'a' -> {
                    val attr = value.substringBefore(':')
                    val arg = if (value.contains(':')) value.substringAfter(':').trim() else ""
                    when {
                        attr == "control" && inSession -> sessionControl = arg
                        !inAudio -> Unit
                        attr == "control" -> mediaControl = arg
                        attr == "rtpmap" && ptOf(arg) == payloadType -> rtpmap = arg
                        attr == "fmtp" && ptOf(arg) == payloadType -> fmtp = arg.substringAfter(' ', "").trim()
                    }
                }
            }
        }
        if (!seenAudio) return null

        var codec = ""
        var rate = 0
        var channels = 1
        val map = rtpmap?.substringAfter(' ', "")?.trim()
        if (!map.isNullOrEmpty()) {
            val f = map.split('/')
            codec = f[0].uppercase()
            rate = f.getOrNull(1)?.toIntOrNull() ?: 0
            channels = f.getOrNull(2)?.toIntOrNull() ?: 1
        } else {
            // Static payload types without a=rtpmap (RFC 3551): only the ones worth naming.
            when (payloadType) {
                0 -> { codec = "PCMU"; rate = 8000 }
                8 -> { codec = "PCMA"; rate = 8000 }
                9 -> { codec = "G722"; rate = 8000 } // 16 kHz sound, the clock is 8 kHz by convention
                10 -> { codec = "L16"; rate = 44100; channels = 2 }
                11 -> { codec = "L16"; rate = 44100 }
            }
        }
        return SdpMedia(payloadType, codec, rate, channels, fmtp?.ifEmpty { null }, mediaControl ?: sessionControl)
    }

    /**
     * Resolves an a=control value against [base] (Content-Base, or the request URL): absent or "*"
     * means the base itself, an absolute rtsp:// URL is used as is, anything else is appended.
     */
    fun resolveControl(control: String?, base: String): String = when {
        control.isNullOrEmpty() || control == "*" -> base
        control.startsWith("rtsp://", ignoreCase = true) || control.startsWith("rtsps://", ignoreCase = true) -> control
        base.endsWith("/") -> base + control.trimStart('/')
        else -> base + "/" + control.trimStart('/')
    }

    private fun ptOf(arg: String): Int = arg.substringBefore(' ').toIntOrNull() ?: -1
}
