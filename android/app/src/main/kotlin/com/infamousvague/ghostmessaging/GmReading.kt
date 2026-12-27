package com.infamousvague.ghostmessaging

import org.json.JSONObject
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException
import java.util.concurrent.atomic.AtomicLong

// How Google Messages is read whole (GmWeb.sync), apart from Android and from the helper that is asked: when a reading
// runs, what it asks and tells of, and what is written of a message told of again.

/**
 * The readings of Google Messages whole ([read], false where it broke off), one at a time. One is asked for at each step of
 * the connection's coming up, a moment apart, and four went at once, each writing and telling of everything. One asked for
 * while another goes is made once that has ended, one however often it was asked for, and none where the other has had no
 * answer yet, and so will read all that it would. One that breaks off does for its own asking alone: each of the others
 * makes one in its turn, as each did, until one goes through to the end.
 */
internal class Readings(private val read: () -> Boolean) {
    /** What ends the wait for an answer, to ask again. */
    private class Again : Exception()

    private val asked = AtomicLong()

    /**
     * How many of the askings the reading now does for, or the last that did not break off: those that came before its first
     * answer was asked.
     */
    private var covered = 0L
    private lateinit var reading: GoogleCore.Reading
    @Volatile private var waitedOn: CompletableFuture<*>? = null

    /**
     * Returns once Google Messages has been read whole, and every answer that reading had was asked for after this was; or
     * once a reading made for this asking has broken off.
     */
    fun ask() {
        val mine = asked.incrementAndGet()
        waitedOn?.completeExceptionally(Again())
        synchronized(this) {
            reading = GoogleCore.begin(covered, mine, asked.get()) ?: return
            var complete = false
            try {
                complete = read()
            } finally {
                covered = GoogleCore.finished(reading,complete)
            }
        }
    }

    /**
     * One question of a reading's: [put] asks it and waits, and hands over the future it waits on. It is asked again where
     * a reading is asked for meanwhile: what was asked before the session was up is not answered (GmWeb.ask ends it after a
     * minute), and that asking is what says the session is up.
     */
    fun <T> question(put: ((CompletableFuture<*>) -> Unit) -> T): T {
        while (true) {
            val before = asked.get()
            reading = GoogleCore.question(reading,before)
            try {
                return put { waitedOn = it; if (asked.get() != before) it.completeExceptionally(Again()) }.also { reading.answered = true }
            } catch (e: ExecutionException) { if (e.cause !is Again) throw e }
        }
    }
}

/**
 * One reading: the newest hundred conversations, then the newest thirty messages of the newest twenty-five of them. [ask]
 * asks the helper, [own] gives this phone's own numbers, [conversation] and [message] keep what is read and give the
 * thread the screens are to be told of where it changed anything, and [changed] tells them: once for a conversation, and
 * at the end. False where Google Messages gave no conversations.
 */
internal fun <O> readWhole(
    ask: (op: String, args: Map<String, Any?>) -> JSONObject,
    own: () -> O,
    conversation: (JSONObject, O) -> Long?,
    message: (JSONObject) -> Long?,
    changed: (Long) -> Unit,
): Boolean {
    val plan = GoogleCore.plan()
    val list = ask("conversations", mapOf("count" to plan.conversations)).optJSONArray("items") ?: return false
    val ours by lazy(own)
    val renamed = (0 until list.length()).map { conversation(list.getJSONObject(it), ours) }
    for (i in 0 until minOf(list.length(), plan.newest)) {
        val conv = list.getJSONObject(i).getString("id")
        val ms = ask("messages", mapOf("conv" to conv, "count" to plan.messages)).optJSONArray("items") ?: continue
        val news = ArrayList<Long>().apply { renamed[i]?.let(::add) }
        // What was kept is told of where the reading breaks off too.
        try { for (j in 0 until ms.length()) message(ms.getJSONObject(j))?.let(news::add) } finally { GoogleCore.changed(news).forEach(changed) }
    }
    changed(-1)
    return true
}

/** What a message told of was to the bridge's table: one it did not have, one that is not as it was, or one it has as it is. */
enum class Told { NEW, CHANGED, SAME }

/** A message as the bridge's table has it, as far as Google Messages telling of it again can change it. */
internal data class KeptMessage(val status: String?, val media: String?, val reactions: String?, val read: Boolean, val text: String?)

/**
 * What is written over a message kept already ([have]) as it is told of again, by column: its status and its reactions as
 * they are now, its pictures where it has any, that it is read once it is, and its words where it has some. Nothing where
 * it has all of them as they are.
 */
internal fun toldAgain(have: KeptMessage, status: String, media: String?, reactions: String?, read: Boolean, text: String): Map<String, Any?> {
    val update = GoogleCore.told(have, KeptMessage(status,media,reactions,read,text)) ?: return emptyMap()
    return buildMap {
        put("status",update.status)
        put("reactions",update.reactions)
        put("media",update.media)
        put("read",if (update.read) 1 else 0)
        put("text",update.text)
    }
}
