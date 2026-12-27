package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.bytes
import com.infamousvague.ghostmessaging.Core.flag
import org.json.JSONArray
import org.json.JSONObject
import java.security.SecureRandom
import java.util.Base64

/**
 * One connection from a paired computer, as the phone answers it (docs/app/desktop.md). It knows nothing of sockets:
 * frames come in through [receive] and go out through the function it was given, so the local network and the relay
 * are the same to it, and it runs on the JVM under test (DeskSessionTest) with a made-up phone behind it.
 *
 * A connection goes: the computer's hello in the clear (which pairing, a random number, a throwaway public key),
 * the phone's hello back, and from then sealed frames only ([DeskCrypto.Channel]). The computer's first sealed
 * frame, `ready`, is what shows it holds the pairing's key: nothing is answered before it. Then the computer asks
 * (`req`), the phone answers (`res`), and either may say something happened (`ev`).
 */
class DeskSession(private val host: DeskHost, val via: String, private val out: (ByteArray) -> Unit, private val random: SecureRandom = SecureRandom()) {
    /** The pairing this connection is under: its id once paired, the QR code's while pairing. */
    @Volatile var id: String = ""
        private set

    /** The two are still comparing their codes: nothing is asked or answered until both said they match. */
    @Volatile var pairing = false
        private set

    /** The computer has proved it holds the key. */
    @Volatile var live = false
        private set

    @Volatile var closed = false
        private set

    /** The computer's name, as its `ready` gave it. */
    @Volatile var peerName: String = ""
        private set

    /** Told once when the connection ends, so whatever carried it (a socket) can be let go. */
    @Volatile var onClosed: (() -> Unit)? = null

    private val line = lines.incrementAndGet()
    private val sendLock = Any()
    private var started = false
    private var theirs = false

    /** This is the phone's side of PairStep. Only the service's key store and socket work happen here. */
    private fun step(name: String, write: Core.Request.() -> Unit = {}) {
        if (closed) return
        val reply = turns.turn(name) { u32(line); write() }
        repeat(reply.int) { out(reply.bytes()) }
        val message = if (reply.flag()) JSONObject(String(reply.bytes())) else null
        if (!reply.flag()) {
            if (message?.optString("m") == "cancel") host.event(this, "cancel", JSONObject())
            return close()
        }
        val stable = String(reply.bytes())
        live = reply.flag()
        pairing = reply.flag()
        reply.bytes() // The phone's code is derived from the pending key in the store.
        peerName = String(reply.bytes())
        reply.bytes() // The mode change itself arrives in message.
        val mine = reply.flag()
        val confirmed = reply.flag()
        val save = Save.entries[reply.get().toInt()]
        if (!pairing) id = stable
        when (save) {
            Save.Hold -> {
                val answer = turns.turn("pair_material") { u32(line) }
                if (!answer.flag()) return close()
                host.holdNext(id, answer.bytes())
                step("pair_stored") { flag(true) }
            }
            Save.Promote -> {
                host.rekeyed(id)
                step("pair_stored") { flag(true) }
            }
            Save.Forget -> {
                if (mine) step("pair_stored") { flag(true) } else host.event(this, "unpaired", JSONObject())
                return
            }
            Save.Link -> return close()
            Save.None, Save.Paired -> Unit
        }
        if (confirmed && !theirs) {
            theirs = true
            host.event(this, "confirmed", JSONObject())
        }
        if (message == null || closed) return
        when (message.optString("t")) {
            "ready" -> host.event(this, "ready", message)
            "ev" -> host.event(this, message.getString("m"), message.optJSONObject("a") ?: JSONObject())
            "req" -> {
                val call = message.getLong("id")
                val method = message.getString("m")
                val args = message.optJSONObject("a") ?: JSONObject()
                host.run(method) {
                    var result = "null"
                    var error: String? = null
                    try {
                        val value = toJson(host.call(this, method, args))
                        result = if (value is String) JSONObject.quote(value) else value.toString()
                    } catch (e: Exception) {
                        error = e.message ?: e.toString()
                    }
                    synchronized(sendLock) {
                        try {
                            step("pair_answer") {
                                i64(call)
                                text(result)
                                flag(error != null)
                                error?.let { text(it) }
                            }
                        } catch (_: Exception) { close() }
                    }
                }
            }
        }
    }

    private enum class Save { None, Paired, Hold, Promote, Link, Forget }

    /** A first frame identifies a record to ask for. The core still has to prove the key. */
    fun receive(frame: ByteArray) {
        synchronized(sendLock) {
            if (closed) return
            try {
                if (started) {
                    step("pair_frame") { bytes(frame) }
                    return
                }
                started = true
                if (frame.isEmpty() || frame[0] != DeskCrypto.HELLO || frame.size > DeskCrypto.MAX_FRAME) return close()
                val hello = JSONObject(String(frame, 1, frame.size - 1, Charsets.UTF_8))
                id = hello.optString("id")
                pairing = hello.optBoolean("pair")
                val valid = hello.optInt("v") == 1 && id.isNotEmpty()
                val pending = if (valid && pairing) host.pending(id) else null
                val key = if (valid && !pairing) host.pairKey(id) else pending?.key
                val under = if (valid && !pairing) host.linkKey(id, if (hello.has("g")) hello.optString("g") else null) else null
                val mode = host.mode(this)
                step("pair_admit") {
                    flag(via == "local")
                    text(host.name)
                    text(host.app)
                    text(mode)
                    bytes(frame)
                    for (value in listOf(key, under, pending?.phonePublic)) {
                        flag(value != null)
                        if (value != null) bytes(value)
                    }
                }
            } catch (_: Exception) { close() }
        }
    }

    /** The phone has durably kept the pairing. */
    fun paired(newId: String) {
        synchronized(sendLock) { step("pair_kept") { text(newId) } }
    }

    fun event(name: String, args: JSONObject? = null) {
        synchronized(sendLock) {
            if (!live || closed) return
            try {
                if (name == "confirmed") step("pair_confirm")
                else step("pair_event") {
                    text(name)
                    flag(args != null)
                    if (args != null) text(args.toString())
                }
            } catch (_: Exception) { close() }
        }
    }

    fun close() {
        synchronized(this) {
            if (closed) return
            closed = true
            live = false
        }
        turns.turn("pair_close") { u32(line) }
        host.closed(this)
        try { onClosed?.invoke() } catch (_: Exception) {}
    }

    companion object {
        private val lines = java.util.concurrent.atomic.AtomicInteger()
        private val turns by lazy { DeskTurns(System::currentTimeMillis) }
        /** What a call answered, as JSON: maps and lists as they are, bytes as base64. */
        fun toJson(value: Any?): Any = when (value) {
            null -> JSONObject.NULL
            is Map<*, *> -> JSONObject().also { o -> for ((k, v) in value) o.put(k.toString(), toJson(v)) }
            is Iterable<*> -> JSONArray().also { a -> for (v in value) a.put(toJson(v)) }
            is ByteArray -> Base64.getEncoder().encodeToString(value)
            is Array<*> -> JSONArray().also { a -> for (v in value) a.put(toJson(v)) }
            else -> value
        }
    }
}

/**
 * The keys a paired computer's connections are made under (D7, Matt, 2026-12-06, of "Keys heal after a device is
 * broken into"): the pairing's own [key] (what its id, relay channel and code come from), the [link] key connections
 * are made under since the two first changed it, and the [next] one, made in a connection and kept here before the
 * computer said it kept it too. A copy of the pairing taken before a connection stops opening anything after it.
 */
class DeskLinks(val key: ByteArray, var link: ByteArray? = null, var next: ByteArray? = null) {
    /**
     * The key for a hello naming the link key [gen] (DeskCrypto.gen): the one now, or the next one, which then becomes
     * the one now (the computer kept it, and the connection ended before it said so). A hello naming none (a computer
     * from before) gets the pairing's own key only while the two have never changed it, so a copy of the pairing
     * can't pass for an old computer. Null for anything else.
     */
    fun forHello(gen: String?): ByteArray? {
        val now = link
        if (gen == null) return if (now == null) key else null
        if (DeskCrypto.gen(now ?: key) == gen) return now ?: key
        val n = next ?: return null
        if (DeskCrypto.gen(n) != gen) return null
        link = n
        next = null
        return n
    }

    /** The computer said it kept the next key: the one now. True where that changed anything. */
    fun rekeyed(): Boolean {
        val n = next ?: return false
        link = n
        next = null
        return true
    }
}

/** A pairing in progress, as a session needs it: the key both sides will keep, and the phone's public half of it. */
class DeskPending(val key: ByteArray, val phonePublic: ByteArray)

/** What a session needs of the phone around it (Desk.kt on a phone; a made-up one under test). */
interface DeskHost {
    /** The phone's name, as the computer shows it, and the app's version. */
    val name: String
    val app: String

    /** The key of the paired computer [id] names, or null: unpaired, or never paired. */
    fun pairKey(id: String): ByteArray?

    /**
     * The key a connection to the paired computer [id] is made under (D7): the link key whose short name is [gen]
     * (DeskCrypto.gen), the one now or the next one held, taking that one on; with no [gen] (a computer from before),
     * the pairing's own key, only while the two have never changed it. Null for anything else.
     */
    fun linkKey(id: String, gen: String?): ByteArray? = pairKey(id)?.takeIf { gen == null || DeskCrypto.gen(it) == gen }

    /** Keeps [next], the key the next connection to [id] is made under, beside the one now. */
    fun holdNext(id: String, next: ByteArray) {}

    /** The computer kept the next key: it is the one now, and the one before is let go. */
    fun rekeyed(id: String) {}

    /** The pairing in progress the QR code's [pairingId] names, or null. */
    fun pending(pairingId: String): DeskPending?

    /** How [session]'s pairing connects: both, local, relay. */
    fun mode(session: DeskSession): String

    /** Does what the computer asked; an exception's message is the computer's to show. */
    fun call(session: DeskSession, method: String, args: JSONObject): Any?

    /** `ready` (the computer proved itself), or what the computer said: confirmed, cancel, unpaired, mode. */
    fun event(session: DeskSession, name: String, args: JSONObject)

    /** Runs [work] off the thread frames arrive on, so a long read does not hold the next frame. */
    fun run(method: String, work: () -> Unit)

    /** The session has ended, however it ended: it is to be forgotten. */
    fun closed(session: DeskSession)
}

/** What the phone does for a computer: what the screen's own channel asks of Android (MainActivity), a part of it. */
interface DeskPhone {
    fun conversations(): List<Map<String, Any?>>

    /** A lot of conversations, the newest first: `items`, and `next`, the row the next lot starts at (Store). */
    fun conversationsPage(limit: Int, offset: Int, pinned: Boolean, archived: Boolean): Map<String, Any?>
    fun conversation(thread: Long): Map<String, Any?>?
    fun archivedCount(): Int
    fun messages(thread: Long, limit: Int): List<Map<String, Any?>>
    fun people(thread: Long): List<Map<String, Any?>>
    fun threadFor(addresses: List<String>): Long
    fun searchContacts(query: String): List<Map<String, Any?>>
    fun contact(address: String): Map<String, Any?>
    fun photo(uri: String): ByteArray?
    fun part(id: Long): ByteArray?
    fun send(addresses: List<String>, body: String, thread: Long?): Long
    fun sendGmGroup(thread: Long, conv: String, body: String): Long
    fun markRead(thread: Long)
    fun setFlag(name: String, thread: Long, on: Boolean)

    /** Gives a conversation a name on this phone, or takes it away with an empty one (Store.setThreadName). */
    fun setName(thread: Long, name: String)
    fun archive(thread: Long, archived: Boolean)
    fun draft(thread: Long): String?
    fun setDraft(thread: Long, text: String)
    fun e2e(address: String): Map<String, Any?>

    /** The conversation a text the computer named [key] went to, if it was already sent; and remembering one. */
    fun sent(key: String): Long?
    fun remember(key: String, thread: Long)

    // What a computer may also do since the phone's screens became the computer's: what those screens do on the phone.
    fun deleteMessage(kind: String, id: Long)
    fun voice(what: Map<String, Any?>): Any?
    fun rcs(what: Map<String, Any?>): Any?
    fun signins(what: Map<String, Any?>): Any?
    fun telegram(what: Map<String, Any?>): Any?
    fun deleteThreads(threads: List<Long>): Int
    fun editMessage(kind: String, id: Long, body: String)

    /** A picture message that did not go, sent again with its own pictures ([body]: other words for it). */
    fun resendMms(id: Long, body: String?): Long
    fun setBlocked(address: String, blocked: Boolean)
    fun blockedNumbers(): List<Map<String, Any?>>
    fun e2eOffer(address: String): Map<String, Any?>
    fun e2eOff(address: String)
    fun e2eVerify(address: String, verified: Boolean)
    fun e2ePlainSeen(address: String)
    fun e2eList(): List<Map<String, Any?>>
    fun mmsStatus(): Map<String, Any?>

    /** How long a voice message may run on this phone's carrier: `seconds`, and `bytes`. */
    fun voiceLimit(): Map<String, Any?>

    /** Pictures the computer handed over, sent as the phone sends its own: made to fit, with [body] beside them. */
    fun sendPictures(addresses: List<String>, body: String, files: List<DeskFile>): Long

    /** A recording made on the computer, sent as a voice message (Voice.kt's kind: AAC in an `.m4a`). */
    fun sendVoice(addresses: List<String>, sound: DeskFile): Long

    /** One of the app's stickers, which the computer has too: its picture under its travelling [name]. */
    fun sendSticker(addresses: List<String>, name: String, picture: ByteArray): Long

    /** This phone's own number, as its screens show it; null where Android does not say and none was typed. */
    fun ownNumber(): String?

    /**
     * Settings › Me's number, done by the phone for the computer (Matt, 2026-11-14: "on desktop the phone number reads
     * as unknown and is not proxying the verification process"): [what] is one of the app's `{"dir": …}` asks, which
     * Dart answers (lib/me/me.dart, Me.forComputer). The code is texted to the phone and checked as the phone's.
     */
    fun me(what: Map<String, Any?>): Any?

    /** Friends by username: listed, looked up, asked, answered, removed (lib/friends/buddies.dart forComputer). */
    fun buddies(what: Map<String, Any?>): Any?

    /** The identity, friends by username and conversations with them, for the computer's own network (handover.dart). */
    fun handover(what: Map<String, Any?>): Any?

    /**
     * Translation done by the phone for the computer (Translate.kt; Matt, 2026-11-17: "add a translate plugin which
     * can automatically translate texts when detected from another language"): [what] has `op` ("text", "languages",
     * "model") and that request's own values. Null from a phone that has none.
     */
    fun translate(what: Map<String, Any?>): Any? = null
}

/** Something a computer handed over to be sent: its name, its kind, and what is in it. */
class DeskFile(val name: String, val type: String, val bytes: ByteArray)

/**
 * The computer's requests, by name, onto [DeskPhone]. What is not here the computer cannot do. At first it read, sent
 * text, marked read, pinned, muted, archived and kept a draft, and no more. Since 2026-11-14 the computer's screens
 * are the phone's own (Matt: "Unify the UI experience … the desktop app should get all featues its missing from
 * mobile"), so it also does what those screens do: deletes and edits, sends a picture message again, blocks, turns
 * encryption on and off with someone, and sends pictures, a voice recording and stickers, which it hands over in
 * pieces ([put]) since a frame holds less than a megabyte. It still cannot read or change the phone's own settings,
 * its other paired computers, or its encryption key. [CAPS] says what this phone does, so a computer asks first
 * and offers only that.
 */
class DeskCalls(private val phone: DeskPhone, private val now: () -> Long = System::currentTimeMillis) {

    // Android also answers a paired computer when Flutter is not running.
    private val core = DeskTurns(now)
    private val sends = Any()
    private val reading = Any()

    fun call(method: String, a: JSONObject, owner: String = ""): Any? = when (method) {
        "send", "sendGmGroup", "sendPictures", "sendVoice", "sendSticker" -> synchronized(sends) {
            val key = a.getString("key")
            val work = core.plan(owner, method, a, phone.sent(key))
            if (work.has("r")) return@synchronized mapOf("thread" to work.getJSONObject("r").getLong("thread"), "again" to true)
            check(!work.has("wait"))
            try {
                val thread = send(owner, work.getString("method"), work.getJSONObject("args"))
                phone.remember(key, thread)
                mapOf("thread" to thread)
            } finally {
                core.turn("pair_sent") { text(key) }
            }
        }
        "part" -> synchronized(reading) {
            val work = core.plan(owner, method, a)
            val result = work.optJSONObject("r") ?: run {
                val args = work.getJSONObject("args")
                val bytes = phone.part(args.getLong("id")) ?: return@synchronized null
                val value = if (args.optBoolean("jpeg")) HeicPicture.asJpeg(bytes) else bytes
                val answer = core.turn("pair_piece") { text(args.toString()); bytes(value) }
                if (!answer.flag()) return@synchronized null
                JSONObject(String(answer.bytes()))
            }
            mapOf("total" to result.getInt("total"), "data" to Base64.getDecoder().decode(result.getString("data")))
        }
        else -> {
            val work = core.plan(owner, method, a)
            if (work.has("r")) plain(work.opt("r")) else device(work.getString("method"), work.getJSONObject("args"))
        }
    }

    private fun send(owner: String, method: String, a: JSONObject): Long {
        if (method == "sendGmGroup") return phone.sendGmGroup(a.getLong("thread"), a.getString("conv"), a.getString("body"))
        val addresses = strings(a.getJSONArray("addresses"))
        if (method == "send") return phone.send(addresses, a.getString("body"), if (a.has("thread")) a.getLong("thread") else null)
        val list = a.getJSONArray("files")
        val files = (0 until list.length()).map {
            val file = list.getJSONObject(it)
            val answer = core.turn("pair_take") { text(owner); text(file.getString("upload")) }
            require(answer.flag()) { "That was not handed over, or was let go: send it again" }
            DeskFile(file.getString("name"), file.getString("type"), answer.bytes())
        }
        return when (method) {
            "sendPictures" -> phone.sendPictures(addresses, a.optString("body"), files)
            "sendVoice" -> phone.sendVoice(addresses, files.single())
            "sendSticker" -> phone.sendSticker(addresses, files.single().name, files.single().bytes)
            else -> error("Unknown send")
        }
    }

    private fun device(method: String, a: JSONObject): Any? = when (method) {
        "conversations" -> phone.conversations()
        // A lot at a time, as the phone's own list reads them: never the whole of a store with thousands at once.
        "conversationsPage" -> phone.conversationsPage(
            limit = a.getInt("limit"),
            offset = a.getInt("offset"),
            pinned = a.optBoolean("pinned"),
            archived = a.optBoolean("archived"),
        )
        "conversation" -> phone.conversation(a.getLong("thread"))
        "archivedCount" -> phone.archivedCount()
        "messages" -> phone.messages(a.getLong("thread"), a.getInt("limit"))
        "people" -> phone.people(a.getLong("thread"))
        "threadFor" -> phone.threadFor(strings(a.getJSONArray("addresses")))
        "searchContacts" -> phone.searchContacts(a.optString("query"))
        "contact" -> phone.contact(a.getString("address"))
        "photo" -> phone.photo(a.getString("uri"))?.takeIf { it.size <= PIECE }
        "markRead" -> { phone.markRead(a.getLong("thread")); null }
        "threadFlag" -> {
            val name = a.getString("name")
            phone.setFlag(name, a.getLong("thread"), a.optBoolean("on", true)); null
        }
        "threadName" -> { phone.setName(a.getLong("thread"), a.optString("name")); null }
        "archive" -> { phone.archive(a.getLong("thread"), a.optBoolean("archived", true)); null }
        "draft" -> phone.draft(a.getLong("thread"))
        "setDraft" -> { phone.setDraft(a.getLong("thread"), a.optString("text")); null }
        "e2e" -> phone.e2e(a.getString("address"))
        "ownNumber" -> phone.ownNumber()
        "me" -> phone.me(plain(a.getJSONObject("what")))
        // Friends by username, the phone's, added and answered from the computer (lib/friends/buddies.dart): by Dart.
        "buddies" -> phone.buddies(plain(a.getJSONObject("what")))
        // The phone's identity and friends, handed to the computer for friends and circles of its own: by Dart.
        "handover" -> phone.handover(plain(a.getJSONObject("what")))
        // Voice channels, the phone's and the computer's kept in step (lib/voice/channels.dart): answered by Dart.
        "voice" -> phone.voice(plain(a.getJSONObject("what")))
        // How RCS stands on the phone, for its computer to say so (GMFB-11, lib/gm/rcs_share.dart): answered by Dart.
        "rcs" -> phone.rcs(plain(a.optJSONObject("what") ?: org.json.JSONObject()))
        // The networks' sign-ins the phone holds, for a computer that can't read the account's (lib/inbox/curl_sync.dart).
        "signins" -> phone.signins(plain(a.optJSONObject("what") ?: org.json.JSONObject()))
        // The phone's Telegram signs its computer in (lib/inbox/telegram.dart): answered by Dart.
        "telegram" -> phone.telegram(plain(a.getJSONObject("what")))
        // A text in another language, translated on the phone for the computer (Translate.kt).
        "translate" -> phone.translate(plain(a.getJSONObject("what")))
        "deleteMessage" -> { phone.deleteMessage(a.getString("kind"), a.getLong("id")); null }
        "deleteThreads" -> phone.deleteThreads(longs(a.getJSONArray("threads")))
        "editMessage" -> { phone.editMessage(a.getString("kind"), a.getLong("id"), a.optString("body")); null }
        "resendMms" -> phone.resendMms(a.getLong("id"), if (a.isNull("body")) null else a.optString("body"))
        "setBlocked" -> { phone.setBlocked(a.getString("address"), a.optBoolean("blocked", true)); null }
        "blockedNumbers" -> phone.blockedNumbers()
        "e2eOffer" -> phone.e2eOffer(a.getString("address"))
        "e2eOff" -> { phone.e2eOff(a.getString("address")); null }
        "e2eVerify" -> { phone.e2eVerify(a.getString("address"), a.optBoolean("verified", true)); null }
        "e2ePlainSeen" -> { phone.e2ePlainSeen(a.getString("address")); null }
        "e2eList" -> phone.e2eList()
        "mmsStatus" -> phone.mmsStatus()
        "voiceLimit" -> phone.voiceLimit()
        else -> throw IllegalArgumentException("The phone does not do that for a computer")
    }

    private fun longs(a: JSONArray): List<Long> = (0 until a.length()).map { a.getLong(it) }

    /** What the computer sent, as Dart's channel carries it: maps, lists, strings, numbers, true and false. */
    private fun plain(o: Any?): Any? = when (o) {
        is JSONObject -> o.keys().asSequence().associateWith { plain(o.opt(it)) }
        is JSONArray -> (0 until o.length()).map { plain(o.opt(it)) }
        JSONObject.NULL -> null
        else -> o
    }

    @Suppress("UNCHECKED_CAST")
    private fun plain(o: JSONObject): Map<String, Any?> = plain(o as Any?) as Map<String, Any?>

    private fun strings(a: JSONArray): List<String> = (0 until a.length()).map { a.getString(it) }

    companion object {
        /** As much of a picture as one frame carries: its base64 stays well under [DeskCrypto.MAX_FRAME]. */
        const val PIECE = 384 * 1024

        /** The most pictures and videos held while their pieces go over, and their bytes in all. */
        const val PARTS_HELD = 6
        const val PARTS_BYTES = 64L * 1024 * 1024

        /** The most conversations handed over at once. */
        const val LOT = 250

        /** What a computer hands over: the most one may hold, how many at once and in all, and how long unsent. */
        const val MOST_BYTES = 12 * 1024 * 1024
        const val MOST_AT_ONCE = 8
        const val MOST_HELD = 36 * 1024 * 1024
        const val STALE = 5 * 60 * 1000L

        /** As many pictures as the phone's own message takes. */
        const val MOST_PICTURES = 5

        /** What this phone does for a computer beyond the first few: a computer asks (`caps`) and offers these. */
        val CAPS by lazy {
            val core = DeskTurns(System::currentTimeMillis)
            val list = core.plan("", "caps", JSONObject()).getJSONArray("r")
            core.turn("_end") {}
            List(list.length()) { list.getString(it) }
        }
    }
}

/** Each turn uses the same wire layout as the app. No host questions or watches are installed. */
private class DeskTurns(private val now: () -> Long) {
    private val id = SecureRandom().nextInt()

    init { turn("_begin") {} }

    @Synchronized
    fun turn(name: String, write: Core.Request.() -> Unit): java.nio.ByteBuffer = Core.ask(name) {
        u32(id)
        i64(now())
        write()
    }

    fun plan(owner: String, method: String, args: JSONObject, receipt: Long? = null): JSONObject {
        val reply = turn("pair_phone") {
            text(owner)
            text(method)
            text(args.toString())
            flag(receipt != null)
            if (receipt != null) i64(receipt)
        }
        val result = JSONObject(String(reply.bytes()))
        if (result.has("e")) throw IllegalArgumentException(result.getString("e"))
        return result
    }
}
