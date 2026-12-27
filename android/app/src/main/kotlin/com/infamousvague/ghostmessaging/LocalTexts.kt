package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.list
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text
import android.content.Context
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The two small exceptions to keeping texts in Telephony: unsent drafts and the first words of edited messages.
 * Keep the old preference filenames so migration replaces each plaintext row in the same commit. */
internal class LocalTexts(
    private val edits: Records,
    private val drafts: Records,
    private val key: () -> SecretKey,
    // A successful query with no row means orphan. An unavailable provider must throw instead.
    private val threadOf: (String, Long) -> Long?,
) {
    interface Records {
        fun all(): Map<String, *>
        fun commit(changes: Map<String, String?>)
    }

    companion object {
        // Phone, desktop link and widget use separate Store instances in the same process.
        private val lock = Any()
        private val deviceKey by lazy { AccountVault.wrapKey("uplink_local_texts_v1") }

        fun onPhone(context: Context, threadOf: (String, Long) -> Long?): LocalTexts {
            fun records(name: String) = object : Records {
                private val file = context.applicationContext.getSharedPreferences(name, Context.MODE_PRIVATE)
                override fun all() = file.all
                override fun commit(changes: Map<String, String?>) {
                    val write = file.edit()
                    for ((id, value) in changes) if (value == null) write.remove(id) else write.putString(id, value)
                    check(write.commit()) { "Could not save protected message data" }
                }
            }
            return LocalTexts(records("edits"), records("drafts"), { deviceKey }, threadOf)
        }

        /** Never turn a previously encrypted SMS into plaintext, even if the peer key disappeared. */
        fun smsReplacement(wasSealed: Boolean, body: String, seal: (String) -> String?): String =
            if (!wasSealed) body else checkNotNull(seal(body)?.takeIf(E2eCrypto::isSealed)) {
                "Cannot encrypt this edit. Check encryption with this contact."
            }
    }

    private fun seal(id: String, value: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(id.toByteArray())
        return Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(value.toByteArray()))
    }

    private fun read(id: String, value: Any?): String? = try {
        val raw = Base64.getDecoder().decode(value as String)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, 12))
        cipher.updateAAD(id.toByteArray())
        String(cipher.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8)
    } catch (_: Exception) { null }

    /** An unavailable provider (including before SMS permission) leaves the old edit sealed and unshown
     * until its conversation can be confirmed. An absent row has no original to display. */
    private fun migrateEdits(reconcile: Boolean = false) {
        val rows = edits.all()
        val names = rows.keys.toList()
        val owners = Core.ask("sms_lookups") { texts(names); flag(reconcile) }
            .list { Triple(text(), text(), long) }
            .map { (name, kind, id) ->
                try { Triple(name, true, threadOf(kind, id)) }
                catch (_: Exception) { Triple(name, false, null) }
            }
        val plan = Core.ask("sms_move_edits") {
            texts(names)
            list(owners) { (name, available, owner) ->
                text(name)
                flag(available)
                optional(owner) { i64(it) }
            }
        }
        commitMoves(edits, rows, plan)
    }

    private fun migrateDrafts() {
        val rows = drafts.all()
        val plan = Core.ask("sms_move_drafts") { texts(rows.keys.toList()) }
        commitMoves(drafts, rows, plan)
    }

    private fun commitMoves(file: Records, rows: Map<String, *>, plan: java.nio.ByteBuffer) {
        val changes = mutableMapOf<String, String?>()
        for ((name, dest, sealed) in plan.list { Triple(text(), optional { text() }, flag()) }) {
            val value = rows[name] as? String
            if (dest != null && value != null) {
                val words = if (sealed) read(name, value) ?: continue else value
                if (file !== drafts || words.isNotBlank()) changes[dest] = seal(dest, words)
            }
            changes[name] = null
        }
        if (changes.isNotEmpty()) file.commit(changes)
    }

    fun migrate() = synchronized(lock) {
        migrateDrafts()
        migrateEdits(reconcile = true)
    }

    fun originals(threads: Set<Long>): Map<String, String> = synchronized(lock) {
        migrateEdits()
        edits.all().mapNotNull { (id, stored) ->
            if (!id.startsWith("v1:")) return@mapNotNull null
            val rest = id.removePrefix("v1:")
            if (rest.substringBefore(':').toLongOrNull() !in threads) return@mapNotNull null
            read(id, stored)?.let { rest.substringAfter(':') to it }
        }.toMap()
    }

    fun drafts(): Map<String, String> = synchronized(lock) {
        migrateDrafts()
        drafts.all().mapNotNull { (id, stored) ->
            read(id, stored)?.let { id.removePrefix("v1:") to it }
        }.toMap()
    }

    fun draft(thread: Long): String? = synchronized(lock) {
        migrateDrafts()
        val id = "v1:$thread"
        drafts.all()[id]?.let { read(id, it) }
    }

    /** Whether a draft is kept for [thread], one that cannot be read just now too. */
    fun hasDraft(thread: Long): Boolean = synchronized(lock) {
        drafts.all().let { thread.toString() in it || "v1:$thread" in it }
    }

    fun setDraft(thread: Long, text: String) = synchronized(lock) {
        val id = "v1:$thread"
        drafts.commit(mapOf(thread.toString() to null, id to if (text.isBlank()) null else seal(id, text)))
    }

    /** Commit the original before replacing the provider row. Undo a newly saved copy if the edit fails. */
    fun edit(thread: Long, ref: String, original: String, update: () -> Boolean) = synchronized(lock) {
        migrateEdits()
        val (id, first) = Core.ask("sms_edit") {
            i64(thread)
            text(ref)
            texts(edits.all().keys.toList())
        }.run { text() to flag() }
        if (first) edits.commit(mapOf(id to seal(id, original)))
        try {
            check(update()) { "Android did not save the edit" }
        } catch (error: Exception) {
            if (first) edits.commit(mapOf(id to null))
            throw error
        }
    }

    /** Only the default SMS app can confirm deletion. Companion-mode hiding does not call these operations. */
    fun deleteThread(thread: Long, deleteAndConfirm: () -> Boolean) = synchronized(lock) {
        // Resolve old row IDs while the provider still knows their conversation.
        migrateEdits()
        check(deleteAndConfirm()) { "Android did not confirm deleting the conversation" }
        forget(thread, null)
        setDraft(thread, "")
    }

    fun deleteMessage(ref: String, deleteAndConfirm: () -> Boolean) = synchronized(lock) {
        check(deleteAndConfirm()) { "Android did not confirm deleting the message" }
        forget(null, ref)
    }

    private fun forget(thread: Long?, ref: String?) {
        val remove = Core.ask("sms_forget") {
            texts(edits.all().keys.toList())
            optional(thread) { i64(it) }
            optional(ref) { text(it) }
            flag(true)
        }.list { text() }
        if (remove.isNotEmpty()) edits.commit(remove.associateWith { null })
    }
}
