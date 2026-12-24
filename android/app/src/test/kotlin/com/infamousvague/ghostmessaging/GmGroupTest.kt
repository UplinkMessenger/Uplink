// A reply to a group in Google Messages goes to that very group (GmGroup.kt). Where its notification can't be matched
// for certain, nothing is sent, however alike the names and words are.
package com.infamousvague.ghostmessaging

import org.junit.Assert.*
import org.junit.Test

class GmGroupTest {
    private val now = 1_800_000_000_000L
    private val a = GmGroup.notification("group A", "notification")
    private val b = GmGroup.notification("group B", "notification")
    private val thread = GmGroup.threadId(a)
    private val writer = "+15551230042"
    private val target = "GROUP15551230042@rcs.google.com"
    private val sent = mutableListOf<String>()

    private fun notice(id: String, token: String = id, time: Long = now) =
        GmGroup.Notice(id, time, true, token, listOf(token))

    private fun dispatch(active: List<GmGroup.Notice<String>>, current: String? = a,
                         selected: String = a, default: Boolean = true, canceled: Boolean = false) {
        GmGroup.dispatch(thread, selected, current, default,
            notice = { shortcut ->
                val token = GmGroup.reply(shortcut, now, active)
                if (token == null || canceled) false else sent.add(token)
            },
            web = { error("fell back to web") })
    }

    private fun refused(block: () -> Unit) {
        assertThrows(IllegalStateException::class.java, block)
        assertTrue(sent.isEmpty())
    }

    @Test fun onlyTheSelectedConversationReceivesTheReply() {
        // Same title, writers, timestamp and text have no role in choosing an action.
        val active = listOf(notice("group B"), notice("group A"))
        dispatch(active)
        assertEquals(listOf("group A"), sent)
    }

    @Test fun aLateProviderRowCannotClaimAnotherGroupsNotification() {
        refused { dispatch(listOf(notice("group B"))) }
        refused { dispatch(listOf(notice("group B")), current = b) }
        refused { dispatch(listOf(notice("group B")), selected = b, current = b) }
        refused { dispatch(listOf(notice("group A")), current = null) }
        assertEquals("", GmGroup.binding(123L, listOf(b to true)))
    }

    @Test fun missingExpiredReplacedAndCanceledActionsNeverFallBack() {
        val original = notice("group A")
        refused { dispatch(emptyList()) }
        refused { dispatch(listOf(original.copy(posted = now - 900_001))) }
        refused { dispatch(listOf(original.copy(posted = now + 1))) }
        refused { dispatch(listOf(original.copy(reply = null))) }
        refused { dispatch(listOf(original.copy(explicitGroup = false))) }
        refused { dispatch(listOf(original), default = false) }
        refused { dispatch(listOf(original), canceled = true) }
    }

    @Test fun noSharedTokenOrCompetingActionCanWin() {
        val original = notice("group A")
        refused { dispatch(listOf(original, notice("group A", "second"))) }
        refused { dispatch(listOf(original, notice("group B", "group A"))) }
        refused { dispatch(listOf(original, notice("direct", "group A").copy(explicitGroup = false))) }
        refused { dispatch(listOf(original.copy(tokens = listOf("group A", "group A")))) }
    }

    @Test fun onlyOneIndependentlyIdentifiedGroupCanOwnTheSelectedThread() {
        assertEquals(a, GmGroup.binding(thread, listOf(a to true)))
        assertNull(GmGroup.binding(thread, listOf(a to false)))
        assertEquals("", GmGroup.binding(thread, listOf(a to true, "direct" to false)))
        assertEquals("", GmGroup.binding(thread, listOf(a to true, b to true)))
        val unknown = GmGroup.notification(null, "reusable tag")
        assertEquals("", GmGroup.binding(GmGroup.threadId(unknown), listOf(unknown to true)))
    }

    @Test fun phoneGroupsNeverEnterTheDesktopOrMissingThreadRange() {
        for (id in 0..10000) assertTrue(GmGroup.threadId("shortcut-$id") in -1_999_999_999L..-2L)
    }

    @Test fun aCollidingThreadHashDoesNotAuthorizeTheWrongConversation() {
        val first = GmGroup.notification("Aa", "1")
        val second = GmGroup.notification("BB", "2")
        val id = GmGroup.threadId(first)
        assertEquals(id, GmGroup.threadId(second))
        assertEquals("", GmGroup.binding(id, listOf(first to true, second to true)))
        refused { GmGroup.dispatch(id, first, second, true, sent::add, sent::add) }
    }

    @Test fun oneVisibleWriterIsStillAGroup() {
        val people = listOf(mapOf("address" to writer))
        assertEquals(a, GmGroup.people(people, a).single()["gmGroup"])
        assertEquals("", GmGroup.people(people, "").single()["gmGroup"])
        assertEquals(people, GmGroup.people(people, null))
        refused { GmGroup.requireOrdinary(listOf(writer), a) }
        refused { GmGroup.requireOrdinary(listOf(writer), "") }
    }

    @Test fun placeholdersCannotUsePrivateRoutesOrBeReducedToPhoneKeys() {
        refused { GmGroup.requireOrdinary(listOf(" " + target.uppercase() + " ")) }
        refused { GmGroup.requireOrdinary(listOf(writer, target)) }
        assertNotEquals(E2e.norm(writer), E2e.norm(target))
        GmGroup.requireOrdinary(listOf("SHOP@bot.rcs.google.com"))
        GmGroup.requireOrdinary(listOf(writer))
    }

    @Test fun webRepliesUseOnlyTheirExactConversationEvenIfTheWebSendFails() {
        val id = "web-A"
        val webThread = GmGroup.threadId(id)
        refused { GmGroup.dispatch(webThread, id, id, true, { error("used notification") }, { false }) }
        GmGroup.dispatch(webThread, id, id, true, { error("used notification") }, sent::add)
        assertEquals(listOf(id), sent)
    }
}
