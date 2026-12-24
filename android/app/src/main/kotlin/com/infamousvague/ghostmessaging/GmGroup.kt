package com.infamousvague.ghostmessaging

/** Only the conversation that supplied a group row can receive its replies. No lookup by people or message text. */
internal object GmGroup {
    const val unavailable = "Can't verify this group. Open the conversation in Google Messages."
    private const val NOTICE = "gm:shortcut:"
    private const val UNKNOWN = "gm:unverified:"

    fun placeholder(address: String) = address.trim().endsWith("@rcs.google.com", ignoreCase = true)

    fun requireOrdinary(addresses: List<String>, group: String? = null) {
        check(group == null && addresses.none(::placeholder)) { unavailable }
    }

    // Keep notification IDs separate from web conversation IDs. A tag or notification number can be reused.
    fun notification(shortcut: String?, key: String): String =
        if (shortcut.isNullOrBlank()) UNKNOWN + key else NOTICE + shortcut

    // -1 is the no-thread sentinel. IDs at or below -2,000,000,000 belong to the desktop's own web session.
    fun threadId(conv: String): Long = -2L - ("gm:group:$conv".hashCode().toLong() and 0x7fffffffL) % 1_999_999_998L

    /** null is an ordinary chat. Empty is a group whose destination is unknown, including old guessed mappings. */
    fun binding(thread: Long, rows: List<Pair<String, Boolean>>): String? {
        if (rows.none { it.second }) return null
        val conv = rows.singleOrNull()?.first ?: return ""
        return conv.takeIf { it.isNotBlank() && !it.startsWith(UNKNOWN) && thread != -1L && threadId(it) == thread } ?: ""
    }

    fun people(people: List<Map<String, Any?>>, binding: String?): List<Map<String, Any?>> =
        if (binding == null) people else people.ifEmpty { listOf(mapOf("address" to "")) }.map { it + ("gmGroup" to binding) }

    /** Require the full ID as well as the thread. A thread number alone can collide or outlive its conversation. */
    fun dispatch(thread: Long, selected: String, current: String?, googleDefault: Boolean,
                 notice: (String) -> Boolean, web: (String) -> Boolean) {
        check(googleDefault && selected.isNotBlank() && selected == current && thread == threadId(selected)) { unavailable }
        val accepted = when {
            selected.startsWith(UNKNOWN) -> false
            selected.startsWith(NOTICE) -> selected.removePrefix(NOTICE).let { it.isNotBlank() && notice(it) }
            else -> web(selected)
        }
        check(accepted) { unavailable }
    }

    /** One current Google Messages notification for this shortcut, with one exclusive Reply token. */
    data class Notice<T>(val shortcut: String?, val posted: Long, val explicitGroup: Boolean,
                         val reply: T?, val tokens: List<T>)

    fun <T : Any> reply(shortcut: String, now: Long, notices: List<Notice<T>>): T? {
        val match = notices.singleOrNull { it.shortcut == shortcut } ?: return null
        if (!match.explicitGroup || match.posted <= 0 || now - match.posted !in 0L..900_000L) return null
        val action = match.reply ?: return null
        return action.takeIf { notices.sumOf { n -> n.tokens.count { it == action } } == 1 }
    }
}
