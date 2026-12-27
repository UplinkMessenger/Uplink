package com.infamousvague.ghostmessaging

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A background start where the account connects but the phone cannot open its conversations. */
class ClosedChatsTest {
    @Test
    fun signingInAloneDoesNotMeanTheHeldMessageWasTaken() {
        var open: Boolean? = null
        assertFalse(HubPeek.taken({ open = false; Pair(1, true) }, open = { open }, tries = 1, pause = {}))
        assertEquals(Core.Peek.FETCH, Core.peekAction(1, 0, true, true, open))
        assertEquals(Core.Peek.WAIT, Core.peekAction(1, 1, true, true, open))
        assertEquals(Core.Peek.WAIT, Core.peekAction(1, 0, true, false, null))
    }

    @Test
    fun aRetryCanOpenChatsWhileThePhoneIsWaiting() {
        var attempts = 0
        assertTrue(HubPeek.taken({ attempts++; Pair(1, true) }, open = { if (attempts < 2) null else true }, tries = 3, pause = {}))
        assertEquals(2, attempts)
        assertEquals(Core.Peek.SETTLE, Core.peekAction(1, 0, true, true, true))
    }
}
