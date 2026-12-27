package com.infamousvague.ghostmessaging

import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class DeskRecordsTest {
    private val kept = """[{"id":"home","key":"a"},{"id":"office","key":"b","link":"c","next":"d"}]"""

    @Test fun unavailableRecordSurvivesANeighboringWriteAndRetriesAtNextStart() {
        val opened = mutableSetOf<String>()
        assertFalse(DeskRecords.open(kept, opened) { row ->
            check(row.getString("id") != "office")
            opened += row.getString("id")
        })
        assertEquals(setOf("home"), opened)
        val rows = DeskRecords.remaining(kept, opened)
        assertEquals(1, rows.length())
        val office = rows.getJSONObject(0)
        assertEquals("b", office.getString("key"))
        assertEquals("c", office.getString("link"))
        assertEquals("d", office.getString("next"))
        rows.put(JSONObject().put("id", "home").put("key", "updated"))
        val reads = mutableListOf<String>()
        assertTrue(DeskRecords.open(rows.toString(), opened) { reads += it.getString("id") })
        assertEquals(listOf("office"), reads)
    }

    @Test fun deliberateRemovalIncludesRowsThatHaveNotOpened() {
        val pending = DeskRecords.offline(kept, setOf("home"))
        assertEquals(listOf("office"), pending.map { it["id"] })
        assertEquals(setOf("id", "name", "mode", "relay", "since", "seen", "via"), pending.single().keys)
        val removed = DeskRecords.remaining(kept, pending.map { it.getValue("id") as String }.toSet()).toString()
        assertEquals(0, DeskRecords.remaining(removed, setOf("home")).length())
        assertEquals(0, DeskRecords.remaining("[]", setOf("office")).length())
        assertThrows(JSONException::class.java) { DeskRecords.remaining("[", emptySet()) }
    }
}
