package com.infamousvague.ghostmessaging

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * How many of a conversation's messages are unread, which its notification puts on the app's icon ([Store.unread]): counted
 * from when each came, on which side and whether it is read, it is what reading three hundred of them whole counted.
 */
class UnreadTest {
    private class Row(val kind: String, val id: Long, val date: Long, val outgoing: Boolean, val read: Boolean)

    /** What Android gives of [rows]: the newest [limit] of each kind, the texts and then the picture messages. */
    private fun given(rows: List<Row>, limit: Int) = listOf("sms", "mms").flatMap { kind -> rows.filter { it.kind == kind }.sortedByDescending { it.date }.take(limit) }

    /** As Store.messages has a message: its words, who sent it, what is in it. */
    private fun whole(r: Row) = mapOf<String, Any?>(
        "id" to r.id, "kind" to r.kind, "address" to if (r.kind == "sms") "+15550000001" else "", "body" to "message ${r.id}", "encrypted" to false, "notice" to null,
        "date" to r.date, "outgoing" to r.outgoing, "state" to if (r.outgoing) "sent" else "received", "read" to r.read, "via" to null, "parts" to emptyList<Any>(),
    )

    private fun light(r: Row) = mapOf<String, Any?>("id" to r.id, "kind" to r.kind, "date" to r.date, "outgoing" to r.outgoing, "read" to r.read)

    private fun byReading(rows: List<Row>, hidden: Set<String>, limit: Int): Int {
        val senders = Store.MmsSenderLookup(queryBatch = { ids -> ids.associateWith { "+15550000002" } }, querySingle = { "+15550000002" })
        return Store.finalizeMessagesPage(given(rows, limit).map(::whole).toMutableList(), hidden, mapOf("sms:1" to "before edit"), limit, senders)
            .count { !(it["outgoing"] as Boolean) && !(it["read"] as Boolean) }
    }

    private fun counted(rows: List<Row>, hidden: Set<String>, limit: Int) = Store.unreadOf(Store.newest(given(rows, limit).map(::light).toMutableList(), hidden, limit))

    @Test
    fun itIsWhatReadingThemWholeCounts() {
        val by = java.util.Random(4)
        var some = 0; var fewer = 0
        repeat(3_000) {
            // Their dates close enough that many are the same.
            val rows = List(by.nextInt(60)) { i -> Row(if (by.nextInt(3) == 0) "mms" else "sms", i + 1L, by.nextInt(40) * 1000L, by.nextInt(3) == 0, by.nextInt(3) == 0) }
            val hidden = rows.filter { by.nextInt(8) == 0 }.mapTo(HashSet()) { "${it.kind}:${it.id}" }
            val limit = intArrayOf(1, 8, 25, 300)[by.nextInt(4)]
            val now = counted(rows, hidden, limit)
            assertEquals("of ${rows.size}, $hidden hidden, the newest $limit", byReading(rows, hidden, limit), now)
            if (now > 0) some++
            if (now < rows.count { !it.outgoing && !it.read }) fewer++
        }
        assertTrue("$some had unread ones, $fewer had more than were counted", some > 1_000 && fewer > 500)
    }

    @Test
    fun ofMoreThanThreeHundredTheNewestThreeHundredCount() {
        val texts = (1L..400L).map { Row("sms", it, it * 60_000, outgoing = false, read = false) }
        assertEquals(300, counted(texts, emptySet(), 300))
        assertEquals("one that is hidden makes no room for an older one", 299, counted(texts, setOf("sms:400"), 300))
        val pictures = (1L..200L).map { Row("mms", it, it * 60_000 + 30_000, outgoing = false, read = it <= 150) }
        for (hidden in listOf(emptySet(), setOf("sms:400", "mms:200", "mms:3"))) {
            assertEquals(byReading(texts + pictures, hidden, 300), counted(texts + pictures, hidden, 300))
        }
    }
}
