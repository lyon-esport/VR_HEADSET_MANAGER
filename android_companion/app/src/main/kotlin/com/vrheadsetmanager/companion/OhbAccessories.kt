package com.vrheadsetmanager.companion

import com.google.gson.JsonElement
import com.google.gson.JsonParser
import java.net.HttpURLConnection
import java.net.URL

/**
 * Haptic accessories paired to this headset, read from the OpenHaptic Bridge (OHB) loopback API
 * (GET http://127.0.0.1:47812/v1/devices, no token for reads). Wire field `accessories`: a list of
 * { id, brand, type, name, model, serial, address, connected, battery, zones } (OHB maxPower dropped). OHB ids
 * bHaptics devices by body position, so two vests share an id: the server keys them by address.
 * [parse] is pure (JVM unit tests); [fetch] does the blocking HTTP read and must NOT run on the
 * telemetry owner thread.
 */
object OhbAccessories {
    const val URL_DEVICES = "http://127.0.0.1:47812/v1/devices"
    private const val CONNECT_TIMEOUT_MS = 300
    private const val READ_TIMEOUT_MS = 1500
    private const val MAX_BYTES = 256 * 1024

    /** The accessory list, or null when the body is not an OHB device list. An empty list = OHB running, nothing paired. */
    fun parse(json: String?): List<Map<String, Any?>>? {
        if (json.isNullOrBlank()) return null
        val root = try { JsonParser.parseString(json) } catch (_: Throwable) { return null }
        if (!root.isJsonObject) return null
        val arr = root.asJsonObject.get("devices")?.takeIf { it.isJsonArray }?.asJsonArray ?: return null
        val out = ArrayList<Map<String, Any?>>()
        for (e in arr) {
            if (!e.isJsonObject) continue
            val o = e.asJsonObject
            val id = str(o.get("id")) ?: continue
            val zones = o.get("zones")?.takeIf { it.isJsonArray }?.asJsonArray
                ?.mapNotNull { str(it) } ?: emptyList()
            val m = LinkedHashMap<String, Any?>()
            m["id"] = id
            m["brand"] = str(o.get("brand"))?.lowercase()
            m["type"] = str(o.get("type"))?.lowercase() ?: "unknown"
            m["name"] = str(o.get("name"))
            m["model"] = str(o.get("model"))
            m["serial"] = str(o.get("serial"))
            m["address"] = str(o.get("address"))
            m["connected"] = o.get("connected")?.takeIf { it.isJsonPrimitive && it.asJsonPrimitive.isBoolean }?.asBoolean ?: false
            m["battery"] = battery(o.get("battery"))
            m["zones"] = zones
            out.add(m)
        }
        out.sortBy { it["id"] as String }   // stable order: change detection compares by value
        return out
    }

    private fun str(e: JsonElement?): String? =
        if (e != null && e.isJsonPrimitive && e.asJsonPrimitive.isString) e.asString.takeIf { it.isNotBlank() } else null

    /** 0..100 or null (unknown). */
    private fun battery(e: JsonElement?): Int? {
        if (e == null || !e.isJsonPrimitive || !e.asJsonPrimitive.isNumber) return null
        val v = e.asDouble
        return if (v.isNaN() || v < 0.0 || v > 100.0) null else Math.round(v).toInt()
    }

    /** Blocking read; null when OHB is unreachable or answers something else than a device list. */
    fun fetch(): List<Map<String, Any?>>? {
        var c: HttpURLConnection? = null
        return try {
            c = (URL(URL_DEVICES).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = CONNECT_TIMEOUT_MS
                readTimeout = READ_TIMEOUT_MS
                useCaches = false
            }
            if (c.responseCode != 200) return null
            val buf = c.inputStream.use { s ->
                val b = ByteArray(MAX_BYTES + 1)
                var n = 0
                while (n < b.size) { val r = s.read(b, n, b.size - n); if (r < 0) break; n += r }
                if (n > MAX_BYTES) return null
                String(b, 0, n, Charsets.UTF_8)
            }
            parse(buf)
        } catch (_: Throwable) {
            null
        } finally {
            try { c?.disconnect() } catch (_: Throwable) {}
        }
    }
}
