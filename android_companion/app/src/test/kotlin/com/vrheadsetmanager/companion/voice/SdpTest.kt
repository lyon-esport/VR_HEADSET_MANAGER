package com.vrheadsetmanager.companion.voice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SdpTest {
    private val mediaMtxOpus = listOf(
        "v=0",
        "o=- 0 0 IN IP4 127.0.0.1",
        "s=Stream",
        "c=IN IP4 0.0.0.0",
        "t=0 0",
        "m=audio 0 RTP/AVP 96",
        "a=rtpmap:96 opus/48000/2",
        "a=fmtp:96 sprop-stereo=1",
        "a=control:streamid=0",
    ).joinToString("\r\n") + "\r\n"

    @Test
    fun parsesMediaMtxOpus() {
        val m = Sdp.parseAudio(mediaMtxOpus)!!
        assertEquals(96, m.payloadType)
        assertEquals("OPUS", m.codec)
        assertTrue(m.isOpus)
        assertEquals(48_000, m.clockRate)
        assertEquals(2, m.channels)
        assertEquals(2, m.decodeChannels)
        assertEquals("sprop-stereo=1", m.fmtp)
        assertEquals("streamid=0", m.control)
        assertEquals("opus/48000/2", m.label)
    }

    @Test
    fun monoSenderNeedsOneDecodeChannel() {
        val m = Sdp.parseAudio(mediaMtxOpus.replace("sprop-stereo=1", "sprop-stereo=0;useinbandfec=1"))!!
        assertEquals(2, m.channels)
        assertEquals(1, m.decodeChannels)
    }

    @Test
    fun parsesL16WithAbsoluteControlAndLfLineEndings() {
        val sdp = """
            v=0
            s=pcm
            m=audio 0 RTP/AVP 97
            a=rtpmap:97 L16/16000/1
            a=control:rtsp://10.0.0.5:8554/ptt/op-manu/trackID=1
        """.trimIndent()
        val m = Sdp.parseAudio(sdp)!!
        assertTrue(m.isL16)
        assertEquals(97, m.payloadType)
        assertEquals(16_000, m.clockRate)
        assertEquals(1, m.channels)
        assertNull(m.fmtp)
        assertEquals("rtsp://10.0.0.5:8554/ptt/op-manu/trackID=1", m.control)
    }

    @Test
    fun usesTheAudioSectionOnlyAndItsOwnAttributes() {
        val sdp = """
            v=0
            a=control:*
            m=video 0 RTP/AVP 96
            a=rtpmap:96 H264/90000
            a=control:video
            m=audio 0 RTP/AVP 97
            a=rtpmap:97 opus/48000/2
            m=audio 0 RTP/AVP 98
            a=rtpmap:98 L16/8000/1
        """.trimIndent()
        val m = Sdp.parseAudio(sdp)!!
        assertEquals(97, m.payloadType)
        assertTrue(m.isOpus)
        assertEquals("*", m.control) // falls back to the session-level control
    }

    @Test
    fun ignoresAttributesOfOtherPayloadTypes() {
        val sdp = "m=audio 0 RTP/AVP 97\na=rtpmap:96 opus/48000/2\na=fmtp:96 x=1\na=rtpmap:97 L16/44100/2\n"
        val m = Sdp.parseAudio(sdp)!!
        assertTrue(m.isL16)
        assertNull(m.fmtp)
    }

    @Test
    fun staticPayloadTypeWithoutRtpmap() {
        val m = Sdp.parseAudio("m=audio 0 RTP/AVP 11\n")!!
        assertEquals("L16", m.codec)
        assertEquals(44_100, m.clockRate)
        assertEquals(1, m.channels)
    }

    @Test
    fun noAudioMeansNull() {
        assertNull(Sdp.parseAudio("v=0\nm=video 0 RTP/AVP 96\na=rtpmap:96 H264/90000\n"))
        assertNull(Sdp.parseAudio(""))
        assertFalse(Sdp.parseAudio("m=audio 0 RTP/AVP 96\na=rtpmap:96 AAC/48000/2\n")!!.isOpus)
    }

    @Test
    fun resolvesControlAgainstBase() {
        val base = "rtsp://10.0.0.5:8554/ptt/op-manu"
        assertEquals("$base/streamid=0", Sdp.resolveControl("streamid=0", base))
        assertEquals("$base/streamid=0", Sdp.resolveControl("streamid=0", "$base/"))
        assertEquals(base, Sdp.resolveControl(null, base))
        assertEquals(base, Sdp.resolveControl("*", base))
        assertEquals(base, Sdp.resolveControl("", base))
        assertEquals("rtsp://other:554/x/track1", Sdp.resolveControl("rtsp://other:554/x/track1", base))
    }
}
