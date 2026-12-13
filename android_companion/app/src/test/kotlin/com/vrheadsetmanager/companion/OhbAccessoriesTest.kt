package com.vrheadsetmanager.companion

import com.google.gson.GsonBuilder
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assume.assumeTrue
import org.junit.Test

/** OpenHaptic Bridge /v1/devices parsing (wire field `accessories`), fixtures in scripts\companionFixtures\accessories. */
class OhbAccessoriesTest {
    private val fixtures: File? = System.getProperty("vrhm.fixtures")?.let { File(it, "accessories") }?.takeIf { it.isDirectory }

    private fun fixture(name: String): String {
        assumeTrue("fixtures folder missing: test pending", fixtures != null)
        return File(fixtures, name).readText(Charsets.UTF_8)
    }

    @Test fun mixedList() {
        val l = OhbAccessories.parse(fixture("synthetic_mixed.json"))!!
        // Real OHB ids: bHaptics by body position (dots allowed), two vests sharing one id; both kept.
        assertEquals(listOf("bhaptics:arm.left", "bhaptics:vest", "bhaptics:vest", "protube:000000001"), l.map { it["id"] })
        val sleeve = l[0]
        assertEquals(setOf("id", "brand", "type", "name", "model", "serial", "address", "connected", "battery", "zones"), sleeve.keys)
        assertEquals("unknown", sleeve["type"])          // null type
        assertNull(sleeve["model"]); assertNull(sleeve["serial"])
        assertNull(sleeve["battery"])                     // out of range = unknown
        assertEquals(emptyList<String>(), sleeve["zones"])
        val vest = l[1]
        assertEquals("bhaptics", vest["brand"]); assertEquals("vest", vest["type"])
        assertEquals("AA:BB:CC:00:00:01", vest["address"])
        assertEquals(false, vest["connected"]); assertNull(vest["battery"])
        val vest2 = l[2]
        assertEquals("AA:BB:CC:00:00:03", vest2["address"]); assertEquals(40, vest2["battery"])
        val gun = l[3]
        assertNull(gun["address"])
        assertEquals(82, gun["battery"]); assertEquals(true, gun["connected"])
        assertEquals(listOf("gun.right"), gun["zones"])
    }

    @Test fun emptyIsRunningWithNothingPaired() {
        assertEquals(emptyList<Map<String, Any?>>(), OhbAccessories.parse(fixture("synthetic_empty.json")))
    }

    @Test fun notADeviceListIsNull() {
        assertNull(OhbAccessories.parse(null))
        assertNull(OhbAccessories.parse(""))
        assertNull(OhbAccessories.parse("<html>"))
        assertNull(OhbAccessories.parse("[]"))
        assertNull(OhbAccessories.parse("{\"devices\":{}}"))
        assertNull(OhbAccessories.parse("{\"error\":\"x\"}"))
    }

    @Test fun compareByValueAndWireJson() {
        val a = OhbAccessories.parse(fixture("synthetic_mixed.json"))!!
        val b = OhbAccessories.parse(fixture("synthetic_mixed.json"))!!
        assertEquals(a, b)                                // change detection (put / acked) is by value
        val changed = OhbAccessories.parse(fixture("synthetic_mixed.json").replace("82", "81"))!!
        assertNotEquals(a, changed)
        val json = GsonBuilder().serializeNulls().create().toJsonTree(a).toString()
        assert(json.startsWith("[{\"id\":\"bhaptics:arm.left\"")) { json }
        assert(json.contains("\"battery\":null") && json.contains("\"zones\":[\"gun.right\"]")) { json }
    }
}
