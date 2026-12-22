package com.infamousvague.ghostmessaging

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit.SECONDS
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/**
 * Google Messages read whole, by the phone's own connection to it ([Readings], [readWhole], [toldAgain]): how many
 * readings go at once as the connection comes up, and what one that finds nothing new writes and tells of. The numbers
 * are printed as `PERF|<finding>|<what>|<number>|<unit>` (performance audit 6, android2).
 */
class GmReadingTest {
    private fun perf(what: String, number: Int, unit: String) = println("PERF|android2|$what|$number|$unit")

    // --- Google Messages, and the bridge's table ----------------------------------------------------------------------

    /** What Google Messages holds: a hundred conversations of thirty messages. */
    private val google = (1..100).associate { c -> "c$c" to (1..30).map { message("c$c", it) }.toMutableList() }.toMutableMap()

    private fun message(conv: String, n: Int) = JSONObject().put("id", "$conv-$n").put("conv", conv).put("status", "OUTGOING_DELIVERED").put("text", "message $n")

    /** What the helper is asked, in order: `conversations`, or a conversation's id for its messages. */
    private val asked = ArrayList<String>()

    private fun ask(op: String, args: Map<String, Any?>): JSONObject {
        asked += if (op == "conversations") op else "${args["conv"]}"
        val items = if (op == "conversations") google.keys.take(args["count"] as Int).map { JSONObject().put("id", it) } else google[args["conv"]]!!.takeLast(args["count"] as Int)
        return JSONObject().put("items", JSONArray(items))
    }

    private var ownAsked = 0
    private fun own(): Set<String> { ownAsked++; return setOf("+15550000000") }

    /** The bridge's messages by Google Messages' own id, kept as GmBridge.Db.keepWebMessage keeps them. */
    private val table = LinkedHashMap<String, KeptMessage>()
    private var writes = 0
    private val told = ArrayList<Long>()

    private fun threadOf(conv: String) = conv.drop(1).toLong()

    private fun over(have: KeptMessage?, m: JSONObject) =
        toldAgain(have, m.getString("status"), m.optString("media").ifEmpty { null }, m.optString("reactions").ifEmpty { null }, m.optBoolean("read"), m.getString("text"))

    /** [m] kept: the thread to tell of, where anything was written. */
    private fun keep(m: JSONObject): Long? {
        val id = m.getString("id")
        val have = table[id]
        val columns = if (have == null) mapOf("status" to m.getString("status"), "text" to m.getString("text")) else over(have, m)
        if (columns.isEmpty()) return null
        writes++
        table[id] = (have ?: KeptMessage(null, null, null, false, null)).written(columns)
        return threadOf(m.getString("conv"))
    }

    private fun KeptMessage.written(columns: Map<String, Any?>) = KeptMessage(
        status = if ("status" in columns) columns["status"] as String? else status,
        media = if ("media" in columns) columns["media"] as String? else media,
        reactions = if ("reactions" in columns) columns["reactions"] as String? else reactions,
        read = if ("read" in columns) columns["read"] == 1 else read,
        text = if ("text" in columns) columns["text"] as String? else text,
    )

    /** Reads Google Messages whole, counted from nothing. */
    private fun read(): Boolean {
        asked.clear(); told.clear(); writes = 0; ownAsked = 0
        return readWhole(ask = ::ask, own = ::own, conversation = { _, _ -> null }, message = ::keep, changed = { told += it })
    }

    // --- one reading --------------------------------------------------------------------------------------------------

    @Test
    fun aReadingThatFindsNothingNew() {
        assertTrue(read())
        assertEquals("a first reading keeps the newest thirty of the newest twenty-five", 750, table.size)
        val before = table.toMap()
        assertTrue(read())
        assertEquals("the same is asked for each time", listOf("conversations") + (1..25).map { "c$it" }, asked)
        assertEquals(before, table.toMap())
        assertEquals("the screens are told at the end, always", -1L, told.last())
        perf("writes to the database for 750 messages that are as they were kept, one reading", writes, "writes")
        perf("times the screens and paired computers are told that something changed, by one reading that finds nothing new", told.size, "events")
        perf("times Android is asked for this phone's own numbers in one reading", ownAsked, "questions")
    }

    @Test
    fun whateverChangedIsWrittenAndTold() {
        read()
        val changes = mapOf<String, JSONObject.() -> Unit>(
            "c1" to { put("status", "OUTGOING_DISPLAYED") },
            "c2" to { put("reactions", "\u2764\ufe0f") },
            "c3" to { put("media", "[{\"id\":1000000000001}]") },
            "c4" to { put("text", "message 30, edited") },
            "c5" to { put("read", true) },
        )
        for ((conv, change) in changes) google[conv]!!.last().change()
        read()
        assertEquals("OUTGOING_DISPLAYED", table["c1-30"]!!.status)
        assertEquals("\u2764\ufe0f", table["c2-30"]!!.reactions)
        assertEquals("[{\"id\":1000000000001}]", table["c3-30"]!!.media)
        assertEquals("message 30, edited", table["c4-30"]!!.text)
        assertTrue(table["c5-30"]!!.read)
        assertTrue("each one's chat is told of", told.containsAll(listOf(1L, 2L, 3L, 4L, 5L, -1L)))
        // The reaction taken away again.
        google["c2"]!!.last().remove("reactions")
        read()
        assertEquals(null, table["c2-30"]!!.reactions)
        assertTrue(2L in told)
    }

    @Test
    fun noConversationsIsNoReading() {
        val tells = ArrayList<Long>()
        assertFalse(readWhole<Unit>(ask = { _, _ -> JSONObject() }, own = {}, conversation = { _, _ -> null }, message = { null }, changed = { tells += it }))
        assertEquals(emptyList<Long>(), tells)
    }

    @Test
    fun oneThatBreaksOffHasToldOfWhatItKept() {
        google["c2"]!![3].remove("text")   // cannot be read: the reading ends there
        try { read(); throw AssertionError("it went on") } catch (_: org.json.JSONException) {}
        assertEquals("what was kept until then", 33, table.size)
        assertEquals(setOf(1L, 2L), told.toSet())
    }

    // --- when readings run --------------------------------------------------------------------------------------------

    /** Whether [t] waits: for the gate a reading is held at, or for a reading that is going. */
    private fun waits(t: Thread) = t.state == Thread.State.WAITING || t.state == Thread.State.BLOCKED

    @Test
    fun readingsAsTheConnectionComesUp() {
        Readings {}.ask()   // its classes loaded, so nothing below waits for that
        val going = AtomicInteger(); val most = AtomicInteger(); val runs = AtomicInteger()
        val gate = CountDownLatch(1)
        val readings = Readings {
            runs.incrementAndGet()
            most.accumulateAndGet(going.incrementAndGet(), ::maxOf)
            gate.await()
            going.decrementAndGet()
        }
        // The helper says ready, connected, then active and connected again, a moment apart (native/bridges/gmessages).
        val told = (1..4).map { thread { readings.ask() } }
        for (t in told) while (!waits(t)) Thread.sleep(1)
        gate.countDown()
        for (t in told) { t.join(10_000); assertFalse("each is answered", t.isAlive) }
        perf("whole readings going at once as the connection comes up (the helper says so 4 times)", most.get(), "readings")
        perf("whole readings made as the connection comes up (the helper says so 4 times)", runs.get(), "readings")
    }

    @Test
    fun oneAskedForDuringAReadingIsMadeAfterIt() {
        // What had already gone by when the reading passed it is read by the next.
        val begun = AtomicInteger(); val news = AtomicInteger(); val seen = AtomicInteger(-1)
        val first = CountDownLatch(1); val gate = CountDownLatch(1)
        val readings = Readings {
            val now = news.get()
            if (begun.incrementAndGet() == 1) { first.countDown(); gate.await() }
            seen.accumulateAndGet(now, ::maxOf)
        }
        val one = thread { readings.ask() }
        assertTrue(first.await(10, SECONDS))
        news.set(1)
        val two = thread { readings.ask() }
        while (!waits(two) && two.isAlive) Thread.sleep(1)
        gate.countDown()
        one.join(10_000); two.join(10_000)
        assertEquals("what came during the first reading was read", 1, seen.get())
        assertEquals(2, begun.get())
    }

    @Test
    fun aReadingAskedForBeforeTheSessionIsUpDoesNotKeepTheChatsWaiting() {
        // The helper never answers what it is asked before Google Messages' session is up ("active"): such a question
        // ends after a minute. The chats are there as soon as it is up, all the same.
        val up = AtomicInteger(0)
        val unanswered = ConcurrentHashMap.newKeySet<CompletableFuture<*>>()
        val whole = CountDownLatch(1)
        lateinit var readings: Readings
        readings = Readings {
            try {
                readings.question { hand ->
                    val answer = CompletableFuture<String>()
                    hand(answer)
                    if (up.get() == 1) answer.complete("a hundred conversations") else unanswered += answer
                    answer.get(60, SECONDS)
                }
                whole.countDown()
            } catch (_: Exception) {}
        }
        val ready = thread { readings.ask() }
        while (unanswered.isEmpty()) Thread.sleep(1)
        up.set(1)
        val active = thread { readings.ask() }
        assertTrue("read as the session came up, not a minute later", whole.await(10, SECONDS))
        for (a in unanswered) a.cancel(false)
        ready.join(10_000); active.join(10_000)
        assertFalse(ready.isAlive || active.isAlive)
    }
}
