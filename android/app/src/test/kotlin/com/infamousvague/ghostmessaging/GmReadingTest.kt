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
import java.util.concurrent.ExecutionException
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

    private fun over(have: KeptMessage, m: JSONObject) =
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

    /** Conversations that are not kept as Google Messages has them now: a name that changed, one never seen. */
    private val renamed = HashSet<String>()

    /** Reads Google Messages whole, counted from nothing. */
    private fun read(): Boolean {
        asked.clear(); told.clear(); writes = 0; ownAsked = 0
        return readWhole(ask = ::ask, own = ::own, conversation = { c, _ -> c.getString("id").let { id -> threadOf(id).takeIf { renamed.remove(id) } } }, message = ::keep, changed = { told += it })
    }

    // --- one reading --------------------------------------------------------------------------------------------------

    @Test
    fun pageSizesAndTimersFollowTheCoreWithAndWithoutARefresh() {
        assertEquals(GoogleCore.Plan(100, null, 30, 25, 0, 1000), GoogleCore.plan())
        assertEquals(GoogleCore.Plan(100, 100, 30, 25, 15000, 4000), GoogleCore.plan(restarts = 2, paired = true))
        assertEquals(GoogleCore.Plan(100, 100, 30, 25, 0, 60000), GoogleCore.plan(restarts = 7, polls = 8, paired = true))
    }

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
        assertEquals("nothing is written over what is the same", 0, writes)
        assertEquals("told at the end, and of no chat", listOf(-1L), told)
        assertEquals(1, ownAsked)
    }

    @Test
    fun aFirstReadingTellsOfEachChatOnce() {
        read()
        assertEquals("each as its messages are kept, not at the end alone", (1L..25L) + listOf(-1L), told)
        assertEquals(750, writes)
    }

    @Test
    fun aChatWhoseNameChangedIsToldOf() {
        read()
        renamed += listOf("c3", "c60")
        read()
        assertEquals("the one whose messages are read with them, one further down with everything", listOf(3L, -1L), told)
        assertEquals(0, writes)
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
        assertEquals("each is written once", 5, writes)
        assertEquals("and its chat told of once", listOf(1L, 2L, 3L, 4L, 5L, -1L), told)
        // The reaction taken away again.
        google["c2"]!!.last().remove("reactions")
        read()
        assertEquals(null, table["c2-30"]!!.reactions)
        assertEquals(1, writes)
        assertEquals(listOf(2L, -1L), told)
    }

    @Test
    fun whatIsWrittenLeavesAMessageAsWritingAllOfItDid() {
        // All that was written over a message each time it was told of again, whether or not it was the same.
        fun all(status: String, media: String?, reactions: String?, read: Boolean, text: String): Map<String, Any?> = buildMap {
            put("status", status); put("reactions", reactions)
            if (media != null) put("media", media)
            if (read) put("read", 1)
            if (text.isNotBlank()) put("text", text)
        }
        val by = java.util.Random(6)
        fun <T> one(vararg of: T): T = of[by.nextInt(of.size)]
        var same = 0
        repeat(20_000) {
            val have = KeptMessage(one(null, "", "SENT", "DELIVERED"), one(null, "[]", "[1]"), one(null, "", "\u2764\ufe0f"), one(true, false), one("", "hello", "hello, edited"))
            val status = one("", "SENT", "DELIVERED"); val media = one(null, "[]", "[1]"); val reactions = one(null, "\u2764\ufe0f"); val read = one(true, false); val text = one("", " ", "hello", "hello, edited")
            val before = all(status, media, reactions, read, text)
            val now = toldAgain(have, status, media, reactions, read, text)
            assertEquals("$have told of again as $before", have.written(before), have.written(now))
            assertEquals("written where it differs, and only there", have.written(before) != have, now.isNotEmpty())
            if (now.isEmpty()) same++
        }
        assertTrue("some were the same, and most were not", same in 200..10_000)
    }

    @Test
    fun noConversationsIsNoReading() {
        val tells = ArrayList<Long>()
        assertFalse(readWhole(ask = { _, _ -> JSONObject() }, own = ::own, conversation = { _, _ -> null }, message = { null }, changed = { tells += it }))
        assertEquals(0, ownAsked)
        assertEquals(emptyList<Long>(), tells)
    }

    @Test
    fun oneThatBreaksOffHasToldOfWhatItKept() {
        google["c2"]!![3].remove("text")   // cannot be read: the reading ends there
        try { read(); throw AssertionError("it went on") } catch (_: org.json.JSONException) {}
        assertEquals("what was kept until then", 33, table.size)
        assertEquals(listOf(1L, 2L), told)
    }

    // --- when readings run --------------------------------------------------------------------------------------------

    /** Whether [t] waits: for the gate a reading is held at, or for a reading that is going. */
    private fun waits(t: Thread) = t.state == Thread.State.WAITING || t.state == Thread.State.BLOCKED

    @Test
    fun readingsAsTheConnectionComesUp() {
        Readings { true }.ask()   // its classes loaded, so nothing below waits for that
        val going = AtomicInteger(); val most = AtomicInteger(); val runs = AtomicInteger()
        val gate = CountDownLatch(1)
        val readings = Readings {
            runs.incrementAndGet()
            most.accumulateAndGet(going.incrementAndGet(), ::maxOf)
            gate.await()
            going.decrementAndGet()
            true
        }
        // The helper says ready, connected, then active and connected again, a moment apart (native/bridges/gmessages).
        val told = (1..4).map { thread { readings.ask() }.also { t -> while (!waits(t)) Thread.sleep(1) } }
        gate.countDown()
        for (t in told) { t.join(10_000); assertFalse("each is answered", t.isAlive) }
        perf("whole readings going at once as the connection comes up (the helper says so 4 times)", most.get(), "readings")
        perf("whole readings made as the connection comes up (the helper says so 4 times)", runs.get(), "readings")
        assertEquals("one at a time", 1, most.get())
        assertTrue("and at most one more after it", runs.get() <= 2)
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
            true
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
        var runs = 0
        lateinit var readings: Readings
        readings = Readings {
            runs++
            try {
                readings.question { hand ->
                    val answer = CompletableFuture<String>()
                    hand(answer)
                    if (up.get() == 1) answer.complete("a hundred conversations") else unanswered += answer
                    answer.get(60, SECONDS)
                }
                whole.countDown()
                true
            } catch (_: Exception) { false }
        }
        val ready = thread { readings.ask() }
        while (unanswered.isEmpty()) Thread.sleep(1)
        up.set(1)
        val active = thread { readings.ask() }
        assertTrue("read as the session came up, not a minute later", whole.await(10, SECONDS))
        for (a in unanswered) a.cancel(false)
        ready.join(10_000); active.join(10_000)
        assertFalse(ready.isAlive || active.isAlive)
        assertEquals("nothing had been read before, so that reading does for both", 1, runs)
    }

    @Test
    fun whatAReadingWasToldBeforeItWasAskedForAgainIsReadAgain() {
        val news = AtomicInteger()
        val found = ArrayList<Int>()
        val held = CountDownLatch(1)
        lateinit var readings: Readings
        readings = Readings {
            val list = readings.question { hand -> CompletableFuture.completedFuture(news.get()).also(hand).get() }
            // Its next question is not answered the first time.
            readings.question { hand -> CompletableFuture<Unit>().also { if (held.count == 0L) it.complete(Unit); hand(it); held.countDown() }.get(60, SECONDS) }
            found += list
            true
        }
        val one = thread { readings.ask() }
        assertTrue(held.await(10, SECONDS))
        news.set(1)
        val two = thread { readings.ask() }
        one.join(10_000); two.join(10_000)
        assertEquals("the list was read before the news, and again after it", listOf(0, 1), found)
    }

    @Test
    fun aQuestionThatFailsEndsTheReadingAndNotTheNext() {
        var runs = 0
        lateinit var readings: Readings
        readings = Readings {
            runs++
            try {
                readings.question { hand -> CompletableFuture<Unit>().also { if (runs == 1) it.completeExceptionally(IllegalStateException("the helper stopped")) else it.complete(Unit); hand(it) }.get(60, SECONDS) }
                true
            } catch (e: ExecutionException) { assertEquals("the helper stopped", e.cause?.message); false }
        }
        readings.ask(); readings.ask()
        assertEquals(2, runs)
    }

    /**
     * How many readings are made, and whether one went through to the end that was begun after every asking: one is asked for,
     * [others] more while question [during] of its three waits for an answer, and question [fails] of the first [broken]
     * readings gets none.
     */
    private fun comesUp(others: Int, during: Int, fails: Int, broken: Int): Pair<Int, Boolean> {
        val clock = AtomicInteger(); val lastAsked = AtomicInteger(); val begun = AtomicInteger(); val runs = AtomicInteger()
        val more = ArrayList<Thread>()
        lateinit var readings: Readings
        fun asking() = thread { lastAsked.set(clock.incrementAndGet()); readings.ask() }
        readings = Readings {
            val run = runs.incrementAndGet()
            var first = 0
            try {
                for (q in 1..3) readings.question { hand ->
                    val answer = CompletableFuture<Unit>()
                    if (q == 1) first = clock.incrementAndGet()
                    hand(answer)
                    if (q == during && more.isEmpty()) repeat(others) { more += asking().also { t -> while (t.state != Thread.State.BLOCKED) Thread.sleep(1) } }
                    if (q == fails && run <= broken) answer.completeExceptionally(IllegalStateException("the phone did not answer")) else answer.complete(Unit)
                    answer.get(10, SECONDS)
                }
                begun.set(first)
                true
            } catch (_: ExecutionException) { false }
        }
        asking().join(10_000)
        for (t in more) { t.join(10_000); assertFalse("each is answered", t.isAlive) }
        return runs.get() to (begun.get() > lastAsked.get())
    }

    @Test
    fun aReadingThatBreaksOffDoesForItsOwnAskingAlone() {
        // Each of them read for itself, so that one that broke off left the others to read what it had not.
        for (others in 1..3) for (fails in 1..3) for (during in 1..fails) for (broken in 0..others + 1) {
            val (runs, whole) = comesUp(others, during, fails, broken)
            val which = "$others more asked for during question $during, question $fails failing in the first $broken"
            assertEquals("one goes through to the end where there were more askings than broke off: $which", broken <= others, whole)
            val asBefore = if (broken == 0) (if (during == 1) 1 else 2) else minOf(broken, others) + 1
            assertEquals("each that breaks off is made up for once, and none once one has not: $which", asBefore, runs)
        }
    }
}
