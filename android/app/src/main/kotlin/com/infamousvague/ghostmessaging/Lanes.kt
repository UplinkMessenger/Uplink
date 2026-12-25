package com.infamousvague.ghostmessaging

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/**
 * The thread each of Dart's calls is answered on (MainActivity.handleCalls' `bg`), by the call's name. All of them were
 * answered on [io], each after the one before it: while the phone's own model thought (a minute at the most), or a
 * picture was squeezed or went up through Google Messages (three), a chat just opened waited for its messages, and a
 * circle's message for its signature.
 *
 * What the model is asked ([THINKS]) has a thread of its own, as translation has, and so has what is sent ([SENDS]). The
 * rest is on [io] still, in the order it was asked. A send goes as it did, after all that was asked before it and after
 * the sends before it, so texts leave in the order they were written. A friend's words are among them (netTextOut): they
 * go by the app's routes once they are kept here, dated as they are kept, and would stand before a picture that was sent
 * to that friend first and is still being made ready. And what a send must not be overtaken by waits:
 *
 * - The messages of the chat it is in, and that chat's row in the list ([READS]), are read once it has gone: a picture
 *   message half written would be drawn beside the bubble that stands for it (lib/ui/chat/thread.dart, _settlePending), and
 *   would leave the row without words (Store.latestSnippet keeps what it found).
 * - What would take something from under it, or change what it says or whether it goes sealed ([HOLDS]), waits for it in
 *   its own place on [io], and what was asked after that waits too, as it did. Were a chat deleted later than it was
 *   asked to be, what its friend wrote in the meantime would go with it.
 * - Words that are put away here because they are sent next stay until it is their turn ([allSent]): what was kept of them as
 *   they were typed (setDraft), and a friend's that are taken back to go as a text instead (netTextDrop). An app that ended
 *   while a picture before them was going would have them nowhere.
 *
 * So nothing that is sent may wait for [io].
 */
internal class Lanes(private val io: Executor) {
    companion object {
        val THINKS = setOf("summaryStatus", "summaryPrepare", "summarize", "smartReplies")
        val SENDS = setOf("send", "sendGmGroup", "resendMms", "voiceSend", "sendSticker", "shareBackground", "netTextOut")
        val READS = setOf("messages", "conversation")
        // e2eOffer sends too, and stays whole in its place: what it writes down once it has sent, the calls after it go by.
        val HOLDS = setOf(
            "e2eOffer", "e2eOff", "e2eReset", "identityImport", "deleteThread", "deleteThreads", "deleteMessage", "editMessage",
            "gmWebUnpair", "importBackground", "deleteBackground", "cacheCopy",
        )
    }

    private val thinking = Executors.newSingleThreadExecutor()
    private val sending = Executors.newSingleThreadExecutor()

    /** A send that was asked for: the conversation it is in, null where it does not say, and when it is over. */
    private class Send(val thread: Long?) { val over = CountDownLatch(1) }

    /** The sends asked for and not over. */
    private val going = ArrayList<Send>()

    /**
     * Waits for every send asked for before, and for what is read after them. Only on [io], where nothing that was asked later
     * can have got in front.
     */
    fun allSent() {
        val through = CountDownLatch(1)
        sending.execute { through.countDown() }
        through.await()
    }

    /** Answers [method] with [work]; [thread] is the conversation it names, where it names one. */
    fun run(method: String, thread: Long?, work: Runnable) {
        val before = synchronized(going) { going.toList() }
        when {
            method in THINKS -> thinking.execute(work)
            method in SENDS -> {
                val send = Send(thread)
                synchronized(going) { going += send }
                io.execute { sending.execute { try { work.run() } finally { synchronized(going) { going -= send }; send.over.countDown() } } }
            }
            method in HOLDS -> io.execute { for (send in before) send.over.await(); work.run() }
            method in READS && before.any { it.thread == null || it.thread == thread } -> io.execute { sending.execute(work) }
            else -> io.execute(work)
        }
    }
}

/**
 * Does [work], and gives what it made to [ok] or what stopped it to [no]: one answer, whatever happens. What [ok] would
 * not take (something that cannot be put into words for Dart) stopped it too.
 */
internal fun answerOnce(work: () -> Any?, ok: (Any?) -> Unit, no: (Exception) -> Unit) {
    val made = try { work() } catch (e: Exception) { return no(e) }
    try { ok(made) } catch (e: Exception) { no(e) }
}
