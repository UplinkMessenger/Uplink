package com.infamousvague.ghostmessaging

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Collections
import java.util.concurrent.Callable
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit.SECONDS

/**
 * What waits behind what among Dart's calls ([Lanes]): how many of another conversation's are answered while the phone's
 * model thinks or a picture goes up, and what has always waited for a send and still does, so that no text is lost, doubled
 * or out of its order. The numbers are printed as `PERF|<finding>|<what>|<number>|<unit>` (performance audit 6, android1).
 */
class LanesTest {
    private val io = Executors.newSingleThreadExecutor()
    private val lanes = Lanes(io)
    private val ioThread = io.submit(Callable { Thread.currentThread() }).get()

    /** What has been done, in the order it was. */
    private val done = Collections.synchronizedList(ArrayList<String>())
    private val held = ArrayList<Held>()

    @After
    fun letAllGo() {
        held.forEach { it.letGo() }
        io.shutdown()
        assertTrue("what was held let the rest go", io.awaitTermination(10, SECONDS))
    }

    /** [method] asked of [thread], begun, and going on until it is let go. */
    private inner class Held(method: String, thread: Long? = null) {
        private val began = CountDownLatch(1)
        private val gate = CountDownLatch(1)
        private val ended = CountDownLatch(1)
        private lateinit var on: Thread
        /** Whether it holds the thread that nearly everything is answered on. */
        val holdsIo get() = on === ioThread

        init {
            held += this
            lanes.run(method, thread) {
                on = Thread.currentThread()
                began.countDown()
                gate.await()
                done += "$method${thread ?: ""}"
                ended.countDown()
            }
            assertTrue("$method began", began.await(10, SECONDS))
        }

        fun letGo() = gate.countDown()
        fun end() { letGo(); assertTrue(ended.await(10, SECONDS)) }
    }

    private fun ask(method: String, thread: Long? = null) = lanes.run(method, thread) { done += "$method${thread ?: ""}" }

    /** Once this returns, all that can be done while [going] goes on has been: what is left waits for it. */
    private fun settle(going: Held) {
        if (going.holdsIo) return
        val through = io.submit {}
        // The thread nearly everything is answered on comes to the end of what was asked of it, or waits for a send there.
        val until = System.nanoTime() + SECONDS.toNanos(10)
        while (!through.isDone && ioThread.stackTrace.none { it.className == CountDownLatch::class.java.name }) {
            assertTrue("it comes through, or waits", System.nanoTime() < until)
            Thread.sleep(1)
        }
    }

    /** Once this returns, everything asked before it has been done. */
    private fun finish() {
        val all = CountDownLatch(1)
        // A send comes after all that was asked before it, and what is asked of its conversation after it.
        lanes.run("send", 0) {}
        lanes.run("messages", 0) { all.countDown() }
        assertTrue("everything asked was done", all.await(10, SECONDS))
    }

    /** Of what is asked for another conversation, as it is opened and read, and to sign, how much is answered while [going] goes on. */
    private fun answeredDuring(going: Held): Int {
        for (method in listOf("messages", "conversation", "draft", "markRead")) ask(method, 9)
        ask("netSign")
        settle(going)
        return done.size.also { going.end(); finish(); done.clear() }
    }

    private fun perf(what: String, number: Int, unit: String) = println("PERF|android1|$what|$number|$unit")

    // --- what is counted ----------------------------------------------------------------------------------------------

    private val sends = listOf("send" to 7L, "sendGmGroup" to 7L, "shareBackground" to 7L, "resendMms" to null, "voiceSend" to null, "sendSticker" to null, "e2eOffer" to null)

    @Test
    fun anotherChatIsAnsweredWhileTheModelThinks() {
        val answered = listOf("summaryStatus", "summaryPrepare", "summarize", "smartReplies").sumOf { answeredDuring(Held(it)) }
        perf("calls for a chat answered while the phone's model is thinking (5 asked during each of the 4 model calls)", answered, "calls")
        assertEquals("nothing but the model waits for the model", 20, answered)
    }

    @Test
    fun anotherChatIsAnsweredWhileASendGoes() {
        val one = answeredDuring(Held("send", 7))
        perf("calls for another chat answered while a picture or a text is being sent (5 asked)", one, "calls")
        assertEquals("another chat does not wait for a send", 5, one)
        // The three that do not say which chat they are in could be in the one that is read, and e2eOffer stays in its place.
        val every = sends.sumOf { (method, thread) -> answeredDuring(Held(method, thread)) }
        perf("calls for another chat answered while something is being sent (5 asked during each of the 7 kinds of send)", every, "calls")
        assertEquals("nor for another kind of send", 24, every)
    }

    // --- what still waits ---------------------------------------------------------------------------------------------

    @Test
    fun sendsGoInTheOrderTheyWereAsked() {
        val first = Held("send", 7)
        ask("send", 8); ask("sendSticker"); ask("sendGmGroup", 9); ask("voiceSend"); ask("resendMms"); ask("shareBackground", 7); ask("send", 7)
        settle(first)
        assertEquals("the second waits for the first, whoever it is to", emptyList<String>(), done.toList())
        first.letGo(); finish()
        assertEquals(listOf("send7", "send8", "sendSticker", "sendGmGroup9", "voiceSend", "resendMms", "shareBackground7", "send7"), done.toList())
    }

    @Test
    fun wordsForAFriendKeepTheirPlaceAmongWhatIsSent() {
        // They leave once they are written down, and are dated as they are: written down while a picture sent to that friend
        // before them is still being made ready, they would stand before it.
        val picture = Held("send", 7)
        ask("netTextOut"); ask("send", 7); ask("netTextOut"); ask("netTextOut"); ask("deleteThread", 7)
        settle(picture)
        assertEquals(emptyList<String>(), done.toList())
        picture.letGo(); finish()
        assertEquals(listOf("send7", "netTextOut", "send7", "netTextOut", "netTextOut", "deleteThread7"), done.toList())
    }

    @Test
    fun aSendGoesAfterWhatWasAskedBeforeIt() {
        // The draft is put away, and a chat's older messages deleted, before the text that follows them goes.
        val before = Held("setDraft", 7)
        ask("send", 7)
        settle(before)
        assertEquals(emptyList<String>(), done.toList())
        before.letGo(); finish()
        assertEquals(listOf("setDraft7", "send7"), done.toList())
    }

    @Test
    fun aChatIsReadOnceWhatIsBeingSentInItHasGone() {
        // Half a picture message, read while it is being written, would stand beside the bubble that is drawn for it, and
        // the chat's row in the list would be left without its words.
        for ((method, thread) in sends) {
            val going = Held(method, thread)
            ask("messages", 7); ask("conversation", 7)
            settle(going)
            assertEquals("read during $method", emptyList<String>(), done.toList())
            going.letGo(); finish()
            assertEquals(listOf("$method${thread ?: ""}", "messages7", "conversation7"), done.toList())
            done.clear()
        }
    }

    /** What would pull something out from under a send, or change what it says or whether it is sealed. */
    private val pulls = listOf(
        "e2eOffer", "e2eOff", "e2eReset", "identityImport", "deleteThreads", "deleteMessage", "editMessage", "gmWebUnpair", "importBackground", "deleteBackground", "cacheCopy",
    )

    @Test
    fun whatWouldPullSomethingFromUnderASendWaitsForIt() {
        for (method in pulls) {
            val going = Held("send", 7)
            ask(method); ask("netTextIn"); ask("send", 7)
            settle(going)
            assertEquals("$method during a send", emptyList<String>(), done.toList())
            going.letGo(); finish()
            // And what was asked after it goes after it: a friend's words that came once a chat was deleted are not deleted with it.
            assertEquals(listOf("send7", method, "netTextIn", "send7"), done.toList())
            done.clear()
        }
    }

    @Test
    fun aChatIsDeletedOnceWhatIsBeingSentInItHasGone() {
        for ((method, thread) in sends) {
            val going = Held(method, thread)
            ask("deleteThread", 7); ask("netTextIn")
            settle(going)
            assertEquals("deleted during $method", emptyList<String>(), done.toList())
            going.letGo(); finish()
            assertEquals(listOf("$method${thread ?: ""}", "deleteThread7", "netTextIn"), done.toList())
            done.clear()
        }
    }

    @Test
    fun wordsPutAwayAsTheyAreSentStayUntilItIsTheirTurn() {
        // What was kept of them as they were typed, and a friend's that are taken back to go as a text: an app that ends while
        // something before them is going, or the chat it is in is read after it, would have them nowhere.
        for (away in listOf("setDraft", "netTextDrop")) for ((method, thread) in sends) {
            val going = Held(method, thread)
            ask("messages", 7)
            lanes.run(away, null) { lanes.allSent(); done += away }   // as MainActivity does it, where there are words to put away
            ask("send", 9)
            settle(going)
            assertEquals("$away during $method", emptyList<String>(), done.toList())
            going.letGo(); finish()
            assertEquals(listOf("$method${thread ?: ""}", "messages7", away, "send9"), done.toList())
            done.clear()
        }
    }

    @Test
    fun aSendThatFailsLetsGoWhatWaitedForIt() {
        // What a call could not do is caught before it comes here (answerOnce). An Error is not, and ends its thread.
        val before = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { _, _ -> }
        try {
            val asked = CountDownLatch(1)
            lanes.run("send", 7) { asked.await(); throw OutOfMemoryError("a picture too large") }
            ask("messages", 7); ask("deleteThread", 7); ask("send", 7)
            asked.countDown()
            finish()
        } finally { Thread.setDefaultUncaughtExceptionHandler(before) }
        assertEquals(listOf("deleteThread7", "messages7", "send7"), done.sorted())
    }

    // --- the answer ---------------------------------------------------------------------------------------------------

    /** What is answered when [work] is done and [take] is how an answer is taken. */
    private fun answers(take: (Any?) -> Unit = {}, work: () -> Any?): List<String> {
        val said = ArrayList<String>()
        answerOnce(work, { take(it); said += "made $it" }) { said += "failed ${it.message}" }
        return said
    }

    @Test
    fun aCallIsAnsweredOnce() {
        assertEquals(listOf("made 3"), answers { 3 })
        assertEquals(listOf("made null"), answers { null })
        assertEquals(listOf("failed no such text"), answers { throw IllegalStateException("no such text") })
        // Something Dart has no word for: refused as it is packed up, before anything of it is answered.
        assertEquals(listOf("failed Unsupported value"), answers(take = { throw IllegalArgumentException("Unsupported value") }) { Any() })
    }
}
