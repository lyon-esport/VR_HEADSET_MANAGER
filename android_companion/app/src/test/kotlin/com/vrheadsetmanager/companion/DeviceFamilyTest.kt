package com.vrheadsetmanager.companion

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Family rule shared by /status, the telemetry capabilities and the Pico ADB guard. */
class DeviceFamilyTest {
    @Test fun picoByBrandOrModel() {
        assertTrue(DeviceFamily.isPico("Pico", "Pico", "A9210"))
        assertTrue(DeviceFamily.isPico("qualcomm", "unknown", "PICO 4 Ultra"))
        assertTrue(DeviceFamily.isPico("x", "y", "Pvr Neo3"))
        assertFalse(DeviceFamily.isPico("oculus", "Oculus", "Quest 3"))
        assertFalse(DeviceFamily.isPico(null, null, null))
    }

    @Test fun familyRule() {
        assertEquals("pico", DeviceFamily.family("Pico", "Pico", "A9210"))
        assertEquals("meta", DeviceFamily.family("oculus", "Oculus", "Quest 3"))
        assertEquals("meta", DeviceFamily.family("meta", "Meta Platforms", "Quest 3S"))
        assertEquals("other", DeviceFamily.family("google", "Google", "Pixel 8"))
        assertEquals("other", DeviceFamily.family(null, null, null))
    }
}
