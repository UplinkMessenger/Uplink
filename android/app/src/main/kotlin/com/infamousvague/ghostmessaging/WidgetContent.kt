// What a home screen widget shows, before anything is drawn: its layout at a size, its rows, and when its data is too
// old to show. Nothing here needs Android, so WidgetContentTest.kt runs on a computer.
package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.flag
import com.infamousvague.ghostmessaging.Core.list
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text
import org.json.JSONArray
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
    val rows = JSONArray(Core.ask("home_rows") {
        text(snapshot.toString())
        text(kind)
        optional(selected) { text(it) }
        i64(now)
        flag(permitted)
    }.text())
    return List(rows.length()) { rows.getJSONObject(it) }
}

internal fun widgetSnapshot(payload: String?, now: Long, permitted: Boolean = true, installed: Boolean = true): String? =
    payload?.takeIf { Core.ask("home_valid") {
        text(it)
        i64(now)
        flag(permitted)
        flag(installed)
    }.flag() }

/** Android supplies its local counts. The core can update only rows the launcher was already permitted to show. */
internal fun widgetRefresh(data: JSONObject, now: Long, permitted: Boolean, live: List<Map<*,*>>): JSONObject? =
    Core.ask("home_refresh") {
        text(data.toString())
        i64(now)
        flag(permitted)
        list(live.filter { it["id"] is Long }) { row ->
            i64(row["id"] as Long)
            flag(row["unread"] == true)
            flag(row["archived"] == true)
            flag(row["blocked"] == true)
        }
    }.optional { JSONObject(text()) }

internal fun widgetLocalLimit(data: JSONObject, installed: List<String>, permitted: Boolean, now: Long): Int? =
    Core.ask("home_local_limit") {
        text(data.toString())
        texts(installed)
        flag(permitted)
        i64(now)
    }.optional { int }

/** Only update threads already admitted by the dashboard. Recheck access after the store answers. */
internal fun widgetWithLocalCounts(
    data: JSONObject, installed: List<String>, permitted: () -> Boolean,
    now: () -> Long = System::currentTimeMillis, conversations: (Int) -> List<*>?
): JSONObject = runCatching {
    val limit = widgetLocalLimit(data, installed, permitted(), now()) ?: return@runCatching data
    val items = try {
        conversations(limit)
    } catch (_: SecurityException) {
        return@runCatching JSONObject()
    } catch (_: Exception) {
        // Counts are optional. The drawing pass still checks visibility and expiry for every row.
        null
    } ?: return@runCatching data
    widgetRefresh(data, now(), permitted(), items.filterIsInstance<Map<*,*>>()) ?: JSONObject()
}.getOrElse { JSONObject() }

internal data class WidgetMenu(val show: Boolean, val multiple: Boolean, val checked: List<String>)

internal fun widgetMenu(kind: String, pin: Boolean, previews: Boolean, selection: String): WidgetMenu? =
    Core.ask("home_choice") {
        text(kind)
        flag(pin)
        flag(previews)
        text(selection)
    }.optional { WidgetMenu(flag(), flag(), list { text() }) }

internal data class WidgetPick(val save: Boolean, val selection: String?)

internal fun widgetPick(kind: String, selection: String, token: String?): WidgetPick? =
    Core.ask("home_pick") {
        text(kind)
        text(selection)
        optionalText(token)
    }.optional { WidgetPick(flag(), optional { text() }) }
