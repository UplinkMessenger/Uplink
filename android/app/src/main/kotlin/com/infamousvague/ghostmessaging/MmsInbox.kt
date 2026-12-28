package com.infamousvague.ghostmessaging

/** Persistence shared by current downloads and a later attempt to read a saved PDU. */
internal object MmsInbox {
    data class Receipt(val thread: Long, val subscription: Int, val from: String, val id: String, val date: Long?, val subject: String?)
    enum class Result { ADDED, ALREADY_KEPT, FAILED }

    fun keep(
        thread: Long,
        subscription: Int,
        message: Pdu.Message,
        previous: (Receipt) -> Sequence<List<Pdu.Part>>,
        insert: () -> Boolean,
    ): Result {
        val from = message.from
        val id = message.messageId
        fun add() = if (insert()) Result.ADDED else Result.FAILED
        if (message.type != Pdu.RETRIEVE_CONF || from.isNullOrBlank() || id.isNullOrBlank() ||
            message.parts.none { it.contentType.startsWith("audio/", ignoreCase = true) && it.data.isNotEmpty() }
        ) return add()

        val key = Receipt(thread, subscription, from, id, message.date, message.subject?.takeIf { it.isNotBlank() })
        // The live receiver and a replay of the saved PDU can run on separate workers.
        // Complete the provider write before the next worker looks for the same message.
        return synchronized(this) {
            val repeated = try {
                previous(key).any { sameParts(message.parts, it) }
            } catch (_: Exception) {
                // A failed provider read cannot establish that the recording is safe to skip.
                false
            }
            if (repeated) Result.ALREADY_KEPT else add()
        }
    }

    // Android can reorder the parts (in particular SMIL). Match each part exactly once.
    private fun sameParts(incoming: List<Pdu.Part>, stored: List<Pdu.Part>): Boolean {
        if (incoming.size != stored.size) return false
        val unmatched = stored.toMutableList()
        for (part in incoming) {
            val index = unmatched.indexOfFirst {
                it.contentType.equals(part.contentType, ignoreCase = true) && it.data.contentEquals(part.data)
            }
            if (index < 0) return false
            unmatched.removeAt(index)
        }
        return true
    }
}
