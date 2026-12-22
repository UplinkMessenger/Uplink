package com.infamousvague.ghostmessaging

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
        private val legacyEdit = Regex("(sms|mms):([0-9]+)")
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
        val changes = mutableMapOf<String, String?>()
        for ((id, stored) in rows) {
            if (id.startsWith("v1:")) {
                // An interrupted delete or another default SMS app may have removed the row since
                // the last launch. A hidden conversation with a live provider row keeps its history.
                if (reconcile) {
                    val parts = id.split(':')
                    if (parts.size != 4) continue
                    val number = parts[3].toLongOrNull() ?: continue
                    val owner = try { threadOf(parts[2], number) } catch (_: Exception) { continue }
                    if (owner == null || owner.toString() != parts[1]) changes[id] = null
                }
                continue
            }
            val ref = id.removePrefix("pending:")
            val match = legacyEdit.matchEntire(ref)
            val number = match?.groupValues?.get(2)?.toLongOrNull()
            changes[id] = null
            if (number == null || stored !is String) continue
            val thread = try {
                threadOf(match.groupValues[1], number) ?: continue
            } catch (_: Exception) {
                if (id == ref) changes["pending:$ref"] = seal("pending:$ref", stored)
                else changes.remove(id)
                continue
            }
            val dest = "v1:$thread:$ref"
            if (dest in rows) continue
            val words = if (id == ref) stored else read(id, stored)
            if (words == null) changes.remove(id) else changes[dest] = seal(dest, words)
        }
        if (changes.isNotEmpty()) edits.commit(changes)
    }

    private fun migrateDrafts() {
        val rows = drafts.all()
        val changes = mutableMapOf<String, String?>()
        for ((id, value) in rows) {
            if (id.startsWith("v1:")) continue
            changes[id] = null
            val dest = "v1:$id"
            if (id.toLongOrNull() != null && value is String && value.isNotBlank() && dest !in rows) {
                changes[dest] = seal(dest, value)
            }
        }
        if (changes.isNotEmpty()) drafts.commit(changes)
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
        val id = "v1:$thread:$ref"
        val first = id !in edits.all()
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
        val remove = edits.all().keys.filter { it.startsWith("v1:$thread:") }
        if (remove.isNotEmpty()) edits.commit(remove.associateWith { null })
        setDraft(thread, "")
    }

    fun deleteMessage(ref: String, deleteAndConfirm: () -> Boolean) = synchronized(lock) {
        check(deleteAndConfirm()) { "Android did not confirm deleting the message" }
        val remove = edits.all().keys.filter { it == ref || it.endsWith(":$ref") }
        if (remove.isNotEmpty()) edits.commit(remove.associateWith { null })
    }
}
