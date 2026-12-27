package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.bytes
import com.infamousvague.ghostmessaging.Core.list
import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text
import java.nio.charset.Charset

/**
 * The MMS wire format (OMA MMS Encapsulation 1.2 over WAP-230 WSP), as much of it as an SMS app needs: reading a
 * notification (m-notification-ind) and a downloaded message (m-retrieve-conf), and writing a message to send
 * (m-send-req) and the acknowledgement of a download (m-notifyresp-ind). Android does the radio and the MMSC's HTTP
 * (SmsManager.sendMultimediaMessage / downloadMultimediaMessage); it leaves the bytes to the app, and its own
 * encoder (com.google.android.mms) is not public.
 *
 * Every header value reads by one rule (WSP 8.4.1.2), which is how unknown headers are skipped safely:
 * 0..30 a length of that many bytes follows; 31 a uintvar length follows; 32..127 a NUL-terminated text; 128..255 a
 * one-byte short integer.
 */
object Pdu {
    // Message types (X-Mms-Message-Type).
    const val SEND_REQ = 0x80
    const val NOTIFICATION_IND = 0x82
    const val NOTIFYRESP_IND = 0x83
    const val RETRIEVE_CONF = 0x84
    /** The MMSC saying a message reached someone's phone (asked for with X-Mms-Delivery-Report). */
    const val DELIVERY_IND = 0x86
    /** Someone's phone saying they read a message (asked for with X-Mms-Read-Report; few phones answer). */
    const val READ_ORIG_IND = 0x88

    /** IANA MIBenum charsets an MMS uses. */
    fun charsetOf(mib: Int): Charset = when (mib) {
        3 -> Charsets.US_ASCII
        4 -> Charsets.ISO_8859_1
        1000, 1015 -> Charsets.UTF_16
        1013 -> Charsets.UTF_16BE
        1014 -> Charsets.UTF_16LE
        else -> Charsets.UTF_8
    }

    /** One part of a multipart body: a text, a picture, the SMIL layout. [charset] is an IANA MIBenum (106: UTF-8). */
    class Part(
        val contentType: String,
        val data: ByteArray,
        val charset: Int = 106,
        val name: String? = null,
        val contentLocation: String? = null,
        val contentId: String? = null,
    ) {
        val isText get() = contentType.startsWith("text/plain")
        val isSmil get() = contentType == "application/smil"
        fun text(): String = String(data, charsetOf(charset))
    }

    /** A message as read: [type] is one of the message types above, and only the headers that kind carries are set. */
    class Message(
        val type: Int,
        val transactionId: String? = null,
        val contentLocation: String? = null,
        val messageId: String? = null,
        val from: String? = null,
        val to: List<String> = emptyList(),
        val cc: List<String> = emptyList(),
        val subject: String? = null,
        /** Seconds since 1970, as the MMS provider keeps it. */
        val date: Long? = null,
        val contentType: String? = null,
        val status: Int? = null,
        val parts: List<Part> = emptyList(),
        /** X-Mms-Read-Status of a read report: 0x80 read, 0x81 deleted without being read. */
        val readStatus: Int? = null,
        /** X-Mms-Response-Status of a carrier's answer to a message sent: 0x80 accepted, anything else refused. */
        val responseStatus: Int? = null,
        /** The carrier's own words with it (X-Mms-Response-Text), where it gave any. */
        val responseText: String? = null,
    )

    fun parse(bytes: ByteArray): Message = requireNotNull(Core.ask("pdu_read") { bytes(bytes) }.optional {
        Message(
            get().toInt() and 255,
            optional { text() }, optional { text() }, optional { text() }, optional { text() },
            list { text() }, list { text() }, optional { text() }, optional { long }, optional { text() },
            optional { get().toInt() and 255 },
            list { Part(text(), bytes(), int, optional { text() }, optional { text() }, optional { text() }) },
            optional { get().toInt() and 255 }, optional { get().toInt() and 255 }, optional { text() },
        )
    }) { "Invalid picture message" }

    fun sendReq(recipients: List<String>, parts: List<Part>, subject: String? = null, deliveryReport: Boolean = false, readReport: Boolean = false): ByteArray =
        Core.ask("pdu_send") {
            texts(recipients)
            list(parts) { part ->
                text(part.contentType)
                bytes(part.data)
                u32(part.charset)
                optional(part.name) { text(it) }
                optional(part.contentLocation) { text(it) }
                optional(part.contentId) { text(it) }
            }
            optional(subject) { text(it) }
            flag(deliveryReport)
            flag(readReport)
            i64(System.currentTimeMillis())
        }.bytes()

    fun notifyRespInd(transactionId: String): ByteArray = Core.ask("pdu_ack") { text(transactionId) }.bytes()
}
