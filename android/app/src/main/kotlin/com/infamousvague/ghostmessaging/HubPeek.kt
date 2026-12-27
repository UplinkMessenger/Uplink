package com.infamousvague.ghostmessaging

import android.app.Notification
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * A friend by username wrote while Uplink was closed (Matt, 2026-11-16: "Yes, wake-ups", "Check every ~15 min"). What
 * friends by username write goes by the relay server's hub (lib/net/hub_carrier.dart), which holds it while the app
 * is not connected; nothing on the phone hears it until the app opens. So every fifteen minutes or so, as Android
 * allows, this signs in to the hub only to look (services/relay/lib/hub.dart `peek`): told how much is held, nothing is
 * handed over or taken, and the app gets it all when it opens.
 *
 * Where something new is held, the app is started with no screen to take it (Matt, 2026-12-07: "I don't see stuff like
 * "new message from tintin" with a message preview or anything", "they're all hid behind "someone has sent you a
 * message""; MainActivity.startScreenless, Screenless.kt): it signs in as it does when opened, is handed what was
 * held, opens it and says it itself, with who wrote, their words and Reply, Mark as read and Mute (Notifier.chat), and
 * says nothing of what it wouldn't have said open (a muted conversation). Where the app cannot start, open its
 * chats or reach the hub in time, the old line is shown: "New message. A friend wrote. Open Uplink to read it."
 *
 * No Google services, no library: Android's own JobScheduler, which keeps the schedule across restarts, and the
 * app's own WebSocket client ([WsClient]). Nothing is done while there is no friend by username, or while the app is
 * open (it is connected itself then).
 */
object HubPeek {
    private const val JOB = 0x6870 // "hp"
    const val JOB_NOW = 0x6871
    private const val NOTIFICATION = 0x68706b
    private enum class Step { IGNORE, CLOSE, SIGN, HELD }

    /** What Dart reported for this engine. Unknown while starting, including when waiting for a screen. */
    @Volatile var chatsOpen: Boolean? = null

    fun hostOf(url: String): String = with(Core) { String(ask("peek_host") { text(url) }.bytes()) }

    /** Asks Android for the check, once; already asked, it is left as it is so its clock is not reset. */
    fun schedule(context: Context) {
        val js = context.getSystemService(JobScheduler::class.java) ?: return
        if (js.getPendingJob(JOB) != null) return
        js.schedule(
            JobInfo.Builder(JOB, ComponentName(context, HubPeekJob::class.java))
                .setPeriodic(TimeUnit.MINUTES.toMillis(15))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPersisted(true)
                .build()
        )
    }

    /** Whether anyone is a friend by username: no one, nothing can be held for this phone by them. */
    fun anyFriends(context: Context): Boolean = Core.peekFriends(Buddies.kept(context))

    /** The hub the app uses: its own setting (lib/net/net.dart `net_hub`) or ours. */
    fun hubUrl(context: Context): String = with(Core) {
        val saved = context.getSharedPreferences("ui", Context.MODE_PRIVATE).getString("net_hub", "").orEmpty()
        String(ask("peek_hub") { text(saved) }.bytes())
    }

    /**
     * Signs in to [url] as this phone, only to look; how many packets are held, or null where the hub could not be
     * asked. [sign] signs the hub's greeting with this phone's key.
     */
    fun look(url: String, id: String, key: ByteArray, sign: (ByteArray) -> ByteArray, waitSeconds: Long = 20): Int? =
        lookHere(url, id, key, sign, waitSeconds)?.first

    /** As [look], with whether another device of the account (a computer) is signed in to the hub as it looked. */
    fun lookHere(url: String, id: String, key: ByteArray, sign: (ByteArray) -> ByteArray, waitSeconds: Long = 20): Pair<Int, Boolean>? {
        var held: Pair<Int, Boolean>? = null
        val done = CountDownLatch(1)
        lateinit var ws: WsClient
        ws = WsClient(url, object : WsClient.Listener {
            override fun onOpen() {}
            override fun onBinary(bytes: ByteArray) {}
            override fun onClosed(code: Int?) { done.countDown() }
            override fun onText(text: String) {
                with(Core) {
                    val frame = ask("peek_frame") { text(url); text(text) }
                    val step = Step.entries[frame.get().toInt()]
                    val toSign = frame.bytes()
                    val host = frame.optional { String(bytes()) }
                    when (step) {
                        Step.IGNORE -> return
                        Step.CLOSE -> ws.close()
                        Step.SIGN -> {
                            val signature = runCatching { sign(toSign) }.getOrNull() ?: return ws.close()
                            val reply = ask("peek_reply") {
                                text(id)
                                bytes(key)
                                bytes(signature)
                                optionalText(host)
                            }
                            ws.sendText(String(reply.bytes()))
                        }
                        Step.HELD -> {
                            held = Pair(frame.int, frame.flag())
                            ws.close()
                            done.countDown()
                        }
                    }
                }
            }
        })
        val t = Thread({ ws.run() }, "hub-peek").apply { isDaemon = true; start() }
        done.await(waitSeconds, TimeUnit.SECONDS)
        ws.close()
        t.join(2000)
        return held
    }

    /**
     * Looks, and where more is held than when it last said so has the app take it and say it ([fetch]), or shows "New
     * message" where the app could not. Nothing while a computer of the account is signed in (GMFB-119, tintin: "it
     * shouldn't happen if there is a desktop client opened"): what is held then is said once none is, if it is still
     * held (Matt, 2026-12-03: "Quiet, catch up later").
     */
    fun check(context: Context) {
        if (MainActivity.inFront || !anyFriends(context)) return
        val pub = E2e.myPublic(context)
        val look = { wait: Long -> lookHere(hubUrl(context), Net.idOf(pub), pub, { Net.sign(context, it) }, wait) }
        val (held, here) = look(20) ?: return
        val state = context.getSharedPreferences("hub_peek", Context.MODE_PRIVATE)
        val told = state.getInt("told", 0)
        when (Core.peekAction(held, told, here, here && MainActivity.running(), chatsOpen)) {
            Core.Peek.RESET -> {
                if (told != 0) state.edit().putInt("told", 0).apply()
                return
            }
            Core.Peek.WAIT -> return
            Core.Peek.SETTLE -> return settle()
            Core.Peek.FETCH -> Unit
        }
        state.edit().putInt("told", held).apply()
        // Each look for whether the app has them yet waits less than the first: there are many, and the job is Android's
        // for ten minutes at most.
        if (fetch(context) { look(6) }) {
            // The app has them: nothing is held, so whatever is held next is new, however little.
            state.edit().putInt("told", 0).apply()
            return
        }
        notify(context)
    }

    /**
     * Has the app take what is held: started with no screen (or, still running, told to connect again), then looked
     * for at the hub until it is there ([taken]), then left a moment to open what it was handed and say it
     * ([settle]). True where it took them; what it then says, or doesn't, is its own to decide, as when it is open.
     */
    private fun fetch(context: Context, look: () -> Pair<Int, Boolean>?): Boolean {
        val before = Notifier.said
        if (Core.peekTaken(false, null, false, chatsOpen) == false) return false
        if (!MainActivity.startScreenless(context)) return false
        if (!taken(look, said = { Notifier.said != before }, open = { chatsOpen })) {
            DevLog.add(context, "wake", "the app could not take the message: said as New message")
            return false
        }
        settle()
        // What an earlier look could only call "New message" is said properly now.
        named(context)
        return true
    }

    /**
     * The app has said a friend's message itself, by their name (Notifier.chat): "New message" from a look that could
     * not have it fetched, if it is still up, goes, since it stood for the same message.
     */
    fun named(context: Context) {
        runCatching { context.getSystemService(android.app.NotificationManager::class.java).cancel(NOTIFICATION) }
    }

    /**
     * The phone can sign in without being able to take the messages. Read [open] again after each
     * look, since Dart can finish opening its conversations while the hub is answering.
     */
    fun taken(
        look: () -> Pair<Int, Boolean>?, said: () -> Boolean = { false }, open: () -> Boolean? = { chatsOpen },
        tries: Int = 15, every: Long = 3000, pause: (Long) -> Unit = { Thread.sleep(it) }
    ): Boolean {
        repeat(tries) {
            pause(every)
            Core.peekTaken(said(), null, false, open())?.let { return it }
            val found = look() ?: return@repeat
            Core.peekTaken(said(), found.first, found.second, open())?.let { return it }
        }
        return false
    }

    /**
     * Waits while the app opens what it was handed and says it: [least] ms at least, then until [quiet] ms have passed
     * since it last put a notification up ([lastSaid], Notifier.said), [most] ms at most. What it answers (that each
     * arrived) goes in the same time; Android may hold the app back again once the look is over.
     */
    fun settle(lastSaid: () -> Long = { Notifier.said }, now: () -> Long = { android.os.SystemClock.elapsedRealtime() }, least: Long = 5000, quiet: Long = 3000, most: Long = 20000, pause: (Long) -> Unit = { Thread.sleep(it) }) {
        val began = now()
        while (true) {
            val at = now()
            if (Core.peekDone(at - began, at - lastSaid(), least, most, quiet)) return
            pause(500)
        }
    }

    /**
     * Something the app has to do now with no screen: a notification's Reply, Mark as read or Mute pressed while
     * nothing of the app was listening (Notifier.kt, ChatActions). Asked of Android as a job, so the app is let run
     * for as long as it takes ([act]).
     */
    fun soon(context: Context) {
        try {
            val js = context.getSystemService(JobScheduler::class.java) ?: return
            js.schedule(
                JobInfo.Builder(JOB_NOW, ComponentName(context, HubPeekJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setOverrideDeadline(0)
                    .build()
            )
        } catch (_: Exception) {}
    }

    /**
     * [soon]'s job: the app started with no screen (or told to connect again), and left running until Dart has heard
     * what was asked and had [LONG_ENOUGH] to do it: a reply goes to the relay, which takes a connection first, and
     * Dart offers it until the relay is reached (lib/standalone/chats.dart `send`). On the emulator the relay was
     * reached a second and a half after the app was told, and three seconds after a start from nothing.
     */
    fun act(context: Context, heard: () -> Boolean = { ChatActions.listener != null }, pause: (Long) -> Unit = { Thread.sleep(it) }) {
        if (MainActivity.inFront) return
        if (!MainActivity.startScreenless(context)) return
        var waited = 0L
        while (!heard() && waited < 30000) { pause(500); waited += 500 }
        pause(LONG_ENOUGH)
    }

    /** How long [act] leaves the app running once Dart has heard what was asked. */
    const val LONG_ENOUGH = 20000L

    private fun notify(context: Context) {
        val open = PendingIntent.getActivity(context, NOTIFICATION, Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n = Notification.Builder(context, Notifier.channel(context))
            .setSmallIcon(R.drawable.ic_stat_ghost)
            .setContentTitle("New message")
            .setContentText("A friend wrote. Open Uplink to read it.")
            .setContentIntent(open)
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setColor(0xFF4F5BD5.toInt())
            .build()
        try {
            context.getSystemService(android.app.NotificationManager::class.java).notify(NOTIFICATION, n)
        } catch (_: SecurityException) {}
    }

    /** The app opened and is connected: what was held is its now, and "New message" from a look is taken down. */
    fun opened(context: Context) {
        // Opening a screen does not mean that the chat store is available yet.
        if (chatsOpen != true) return
        context.getSharedPreferences("hub_peek", Context.MODE_PRIVATE).edit().putInt("told", 0).apply()
        runCatching { context.getSystemService(android.app.NotificationManager::class.java).cancel(NOTIFICATION) }
    }
}

/** Android's side of [HubPeek]: runs the check off the main thread and says when it is done. */
class HubPeekJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        Thread({
            try { if (params.jobId == HubPeek.JOB_NOW) HubPeek.act(applicationContext) else HubPeek.check(applicationContext) } catch (_: Exception) {}
            jobFinished(params, false)
        }, "hub-peek-job").start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = true
}
