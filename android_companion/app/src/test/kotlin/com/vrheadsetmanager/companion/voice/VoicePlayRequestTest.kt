package com.vrheadsetmanager.companion.voice

import com.google.gson.JsonParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class VoicePlayRequestTest {
    private fun fromJson(json: String) = VoicePlayRequest.fromJson(JsonParser.parseString(json).asJsonObject)

    private fun assertInvalid(json: String, messagePart: String) {
        try {
            fromJson(json)
            fail("expected IllegalArgumentException for $json")
        } catch (e: IllegalArgumentException) {
            assertTrue("'${e.message}' should mention '$messagePart'", e.message!!.contains(messagePart))
        }
    }

    @Test
    fun acceptsValidPaths() {
        for (p in listOf("ptt/op-manu", "a", "A.b_c-d/e", "ptt/op-manu.2", "x".repeat(128))) {
            assertTrue(p, VoicePaths.isValid(p))
        }
    }

    @Test
    fun rejectsInvalidPaths() {
        val bad = listOf("", "..", "../etc", "a/../b", "a..b", "a b", "a;b", "a?x=1", "ptté", "a\nb", "x".repeat(129), "a:b", "a#b")
        for (p in bad) assertFalse("'$p'", VoicePaths.isValid(p))
        assertFalse(VoicePaths.isValid(null))
    }

    @Test
    fun buildsUrls() {
        assertEquals("rtsp://192.168.1.10:8554/ptt/op-manu", VoicePaths.buildUrl("192.168.1.10", 8554, "ptt/op-manu"))
        assertEquals("rtsp://[fe80::1]:8554/x", VoicePaths.buildUrl("fe80::1", 8554, "x"))
        assertEquals("rtsp://h:1/x", VoicePaths.buildUrl("h", 1, "/x"))
    }

    @Test
    fun resolvesUrlFromHostOrExplicitUrl() {
        val r = VoicePlayRequest("ptt/op-manu", rtspPort = 9000)
        assertEquals("rtsp://10.0.0.2:9000/ptt/op-manu", r.resolveUrl("10.0.0.2"))
        assertNull(r.resolveUrl(null))
        assertNull(r.resolveUrl(" "))
        val explicit = VoicePlayRequest("ptt/op-manu", url = "rtsp://other:8554/ptt/op-manu")
        assertEquals("rtsp://other:8554/ptt/op-manu", explicit.resolveUrl(null))
    }

    @Test
    fun jsonDefaults() {
        val r = fromJson("""{"path":"ptt/op-manu"}""")
        assertEquals("ptt/op-manu", r.path)
        assertNull(r.url)
        assertEquals(8554, r.rtspPort)
        assertEquals(RtspTransport.TCP, r.transport)
        assertFalse(r.chime)
        assertTrue(r.duck)
        assertFalse(r.allowCapture)
        assertNull(r.jitterMs)
        assertEquals(600, r.maxSec)
    }

    @Test
    fun jsonTrimsPathAndUrl() {
        val r = fromJson("""{"path":"  ptt/op-manu\n","url":" rtsp://h:8554/ptt/op-manu "}""")
        assertEquals("ptt/op-manu", r.path)
        assertEquals("rtsp://h:8554/ptt/op-manu", r.url)
        assertNull(fromJson("""{"path":"a","url":"   "}""").url)
    }

    @Test
    fun jsonAllFields() {
        val r = fromJson("""{"path":"p/q","url":"rtsp://h:1/p/q","rtspPort":8555,"transport":"UDP","chime":true,"duck":false,"allowCapture":true,"jitterMs":60,"maxSec":30}""")
        assertEquals("rtsp://h:1/p/q", r.url)
        assertEquals(8555, r.rtspPort)
        assertEquals(RtspTransport.UDP, r.transport)
        assertTrue(r.chime)
        assertFalse(r.duck)
        assertTrue(r.allowCapture)
        assertEquals(60, r.jitterMs)
        assertEquals(30, r.maxSec)
    }

    @Test
    fun jsonRejectsBadInput() {
        assertInvalid("{}", "path")
        assertInvalid("""{"path":"../x"}""", "path")
        assertInvalid("""{"path":"a","transport":"sctp"}""", "transport")
        assertInvalid("""{"path":"a","url":"http://h/x"}""", "url")
        assertInvalid("""{"path":"a","rtspPort":70000}""", "rtspPort")
        assertInvalid("""{"path":"a","jitterMs":-5}""", "jitterMs")
        assertInvalid("""{"path":"a","jitterMs":"fast"}""", "jitterMs")
        assertInvalid("""{"path":"a","chime":"maybe"}""", "chime")
        assertInvalid("""{"path":"a","maxSec":0}""", "maxSec")
    }
}
