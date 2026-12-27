package com.infamousvague.ghostmessaging

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class DeskPolicyTest {
    @Test fun pairingListensOnTheOfferedRouteUntilExpiry() {
        val local = DeskPolicy.Route("1", "Laptop", "local", "", ByteArray(32))
        val secret = ByteArray(16) { it.toByte() }
        val pending = DeskPolicy.Route("2", "Office", "relay", "wss://example.org/", secret, "waiting")
        val plan = DeskPolicy.service(listOf(local, pending), 600_000)
        assertTrue(plan.wanted && plan.local)
        assertEquals("Pairing with Office", plan.text)
        val channel = plan.relays.getValue("pairing:2")
        assertEquals("wss://example.org/" + DeskCrypto.pairingChannel(secret), channel.url)
        val hello = JSONObject(channel.greeting)
        assertEquals("phone", hello.getString("role"))
        assertEquals(DeskCrypto.pairingToken(secret), hello.getString("auth"))
        assertTrue(hello.getBoolean("temp"))
        assertTrue(DeskPolicy.service(listOf(local, pending), 600_001).relays.isEmpty())
    }

    @Test fun serviceDelaysAndSocketLimits() {
        val limits = DeskPolicy.sockets(100)
        assertEquals(0, limits.port)
        assertEquals(90_000, limits.live)
        assertEquals(60_000L, DeskPolicy.again(40_000, false, false, 3))
        assertEquals(2_000L, DeskPolicy.again(40_000, true, false, 3))
        assertNull(DeskPolicy.again(8_000, false, true, 3))
        val signal = DeskPolicy.signal("""{"ok":true,"peer":false}""", true)!!
        assertTrue(signal.forget && signal.gone)
        assertEquals("local", DeskPolicy.via(listOf("relay","local")))
        assertEquals(DeskPolicy.Lane.Send, DeskPolicy.work("send").lane)
        assertEquals(15L, DeskPolicy.work("signins").seconds)
    }
}
