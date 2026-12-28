package com.infamousvague.ghostmessaging

import android.content.Context
import org.json.JSONObject

/** Messages can arrive when no Flutter engine is running. Read the same
 * per-device index, including all sources of a linked conversation. */
internal object HiddenChats {
    const val RECORD = "hidden_chats_v1"

    fun keys(record: String?): Set<String> {
        if (record.isNullOrEmpty()) return emptySet()
        val groups = JSONObject(record).getJSONObject("groups")
        return buildSet {
            for (key in groups.keys()) {
                add(key)
                val members = groups.getJSONArray(key)
                for (i in 0 until members.length()) add(members.getString(i))
            }
        }
    }

    fun record(context: Context): String? {
        if (!AccountVault.contains(context, RECORD)) return null
        return checkNotNull(AccountVault.read(context, RECORD))
    }

    fun read(context: Context): Set<String> = keys(record(context))

    fun hidden(context: Context, key: String): Boolean =
        runCatching { key in read(context) }.getOrDefault(true)

    fun keep(context: Context, value: String) {
        val added = keys(value) - read(context)
        AccountVault.keep(context, RECORD, value)
        if (added.isEmpty()) return
        for (key in added) {
            runCatching {
                when {
                    key.startsWith("t:") -> Notifier.cancel(context, key.substring(2).toLong(), redraw = false)
                    key.startsWith("n:") -> Notifier.cancelInbox(context, key.substring(2))
                }
            }
        }
        GhostWidgets.publish(context, null)
    }
}
