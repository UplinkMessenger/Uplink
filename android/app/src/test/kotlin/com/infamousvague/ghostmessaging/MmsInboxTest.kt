package com.infamousvague.ghostmessaging

import org.junit.Assert.assertEquals
import org.junit.Test

/** In-memory provider. No telephony, notifications or carrier acknowledgement is invoked. */
class MmsInboxTest {
    private fun sound(n: Int) = Pdu.Part("audio/mp4", byteArrayOf(1, 2, n.toByte()))
    private fun layout() = Pdu.Part("application/smil", "<smil/>".toByteArray())
    private fun note(id: String? = "m1", sender: String = "Ada", parts: List<Pdu.Part> = listOf(layout(), sound(3))) =
        Pdu.Message(Pdu.RETRIEVE_CONF, messageId = id, from = sender, date = 417L, parts = parts)

    @Test fun aRepeatedVoiceDownloadIsAcknowledgedButStoredAndAnnouncedOnce() {
        val rows = mutableListOf<List<Pdu.Part>>()
        fun receive() = MmsInbox.keep(7, 2, note(), { rows.asSequence() }) {
            // A provider need not return parts in the order they arrived.
            rows.add(listOf(sound(3), layout()))
            true
        }
        val downloads = listOf(receive(), receive())
        assertEquals(listOf(MmsInbox.Result.ADDED, MmsInbox.Result.ALREADY_KEPT), downloads)
        assertEquals(1, rows.size)
    }

    @Test fun partialOrDifferentRecordingsAreNotSuppressed() {
        val old = MmsInbox.Receipt(7, 2, "Ada", "m1", 417L, null)
        fun receive(
            message: Pdu.Message = note(), thread: Long = 7, sub: Int = 2,
            saved: List<Pdu.Part> = listOf(sound(3), layout()),
        ) = MmsInbox.keep(thread, sub, message, { key -> if (key == old) sequenceOf(saved) else emptySequence() }) { true }

        assertEquals(MmsInbox.Result.ADDED, receive(note(null)))
        assertEquals(MmsInbox.Result.ADDED, receive(note("other")))
        assertEquals(MmsInbox.Result.ADDED, receive(note(sender = "Bea")))
        assertEquals(MmsInbox.Result.ADDED, receive(sub = 3))
        assertEquals(MmsInbox.Result.ADDED, receive(thread = 8))
        assertEquals(MmsInbox.Result.ADDED, receive(saved = listOf(layout())))
        assertEquals(MmsInbox.Result.ADDED, receive(saved = listOf(sound(4), layout())))
        assertEquals(MmsInbox.Result.ADDED, receive(saved = listOf(sound(3), sound(3))))
        assertEquals(MmsInbox.Result.ADDED, receive(saved = listOf(layout(), Pdu.Part("audio/mp4", byteArrayOf(1, 2)))))
        assertEquals(MmsInbox.Result.ADDED, receive(
            note(parts = listOf(sound(3), sound(3), sound(4))),
            saved = listOf(sound(3), sound(4), sound(4)),
        ))
        assertEquals(MmsInbox.Result.ADDED, MmsInbox.keep(7, 2, note(), { error("Provider unavailable") }) { true })
        assertEquals(MmsInbox.Result.FAILED, MmsInbox.keep(7, 2, note(), { emptySequence() }) { false })
    }

    @Test fun ordinaryMmsAndRecordingsWithoutAnIdentityDoNotLookUpOtherMessages() {
        for (message in listOf(note(parts = listOf(layout())), note(null), note(" "), note(sender = ""))) {
            val result = MmsInbox.keep(7, 2, message, { throw AssertionError("Unexpected lookup") }) { true }
            assertEquals(MmsInbox.Result.ADDED, result)
        }
    }
}
