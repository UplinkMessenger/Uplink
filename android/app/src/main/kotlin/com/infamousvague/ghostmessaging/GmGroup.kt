package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text
import com.infamousvague.ghostmessaging.Core.list

/** Only the conversation that supplied a group row can receive its replies. */
internal object GmGroup {
    const val unavailable = "Can't verify this group. Open the conversation in Google Messages."

    fun placeholder(address: String) = Core.ask("gm_placeholder") { text(address) }.flag()

    fun requireOrdinary(addresses: List<String>, group: String? = null) {
        check(group == null && addresses.none(::placeholder)) { unavailable }
    }

    fun notification(shortcut: String?, key: String): String = Core.ask("gm_notice_id") {
        optional(shortcut) { text(it) }
        text(key)
    }.text()

    fun threadId(conv: String): Long = GoogleCore.number(GoogleCore.Number.GROUP, conv)

    fun binding(thread: Long, rows: List<Pair<String, Boolean>>): String? = Core.ask("gm_binding") {
        i64(thread)
        list(rows) { text(it.first); flag(it.second) }
    }.optional { text() }

    fun people(people: List<Map<String, Any?>>, binding: String?): List<Map<String, Any?>> =
        if (binding == null) people else people.ifEmpty { listOf(mapOf("address" to "")) }.map { it + ("gmGroup" to binding) }

    fun dispatch(thread: Long, selected: String, current: String?, googleDefault: Boolean,
                 notice: (String) -> Boolean, web: (String) -> Boolean) {
        val target = Core.ask("gm_group_target") {
            i64(thread)
            text(selected)
            optional(current) { text(it) }
            flag(googleDefault)
        }.optional { flag() to text() }
        check(target != null && (if (target.first) notice(target.second) else web(target.second))) { unavailable }
    }

    data class Notice<T>(val shortcut: String?, val posted: Long, val explicitGroup: Boolean,
                         val reply: T?, val tokens: List<T>)

    fun <T : Any> reply(shortcut: String, now: Long, notices: List<Notice<T>>): T? {
        val tokens = mutableMapOf<T, Int>()
        fun token(t: T) = tokens.getOrPut(t) { tokens.size }
        val position = Core.ask("gm_reply") {
            text(shortcut)
            i64(now)
            list(notices) { n ->
                optional(n.shortcut) { text(it) }
                i64(n.posted)
                flag(n.explicitGroup)
                optional(n.reply) { u32(token(it)) }
                texts(n.tokens.map { token(it).toString() })
            }
        }.optional { int } ?: return null
        return notices[position].reply
    }
}
