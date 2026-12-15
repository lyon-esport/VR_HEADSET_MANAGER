package com.vrheadsetmanager.companion.voice

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.net.SocketTimeoutException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class RtspWireTest {
    private fun frame(channel: Int, payload: ByteArray): ByteArray =
        byteArrayOf('$'.code.toByte(), channel.toByte(), (payload.size shr 8).toByte(), payload.size.toByte()) + payload

    private fun response(cseq: Int, body: String = "", extra: String = ""): ByteArray {
        val b = body.toByteArray()
        return ("RTSP/1.0 200 OK\r\nCSeq: $cseq\r\n$extra" + (if (b.isNotEmpty()) "Content-Length: ${b.size}\r\n" else "") + "\r\n").toByteArray() + b
    }

    private fun readerOf(vararg parts: ByteArray): RtspMessageReader {
        val out = ByteArrayOutputStream()
        parts.forEach { out.write(it) }
        return RtspMessageReader(ByteArrayInputStream(out.toByteArray()))
    }

    @Test
    fun readsResponseMixedWithInterleavedFrames() {
        val rtp = TestRtp.build(seq = 7)
        val r = readerOf(
            frame(0, rtp),
            response(5, body = "abcd", extra = "Session: s1;timeout=30\r\n"),
            "\r\n".toByteArray(), // stray line break after a body
            frame(1, byteArrayOf(1, 2, 3)),
            frame(0, rtp),
        )

        val m1 = r.read() as RtspMessage.Interleaved
        assertEquals(0, m1.channel)
        assertEquals(7, RtpPacket.parse(m1.payload)!!.sequence)

        val m2 = (r.read() as RtspMessage.Response).response
        assertEquals(200, m2.statusCode)
        assertEquals("OK", m2.reason)
        assertEquals(5, m2.cseq)
        assertEquals("s1;timeout=30", m2.header("Session"))
        assertEquals("abcd", String(m2.body))

        val m3 = r.read() as RtspMessage.Interleaved
        assertEquals(1, m3.channel)
        assertArrayEquals(byteArrayOf(1, 2, 3), m3.payload)

        assertEquals(0, (r.read() as RtspMessage.Interleaved).channel)
        try { r.read(); fail("expected EOF") } catch (_: EOFException) {}
    }

    @Test
    fun readsLargeFrames() {
        val big = ByteArray(40_000) { it.toByte() }
        val m = readerOf(frame(0, big)).read() as RtspMessage.Interleaved
        assertArrayEquals(big, m.payload)
    }

    @Test
    fun truncatedMessageIsAnError() {
        val whole = frame(0, ByteArray(100))
        try { readerOf(whole.copyOf(50)).read(); fail("expected EOF") } catch (_: EOFException) {}
    }

    @Test
    fun badStatusLineIsAnError() {
        try { readerOf("RTSP/1.0 abc\r\n\r\n".toByteArray()).read(); fail("expected IOException") } catch (_: IOException) {}
    }

    @Test
    fun parsesSessionHeader() {
        val a = RtspHeaders.parseSession("12345678;timeout=30")
        assertEquals("12345678", a.id)
        assertEquals(30, a.timeoutSec)
        val b = RtspHeaders.parseSession("abc")
        assertEquals("abc", b.id)
        assertNull(b.timeoutSec)
        assertEquals(45, RtspHeaders.parseSession(" xyz ; timeout=45 ").timeoutSec)
    }

    @Test
    fun parsesInterleavedChannels() {
        assertEquals(2 to 3, RtspHeaders.parseInterleaved("RTP/AVP/TCP;unicast;interleaved=2-3;ssrc=1"))
        assertEquals(4 to 5, RtspHeaders.parseInterleaved("RTP/AVP/TCP;interleaved=4"))
        assertNull(RtspHeaders.parseInterleaved("RTP/AVP;unicast;client_port=5000-5001"))
    }

    /** Serves [data], then times out on every read like a silent socket. */
    private class StallingStream(data: ByteArray) : InputStream() {
        private val input = ByteArrayInputStream(data)
        override fun read(): Int = input.read().takeIf { it >= 0 } ?: throw SocketTimeoutException("stalled")
        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (input.available() == 0) throw SocketTimeoutException("stalled")
            return input.read(b, off, len)
        }
    }

    @Test
    fun readsServerRequestWholeAndKeepsSynchronised() {
        val request = "GET_PARAMETER rtsp://h/x RTSP/1.0\r\nCSeq: 3\r\nContent-Length: 5\r\n\r\nhello".toByteArray()
        val r = readerOf(request, frame(0, byteArrayOf(1, 2)))
        val req = (r.read() as RtspMessage.Request).request
        assertEquals("GET_PARAMETER", req.method)
        assertEquals("rtsp://h/x", req.uri)
        assertEquals(3, req.cseq)
        assertEquals("hello", String(req.body))
        assertArrayEquals(byteArrayOf(1, 2), (r.read() as RtspMessage.Interleaved).payload)
    }

    @Test
    fun garbageIsAnError() {
        try { readerOf("hello world\r\n".toByteArray()).read(); fail("expected IOException") } catch (_: IOException) {}
    }

    @Test
    fun idleTimeoutIsATickButMidMessageTimeoutIsFatal() {
        try { RtspMessageReader(StallingStream(ByteArray(0))).read(); fail("expected timeout") } catch (_: SocketTimeoutException) {}

        val midFrame = byteArrayOf('$'.code.toByte(), 0, 0, 10, 1, 2)
        val midHeaders = "RTSP/1.0 200 OK\r\nCSeq".toByteArray()
        val midBody = "RTSP/1.0 200 OK\r\nContent-Length: 9\r\n\r\nabc".toByteArray()
        for (data in listOf(midFrame, midHeaders, midBody)) {
            try {
                RtspMessageReader(StallingStream(data)).read()
                fail("expected RtspTruncatedException")
            } catch (_: RtspTruncatedException) {
                // expected: not a SocketTimeoutException, so the client will not treat it as a tick
            }
        }
    }

    @Test
    fun parsesServerPort() {
        assertEquals(6970 to 6971, RtspHeaders.parseServerPort("RTP/AVP;unicast;client_port=5000-5001;server_port=6970-6971"))
        assertNull(RtspHeaders.parseServerPort("RTP/AVP/TCP;interleaved=0-1"))
    }

    @Test
    fun parsesRtspUrl() {
        val a = RtspUrl.parse("rtsp://192.168.1.10:8554/ptt/op-manu")
        assertEquals("192.168.1.10", a.host)
        assertEquals(8554, a.port)
        assertEquals(554, RtspUrl.parse("rtsp://example.org/x").port)
        assertEquals("::1", RtspUrl.parse("rtsp://[::1]:8554/x").host)
        assertTrue(runCatching { RtspUrl.parse("http://h/x") }.isFailure)
        assertTrue(runCatching { RtspUrl.parse("rtsp:///x") }.isFailure)
    }
}
