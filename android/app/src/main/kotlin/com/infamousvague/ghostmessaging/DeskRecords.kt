package com.infamousvague.ghostmessaging

import org.json.JSONArray
import org.json.JSONObject

/** The array in Android preferences. Keep unopened rows in their original sealed form.
 * Callers hold the same lock for loading, saving and deliberate removal. */
internal object DeskRecords {
    fun open(kept: String, loaded: Set<String>, read: (JSONObject) -> Unit): Boolean {
        val rows = JSONArray(kept)
        var complete = true
        for (index in 0 until rows.length()) {
            val row = rows.optJSONObject(index) ?: continue
            if (row.optString("id") in loaded) continue
            try {
                read(row)
            } catch (_: Exception) {
                complete = false
            }
        }
        return complete
    }

    /** Account recovery enumerates this list before removing all computers. Keys are never needed
     * to display or forget a record. A broken array must report a read failure, not an empty list. */
    fun offline(kept: String, loaded: Set<String>): List<Map<String, Any?>> {
        val rows = remaining(kept, loaded)
        return List(rows.length()) { i ->
            val row = rows.getJSONObject(i)
            mapOf(
                "id" to row.getString("id"), "name" to row.optString("name", "A computer"),
                "mode" to row.optString("mode", "both"), "relay" to row.optString("relay"),
                "since" to row.optLong("since"), "seen" to row.optLong("seen"), "via" to null,
            )
        }.distinctBy { it["id"] }
    }

    /** Read the current file, so a later save cannot recreate a deleted row from a stale copy.
     * If the array itself is unreadable, fail before the editor can replace it. */
    fun remaining(kept: String, replaced: Set<String>): JSONArray {
        val rows = JSONArray(kept)
        val remaining = JSONArray()
        for (index in 0 until rows.length()) {
            val id = rows.optJSONObject(index)?.optString("id")
            if (id == null || id !in replaced) remaining.put(rows.get(index))
        }
        return remaining
    }
}
