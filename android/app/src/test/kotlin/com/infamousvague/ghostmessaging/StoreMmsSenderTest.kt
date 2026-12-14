package com.infamousvague.ghostmessaging

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Verifies cold/warm MMS sender resolution on the final message page ([Store.finalizeMessagesPage],
 * [Store.MmsSenderLookup]): senders are only resolved for incoming MMS surviving hidden-message filtering and page
 * slicing, compatible batch reads are chunked at 100 with counters, and unsupported/incomplete providers fall back
 * cleanly to per-message queries without repeated failed probes.
 */
class StoreMmsSenderTest {
    private fun sms(id: Long, date: Long, address: String = "+15550000001") = mapOf<String, Any?>(
        "id" to id,
        "kind" to "sms",
        "address" to address,
        "body" to "sms $id",
        "date" to date,
        "outgoing" to false,
    )

    private fun mms(id: Long, date: Long, outgoing: Boolean = false) = mapOf<String, Any?>(
        "id" to id,
        "kind" to "mms",
        "address" to "",
        "body" to "mms $id",
        "date" to date,
        "outgoing" to outgoing,
    )

    @Test
    fun resolvesSendersOnlyForIncomingMmsOnFinalPage() {
        val queriedBatch = ArrayList<List<Long>>()
        val queriedSingle = ArrayList<Long>()
        val sendersById = (1L..10L).associateWith { "+155500000$it" }
        val lookup = Store.MmsSenderLookup(
            queryBatch = { ids ->
                queriedBatch += ids
                ids.mapNotNull { id -> sendersById[id]?.let { id to it } }.toMap()
            },
            querySingle = { id ->
                queriedSingle += id
                sendersById[id] ?: ""
            },
        )

        val rows = mutableListOf(
            // Newest SMS push older MMS off a page of limit = 5.
            sms(100, 1000),
            sms(101, 900),
            // Incoming MMS that survives onto the page.
            mms(1, 850, outgoing = false),
            // Outgoing MMS on the page: must keep "" and trigger zero lookups.
            mms(2, 800, outgoing = true),
            // Hidden incoming MMS with a high date: filtered out before sender lookup.
            mms(3, 950, outgoing = false),
            // Another incoming MMS that survives onto the page.
            mms(4, 750, outgoing = false),
            // Older incoming MMS pushed past limit = 5: must never be queried.
            mms(5, 500, outgoing = false),
            mms(6, 400, outgoing = false),
        )

        val page = Store.finalizeMessagesPage(
            messages = rows,
            hidden = setOf("mms:3"),
            originals = mapOf("mms:1" to "before edit"),
            limit = 5,
            senders = lookup,
        )

        assertEquals(listOf(100L, 101L, 1L, 2L, 4L), page.map { it["id"] as Long })
        assertEquals("+1555000001", page[2]["address"])
        assertEquals(true, page[2]["edited"])
        assertEquals("before edit", page[2]["original"])
        assertEquals("", page[3]["address"])
        assertEquals("+1555000004", page[4]["address"])
        assertNull(page[4]["edited"])

        // Only IDs 1 and 4 were queried (in 1 batch call), never hidden 3, outgoing 2, or off-page 5/6.
        assertEquals(listOf(listOf(1L, 4L)), queriedBatch)
        assertTrue(queriedSingle.isEmpty())
        val coldStats = lookup.stats()
        assertEquals(0, coldStats.cacheHits)
        assertEquals(1, coldStats.batchQueries)
        assertEquals(0, coldStats.singleQueries)
        assertEquals(0, coldStats.batchFallbacks)

        // Second load with the same page hits the warm cache with zero provider queries.
        lookup.resetStats()
        val warmPage = Store.finalizeMessagesPage(
            messages = mutableListOf(mms(1, 850), mms(4, 750)),
            hidden = emptySet(),
            originals = emptyMap(),
            limit = 5,
            senders = lookup,
        )
        assertEquals(listOf("+1555000001", "+1555000004"), warmPage.map { it["address"] })
        val warmStats = lookup.stats()
        assertEquals(2, warmStats.cacheHits)
        assertEquals(0, warmStats.batchQueries)
        assertEquals(0, warmStats.singleQueries)
    }

    @Test
    fun chunksBatchQueriesAtHundredAndCountsQueries() {
        val chunks = ArrayList<Int>()
        val lookup = Store.MmsSenderLookup(
            queryBatch = { ids ->
                chunks += ids.size
                ids.associateWith { "+155500$it" }
            },
            querySingle = { error("single query should not be needed when batch succeeds") },
        )

        val rows = (1L..125L).map { mms(it, 10_000L + it) }.toMutableList()
        val page = Store.finalizeMessagesPage(rows, emptySet(), emptyMap(), limit = 125, senders = lookup)

        assertEquals(125, page.size)
        assertEquals("+155500125", page.first()["address"])
        assertEquals("+1555001", page.last()["address"])
        assertEquals(listOf(100, 25), chunks)
        val stats = lookup.stats()
        assertEquals(2, stats.batchQueries)
        assertEquals(0, stats.singleQueries)
        assertEquals(0, stats.batchFallbacks)
    }

    @Test
    fun fallsBackToPerMessageAndLatchesOffWhenProviderRejectsBatchUri() {
        var batchAttempts = 0
        val singleIds = ArrayList<Long>()
        val lookup = Store.MmsSenderLookup(
            queryBatch = {
                batchAttempts++
                throw IllegalArgumentException("Unrecognized URI content://mms/addr")
            },
            querySingle = { id ->
                singleIds += id
                "+1555111000$id"
            },
        )

        // First cold page probes batch once, falls back cleanly to per-id for 1, 2, 3.
        val first = Store.finalizeMessagesPage(
            messages = mutableListOf(mms(1, 300), mms(2, 200), mms(3, 100)),
            hidden = emptySet(),
            originals = emptyMap(),
            limit = 10,
            senders = lookup,
        )
        assertEquals(listOf("+15551110001", "+15551110002", "+15551110003"), first.map { it["address"] })
        assertEquals(1, batchAttempts)
        assertEquals(listOf(1L, 2L, 3L), singleIds)
        assertEquals(1, lookup.stats().batchFallbacks)

        // Second cold page with brand-new MMS IDs skips batch probing completely.
        val second = Store.finalizeMessagesPage(
            messages = mutableListOf(mms(4, 500), mms(5, 400)),
            hidden = emptySet(),
            originals = emptyMap(),
            limit = 10,
            senders = lookup,
        )
        assertEquals(listOf("+15551110004", "+15551110005"), second.map { it["address"] })
        assertEquals(1, batchAttempts)
        assertEquals(listOf(1L, 2L, 3L, 4L, 5L), singleIds)
        assertEquals(1, lookup.stats().batchQueries)
        assertEquals(5, lookup.stats().singleQueries)
        assertEquals(1, lookup.stats().batchFallbacks)
    }

    @Test
    fun verifiesMissingBatchRowsPerMessageAndDisablesInconsistentBatchProvider() {
        var batchAttempts = 0
        val singleIds = ArrayList<Long>()
        val lookup = Store.MmsSenderLookup(
            queryBatch = { ids ->
                batchAttempts++
                // Broken OEM provider only returns the first row and drops the rest.
                mapOf(ids.first() to "+1555222000${ids.first()}")
            },
            querySingle = { id ->
                singleIds += id
                "+1555222000$id"
            },
        )

        val first = Store.finalizeMessagesPage(
            messages = mutableListOf(mms(10, 300), mms(11, 200)),
            hidden = emptySet(),
            originals = emptyMap(),
            limit = 10,
            senders = lookup,
        )
        assertEquals(listOf("+155522200010", "+155522200011"), first.map { it["address"] })
        assertEquals(1, batchAttempts)
        assertEquals(listOf(11L), singleIds)
        assertEquals(1, lookup.stats().batchFallbacks)

        // Subsequent cold page goes straight to per-message queries.
        val second = Store.finalizeMessagesPage(
            messages = mutableListOf(mms(12, 500), mms(13, 400)),
            hidden = emptySet(),
            originals = emptyMap(),
            limit = 10,
            senders = lookup,
        )
        assertEquals(listOf("+155522200012", "+155522200013"), second.map { it["address"] })
        assertEquals(1, batchAttempts)
        assertEquals(listOf(11L, 12L, 13L), singleIds)
    }

    @Test
    fun emptySenderIsNotCachedAndSingleUncachedMmsSkipsBatchProbe() {
        var batchAttempts = 0
        var singleAttempts = 0
        val lookup = Store.MmsSenderLookup(
            queryBatch = {
                batchAttempts++
                emptyMap()
            },
            querySingle = {
                singleAttempts++
                ""
            },
        )

        val first = Store.finalizeMessagesPage(mutableListOf(mms(42, 100)), emptySet(), emptyMap(), 10, lookup)
        assertEquals("", first.single()["address"])
        assertEquals(0, batchAttempts)
        assertEquals(1, singleAttempts)

        // Empty sender is not cached (matches previous mmsSender semantics).
        val second = Store.finalizeMessagesPage(mutableListOf(mms(42, 100)), emptySet(), emptyMap(), 10, lookup)
        assertEquals("", second.single()["address"])
        assertEquals(0, batchAttempts)
        assertEquals(2, singleAttempts)
        assertEquals(0, lookup.stats().cacheHits)
    }
}
