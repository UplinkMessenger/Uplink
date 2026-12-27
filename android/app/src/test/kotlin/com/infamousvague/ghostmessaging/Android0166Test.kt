package com.infamousvague.ghostmessaging

import android.app.Application
import android.content.Context
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text
import java.io.File
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.model.FrameworkMethod
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.internal.bytecode.InstrumentationConfiguration

// Use the JVM's existing JNI bridge in the Android sandbox. A native library
// cannot be loaded again by a second class loader in this same test process.
class AndroidUpgradeRunner(testClass: Class<*>) : RobolectricTestRunner(testClass) {
    override fun createClassLoaderConfig(method: FrameworkMethod): InstrumentationConfiguration =
        InstrumentationConfiguration.Builder(super.createClassLoaderConfig(method))
            .doNotAcquireClass(Core::class.java)
            .doNotAcquireClass(Core.Request::class.java)
            .build()
}

@RunWith(AndroidUpgradeRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class Android0166Test {
    @Test fun readTheReleasedPhoneTwice() = withUpgradeKeys {
        val context: Context = RuntimeEnvironment.getApplication()
        val input = File(upgradeRoot, "android")
        val prefs = File(context.filesDir.parentFile, "shared_prefs")
        check(prefs.mkdirs() || prefs.isDirectory)
        val names = listOf("ghost", "drafts", "edits", "receipts", "account_vault", "widget_layout", "ui", "chat_actions")
        for (name in names) {
            File(input, "$name.xml").copyTo(File(prefs, "$name.xml"))
        }
        val dbFile = context.getDatabasePath("gm_bridge.db")
        dbFile.parentFile!!.mkdirs()
        File(input, dbFile.name).copyTo(dbFile)

        repeat(2) { pass ->
            checkTexts(context)
            checkAccountAndWidgets(context)
            checkNotifications(context, pass)
            val db = GmBridge.Db.get(context)
            try {
                checkDatabase(db)
            } finally {
                db.close()
            }
            if (pass == 0) {
                for (name in names) {
                    // Force a new SharedPreferencesImpl on the next pass. Only
                    // sandbox copies are touched, preserving every first-run write.
                    check(context.getSharedPreferences(name, Context.MODE_PRIVATE).edit().commit())
                    val file = File(prefs, "$name.xml")
                    val bytes = file.readBytes()
                    check(context.deleteSharedPreferences(name))
                    file.writeBytes(bytes)
                }
            }
        }
    }

    private fun checkTexts(context: Context) {
        val messages = LocalTexts.onPhone(context) { kind, id ->
            when ("$kind:$id") {
                "sms:77", "mms:16" -> 41L
                else -> null
            }
        }
        messages.migrate()
        assertEquals(mapOf("sms:77" to "Before editing", "mms:16" to "Picture caption"), messages.originals(setOf(41L)))
        assertTrue(messages.originals(setOf(-65L)).isEmpty())
        val store = Store(context)
        assertEquals("Maya and Sam", store.threadName(41L))
        assertTrue(store.isMuted(-65L))
        assertEquals(setOf(41L), store.threadFlags("pinned"))
        assertEquals(mapOf("41" to "Unsent 🌿\nMeet at 7?", "-65" to "Bridge draft"), store.drafts())
        assertEquals(mapOf("picture-01" to "read", "picture-02" to "delivered"), store.receipts())
    }

    private fun checkAccountAndWidgets(context: Context) {
        for ((key, value) in savedSecrets()) {
            assertEquals(key, value, AccountVault.read(context, key))
        }
        val words = checkNotNull(AccountVault.read(context, "account_words"))
        val address = Core.ask("account_address") { text(words) }.optional { text() }
        assertEquals(JSONObject(File(upgradeRoot, "identity/maya.json").readText()).getString("address"), address)

        val saved = checkNotNull(AccountVault.read(context, "launcher_snapshot_v1"))
        val snapshot = JSONObject(checkNotNull(widgetSnapshot(saved, WHEN)))
        val selected = GhostWidgets.preferences(context).getString("pick7", null)
        assertEquals("groups,sms", selected)
        assertEquals(listOf("groups", "sms"), widgetRows(snapshot, "networks", selected, WHEN, true).map { it.tap })
        val row = widgetRows(snapshot, "chats", null, WHEN, true).single()
        assertEquals("Sam", row.name)
        assertEquals("Tomorrow 🌿", row.text)
        assertEquals("thread/41", row.tap)
        assertEquals("Dinner", widgetRows(snapshot, "next", null, WHEN, true).single().name)
        assertTrue(widgetRows(snapshot, "next", null, WHEN + 90_000, true).isEmpty())
        assertNull(widgetSnapshot(saved, WHEN + 86_400_000))
        assertTrue(AppLock.isSet(context))
        assertFalse(GhostWidgets.showWords(context))
        assertTrue(widgetRows(snapshot, "chats", null, WHEN, GhostWidgets.showWords(context)).isEmpty())
    }

    private fun checkNotifications(context: Context, pass: Int) {
        val ui = context.getSharedPreferences("ui", Context.MODE_PRIVATE)
        assertFalse(AppLock.showWords(ui))
        assertTrue(Notifier.quietNow(context, ui, true, "Tomorrow", 2))
        assertFalse(Notifier.quietNow(context, ui, true, "Tomorrow", 13))
        val rules = checkNotNull(ui.getString("notify_hush", null))
        fun hidden(thread: Long) = Core.hushesText(rules, thread, listOf("+15559870001", "promo@example.com"), false, true, "Paid for by Friends of Pat Rivera")
        assertTrue(hidden(7))
        assertFalse(hidden(41))
        val queue = ChatActions.drain(context)
        if (pass == 0) {
            assertEquals(listOf("reply", "read", "mute"), queue.map { it["do"] })
            assertEquals(listOf("Yes, at seven.", null, null), queue.map { it["text"] })
            assertTrue(queue.all { it["type"] == "chatAction" && it["thread"] == 41L })
        } else {
            assertTrue(queue.isEmpty())
        }
    }

    private fun checkDatabase(db: GmBridge.Db) {
        val conversations = db.conversations()
        assertEquals(2, conversations.size)
        val chat = conversations.single { it.thread == 41L }
        assertTrue(chat.group)
        assertEquals("Weekend plans", chat.title)
        assertEquals(listOf("+12025550123", "+12025550124"), chat.addresses)
        assertEquals("On my way", chat.text)
        assertEquals(1, chat.unread)
        assertEquals(listOf("On my way", "Tap to reply"), db.messagesOfThread(41L, 10).map { it.text })
        // A repeated notification on startup must still be the same message.
        assertFalse(db.keepMessage(chat.conv, GmBridge.Heard("On my way", WHEN + 1500, null, null, true)))
        assertEquals(2, db.messagesOfThread(41L, 10).size)

        val message = db.messagesOfThread(-65L, 10).single()
        assertEquals("Arrival", message.text)
        assertTrue(message.read)
        assertEquals("id-65", db.gmIdOf(message.id))
        assertEquals(Triple("photo", "media-key", "image/png"), db.part(19L))
        assertEquals("preview" to "thumb-key", db.thumbOf(19L))
    }
}
