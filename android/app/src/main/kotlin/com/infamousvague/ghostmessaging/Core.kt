package com.infamousvague.ghostmessaging

import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * The core (native/core) for what Android does where no Flutter runs. The same library as lib/core calls, in this app
 * since Flutter put it there; what goes in and comes out is written as native/core/src/wire.rs has it.
 */
object Core {
    init {
        System.loadLibrary("uplink_core")
    }

    /** What the core's call [name] answers to [request]; null where it has none of that name. */
    private external fun call(name: String, request: ByteArray): ByteArray?

    /**
     * Writes to a new file [out] the pieces of [map] that are in the packages [bases]. Says of each piece whether it is
     * there: 1, or 0.
     */
    fun stageUpdate(map: ByteArray, out: File, bases: List<File>): ByteArray {
        val request = ByteArrayOutputStream()
        fun number(n: Int) = request.write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(n).array())
        fun bytes(b: ByteArray) {
            number(b.size)
            request.write(b)
        }
        bytes(map)
        bytes(out.absolutePath.toByteArray())
        number(bases.size)
        bases.forEach { bytes(it.absolutePath.toByteArray()) }

        val said = ByteBuffer.wrap(checkNotNull(call("stage_update", request.toByteArray()))).order(ByteOrder.LITTLE_ENDIAN)
        val outcome = said.int
        said.int // The number of a call that is answered later, which this one was not.
        val value = ByteArray(said.int).also { said.get(it) }
        check(outcome == 0) { "The core could not: ${String(value)}" }
        return value
    }
}
