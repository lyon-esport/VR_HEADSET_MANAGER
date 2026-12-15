package com.vrheadsetmanager.companion.voice

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.net.SocketTimeoutException
import java.net.URI

/** A parsed RTSP response. Header names are lower-cased. */
class RtspResponse(
    val statusCode: Int,
    val reason: String,
    val headers: Map<String, String>,
    val body: ByteArray,
) {
    fun header(name: String): String? = headers[name.lowercase()]
    val cseq: Int? get() = header("cseq")?.trim()?.toIntOrNull()
}

/** A request sent by the server over the RTSP connection (e.g. GET_PARAMETER as a keep-alive). */
class RtspServerRequest(
    val method: String,
    val uri: String,
    val headers: Map<String, String>,
    val body: ByteArray,
) {
    val cseq: Int? get() = headers["cseq"]?.trim()?.toIntOrNull()
}

/** What can arrive on an RTSP TCP connection. */
sealed interface RtspMessage {
    /** An interleaved `$` frame. */
    class Interleaved(val channel: Int, val payload: ByteArray) : RtspMessage

    class Response(val response: RtspResponse) : RtspMessage

    class Request(val request: RtspServerRequest) : RtspMessage
}

/** The connection broke or stalled in the middle of a message, which cannot be resumed. */
class RtspTruncatedException(message: String, cause: Throwable? = null) : IOException(message, cause)

/**
 * Reads RTSP responses, server requests and RFC 2326 section 10.12 interleaved frames from one
 * stream. They can be mixed, so [read] decides by the first byte: `$` starts a frame, a letter
 * starts a text message whose first line says whether it is a response (`RTSP/1.0 200 OK`) or a
 * request (`GET_PARAMETER rtsp://... RTSP/1.0`); either is read whole, headers and body.
 *
 * A [SocketTimeoutException] before the first byte of a message leaves the stream untouched and is
 * rethrown: it is the idle tick. A timeout once a message has started cannot be resumed, so it is
 * reported as [RtspTruncatedException] and the connection must be dropped.
 */
class RtspMessageReader(input: InputStream) {
    private val input = if (input is BufferedInputStream) input else BufferedInputStream(input, 16 * 1024)

    fun read(): RtspMessage {
        while (true) {
            val b = input.read()
            when {
                b < 0 -> throw EOFException("RTSP connection closed")
                b == '$'.code -> return readInterleaved()
                b == '\r'.code || b == '\n'.code || b == ' '.code -> Unit // whitespace between messages
                else -> return readTextMessage(b)
            }
        }
    }

    private fun readInterleaved(): RtspMessage {
        val header = ByteArray(3)
        readFully(header, 3)
        val length = ((header[1].toInt() and 0xFF) shl 8) or (header[2].toInt() and 0xFF)
        val payload = ByteArray(length)
        readFully(payload, length)
        return RtspMessage.Interleaved(header[0].toInt() and 0xFF, payload)
    }

    private fun readTextMessage(first: Int): RtspMessage {
        val startLine = first.toChar() + readLine()
        val parts = startLine.split(' ', limit = 3)
        return if (startLine.startsWith("RTSP/")) {
            val code = parts.getOrNull(1)?.toIntOrNull() ?: throw IOException("bad RTSP status line: $startLine")
            val (headers, body) = readHeadersAndBody()
            RtspMessage.Response(RtspResponse(code, parts.getOrElse(2) { "" }, headers, body))
        } else if (parts.size == 3 && parts[2].startsWith("RTSP/") && parts[0].all { it.isUpperCase() || it == '_' }) {
            val (headers, body) = readHeadersAndBody()
            RtspMessage.Request(RtspServerRequest(parts[0], parts[1], headers, body))
        } else {
            throw IOException("unexpected RTSP data: ${startLine.take(80)}")
        }
    }

    private fun readHeadersAndBody(): Pair<Map<String, String>, ByteArray> {
        val headers = LinkedHashMap<String, String>()
        while (true) {
            val line = readLine()
            if (line.isEmpty()) break
            val colon = line.indexOf(':')
            if (colon > 0) headers[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
        }
        val length = headers["content-length"]?.toIntOrNull() ?: 0
        if (length < 0 || length > MAX_BODY) throw IOException("bad RTSP Content-Length: $length")
        val body = ByteArray(length)
        readFully(body, length)
        return headers to body
    }

    private fun readLine(): String {
        val sb = ByteArrayOutputStream()
        while (true) {
            val b = readByteInMessage()
            if (b == '\n'.code) break
            if (b != '\r'.code) sb.write(b)
            if (sb.size() > MAX_LINE) throw IOException("RTSP header line too long")
        }
        return sb.toString(Charsets.ISO_8859_1.name())
    }

    private fun readByteInMessage(): Int {
        val b = try {
            input.read()
        } catch (e: SocketTimeoutException) {
            throw RtspTruncatedException("timeout in the middle of an RTSP message", e)
        }
        if (b < 0) throw EOFException("RTSP connection closed mid-message")
        return b
    }

    private fun readFully(buf: ByteArray, length: Int) {
        var n = 0
        while (n < length) {
            val r = try {
                input.read(buf, n, length - n)
            } catch (e: SocketTimeoutException) {
                throw RtspTruncatedException("timeout in the middle of an RTSP message", e)
            }
            if (r < 0) throw EOFException("RTSP connection closed mid-message")
            n += r
        }
    }

    private companion object {
        const val MAX_LINE = 8192
        const val MAX_BODY = 1 shl 20
    }
}

/** Host and port of an rtsp:// URL. */
class RtspUrl private constructor(val host: String, val port: Int) {
    companion object {
        const val DEFAULT_PORT = 554

        /** @throws IllegalArgumentException when [url] is not an rtsp:// URL with a host. */
        fun parse(url: String): RtspUrl {
            val uri = try { URI(url.trim()) } catch (e: Exception) { throw IllegalArgumentException("invalid RTSP URL") }
            require(uri.scheme.equals("rtsp", ignoreCase = true)) { "URL must start with rtsp://" }
            // URI.getHost() is null for host names URI considers illegal (e.g. with an underscore).
            val host = uri.host ?: uri.authority?.substringAfterLast('@')?.substringBeforeLast(':')
            require(!host.isNullOrBlank()) { "RTSP URL has no host" }
            return RtspUrl(host.trim('[', ']'), if (uri.port > 0) uri.port else DEFAULT_PORT)
        }
    }
}

/** Parsers for the RTSP headers the client has to interpret. */
object RtspHeaders {
    /** `Session: id;timeout=60` */
    class SessionHeader(val id: String, val timeoutSec: Int?)

    const val DEFAULT_SESSION_TIMEOUT_SEC = 60

    fun parseSession(value: String): SessionHeader {
        val parts = value.split(';').map { it.trim() }
        val timeout = parts.drop(1).firstOrNull { it.startsWith("timeout=", ignoreCase = true) }
            ?.substringAfter('=')?.trim()?.toIntOrNull()
        return SessionHeader(parts[0], timeout?.takeIf { it > 0 })
    }

    /** `Transport: RTP/AVP/TCP;unicast;interleaved=2-3` -> (2, 3); null when absent. */
    fun parseInterleaved(transport: String): Pair<Int, Int>? = parsePortPair(transport, "interleaved")

    /** `Transport: RTP/AVP;unicast;server_port=6970-6971` -> (6970, 6971); null when absent. */
    fun parseServerPort(transport: String): Pair<Int, Int>? = parsePortPair(transport, "server_port")

    private fun parsePortPair(transport: String, key: String): Pair<Int, Int>? {
        val v = transport.split(';').map { it.trim() }
            .firstOrNull { it.startsWith("$key=", ignoreCase = true) }?.substringAfter('=') ?: return null
        val first = v.substringBefore('-').trim().toIntOrNull() ?: return null
        val second = v.substringAfter('-', "").trim().toIntOrNull() ?: (first + 1)
        return first to second
    }
}
