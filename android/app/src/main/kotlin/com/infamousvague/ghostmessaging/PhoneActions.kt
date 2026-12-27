package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.list
import com.infamousvague.ghostmessaging.Core.numbers
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text

/** Wire adapters for notifications delivered while the app's events channel may be asleep. */
internal object PhoneActions {
    class Conversation(val title: String, val group: Boolean, val googleGroup: Boolean, val strangers: Boolean, val reply: Boolean)

    fun conversation(
        thread: Long, people: List<Map<String, Any?>>, title: String? = null, bridged: Boolean = false,
        bridgeTitle: String? = null, known: (String) -> Boolean = { false },
    ): Conversation = Core.ask("phone_conversation") {
        i64(thread)
        list(people) {
            val address = it["address"] as String
            text(address)
            optionalText(it["gmGroup"]?.toString())
            optionalText(it["name"] as? String)
            optionalText(it["business"] as? String)
            flag(Groups.memberName(address) != null)
            flag(known(address))
        }
        optionalText(title)
        flag(bridged)
        optionalText(bridgeTitle)
    }.run { Conversation(text(), flag(), flag(), flag(), flag()) }

    val lineLimit by lazy { Core.ask("notice_limits") {}.int }

    fun unread(rows: List<Map<String, Any?>>) = Core.ask("phone_unread") {
        list(rows) { flag(it["outgoing"] == true); flag(it["read"] == true) }
    }.numbers { rows[int] }

    class Route(val tag: String?, val redraw: Boolean, val bubble: Boolean)

    fun route(thread: Long, redraw: Boolean = false) = Core.ask("phone_notice_route") {
        i64(thread)
        flag(redraw)
    }.run { Route(optional { text() }, flag(), flag()) }

    class Chime(val notifyUser: Boolean, val sound: Boolean, val callsign: Boolean)

    fun chime(open: Boolean, previews: Boolean, callsign: Boolean, allowed: Boolean) = Core.ask("phone_chime") {
        flag(open)
        flag(previews)
        flag(callsign)
        flag(allowed)
    }.run { Chime(flag(), flag(), flag()) }

    enum class Tap { Chat, Reply, Copy, Read }
    data class Button(val tap: Tap, val action: String, val words: String?, val wake: Boolean)

    fun button(action: String, thread: Long, input: String?, code: String?, front: Boolean): Button? =
        Core.ask("phone_button") {
            text(action)
            i64(thread)
            optionalText(input)
            optionalText(code)
            flag(front)
        }.optional { Button(Tap.entries[get().toInt()], text(), optional { text() }, flag()) }

    fun chat(action: String, thread: Long, words: String?): Map<String, Any?> =
        mapOf("type" to "chatAction", "do" to action, "thread" to thread, "text" to words)

    fun append(kept: String, action: Map<String, Any?>) =
        Core.ask("phone_queue") {
            text(kept)
            text(action.getValue("do") as String)
            i64((action.getValue("thread") as Number).toLong())
            optionalText(action["text"] as String?)
        }.text()

    fun queued(kept: String) = Core.ask("phone_queued") { text(kept) }
        .list { chat(text(), long, optional { text() }) }

    fun replyDraft(previous: String, words: String) = Core.ask("sms_reply_draft") {
        text(previous)
        text(words)
    }.text()

    fun code(setting: String?, previews: Boolean, body: String): String? = Core.ask("phone_code") {
        optionalText(setting)
        flag(previews)
        text(body)
    }.optional { text() }

    fun body(words: String, previews: Boolean, notice: String? = null, encrypted: Boolean = false,
             picture: Boolean = false, inbox: Boolean = false) = Core.ask("phone_body") {
        text(words)
        optionalText(notice)
        flag(encrypted)
        flag(previews)
        flag(picture)
        flag(inbox)
    }.text()
}
