package com.infamousvague.ghostmessaging

import org.junit.Assert.*
import org.junit.Test

class PhoneActionsTest {
    @Test fun replyAndVisibilityFollowTheActualConversation() {
        val people = listOf(mapOf("address" to "415", "name" to "Maya"))
        assertTrue(PhoneActions.conversation(10, people).reply)
        val room = PhoneActions.conversation(-10, people, bridged = true, bridgeTitle = "Study")
        assertEquals("Study", room.title)
        assertTrue(room.group && room.googleGroup)
        assertFalse(room.reply)
        assertFalse(PhoneActions.route(Notifier.CHAT_BASE).bubble)
        assertTrue(PhoneActions.route(10, true).redraw)
        assertFalse(PhoneActions.chime(true, true, true, false).sound)
        assertTrue(PhoneActions.chime(true, false, true, false).sound)
        assertEquals(8, PhoneActions.lineLimit)
        val rows = listOf(mapOf("outgoing" to false, "read" to true), mapOf("outgoing" to false, "read" to false))
        assertEquals(listOf(rows.last()), PhoneActions.unread(rows))
    }

    @Test fun repliesUseTheChosenThreadAndPreserveAnyEarlierDraft() {
        val chat = PhoneActions.button(NotificationActionReceiver.CHAT_REPLY, 28L, "  Yes  ", null, false)!!
        assertEquals(PhoneActions.Button(PhoneActions.Tap.Chat, "reply", "Yes", true), chat)
        assertNull(PhoneActions.button(NotificationActionReceiver.CHAT_REPLY, 28L, " ", null, false))
        assertNull(PhoneActions.button(NotificationActionReceiver.READ, -28L, null, null, false))
        assertNull(PhoneActions.button(NotificationActionReceiver.COPY, 28L, null, null, false))
        assertEquals("earlier\nYes", PhoneActions.replyDraft("earlier", "Yes"))
    }

    @Test fun legacyQueueKeepsOrderAndAbsentWords() {
        val old = """[{"type":"chatAction","do":"read","thread":1099511627777}]"""
        val reply = PhoneActions.chat("reply", 18L, "Yes")
        val waiting = PhoneActions.append(old, reply)
        assertEquals(listOf(PhoneActions.chat("read", 1099511627777L, null), reply), PhoneActions.queued(waiting))
    }

    @Test fun hiddenPreviewsHaveNoWordsOrCode() {
        assertNull(PhoneActions.code(null, false, "The code is 1234"))
        assertEquals("New message", PhoneActions.body("original", false, "key", encrypted = true))
        assertEquals("New message", PhoneActions.body(" ", true, inbox = true))
        assertEquals("📷 Picture", PhoneActions.body("", true, picture = true))
        assertEquals("hello", PhoneActions.body("**hello**", true))
    }
}
