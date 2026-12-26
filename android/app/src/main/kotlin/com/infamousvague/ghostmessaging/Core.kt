package com.infamousvague.ghostmessaging

import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * The core (native/core) for what Android does where no Flutter runs. The same library as Dart calls, in this app
 * since Flutter put it there; what goes in and comes out is written as native/core/src/wire.rs has it.
 */
object Core {
    init {
        System.loadLibrary("uplink_core")
    }

    /** What the core's call [name] answers to [request]; null where it has none of that name. */
    private external fun call(name: String, request: ByteArray): ByteArray?

    /** What is written of a call's request, one after the other. */
    private class Request {
        val written = ByteArrayOutputStream()
        fun flag(v: Boolean) = written.write(if (v) 1 else 0)
        fun u32(v: Int) = written.write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(v).array())
        fun i64(v: Long) = written.write(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(v).array())
        fun bytes(v: ByteArray) {
            u32(v.size)
            written.write(v)
        }
        fun text(v: String) = bytes(v.toByteArray())
        fun texts(v: List<String>) {
            u32(v.size)
            v.forEach(::text)
        }
    }

    /** The answer to the call [name], once [write] has written what it asks. */
    private fun ask(name: String, write: Request.() -> Unit): ByteBuffer {
        val said = ByteBuffer.wrap(checkNotNull(call(name, Request().apply(write).written.toByteArray()))).order(ByteOrder.LITTLE_ENDIAN)
        val outcome = said.int
        said.int // The number of a call that is answered later, which none of these is.
        check(outcome == 0) { "The core could not: ${String(said.bytes())}" }
        return said
    }

    private fun ByteBuffer.flag() = get() != 0.toByte()
    private fun ByteBuffer.bytes() = ByteArray(int).also { get(it) }

    /**
     * Writes to a new file [out] the pieces of [map] that are in the packages [bases]. Says of each piece whether it is
     * there: 1, or 0.
     */
    fun stageUpdate(map: ByteArray, out: File, bases: List<File>): ByteArray = ask("stage_update") {
        bytes(map)
        text(out.absolutePath)
        texts(bases.map { it.absolutePath })
    }.bytes()

    /** The sign-in code in [text], its digits alone; null where it has none. */
    fun signInCode(text: String): String? = ask("sign_in_code") { text(text) }.run { if (flag()) String(bytes()) else null }

    /**
     * Whether the list hides the text [text] arriving in [thread] (from [senders], none of them a contact where
     * [stranger]), so that no notification is made for it. [choices] is what lib/plugins/notify_hush.dart wrote.
     */
    fun hushesText(choices: String, thread: Long, senders: List<String>, group: Boolean, stranger: Boolean, text: String): Boolean = ask("hushes_text") {
        text(choices)
        i64(thread)
        texts(senders)
        flag(group)
        flag(stranger)
        text(text)
    }.flag()
}
