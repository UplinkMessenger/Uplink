package com.infamousvague.ghostmessaging

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit.SECONDS
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.locks.LockSupport
import kotlin.concurrent.thread

/**
 * How an arriving text is said off the thread the app is drawn on: each in its turn, its broadcast over once it has ended
 * ([InTurn]), and its notification neither left up for what was read or deleted while it was being made, nor taken away
 * from a text nobody has read ([PutAway]).
 */
class InTurnTest {
    private val turn = InTurn()

    /** Returns once everything given to [turn] so far has ended. */
    private fun settle() {
        val done = CountDownLatch(1)
        turn.take({ done.countDown() }) {}
        assertTrue(done.await(10, SECONDS))
    }

    // --- each in its turn ---------------------------------------------------------------------------------------------

    @Test
    fun eachIsSaidInItsTurnAndItsBroadcastIsOverOnceItIs() {
        val did = Collections.synchronizedList(ArrayList<String>())
        for (i in 1..60) turn.take({ did += "over $i" }) { if (i % 7 == 0) Thread.sleep(2); did += "said $i" }
        settle()
        assertEquals((1..60).flatMap { listOf("said $it", "over $it") }, did)
    }

    @Test
    fun whoeverHandsOneOverDoesNotWaitForIt() {
        val gate = CountDownLatch(1)
        val on = Collections.synchronizedSet(HashSet<Thread>())
        repeat(5) { turn.take({}) { on += Thread.currentThread(); gate.await() } }   // comes back, or this test never ends
        gate.countDown()
        settle()
        assertEquals("all on one thread", 1, on.size)
        assertFalse(Thread.currentThread() in on)
    }

    @Test
    fun oneThatFailsIsOverTooAndTheAppStillHearsOfIt() {
        val did = Collections.synchronizedList(ArrayList<String>())
        val heard = AtomicReference<Throwable>()
        val usual = Thread.getDefaultUncaughtExceptionHandler()
        // Android's own ends the app here, as it did when the text was said on the drawing thread.
        Thread.setDefaultUncaughtExceptionHandler { _, e -> heard.set(e); did += "heard" }
        try {
            turn.take({ did += "over 1" }) { throw IllegalStateException("no contacts") }
            turn.take({ did += "over 2" }) { did += "said 2" }
            settle()
            while (heard.get() == null) Thread.sleep(1)
        } finally { Thread.setDefaultUncaughtExceptionHandler(usual) }
        assertEquals("no contacts", heard.get().message)
        assertEquals(listOf("over 1", "said 2", "over 2"), did - "heard")
    }

    @Test
    fun theAppIsNotToEndItselfBeforeAllIsSaid() {
        assertFalse(turn.busy)
        val gate = CountDownLatch(1); val done = CountDownLatch(1)
        val busy = Collections.synchronizedList(ArrayList<Boolean>())
        turn.take({ busy += turn.busy }) { gate.await(); busy += turn.busy }
        turn.take({ busy += turn.busy; done.countDown() }) { busy += turn.busy }
        assertTrue(turn.busy)
        gate.countDown()
        assertTrue(done.await(10, SECONDS))
        assertEquals("until the last of them has been said", listOf(true, true, true, false), busy)
    }

    // --- a conversation read while its notification is being made -------------------------------------------------------

    /** One conversation on a phone: its texts that nobody has read, and which of them its notification lists. */
    private class Chat {
        private val away = PutAway()
        private val texts = LinkedHashSet<String>()
        @Volatile var shade: List<String> = emptyList()
        /** How its notification was taken down, each time. */
        val took: MutableList<String> = Collections.synchronizedList(ArrayList<String>())

        fun unread() = synchronized(texts) { texts.toList() }
        fun arrives(text: String) = synchronized(texts) { texts += text }
        fun markRead() = synchronized(texts) { texts.clear() }
        fun putAway(how: String = "seen") = away.put(1) { took += how; shade = emptyList() }

        /** What Notifier.incoming does; [meanwhile] happens between the reading of what is unread and its being put up. */
        fun say(meanwhile: () -> Unit = {}): Boolean = away.making(1, unread = { unread().isNotEmpty() }) {
            val now = unread()
            if (now.isEmpty()) { shade = emptyList(); return@making false }
            meanwhile()
            shade = now
            true
        }
    }

    @Test
    fun aTextIsSaidAndStandsUntilItIsRead() {
        val chat = Chat()
        chat.arrives("a")
        assertTrue(chat.say())
        assertEquals(listOf("a"), chat.shade)
        chat.markRead(); chat.putAway()
        assertEquals(emptyList<String>(), chat.shade)
        // That it was once put away does not take down what comes later.
        chat.arrives("b")
        assertTrue(chat.say())
        assertEquals(listOf("b"), chat.shade)
        assertEquals(listOf("seen"), chat.took)
    }

    @Test
    fun oneReadWhileItWasBeingMadeIsTakenDownOnceItIsUp() {
        val chat = Chat()
        chat.arrives("a")
        chat.say { chat.markRead(); chat.putAway() }
        assertEquals(emptyList<String>(), chat.shade)
        assertEquals("once with nothing to find, and again", listOf("seen", "seen"), chat.took)
    }

    @Test
    fun oneDeletedWhileItWasBeingMadeIsTakenDownAsADeletedOneIs() {
        val chat = Chat()
        chat.arrives("a")
        chat.say { chat.markRead(); chat.putAway("deleted") }
        assertEquals(emptyList<String>(), chat.shade)
        assertEquals("its bubble too, which a conversation that was read keeps", listOf("deleted", "deleted"), chat.took)
    }

    @Test
    fun aConversationOpenedButNotYetReadKeepsItUntilItIs() {
        val chat = Chat()
        chat.arrives("a")
        chat.say { chat.putAway() }   // MainActivity.openThread; its messages are read, and marked so, after it
        assertEquals(listOf("a"), chat.shade)
        chat.markRead(); chat.putAway()
        assertEquals(emptyList<String>(), chat.shade)
    }

    @Test
    fun aTextThatCameAfterTheRestWasReadIsNotTakenDownWithIt() {
        val chat = Chat()
        chat.arrives("a")
        chat.say()
        chat.markRead()        // on one thread …
        chat.arrives("b")      // … and, before that thread takes the notification down, on another
        chat.say { chat.putAway() }
        assertEquals("nobody has read it", listOf("b"), chat.shade)
    }

    @Test
    fun aReplyFromTheShadeTakesDownWhatIsUpAndNoMore() {
        // It marks the conversation read once it has gone (NotificationActionReceiver.REPLY): a text that came just then
        // was seen by nobody, and its notification stays, as it did.
        val chat = Chat()
        chat.arrives("a")
        chat.say { chat.markRead(); chat.shade = emptyList() }
        assertEquals(listOf("a"), chat.shade)
    }

    @Test
    fun anotherConversationPutAwayIsAnotherMatter() {
        val away = PutAway()
        var down = 0
        away.making(1, unread = { false }) { away.put(2) {} }
        assertEquals(0, down)
        away.making(1, unread = { false }) { away.put(1) { down++ } }
        assertEquals(2, down)
    }

    @Test
    fun twoSaidAtOnceLeaveNeitherOut() {
        val chat = Chat()
        val making = CountDownLatch(1); val gate = CountDownLatch(1)
        chat.arrives("a text")
        val one = thread { chat.say { making.countDown(); gate.await() } }
        assertTrue(making.await(10, SECONDS))
        chat.arrives("a picture message")   // on a thread of its own (MmsResultReceiver), before the text's is up
        val two = thread { chat.say() }
        while (two.isAlive && two.state != Thread.State.BLOCKED) Thread.sleep(1)
        gate.countDown()
        one.join(10_000); two.join(10_000)
        assertEquals(listOf("a text", "a picture message"), chat.shade)
    }

    @Test
    fun howeverTheyFallNothingThatWasReadIsLeftUp() {
        val by = java.util.Random(11)
        val app = Executors.newSingleThreadExecutor()
        repeat(400) { round ->
            val chat = Chat()
            var n = 0
            val steps = 2 + by.nextInt(7)
            repeat(steps) {
                val pause = by.nextInt(3) * 40_000L
                if (by.nextInt(3) > 0) {
                    chat.arrives("${++n}")
                    turn.take({}) { chat.say { LockSupport.parkNanos(pause) } }
                } else app.execute { chat.markRead(); chat.putAway() }
                if (by.nextBoolean()) LockSupport.parkNanos(by.nextInt(4) * 30_000L)
            }
            app.submit(Runnable {}).get(10, SECONDS)
            settle()
            assertTrue("round $round: its notification lists ${chat.shade}, unread are ${chat.unread()}", chat.unread().containsAll(chat.shade))
        }
        app.shutdown()
    }
}
