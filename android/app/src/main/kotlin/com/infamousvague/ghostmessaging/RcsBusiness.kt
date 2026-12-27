package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text
import com.infamousvague.ghostmessaging.Core.list
import org.json.JSONObject

/** The phone and desktop look up RCS businesses by the same name in the core. */
object RcsBusiness {
    data class Kept(val title: String?, val group: Boolean, val addresses: List<String>)
    private data class Info(val standIn: Boolean, val id: String?, val key: String?, val name: String?)

    private fun info(address: String) = Core.ask("gm_business") { text(address) }.run {
        Info(flag(), optional { text() }, optional { text() }, optional { text() })
    }

    fun isStandIn(address: String) = info(address).standIn
    fun id(address: String) = info(address).id
    fun key(address: String) = info(address).key
    fun plainName(address: String) = info(address).name
    fun of(group: Boolean, addresses: List<String>) = if (group) null else addresses.singleOrNull()?.let(::key)

    internal fun Core.Request.chat(c: Kept) {
        optional(c.title) { text(it) }
        flag(c.group)
        texts(c.addresses)
    }

    fun isName(title: String?, address: String?) = Core.ask("gm_is_name") {
        text(title.orEmpty())
        optional(address) { text(it) }
    }.flag()

    fun names(kept: List<Kept>): Map<String, String> {
        val out = JSONObject(Core.ask("gm_names") { list(kept) { chat(it) } }.text())
        return out.keys().asSequence().associateWith { out.getString(it) }
    }

    fun isOf(key: String, name: String?, c: Kept) = Core.ask("gm_same_business") {
        text(key)
        text(name.orEmpty())
        chat(c)
    }.flag()

    fun standInAmong(key: String, all: Iterable<String>): String? = all.firstOrNull {
        val info = info(it)
        info.standIn && info.key == key
    }

    fun joinedFlags(set: Set<Long>, from: Set<Long>, to: Long, fresh: Boolean, every: Boolean): Set<Long> =
        Core.ask("gm_join_flags") {
            texts(set.map(Long::toString))
            texts(from.map(Long::toString))
            i64(to)
            flag(fresh)
            flag(every)
        }.list { text().toLong() }.toSet()
}
