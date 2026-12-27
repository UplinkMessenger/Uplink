package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text
import com.infamousvague.ghostmessaging.Core.list
import com.infamousvague.ghostmessaging.RcsBusiness.chat
import org.json.JSONObject

/** Wire adapter for the Google Messages helper. Android owns SQLite, handles and files. */
internal object GoogleCore {
    enum class Number { DIRECT, GROUP, DESKTOP, MEDIA }
    fun number(kind: Number, id: String, kept: Long? = null) = Core.ask("gm_number") {
        u8(kind.ordinal)
        text(id)
        optional(kept) { i64(it) }
    }.long

    fun thread(r: GmBridge.Read, previous: Long?, known: List<String>): ThreadPlan =
        Core.ask("gm_thread") {
            text(r.conv)
            chat(RcsBusiness.Kept(r.title, r.group, r.addresses))
            texts(known)
            optional(previous) { i64(it) }
        }.run { ThreadPlan(list { text() }, optional { text() }, flag(), long) }
    data class ThreadPlan(val addresses: List<String>, val business: String?, val title: Boolean, val fallback: Long)

    fun notice(lines: List<GmBridge.Heard>, shortcut: String?, fallback: String, key: String, title: String?,
               flagged: Boolean, known: Boolean, redacted: Boolean, posted: Long): GmBridge.Read? =
        Core.ask("gm_notification") {
            list(lines) { m ->
                text(m.text)
                i64(m.time)
                optional(m.sender) { text(it) }
                optional(m.senderAddress) { text(it) }
                flag(m.out)
                optional(m.mime) { text(it) }
                optional(m.uri) { text(it) }
            }
            optional(shortcut) { text(it) }
            text(fallback)
            text(key)
            optional(title) { text(it) }
            flag(flagged)
            flag(known)
            flag(redacted)
            i64(posted)
        }.optional {
            val conversation = text()
            val group = flag()
            val addresses = list { text() }
            val messages = list {
                GmBridge.Heard(text(), long, optional { text() }, optional { text() }, flag(), optional { text() }, optional { text() })
            }
            GmBridge.Read(conversation, title, group, addresses, messages)
        }

    fun direct(addresses: List<String>, chats: List<GmBridge.Conv>): GmBridge.Conv? =
        Core.ask("gm_phone_direct") {
            texts(addresses)
            list(chats) { chat(RcsBusiness.Kept(it.title,it.group,it.addresses)) }
        }.optional { chats[int] }

    enum class Delivery { UNAVAILABLE, HELPER, REPLY, TEXT, COMPOSE }
    fun beside(addresses: List<String>, files: Boolean, helper: Boolean, reply: Boolean) =
        Delivery.entries[Core.ask("gm_beside") {
            texts(addresses)
            flag(false)
            flag(files)
            flag(helper)
            flag(reply)
            flag(false)
        }.get().toInt()]

    data class Plan(val conversations: Int, val messages: Int, val newest: Int, val watch: Int, val restart: Int)

    fun plan(restarts: Int = 0, polls: Int = 0, paired: Boolean = false, connected: Boolean = false) =
        Core.ask("gm_read_plan") {
            flag(true)
            u32(0)
            u32(restarts)
            u32(polls)
            flag(paired)
            flag(connected)
        }.run { Plan(int, int, int, int, int) }

    data class Reading(val previous: Long, val covered: Long, var answered: Boolean)
    private fun Core.Request.reading(r: Reading) {
        i64(r.previous)
        i64(r.covered)
        flag(r.answered)
    }
    fun begin(covered: Long, mine: Long, asked: Long) =
        Core.ask("gm_begin") { i64(covered); i64(mine); i64(asked) }.optional { Reading(long, long, flag()) }
    fun question(r: Reading, asked: Long) =
        Core.ask("gm_question") { reading(r); i64(asked) }.run { Reading(long, long, flag()) }
    fun finished(r: Reading, complete: Boolean) = Core.ask("gm_finished") { reading(r); flag(complete) }.long

    private fun Core.Request.stored(m: KeptMessage) {
        optional(m.status) { text(it) }
        optional(m.media) { text(it) }
        optional(m.reactions) { text(it) }
        flag(m.read)
        optional(m.text) { text(it) }
    }
    fun told(have: KeptMessage, next: KeptMessage): KeptMessage? =
        Core.ask("gm_told_again") { stored(have); stored(next) }.optional {
            KeptMessage(optional { text() }, optional { text() }, optional { text() }, flag(), optional { text() })
        }

    data class Content(val text: String, val state: String, val read: Boolean)
    fun content(m: JSONObject, unread: Boolean?): Content? =
        Core.ask("gm_content") {
            text(m.optString("status"))
            text(m.optString("text"))
            flag((m.optJSONArray("media")?.length() ?: 0) > 0)
            flag(m.optBoolean("me"))
            optional(unread) { flag(it) }
            optional(System.currentTimeMillis() - m.optLong("time")) { i64(it) }
        }.optional { Content(text(), text(), flag()) }

    data class News(val alert: Boolean, val unarchive: Boolean, val changed: Boolean)
    fun news(fresh: Boolean, outgoing: Boolean, read: Boolean, live: Boolean, time: Long, before: Long, readHere: Long, changed: Boolean) =
        Core.ask("gm_news") {
            flag(fresh)
            flag(outgoing)
            flag(read)
            flag(live)
            i64(time)
            i64(before)
            i64(readHere)
            i64(System.currentTimeMillis())
            flag(changed)
        }.run { News(flag(),flag(),flag()) }

    data class Part(val id: Long, val media: String, val adopt: Long?, val localOnly: Boolean, val claim: Boolean)
    fun media(message: String, index: Int, outgoing: Boolean, media: String) =
        Core.ask("gm_media") { text(message); u32(index); flag(outgoing); text(media) }.optional {
            Part(long, text(), optional { long }, flag(), flag())
        }

    fun line(line: String) = Core.ask("gm_line") { text(line); flag(true) }.optional { JSONObject(text()) }
    fun request(id: Long, op: String, args: Map<String,Any?>) =
        checkNotNull(Core.ask("gm_request") { i64(id); text(op); text(JSONObject(args).toString()) }.optional { text() })

    private fun Core.Request.times(values: List<Long>) {
        u32(values.size)
        while (written.size() % 8 != 0) u8(0)
        values.forEach(::i64)
    }

    private fun java.nio.ByteBuffer.countAligned(): Int {
        val count = int
        position((position() + 7) and -8)
        return count
    }

    fun changed(news: List<Long>) = Core.ask("gm_changed") { times(news) }.run {
        List(countAligned()) { long }
    }

    fun claim(sent: List<Long>, now: Long) = Core.ask("gm_claim_sent") {
        times(sent)
        i64(now)
        flag(false)
    }.run { List(countAligned()) { int } to optional { int } }

    private fun Core.Request.copy(row: Store.AndroidCopy) {
        flag(row.out)
        text(row.words)
        i64(row.time)
        flag(row.media)
    }

    fun insertion(row: Store.AndroidCopy, notified: List<Store.AndroidCopy>, web: List<Store.AndroidCopy>) =
        Core.ask("gm_insert_notice") {
            copy(row)
            list(notified) { copy(it) }
            list(web) { copy(it) }
        }.run { flag() to optional { int } }

    fun copies(provider: List<Store.AndroidCopy>, messages: List<Store.AndroidCopy>): List<Int?> =
        Core.ask("gm_android_copies") {
            list(provider) { copy(it) }
            list(messages) { copy(it) }
        }.list { optional { int } }

    fun state(status: String, outgoing: Boolean, time: Long) = Core.ask("gm_content") {
        text(status)
        text("")
        flag(true)
        flag(outgoing)
        flag(false)
        flag(true)
        i64(System.currentTimeMillis() - time)
    }.optional {
        text()
        text()
    }
}
