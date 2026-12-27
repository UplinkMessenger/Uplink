package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.list
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text
import org.json.JSONObject

/** The service supplies the current records and a clock. Only selected channels need a credential. */
internal object DeskPolicy {
    class Route(val id: String, val name: String, val mode: String, val relay: String, val key: ByteArray,
                val phase: String? = null, val started: Long = 0)
    class Relay(val url: String, val greeting: String)
    class Service(val wanted: Boolean, val text: String, val local: Boolean, val relays: Map<String, Relay>)

    fun relay(key: ByteArray, base: String): Relay {
        val channel = Core.ask("pair_relay") {
            bytes(key)
            flag(true)
            text(base)
        }.optional { JSONObject(text()) } ?: error("No pairing channel")
        return Relay(channel.getString("url"), channel.getJSONObject("hello").toString())
    }

    fun service(routes: List<Route>, now: Long): Service = Core.ask("pair_phone_service") {
        list(routes) {
            text(it.id)
            text(it.name)
            text(it.mode)
            text(it.relay)
            optionalText(it.phase)
            i64(it.started)
        }
        i64(now)
    }.run {
        val wanted = flag()
        val title = text()
        val local = flag()
        val channels = list {
            val name = text()
            val route = routes[int]
            name to relay(route.key, route.relay)
        }
        Service(wanted, title, local, channels.toMap())
    }

    class Offer(val active: Boolean, val expire: Boolean, val confirm: Boolean, val finish: Boolean,
                val ended: Boolean, val show: Boolean)
    fun offer(phase: String, started: Long, now: Long, mine: Boolean, theirs: Boolean) =
        Core.ask("pair_phone_offer") {
            text(phase)
            i64(started)
            i64(now)
            flag(mine)
            flag(theirs)
        }.run { Offer(flag(), flag(), flag(), flag(), flag(), flag()) }

    fun mode(how: String, relay: String? = null) = Core.ask("pair_phone_mode") {
        text(how)
        optionalText(relay)
    }.optional { flag() }

    fun via(routes: List<String>) = Core.ask("pair_phone_via") { texts(routes) }.optional { text() }

    enum class Lane { Inline, Pictures, Lists, Send, Translate, Storage }
    class Work(val lane: Lane, val seconds: Long)
    fun work(method: String) = Core.ask("pair_phone_work") { text(method) }.run { Work(Lane.entries[get().toInt()], long) }

    fun saveSeen(last: Long, now: Long) = Core.ask("pair_phone_save_seen") { i64(last); i64(now) }.flag()
    fun clearUpload(modified: Long, now: Long) = Core.ask("pair_phone_clear_upload") { i64(modified); i64(now) }.flag()

    class Sockets(val port: Int, val maximum: Int, val hello: Int, val live: Int, val forget: Long,
                  val delete: String, val initial: Long)
    fun sockets(port: Int) = Core.ask("pair_phone_sockets") { u32(port) }
        .run { Sockets(int, int, int, int, long, text(), long) }

    fun again(previous: Long, joined: Boolean, forgetOnly: Boolean, attempt: Int) = Core.ask("pair_phone_again") {
        i64(previous)
        flag(joined)
        flag(forgetOnly)
        u32(attempt)
    }.optional { long }

    class Signal(val accepted: Boolean, val gone: Boolean, val forget: Boolean)
    fun signal(message: String, forget: Boolean) = Core.ask("pair_phone_signal") {
        text(message)
        flag(forget)
    }.optional { Signal(flag(), flag(), flag()) }
}
