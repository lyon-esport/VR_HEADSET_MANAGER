package com.vrheadsetmanager.companion.voice

import java.io.IOException
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.random.Random

/**
 * Publishes one mono stream ([Format]) to an RTSP server (ANNOUNCE, SETUP, RECORD; RTP interleaved on the TCP
 * connection). Free of Android classes. [send] never blocks: packets wait in a short queue, and the oldest are
 * dropped when the network is behind, so the sound never falls late. A lost connection is retried until
 * [GIVE_UP_MS] have passed without one, then [onGone] is called and the publisher ends.
 */
class RtspPublisher(private val url: String, private val format: Format = Format.OPUS, private val onGone: (String) -> Unit) {
    /** Opus is small and for browsers; G722 is for the conference mixer (no codec delay). */
    enum class Format(val clockRate: Int, val payloadType: Int, sdp: String) {
        OPUS(48_000, 96, "a=rtpmap:96 opus/48000/2\r\na=fmtp:96 sprop-stereo=0\r\n"),
        G722(8_000, 9, "a=rtpmap:9 G722/8000\r\n");

        val sdp = "v=0\r\no=- 0 0 IN IP4 0.0.0.0\r\ns=VRHM microphone\r\nc=IN IP4 0.0.0.0\r\nt=0 0\r\n" +
            "m=audio 0 RTP/AVP $payloadType\r\n${sdp}a=control:streamid=0\r\n"
    }

    private class Packet(val payload: ByteArray, val timestamp: Long, val marker: Boolean)

    private val queue = ArrayBlockingQueue<Packet>(QUEUE_PACKETS)
    @Volatile private var wanted = false
    @Volatile var connected = false; private set
    @Volatile var sent = 0L; private set
    @Volatile var dropped = 0L; private set
    @Volatile var lastError: String? = null; private set
    private var thread: Thread? = null
    @Volatile private var socket: Socket? = null

    fun start() {
        wanted = true
        thread = Thread({ loop() }, "vrhm-mic-rtsp").apply { isDaemon = true; start() }
    }

    fun stop() {
        wanted = false
        thread?.interrupt()
    }

    /** [timestamp]: position in samples of [Format.clockRate]; [marker]: first packet after a silence. */
    fun send(payload: ByteArray, timestamp: Long, marker: Boolean) {
        if (!connected) return
        val p = Packet(payload, timestamp, marker)
        while (!queue.offer(p)) if (queue.poll() != null) dropped++
    }

    private fun loop() {
        var lostAt = nowMs()
        while (wanted) {
            try {
                publish()
            } catch (_: InterruptedException) {
            } catch (e: Exception) {
                lastError = e.message ?: e.toString()
            }
            if (connected) lostAt = nowMs()
            connected = false
            if (!wanted) break
            if (nowMs() - lostAt > GIVE_UP_MS) { wanted = false; onGone(lastError ?: "connection lost"); break }
            try { Thread.sleep(RETRY_MS) } catch (_: InterruptedException) {}
        }
    }

    private fun publish() {
        val target = RtspUrl.parse(url)
        Socket().use { s ->
            socket = s
            s.tcpNoDelay = true
            s.connect(InetSocketAddress(target.host, target.port), CONNECT_MS)
            s.soTimeout = RESPONSE_MS
            val reader = RtspMessageReader(s.getInputStream())
            val out = s.getOutputStream()
            var cseq = 0
            var session: String? = null
            fun request(method: String, uri: String, headers: List<String> = emptyList(), body: String = ""): RtspResponse {
                val seq = ++cseq
                val sb = StringBuilder("$method $uri RTSP/1.0\r\nCSeq: $seq\r\nUser-Agent: VRHM-Companion\r\n")
                session?.let { sb.append("Session: ").append(it).append("\r\n") }
                headers.forEach { sb.append(it).append("\r\n") }
                if (body.isNotEmpty()) sb.append("Content-Type: application/sdp\r\nContent-Length: ${body.length}\r\n")
                sb.append("\r\n").append(body)
                out.write(sb.toString().toByteArray(Charsets.ISO_8859_1)); out.flush()
                while (true) {
                    val m = reader.read()
                    if (m is RtspMessage.Response && m.response.cseq == seq) {
                        if (m.response.statusCode != 200) throw IOException("$method ${m.response.statusCode} ${m.response.reason}")
                        return m.response
                    }
                }
            }
            request("ANNOUNCE", url, body = format.sdp)
            val setup = request("SETUP", "$url/streamid=0", listOf("Transport: RTP/AVP/TCP;unicast;interleaved=0-1;mode=record"))
            session = setup.header("session")?.let { RtspHeaders.parseSession(it).id }
            val channel = RtspHeaders.parseInterleaved(setup.header("transport").orEmpty())?.first ?: 0
            request("RECORD", url, listOf("Range: npt=0.000-"))
            queue.clear()
            connected = true
            lastError = null
            val watcher = watchClose(s, reader)
            try {
                stream(out, channel)
                val bye = "TEARDOWN $url RTSP/1.0\r\nCSeq: ${++cseq}\r\nSession: ${session.orEmpty()}\r\n\r\n"
                out.write(bye.toByteArray(Charsets.ISO_8859_1)); out.flush()
            } finally {
                try { s.close() } catch (_: IOException) {}
                watcher.interrupt()
            }
        }
    }

    /** Reads (and ignores) what the server sends; closes the socket when the server closed it. */
    private fun watchClose(s: Socket, reader: RtspMessageReader) = Thread({
        while (!s.isClosed) {
            try { reader.read() } catch (_: SocketTimeoutException) { } catch (_: Exception) { break }
        }
        try { s.close() } catch (_: IOException) {}
    }, "vrhm-mic-rtsp-in").apply { isDaemon = true; start() }

    private fun stream(out: OutputStream, channel: Int) {
        val ssrc = Random.nextInt()
        var sequence = Random.nextInt(0, 0x10000)
        while (wanted) {
            val p = queue.poll(SEND_TICK_MS, TimeUnit.MILLISECONDS)
            if (p == null) { if (socket?.isClosed != false) throw IOException("the server closed the connection"); continue }
            out.write(frame(channel, sequence, p.timestamp, ssrc, p.marker, p.payload, format.payloadType)); out.flush()
            sequence = (sequence + 1) and 0xFFFF
            sent++
        }
    }

    companion object {
        private const val QUEUE_PACKETS = 15 // 300 ms
        private const val CONNECT_MS = 2_000
        private const val RESPONSE_MS = 3_000
        private const val RETRY_MS = 500L
        private const val SEND_TICK_MS = 500L
        const val GIVE_UP_MS = 20_000L

        private fun nowMs() = System.nanoTime() / 1_000_000L

        /** One RTP packet in its RTSP interleaved frame. */
        fun frame(channel: Int, sequence: Int, timestamp: Long, ssrc: Int, marker: Boolean, payload: ByteArray, payloadType: Int = 96): ByteArray {
            val length = RtpPacket.HEADER_SIZE + payload.size
            val b = java.nio.ByteBuffer.allocate(4 + length)
            b.put('$'.code.toByte()).put(channel.toByte()).putShort(length.toShort())
            b.put(0x80.toByte()).put(((if (marker) 0x80 else 0) or payloadType).toByte())
            b.putShort(sequence.toShort()).putInt(timestamp.toInt()).putInt(ssrc).put(payload)
            return b.array()
        }
    }
}
