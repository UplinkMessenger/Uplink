package com.infamousvague.ghostmessaging

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** What SecurityKey.kt works out without a key ([SecurityKeyData]): base64url, client data, and authenticator data read. */
class SecurityKeyDataTest {
    private fun bytes(vararg b: Int) = ByteArray(b.size) { b[it].toByte() }

    /** A COSE_Key for P-256 (kty 2, alg -7, crv 1, x, y) as a key writes it, in CTAP2's canonical order. */
    private val x = ByteArray(32) { (it + 1).toByte() }
    private val y = ByteArray(32) { (0x80 + it).toByte() }
    private val cose = bytes(0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20) + x + bytes(0x22, 0x58, 0x20) + y

    /** Authenticator data with attested credential data (flags UP and AT), [extra] after the key. */
    private fun authData(id: ByteArray, flags: Int = 0x41, extra: ByteArray = ByteArray(0)): ByteArray =
        ByteArray(32) { 7 } + bytes(flags) + bytes(0, 0, 0, 5) + ByteArray(16) { 9 } + bytes(id.size shr 8, id.size and 0xff) + id + cose + extra

    @Test fun base64urlHasNoPaddingAndReadsEitherWay() {
        assertEquals("-_8", SecurityKeyData.b64(bytes(0xfb, 0xff)))
        assertArrayEquals(bytes(0xfb, 0xff), SecurityKeyData.unb64("-_8"))
        assertArrayEquals(bytes(0xfb, 0xff), SecurityKeyData.unb64("-_8="))
    }

    @Test fun theClientDataIsWebAuthnsInItsOrder() {
        val json = String(SecurityKeyData.clientData("webauthn.create", "q-_9", "https://satellite.im"), Charsets.UTF_8)
        assertEquals("{\"type\":\"webauthn.create\",\"challenge\":\"q-_9\",\"origin\":\"https://satellite.im\"}", json)
        // Dart's jsonEncode of the same map for a signature (SecurityKeyPlatform.ask) is the same bytes, so the hash too.
        assertEquals("{\"type\":\"a\\\"b\",\"challenge\":\"c\\\\\",\"origin\":\"o\"}", String(SecurityKeyData.clientData("a\"b", "c\\", "o"), Charsets.UTF_8))
    }

    @Test fun theIdAndTheCoseKeyAreReadFromAuthData() {
        val id = ByteArray(64) { (it * 3).toByte() }
        val auth = authData(id)
        assertArrayEquals(id, SecurityKeyData.credentialId(auth))
        assertArrayEquals(cose, SecurityKeyData.coseFromAuthData(auth))
    }

    @Test fun extensionsAfterTheKeyAreLeftOut() {
        // flags UP, AT and ED, and {"credProtect": 2} after the key.
        val ext = bytes(0xa1, 0x6b) + "credProtect".toByteArray() + bytes(0x02)
        val auth = authData(bytes(1, 2, 3), flags = 0xc1, extra = ext)
        assertArrayEquals(cose, SecurityKeyData.coseFromAuthData(auth))
    }

    @Test fun nothingWithoutAttestedDataOrWhenShort() {
        assertNull(SecurityKeyData.coseFromAuthData(authData(bytes(1, 2, 3), flags = 0x01)))
        assertNull(SecurityKeyData.credentialId(ByteArray(40)))
        val auth = authData(bytes(1, 2, 3))
        assertNull(SecurityKeyData.coseFromAuthData(auth.copyOf(auth.size - 5)))
    }

    @Test fun cborItemsAreSkippedWhole() {
        // [1, -1, h'0102', "a", {1: 2}, 1.5 (half), true]
        val item = bytes(0x87, 0x01, 0x20, 0x42, 0x01, 0x02, 0x61, 0x61, 0xa1, 0x01, 0x02, 0xf9, 0x3e, 0x00, 0xf5)
        assertEquals(item.size, SecurityKeyData.cborEnd(item + bytes(0xff), 0))
        // A 300-byte string: the two-byte length.
        val long = bytes(0x59, 0x01, 0x2c) + ByteArray(300)
        assertEquals(long.size, SecurityKeyData.cborEnd(long, 0))
    }
}
