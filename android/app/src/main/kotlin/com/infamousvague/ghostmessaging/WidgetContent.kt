// What a home screen widget shows, before anything is drawn: its layout at a size, its rows, and when its data is too
// old to show. Nothing here needs Android, so WidgetContentTest.kt runs on a computer.
package com.infamousvague.ghostmessaging

import org.json.JSONObject

internal enum class WidgetSize { COMPACT, STRIP, SQUARE, FULL }

internal fun widgetSize(w: Float, h: Float): WidgetSize = when {
    w >= 225 && h >= 110 -> WidgetSize.FULL
    w >= 225 -> WidgetSize.STRIP
    h >= 110 -> WidgetSize.SQUARE
    else -> WidgetSize.COMPACT
}

/** A launcher can offer any aspect ratio. Keep the layout grid aligned to the
 * native tap regions, but undo the grid's stretch for type, icons and photos. */
internal class WidgetFit(width: Float, height: Float, gridWidth: Float, gridHeight: Float) {
    private val sx = width / gridWidth
    private val sy = height / gridHeight
    private val unit = minOf(kotlin.math.sqrt(sx * sy), minOf(sx, sy) * 1.10f)
    val x = unit / sx
    val y = unit / sy
}

internal data class WidgetAction(val target: String, val description: String)

internal fun JSONObject.rows(kind: String): List<JSONObject> {
    val rows = optJSONArray(kind) ?: return emptyList()
    return (0 until rows.length()).mapNotNull { rows.optJSONObject(it) }
}

internal fun JSONObject.strings(kind: String): List<String> {
    val list = optJSONArray(kind) ?: return emptyList()
    return (0 until list.length()).map { list.optString(it) }
}

internal val JSONObject.name get() = optString("name")
internal val JSONObject.text get() = optString("text")
internal val JSONObject.tap get() = optString("tap", "dashboard")
internal val JSONObject.count get() = optInt("count")
internal val JSONObject.at get() = optLong("at")
internal val JSONObject.network get() = optString("network")
internal fun JSONObject.action() = WidgetAction(tap, listOf(name, text).filter { it.isNotBlank() }.joinToString(", "))

/** Select by stable destination, never by rank. A removed chat stays unavailable. */
internal fun widgetRows(
    snapshot: JSONObject, kind: String, selected: String?, now: Long, permitted: Boolean
): List<JSONObject> {
    if (!permitted) return emptyList()
    val rows = snapshot.rows(kind).filter {
        when (kind) {
            "next" -> it.at > now
            "lounge" -> it.count > 0 && now - snapshot.optLong("generatedAt", now) < 1_800_000L
            else -> true
        }
    }
    if (selected.isNullOrEmpty()) return rows
    if (kind == "networks") {
        val chosen = selected.split(',').mapNotNull { token -> rows.firstOrNull { it.tap == token } }
        return chosen + rows.filterNot { it in chosen }
    }
    return rows.filter { it.tap == selected }
}


// The launcher refreshes periodically even if Uplink is no longer running.
internal fun widgetSnapshot(payload: String?, now: Long): String? {
    if (payload == null) return null
    val stamp = runCatching { JSONObject(payload).getLong("generatedAt") }.getOrNull() ?: return null
    return payload.takeIf { now - stamp in 0L until 86_400_000L }
}
