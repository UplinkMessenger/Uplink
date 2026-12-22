package com.infamousvague.ghostmessaging

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

// How an arriving text is said off the thread the app is drawn on, apart from Android: when each is, and what becomes of a
// notification whose conversation is read while it is being made.

/** What says that a text arrived (SmsDeliverReceiver): each in its turn, as they came. */
internal class InTurn {
    companion object {
        /** The whole process's: a text can arrive with no screen of the app open. */
        val texts = InTurn()
    }

    private val one = Executors.newSingleThreadExecutor()
    private val left = AtomicInteger()

    /** Whether one is being said, or waits for its turn. */
    val busy get() = left.get() > 0

    /** Does [say] in its turn. [over] tells Android that the broadcast is over (goAsync), once it has ended, however it did. */
    fun take(over: () -> Unit, say: () -> Unit) {
        left.incrementAndGet()
        one.execute { try { say() } finally { left.decrementAndGet(); over() } }
    }
}

/**
 * The notifications that were put away: their conversation opened, read or deleted in the app, or their own Mark as read
 * pressed. While texts were said on the thread the app is drawn on, none of these came in the middle of one being said. Now
 * one can, and finds no notification to take down yet: it is taken down once it is up.
 */
internal class PutAway {
    /** What took a conversation's notification down, told apart from another that did the same. */
    private class Down(val again: () -> Unit)

    private val last = ConcurrentHashMap<Long, Down>()

    /** Takes [thread]'s notification down ([down]), after what is unread in it was marked read or deleted. */
    fun put(thread: Long, down: () -> Unit) { last[thread] = Down(down); down() }

    /**
     * Makes [thread]'s notification and puts it up ([make]), one at a time: a text and a picture message that come together
     * are said on two threads, and the one put up last must have been read last, or it leaves the other out. Where it was put
     * away meanwhile it is taken down again, but not if anything is [unread]: a text that came after the rest was read keeps
     * its notification.
     */
    @Synchronized
    fun <T> making(thread: Long, unread: () -> Boolean, make: () -> T): T {
        val before = last[thread]
        val made = make()
        val now = last[thread]
        if (now != null && now !== before && !unread()) now.again()
        return made
    }
}
