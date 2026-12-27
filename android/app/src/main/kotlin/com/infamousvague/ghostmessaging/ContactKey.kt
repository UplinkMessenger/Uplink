package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.bytes
import com.infamousvague.ghostmessaging.Core.list
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text

/**
 * What a phone number is found by among the contacts (Store.knownNumbers; Matt, 2026-11-13: "Users with a ton of
 * messages stored on their phone are taking forever to load"). The contacts' numbers are read once and kept by this
 * key, so that naming a conversation's number is a look in a table and not a question to Android; the numbers under
 * one key are then compared whole (Store.sameNumber), since a key is only where to look.
 */
object ContactKey {
    /** [number] without what is dialled after it: a pause, a wait or an extension, and what follows. */
    fun main(number: String) = Core.ask("sms_contact") { text(number) }.text()
    fun of(number: String): String? = Core.ask("sms_contact") { text(number) }.run {
        text()
        optional { text() }
    }
}
