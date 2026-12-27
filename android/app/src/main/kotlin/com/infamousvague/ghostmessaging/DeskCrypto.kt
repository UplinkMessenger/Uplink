package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.bytes
import com.infamousvague.ghostmessaging.Core.flag
import org.json.JSONObject
import java.security.PrivateKey
import java.security.interfaces.ECPrivateKey
import java.util.Base64

/** The phone and computer use the same Rust code for offers, key agreement and frames. */
object DeskCrypto {
    const val OFFER_TAG = "GHOSTPAIR1:"
    const val OFFER_LINK = "ghostmsg://pair/"
    const val HELLO: Byte = 1
    const val SEALED: Byte = 2
    const val MAX_FRAME = 1 shl 20
    val MODES = setOf("both", "local", "relay")

    fun hex(bytes: ByteArray): String = bytes.joinToString("") { "%02x".format(it) }
    fun isOffer(text: String): Boolean = text.trim().let { it.startsWith(OFFER_TAG) || it.startsWith(OFFER_LINK, ignoreCase = true) }

    class Offer(val key: ByteArray, val secret: ByteArray, val name: String, val mode: String, val relay: String)

    fun parseOffer(text: String): Offer? {
        val answer = Core.ask("pair_peek") { text(text) }
        if (!answer.flag()) return null
        val value = JSONObject(String(answer.bytes()))
        val decoder = Base64.getDecoder()
        return Offer(decoder.decode(value.getString("k")), decoder.decode(value.getString("s")),
            value.getString("name"), value.getString("mode"), value.getString("relay"))
    }

    private fun label(key: ByteArray, field: String): String = Core.ask("pair_label") {
        bytes(key)
        text(field)
    }.run { check(flag()); String(bytes()) }

    fun pairingId(secret: ByteArray) = id(secret)
    fun pairingChannel(secret: ByteArray) = relayChannel(secret)
    fun pairingToken(secret: ByteArray) = relayToken(secret)
    fun id(pairKey: ByteArray) = label(pairKey, "id")
    fun relayChannel(pairKey: ByteArray) = label(pairKey, "relay channel")
    fun relayToken(pairKey: ByteArray) = label(pairKey, "relay token")
    fun code(pairKey: ByteArray) = label(pairKey, "code")
    fun gen(linkKey: ByteArray) = label(linkKey, "gen")

    private fun scalar(key: PrivateKey): ByteArray {
        val value = (key as ECPrivateKey).s.toByteArray()
        try {
            return ByteArray(32).also { value.copyInto(it, maxOf(0, 32 - value.size), maxOf(0, value.size - 32)) }
        } finally {
            value.fill(0)
        }
    }

    fun pairKey(mine: PrivateKey, minePublic: ByteArray, theirs: ByteArray, secret: ByteArray): ByteArray? {
        val own = scalar(mine)
        try {
            val public = Core.ask("public_key") { bytes(own) }
            if (!public.flag() || !public.bytes().contentEquals(minePublic)) return null
            return Core.ask("pair_shared") { bytes(own); bytes(theirs); bytes(secret) }.run { if (flag()) bytes() else null }
        } finally {
            own.fill(0)
        }
    }

    internal fun keys(pairKey: ByteArray, deskNonce: ByteArray, phoneNonce: ByteArray, mine: PrivateKey, theirs: ByteArray): List<ByteArray>? {
        val own = scalar(mine)
        try {
            val answer = Core.ask("pair_keys") { bytes(pairKey); bytes(own); bytes(theirs); bytes(deskNonce); bytes(phoneNonce) }
            return if (answer.flag()) List(answer.int) { answer.bytes() } else null
        } finally {
            own.fill(0)
        }
    }

    fun sessionKeys(pairKey: ByteArray, deskNonce: ByteArray, phoneNonce: ByteArray, mine: PrivateKey, theirs: ByteArray): Pair<ByteArray, ByteArray>? =
        keys(pairKey, deskNonce, phoneNonce, mine, theirs)?.let { it[0] to it[1] }

    fun nextLink(pairKey: ByteArray, deskNonce: ByteArray, phoneNonce: ByteArray, mine: PrivateKey, theirs: ByteArray): ByteArray? =
        keys(pairKey, deskNonce, phoneNonce, mine, theirs)?.get(2)

    class Channel(private val sendKey: ByteArray, private val receiveKey: ByteArray) {
        private var sent = 0L
        private var received = 0L

        private fun body(key: ByteArray, number: Long, value: ByteArray, read: Boolean): ByteArray? = Core.ask("pair_body") {
            bytes(key)
            i64(number)
            bytes(value)
            flag(read)
        }.run { if (flag()) bytes() else null }

        @Synchronized
        fun seal(text: String): ByteArray = checkNotNull(body(sendKey, sent++, text.toByteArray(), false))

        @Synchronized
        fun open(sealed: ByteArray): String? = body(receiveKey, received, sealed, true)?.let {
            received++
            String(it, Charsets.UTF_8)
        }
    }
}
