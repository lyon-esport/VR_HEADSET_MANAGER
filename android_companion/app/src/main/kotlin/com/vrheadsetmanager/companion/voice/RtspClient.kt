package com.vrheadsetmanager.companion.voice

import java.io.EOFException
import java.io.IOException
import java.io.OutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketException
import java.net.SocketTimeoutException
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

enum class RtspTransport {
    TCP, UDP;

    val label: String get() = name.lowercase()

    companion object {
        fun parse(value: String?): RtspTransport? = when (value?.trim()?.lowercase()) {
            "tcp" -> TCP
            "udp" -> UDP
            else -> null
        }
    }
}

/**
 * Minimal RTSP/1.0 client for one audio stream: OPTIONS, DESCRIBE, SETUP, PLAY, keep-alive,
 * TEARDOWN, over plain sockets (RTP interleaved on the RTSP TCP connection, or on UDP).
 *
 * It runs on its own thread for as long as the session is wanted ([start] .. [stop]) and reconnects
 * with a 0.5 / 1 / 2 / 4 / 5 s backoff. A missing path (404 on DESCRIBE) is the normal "operator is
 * not talking" case: it is reported as [State.WAITING_FOR_STREAM] without an error.
 *
 * The client is free of Android classes. All [Listener] callbacks come from client threads; RTP
 * callbacks must return quickly. [stop] never blocks; the thread sends TEARDOWN and exits within
 * about one [READ_TICK_MS] tick (a connect or a response wait in progress can take a few seconds).
 */
class RtspClient(
    private val url: String,
    private val transport: RtspTransport,
    private val listener: Listener,
    private val connectTimeoutMs: Int = 3_000,
) {
    enum class State { CONNECTING, WAITING_FOR_STREAM, PLAYING, STOPPED }

    interface Listener {
        fun onState(state: State, detail: String?)

        /** Returns null to accept the stream, or a reason to give up for good (unsupported codec). */
        fun onMedia(media: SdpMedia): String?

        /** PLAY was accepted: RTP of a new stream follows (drop state of the previous one). */
        fun onStreamStart()

        fun onRtp(packet: RtpPacket)

        /** A failure worth reporting. Non-fatal ones are retried; fatal ones end the client. */
        fun onError(message: String, fatal: Boolean)
    }

    @Volatile private var wanted = false
    @Volatile var malformedPackets = 0L
        private set
    private var thread: Thread? = null
    private val sleepLock = ReentrantLock()
    private val sleepWake = sleepLock.newCondition()

    @Synchronized
    fun start() {
        if (thread != null) return
        wanted = true
        thread = Thread({ runLoop() }, "vrhm-rtsp").apply { isDaemon = true; start() }
    }

    fun stop() {
        wanted = false
        sleepLock.withLock { sleepWake.signalAll() }
    }

    private fun runLoop() {
        var failures = 0
        try {
            while (wanted) {
                listener.onState(State.CONNECTING, null)
                val attempt = Attempt()
                try {
                    attempt.run()
                    if (wanted) listener.onState(State.WAITING_FOR_STREAM, "stream ended")
                } catch (e: Failure) {
                    if (!wanted) break
                    if (e.fatal) { listener.onError(e.message ?: "RTSP error", true); break }
                    listener.onState(State.WAITING_FOR_STREAM, e.message)
                    if (!e.quiet) listener.onError(e.message ?: "RTSP error", false)
                } catch (e: Exception) {
                    if (!wanted) break
                    val msg = e.javaClass.simpleName + ": " + (e.message ?: "")
                    listener.onState(State.WAITING_FOR_STREAM, msg)
                    listener.onError(msg, false)
                }
                if (!wanted) break
                failures = if (attempt.played) 0 else failures + 1
                sleepBackoff(BACKOFF_MS[minOf(maxOf(failures - 1, 0), BACKOFF_MS.size - 1)])
            }
        } finally {
            wanted = false
            listener.onState(State.STOPPED, null)
        }
    }

    private fun sleepBackoff(ms: Long) {
        val deadline = nowMs() + ms
        sleepLock.withLock {
            while (wanted) {
                val left = deadline - nowMs()
                if (left <= 0) break
                sleepWake.await(left, TimeUnit.MILLISECONDS)
            }
        }
    }

    /** A failed attempt. [quiet] = expected condition (path not published yet), not worth an error. */
    private class Failure(message: String, val fatal: Boolean = false, val quiet: Boolean = false) : IOException(message)

    /** One connection: handshake, then streaming until the stream ends, stalls or stop() is called. */
    private inner class Attempt {
        @Volatile var played = false
            private set

        private val socket = Socket()
        private lateinit var reader: RtspMessageReader
        private lateinit var out: OutputStream
        private var cseq = 0
        private var sessionId: String? = null
        private var keepAliveMs = 20_000L
        private var supportsGetParameter = false
        private var baseUrl = url
        private var rtpChannel = 0
        @Volatile private var playing = false
        @Volatile private var lastRtpAt = 0L
        private var serverRtpPort: Int? = null
        private var rtpSocket: DatagramSocket? = null
        private var rtcpSocket: DatagramSocket? = null
        @Volatile private var udpRunning = false

        fun run() {
            try {
                val target = try { RtspUrl.parse(url) } catch (e: IllegalArgumentException) {
                    throw Failure(e.message ?: "invalid URL", fatal = true)
                }
                socket.tcpNoDelay = true
                socket.connect(InetSocketAddress(target.host, target.port), connectTimeoutMs)
                socket.soTimeout = READ_TICK_MS
                reader = RtspMessageReader(socket.getInputStream())
                out = socket.getOutputStream()
                handshake()
                stream()
            } finally {
                teardown()
                closeAll()
            }
        }

        private fun handshake() {
            val options = request("OPTIONS", url)
            if (options.statusCode != 200) throw Failure("OPTIONS ${options.statusCode} ${options.reason}")
            supportsGetParameter = options.header("public")?.contains("GET_PARAMETER", ignoreCase = true) == true

            val describe = request("DESCRIBE", url, "Accept: application/sdp")
            when (describe.statusCode) {
                200 -> Unit
                404 -> throw Failure("stream not published yet (404)", quiet = true)
                401, 403 -> throw Failure("RTSP authentication required (${describe.statusCode})", fatal = true)
                else -> throw Failure("DESCRIBE ${describe.statusCode} ${describe.reason}")
            }
            val media = Sdp.parseAudio(String(describe.body, Charsets.UTF_8))
                ?: throw Failure("no audio media in the SDP", fatal = true)
            describe.header("content-base")?.takeIf { it.isNotBlank() }?.let { baseUrl = it }
            listener.onMedia(media)?.let { throw Failure(it, fatal = true) }

            val setupUrl = Sdp.resolveControl(media.control, baseUrl)
            val transportHeader = when (transport) {
                RtspTransport.TCP -> "RTP/AVP/TCP;unicast;interleaved=0-1"
                RtspTransport.UDP -> {
                    val (rtp, rtcp) = openUdpPair()
                    rtpSocket = rtp
                    rtcpSocket = rtcp
                    "RTP/AVP;unicast;client_port=${rtp.localPort}-${rtcp.localPort}"
                }
            }
            val setup = request("SETUP", setupUrl, "Transport: $transportHeader")
            when (setup.statusCode) {
                200 -> Unit
                404 -> throw Failure("stream not published yet (SETUP 404)", quiet = true)
                else -> throw Failure("SETUP ${setup.statusCode} ${setup.reason}")
            }
            setup.header("session")?.let {
                val s = RtspHeaders.parseSession(it)
                sessionId = s.id
                // Keep-alive well inside the timeout the server announced, but not more than every 20 s.
                keepAliveMs = minOf(20_000L, maxOf(5_000L, (s.timeoutSec ?: RtspHeaders.DEFAULT_SESSION_TIMEOUT_SEC) * 500L))
            }
            val answered = setup.header("transport").orEmpty()
            if (transport == RtspTransport.TCP) {
                if (!answered.contains("TCP", ignoreCase = true)) throw Failure("server refused TCP interleaved transport")
                rtpChannel = RtspHeaders.parseInterleaved(answered)?.first ?: 0
            } else {
                serverRtpPort = RtspHeaders.parseServerPort(answered)?.first
            }

            val play = request("PLAY", baseUrl, "Range: npt=0.000-")
            if (play.statusCode != 200) throw Failure("PLAY ${play.statusCode} ${play.reason}")
            played = true
            playing = true
            lastRtpAt = nowMs()
            listener.onStreamStart()
            if (transport == RtspTransport.UDP) startUdpReceiver()
            listener.onState(State.PLAYING, null)
        }

        private fun stream() {
            var nextKeepAlive = nowMs() + keepAliveMs
            while (wanted) {
                val msg = try {
                    reader.read()
                } catch (e: SocketTimeoutException) {
                    null
                } catch (e: EOFException) {
                    return // the server closed the connection: the operator stopped talking
                }
                if (msg != null) handleAsync(msg)
                val t = nowMs()
                if (t >= nextKeepAlive) {
                    send(if (supportsGetParameter) "GET_PARAMETER" else "OPTIONS", baseUrl)
                    nextKeepAlive = t + keepAliveMs
                }
                if (t - lastRtpAt > STALL_TIMEOUT_MS) return // stream gone: reconnect and wait for it
            }
        }

        /**
         * Handles what can arrive at any time: RTP frames, server requests, and responses nobody
         * is waiting for (keep-alive answers, which need no action).
         */
        private fun handleAsync(m: RtspMessage) {
            when (m) {
                is RtspMessage.Interleaved ->
                    if (playing && m.channel == rtpChannel) handleRtp(m.payload, m.payload.size) // other channels: RTCP, ignored
                is RtspMessage.Request -> answerServerRequest(m.request)
                is RtspMessage.Response -> Unit
            }
        }

        /** Keep-alive style requests from the server are acknowledged; anything else is not implemented. */
        private fun answerServerRequest(r: RtspServerRequest) {
            val ok = r.method == "GET_PARAMETER" || r.method == "OPTIONS"
            val cseq = r.cseq ?: return
            val status = if (ok) "200 OK" else "501 Not Implemented"
            out.write("RTSP/1.0 $status\r\nCSeq: $cseq\r\n\r\n".toByteArray(Charsets.ISO_8859_1))
            out.flush()
        }

        private fun handleRtp(buf: ByteArray, length: Int) {
            val p = RtpPacket.parse(buf, length)
            if (p == null) { malformedPackets++; return }
            lastRtpAt = nowMs()
            listener.onRtp(p)
        }

        private fun send(method: String, uri: String, vararg extra: String): Int {
            val seq = ++cseq
            val sb = StringBuilder()
                .append(method).append(' ').append(uri).append(" RTSP/1.0\r\n")
                .append("CSeq: ").append(seq).append("\r\n")
                .append("User-Agent: VRHM-Companion\r\n")
            sessionId?.let { sb.append("Session: ").append(it).append("\r\n") }
            extra.forEach { sb.append(it).append("\r\n") }
            sb.append("\r\n")
            out.write(sb.toString().toByteArray(Charsets.ISO_8859_1))
            out.flush()
            return seq
        }

        private fun request(method: String, uri: String, vararg extra: String): RtspResponse =
            awaitResponse(send(method, uri, *extra), RESPONSE_TIMEOUT_MS, abortable = true, what = method)

        /**
         * Reads until the response to [seq] arrives; frames and server requests met on the way are
         * handled. Only an idle timeout between messages just keeps waiting: a timeout inside a
         * message surfaces as an IOException and drops the connection.
         */
        private fun awaitResponse(seq: Int, timeoutMs: Long, abortable: Boolean, what: String): RtspResponse {
            val deadline = nowMs() + timeoutMs
            while (true) {
                if (abortable && !wanted) throw Failure("stopped")
                if (nowMs() > deadline) throw Failure("no response to $what")
                val msg = try { reader.read() } catch (e: SocketTimeoutException) { continue }
                if (msg is RtspMessage.Response && msg.response.cseq == seq) return msg.response
                handleAsync(msg)
            }
        }

        private fun teardown() {
            if (sessionId == null || !socket.isConnected || socket.isClosed) return
            try {
                val seq = send("TEARDOWN", baseUrl)
                awaitResponse(seq, TEARDOWN_TIMEOUT_MS, abortable = false, what = "TEARDOWN")
            } catch (_: Exception) {
                // Best effort: the socket is closed right after.
            }
        }

        private fun closeAll() {
            playing = false
            udpRunning = false
            try { socket.close() } catch (_: IOException) {}
            rtpSocket?.close()
            rtcpSocket?.close()
        }

        /** RTP wants an even port with the next one (odd) for RTCP. */
        private fun openUdpPair(): Pair<DatagramSocket, DatagramSocket> {
            repeat(UDP_PORT_TRIES) {
                val rtp = DatagramSocket(0)
                if (rtp.localPort % 2 == 0) {
                    try {
                        return rtp to DatagramSocket(rtp.localPort + 1)
                    } catch (_: SocketException) {
                        // Neighbour port taken: try another pair.
                    }
                }
                rtp.close()
            }
            throw Failure("no free UDP port pair")
        }

        private fun startUdpReceiver() {
            val sock = rtpSocket ?: return
            sock.soTimeout = READ_TICK_MS
            udpRunning = true
            val serverAddress = socket.inetAddress
            val serverPort = serverRtpPort
            Thread({
                val buf = ByteArray(UDP_MAX_PACKET)
                val dp = DatagramPacket(buf, buf.size)
                while (udpRunning) {
                    try {
                        dp.length = buf.size // receive() shrinks it to the last datagram's size
                        sock.receive(dp)
                        // Only the RTSP server may feed the stream: drop datagrams from anyone else.
                        if (dp.address != serverAddress || (serverPort != null && dp.port != serverPort)) continue
                        handleRtp(buf.copyOf(dp.length), dp.length)
                    } catch (_: SocketTimeoutException) {
                        // tick
                    } catch (_: IOException) {
                        break // socket closed
                    }
                }
            }, "vrhm-rtp-udp").apply { isDaemon = true; start() }
        }
    }

    companion object {
        /** Reconnect delays after consecutive failures (0.5 s after a stream that did play). */
        private val BACKOFF_MS = longArrayOf(500, 1_000, 2_000, 4_000, 5_000)
        const val READ_TICK_MS = 500
        private const val RESPONSE_TIMEOUT_MS = 4_000L
        private const val TEARDOWN_TIMEOUT_MS = 400L
        private const val STALL_TIMEOUT_MS = 8_000L
        private const val UDP_PORT_TRIES = 10
        private const val UDP_MAX_PACKET = 2_048

        private fun nowMs(): Long = System.nanoTime() / 1_000_000L
    }
}
