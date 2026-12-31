package com.infamousvague.ghostmessaging

import org.junit.Assert.*
import org.junit.Test

class GmVerificationTest {
    private val input = listOf("SID", "HSID", "SSID", "OSID", "APISID", "SAPISID").associateWith { "fixture" }
    private val origin = "https://messages.google.com"
    private val page = "$origin/web/config"

    @Test fun acceptsOnlyCompleteGoogleSignIns() {
        assertTrue(GmVerification.validLogin(input))
        assertTrue(GmVerification.validLogin(input + ("__Secure-1PSIDTS" to "test")))
        assertFalse(GmVerification.validLogin(input - "SID"))
        assertFalse(GmVerification.validLogin(input + ("other" to "test")))
        for (value in listOf("", "value; Domain=example.com", "a\r\nb", "x".repeat(8193))) {
            assertFalse(GmVerification.validLogin(input + ("SID" to value)))
        }
    }

    @Test fun acceptsOnlyTheActiveTopLevelCheck() {
        assertTrue(GmVerification.acceptsReply(true, true, origin, page))
        assertTrue(GmVerification.acceptsReply(true, true, "$origin/", page))
        assertFalse(GmVerification.acceptsReply(false, true, origin, page))
        assertFalse(GmVerification.acceptsReply(true, false, origin, page))
        for (uri in listOf("http://messages.google.com", "https://messages.google.com.invalid", "https://accounts.google.com")) {
            assertFalse(GmVerification.acceptsReply(true, true, uri, page))
        }
        assertFalse(GmVerification.acceptsReply(true, true, origin, null))
        assertFalse(GmVerification.acceptsReply(true, true, origin, "$origin/web/"))
    }
}
