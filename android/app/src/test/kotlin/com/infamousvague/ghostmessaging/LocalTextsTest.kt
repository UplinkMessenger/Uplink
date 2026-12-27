// Drafts and the first words of edited messages stay encrypted on the phone (LocalTexts.kt), and go only once their
// chat is known to be gone. The last test reads the manifest's backup rules: neither may reach a backup or a new phone,
// nor may the database of conversations (lib/standalone/overlay.dart).
package com.infamousvague.ghostmessaging

import java.io.File
import javax.crypto.KeyGenerator
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.*
import org.junit.Test
import org.w3c.dom.Element

class LocalTextsTest {
    private class FileRows : LocalTexts.Records {
        val rows = mutableMapOf<String, String>()
        var writable = true
        override fun all(): Map<String, *> = rows.toMap()
        override fun commit(changes: Map<String, String?>) {
            check(writable)
            changes.forEach { (id, text) -> if (text == null) rows.remove(id) else rows[id] = text }
        }
    }

    private val edits = FileRows()
    private val drafts = FileRows()
    private val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
    private var unlocked = true
    private var readable = true
    private val messages = mutableMapOf("sms:1" to 1L, "mms:1" to 1L, "sms:2" to 11L)
    private fun store() = LocalTexts(edits, drafts, { check(unlocked); key }) { kind, number ->
        check(readable)
        messages["$kind:$number"]
    }

    @Test fun legacyDraftWaitsForAnAtomicWrite() {
        drafts.rows["-5"] = "pending"
        drafts.writable = false
        assertThrows(IllegalStateException::class.java) { store().migrate() }
        assertEquals(mapOf("-5" to "pending"), drafts.rows)
        assertTrue(store().hasDraft(-5))
        drafts.writable = true
        store().migrate()
        assertEquals(mapOf("-5" to "pending"), store().drafts())
        store().setDraft(-5, "\u001c\u00a0")
        assertFalse(store().hasDraft(-5))
    }

    @Test fun firstOriginalAndDraftSurviveRestartOnlyForTheRightThread() {
        val texts = store()
        texts.edit(1, "sms:1", "first words") { true }
        texts.edit(1, "sms:1", "changed") { true }
        texts.edit(1, "mms:1", "") { true }
        texts.setDraft(1, "waiting to send")
        assertFalse(edits.rows.containsValue("first words"))
        assertFalse(drafts.rows.containsValue("waiting to send"))
        val restarted = store()
        assertEquals(mapOf("sms:1" to "first words", "mms:1" to ""), restarted.originals(setOf(1L)))
        assertTrue(restarted.originals(setOf(11L)).isEmpty())
        assertEquals("waiting to send", restarted.draft(1))
        drafts.rows["v1:11"] = drafts.rows.getValue("v1:1")
        assertNull(restarted.draft(11))
        restarted.setDraft(1, " ")
        assertNull(store().draft(1))
    }

    @Test fun migratesInPlaceAndSkipsOrphansWithoutMistakingDeniedReadsForDeletion() {
        edits.rows.putAll(mapOf("sms:1" to "before", "mms:1" to "picture", "sms:404" to "orphan"))
        drafts.rows["-3"] = "bridge draft"
        readable = false
        store().migrate()
        assertTrue(edits.rows.keys.all { it.startsWith("pending:") })
        assertFalse(edits.rows.containsValue("before"))
        assertTrue(store().originals(setOf(1L)).isEmpty())
        readable = true
        assertEquals(mapOf("sms:1" to "before", "mms:1" to "picture"), store().originals(setOf(1L)))
        assertEquals(2, edits.rows.size)
        assertEquals("bridge draft", store().draft(-3))
        assertFalse(drafts.rows.containsValue("bridge draft"))
    }

    @Test fun singleThenBulkDeletionNeverClearsAnUnconfirmedConversation() {
        val texts = store()
        edits.rows.putAll(mapOf("sms:1" to "first", "mms:1" to "second", "sms:2" to "third"))
        texts.setDraft(1, "draft one")
        texts.setDraft(11, "draft two")
        assertThrows(IllegalStateException::class.java) { texts.deleteMessage("sms:1") { false } }
        assertEquals("first", texts.originals(setOf(1L))["sms:1"])
        texts.deleteMessage("sms:1") { true }
        assertEquals(mapOf("mms:1" to "second"), store().originals(setOf(1L)))
        assertThrows(IllegalStateException::class.java) { texts.deleteThread(1) { error("no provider") } }
        assertEquals("draft one", store().draft(1))
        for (thread in listOf(1L, 11L)) {
            if (thread == 11L) assertThrows(IllegalStateException::class.java) { texts.deleteThread(thread) { false } }
            else texts.deleteThread(thread) { true }
        }
        assertTrue(store().originals(setOf(1L)).isEmpty())
        assertEquals(mapOf("sms:2" to "third"), store().originals(setOf(11L)))
        assertEquals(mapOf("11" to "draft two"), store().drafts())
    }

    @Test fun aFailedSaveDoesNotReplaceTheOriginalOrTouchTheProvider() {
        val texts = store()
        assertThrows(IllegalStateException::class.java) { texts.edit(1, "mms:1", "original") { false } }
        assertTrue(edits.rows.isEmpty())
        edits.writable = false
        assertThrows(IllegalStateException::class.java) { texts.edit(1, "sms:1", "secret") { fail(); true } }
        unlocked = false
        assertThrows(IllegalStateException::class.java) { texts.setDraft(1, "secret") }
        assertTrue(drafts.rows.isEmpty())
    }

    @Test fun aFailedQuickReplyAppendsOnlyWhenTheOriginalCanBeRead() {
        val texts = store()
        texts.setDraft(1, "earlier")
        val before = drafts.rows.toMap()
        unlocked = false
        assertFalse(texts.keepFailedReply(1, "reply"))
        assertEquals(before, drafts.rows)
        unlocked = true
        drafts.rows["v1:1"] = "unreadable"
        assertFalse(texts.keepFailedReply(1, "reply"))
        assertEquals("unreadable", drafts.rows["v1:1"])
        drafts.rows.putAll(before)
        assertTrue(texts.keepFailedReply(1, "reply"))
        assertEquals("earlier\nreply", store().draft(1))
        drafts.rows["11"] = "older"
        assertTrue(texts.keepFailedReply(11, "reply"))
        assertEquals("older\nreply", store().draft(11))
        assertTrue(texts.keepFailedReply(3, "new"))
        assertEquals("new", store().draft(3))
    }

    @Test fun aDraftIsKnownToBeThereAndPutAwayWithoutTheKey() {
        val texts = store()
        texts.setDraft(1, "waiting to send")
        drafts.rows["11"] = "from an older version"
        unlocked = false
        drafts.writable = false
        assertEquals(listOf(true, true, false), listOf(1L, 11L, 3L).map(texts::hasDraft))
        drafts.writable = true
        for (thread in listOf(1L, 11L)) texts.setDraft(thread, "")
        assertTrue(drafts.rows.isEmpty())
        assertFalse(texts.hasDraft(1) || texts.hasDraft(11))
    }

    @Test fun startupKeepsHiddenAndUnavailableRowsButDropsConfirmedOrphans() {
        val texts = store()
        texts.edit(1, "sms:1", "hidden locally") { true }
        texts.edit(1, "mms:1", "removed elsewhere") { true }
        texts.edit(11, "sms:2", "old conversation") { true }
        messages.remove("mms:1")
        messages["sms:2"] = 3L
        readable = false
        store().migrate()
        assertEquals(3, edits.rows.size)
        readable = true
        store().migrate()
        assertEquals(1, edits.rows.size)
        assertEquals(mapOf("sms:1" to "hidden locally"), store().originals(setOf(1L)))
    }

    @Test fun sealedEditMustRemainSealedEvenWhenEncryptionIsUnavailable() {
        assertEquals("plain", LocalTexts.smsReplacement(false, "plain") { error("not needed") })
        assertThrows(IllegalStateException::class.java) { LocalTexts.smsReplacement(true, "edit") { null } }
        assertThrows(IllegalStateException::class.java) { LocalTexts.smsReplacement(true, "edit") { it } }
        val wire = LocalTexts.smsReplacement(true, "new words") { E2eCrypto.seal(key.encoded, it) }
        assertEquals("new words", E2eCrypto.open(key.encoded, wire))
    }

    @Test fun legacyAndCurrentBackupRulesExcludeEditsDraftsAndTheDatabaseFromEveryDestination() {
        val builder = DocumentBuilderFactory.newInstance().newDocumentBuilder()
        val root = File("src/main")
        val app = builder.parse(root.resolve("AndroidManifest.xml")).getElementsByTagName("application").item(0) as Element
        for ((attr, sections) in mapOf("fullBackupContent" to listOf("full-backup-content"),
            "dataExtractionRules" to listOf("cloud-backup", "device-transfer"))) {
            val name = app.getAttribute("android:$attr").removePrefix("@xml/")
            val xml = builder.parse(root.resolve("res/xml/$name.xml"))
            for (section in sections) {
                val rules = (xml.getElementsByTagName(section).item(0) as Element).getElementsByTagName("exclude")
                val excluded = (0 until rules.length).map { rules.item(it) as Element }
                    .map { it.getAttribute("domain") to it.getAttribute("path") }
                val texts = listOf("edits.xml", "drafts.xml").map { "sharedpref" to it }
                val database = listOf("", "-wal", "-shm").map { "file" to "username_chats.db$it" }
                assertTrue(section, excluded.containsAll(texts + database))
            }
        }
    }
}
