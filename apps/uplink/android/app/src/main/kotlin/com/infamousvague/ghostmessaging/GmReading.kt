package com.infamousvague.ghostmessaging

import org.json.JSONObject
import java.util.concurrent.CompletableFuture

// How Google Messages is read whole (GmWeb.sync), apart from Android and from the helper that is asked: when a reading
// runs, what it asks and tells of, and what is written of a message told of again.

/** The readings of Google Messages whole: each is [read], made as often as it is asked for. */
internal class Readings(private val read: () -> Unit) {
    fun ask() = read()

    /** One question of a reading's: [put] asks it and waits, and hands over the future it waits on. */
    fun <T> question(put: ((CompletableFuture<*>) -> Unit) -> T): T = put {}
}

/**
 * One reading: the newest hundred conversations, then the newest thirty messages of the newest twenty-five of them. [ask]
 * asks the helper, [own] gives this phone's own numbers, [conversation] and [message] keep what is read and give the
 * thread the screens are to be told of, and [changed] tells them. False where Google Messages gave no conversations.
 */
internal fun <O> readWhole(
    ask: (op: String, args: Map<String, Any?>) -> JSONObject,
    own: () -> O,
    conversation: (JSONObject, O) -> Long?,
    message: (JSONObject) -> Long?,
    changed: (Long) -> Unit,
): Boolean {
    val list = ask("conversations", mapOf("count" to 100)).optJSONArray("items") ?: return false
    for (i in 0 until list.length()) conversation(list.getJSONObject(i), own())
    for (i in 0 until minOf(list.length(), 25)) {
        val conv = list.getJSONObject(i).getString("id")
        val ms = ask("messages", mapOf("conv" to conv, "count" to 30)).optJSONArray("items") ?: continue
        for (j in 0 until ms.length()) message(ms.getJSONObject(j))?.let(changed)
    }
    changed(-1)
    return true
}

/** A message as the bridge's table has it, as far as Google Messages telling of it again can change it. */
internal data class KeptMessage(val status: String?, val media: String?, val reactions: String?, val read: Boolean, val text: String?)

/**
 * What is written over a message kept already ([have]) as it is told of again, by column: its status and its reactions as
 * they are now, its pictures where it has any, that it is read once it is, and its words where it has some.
 */
internal fun toldAgain(have: KeptMessage?, status: String, media: String?, reactions: String?, read: Boolean, text: String): Map<String, Any?> = buildMap {
    put("status", status)
    put("reactions", reactions)
    if (media != null) put("media", media)
    if (read) put("read", 1)
    if (text.isNotBlank()) put("text", text)
}
