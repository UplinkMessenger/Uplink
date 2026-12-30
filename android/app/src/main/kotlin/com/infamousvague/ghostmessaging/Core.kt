package com.infamousvague.ghostmessaging

import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URL
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * The core (native/core) for what Android does where no Flutter runs. The same library as Dart calls, in this app
 * since Flutter put it there; what goes in and comes out is written as native/core/src/wire.rs has it.
 */
object Core {
    // Derived at build time from native/core/src/contract.rs so ABI drift fails fast without a manual constant.
    private val CONTRACT: UInt = BuildConfig.CORE_CONTRACT.toUInt()

    init {
        System.loadLibrary("uplink_core")
        val got = contract().toUInt()
        check(got == CONTRACT) {
            "The core library contract mismatch: expected 0x${CONTRACT.toString(16).padStart(8, '0')}, got 0x${got.toString(16).padStart(8, '0')}"
        }
    }

    /** The ABI contract hash of the loaded native core library. */
    external fun contract(): Int

    /** What the core's call [name] answers to [request]; null where it has none of that name. */
    private external fun call(name: String, request: ByteArray): ByteArray?

    /** What is written of a call's request, one after the other. */
    internal class Request {
        val written = ByteArrayOutputStream()
        fun u8(v: Int) = written.write(v)
        fun flag(v: Boolean) = written.write(if (v) 1 else 0)
        fun u32(v: Int) = written.write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(v).array())
        fun i64(v: Long) = written.write(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(v).array())
        fun bytes(v: ByteArray) {
            u32(v.size)
            written.write(v)
        }
        fun text(v: String) = bytes(v.toByteArray())
        fun optionalText(value: String?) {
            flag(value != null)
            if (value != null) text(value)
        }
        fun <T> optional(value: T?, write: Request.(T) -> Unit) {
            flag(value != null)
            if (value != null) write(value)
        }
        fun <T> list(values: List<T>, write: Request.(T) -> Unit) {
            u32(values.size)
            for (value in values) write(value)
        }
        /** A wire vector of numbers starts on an eight-byte boundary, even when empty. */
        fun longs(values: Collection<Long>) {
            u32(values.size)
            while (written.size() % 8 != 0) u8(0)
            values.forEach(::i64)
        }
        fun texts(v: List<String>) {
            u32(v.size)
            v.forEach(::text)
        }
    }

    /** The answer to the call [name], once [write] has written what it asks. */
    internal fun ask(name: String, write: Request.() -> Unit): ByteBuffer {
        val said = ByteBuffer.wrap(checkNotNull(call(name, Request().apply(write).written.toByteArray()))).order(ByteOrder.LITTLE_ENDIAN)
        val outcome = said.int
        said.int // The number of a call that is answered later, which none of these is.
        check(outcome == 0) { "The core could not: ${String(said.bytes())}" }
        return said
    }

    internal fun <T> ByteBuffer.optional(read: ByteBuffer.() -> T): T? = if (flag()) read() else null
    internal fun <T> ByteBuffer.list(read: ByteBuffer.() -> T): List<T> = List(int) { read() }
    /** Only packed numeric vectors use this alignment. Lists of records follow their count directly. */
    internal fun <T> ByteBuffer.numbers(read: ByteBuffer.() -> T): List<T> {
        val count = int
        position((position() + 7) and -8)
        return List(count) { read() }
    }
    internal fun ByteBuffer.flag() = get() != 0.toByte()
    internal fun ByteBuffer.bytes() = ByteArray(int).also { get(it) }

    /**
     * Writes to a new file [out] the pieces of [map] that are in the packages [bases]. Says of each piece whether it is
     * there: 1, or 0.
     */
    fun stageUpdate(map: ByteArray, out: File, bases: List<File>): ByteArray = ask("stage_update") {
        bytes(map)
        text(out.absolutePath)
        texts(bases.map { it.absolutePath })
    }.bytes()

    internal fun ByteBuffer.text() = String(bytes(), Charsets.UTF_8)
    private fun ByteBuffer.optionalText() = if (flag()) text() else null

    // Match the named values in update/plan.rs. The wire represents each by its position in the list.
    enum class UpdateLook { Background, Page, Focus, Manual }
    enum class UpdateAction { Wait, Read, ReadMinimum, Current, Download, Manual, Ready, Restart, Restarting, Failed, Permission, Install }
    private enum class UpdateResponse { Accept, UseResponse, RetryTail, StartOver, Fail }

    fun updateDue(look: UpdateLook, now: Long, last: Long, debug: Boolean, busy: Boolean) = ask("update_due") {
        u8(look.ordinal)
        i64(now)
        i64(last)
        flag(debug)
        flag(busy)
    }.flag()

    fun updateNewer(build: Long, installed: Long) = ask("update_newer") {
        i64(build)
        i64(installed)
    }.flag()

    fun updateAndroid(silentOnly: Boolean, silent: Boolean, permission: Boolean) = ask("update_android") {
        flag(silentOnly)
        flag(silent)
        flag(permission)
    }.run { UpdateAction.values()[get().toInt()] }

    fun versionRequired(least: String, offered: String) = ask("version_required") {
        text(least)
        text(offered)
    }.optionalText()

    private fun sameOrigin(feed: URL, resolved: URL) = ask("update_same_origin") {
        for (url in listOf(feed, resolved)) {
            text(url.protocol)
            text(url.host)
            i64(url.port.toLong())
        }
    }.flag()

    private fun ByteBuffer.updateFile() = UpdateChunks.ChunkMapRef(text(), long, text())

    /** The platform parses URLs. Only a chunk map at the same origin as the feed is used. */
    fun updateDescription(raw: String, base: String): Updater.Release? = ask("update_description") {
        text(raw)
        optionalText(null)
        optionalText(null)
        flag(true)
    }.run {
        if (!flag()) return@run null
        val version = text()
        val build = long
        val minimum = optionalText()
        val file = updateFile()
        optionalText() // A desktop release's signature. Android verifies the APK itself.
        val chunks = if (flag()) updateFile().takeIf {
            runCatching { sameOrigin(URL(base), URL(URL("$base/"), it.url)) }.getOrDefault(false)
        } else null
        Updater.Release(version, build, file.sha256, file.bytes, file.url, minimum, chunks)
    }

    fun updateMapInfo(raw: ByteArray, size: Long?, sha256: String?): UpdateChunks.ChunkMap = ask("update_map_info") {
        bytes(raw)
        flag(size != null)
        if (size != null) i64(size)
        optionalText(sha256)
    }.run {
        require(flag()) { "Invalid update chunk map" }
        val bytes = long
        val hash = text()
        val chunks = List(int) { UpdateChunks.ChunkEntry(long, int) }
        UpdateChunks.ChunkMap(bytes, hash, chunks)
    }

    data class UpdatePlan(val ranges: List<UpdateChunks.ByteRange>, val reused: Long, val incremental: Boolean)

    fun prepareUpdate(map: ByteArray, out: File, bases: List<File>, size: Long, sha256: String, gap: Long, least: Double): UpdatePlan =
        ask("prepare_update") {
            bytes(map)
            text(out.absolutePath)
            texts(bases.map { it.absolutePath })
            i64(size)
            text(sha256)
            i64(gap)
            i64(least.toRawBits())
        }.run {
            val ranges = List(int) { UpdateChunks.ByteRange(long, long) }
            val reused = long
            int // Desktop worker count. Android uses one connection at a time.
            UpdatePlan(ranges, reused, flag())
        }

    fun acceptsRange(status: Int, content: String?, offset: Long, end: Long, size: Long, first: Boolean) = ask("update_response") {
        i64(status.toLong())
        optionalText(content)
        i64(offset)
        i64(end)
        i64(size)
        flag(first)
        flag(true)
    }.run { get().toInt() == UpdateResponse.Accept.ordinal }

    fun retryRange(offset: Long, end: Long, attempt: Int) = ask("update_interrupted") {
        i64(offset)
        i64(end)
        u32(attempt)
        flag(true)
        flag(false)
    }.run { get().toInt() == UpdateResponse.RetryTail.ordinal }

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

    // The order of these two enums follows notices/phone.rs. A wire enum is one byte.
    enum class Peek { RESET, WAIT, SETTLE, FETCH }
    enum class TextNotice { IGNORE, OPEN, CLEAR, HELD, BUBBLE, SHOW }

    fun inboxTone(key: String) = Notifier.Tone.entries[ask("inbox_tone") { text(key) }.get().toInt()]

    fun previews(enabled: Boolean, lock: String, unlocked: Boolean, widget: Boolean, now: Long) = ask("notice_preview") {
        flag(enabled)
        text(lock)
        flag(unlocked)
        flag(widget)
        i64(now)
    }.flag()

    fun quiet(plugin: Boolean, hours: Boolean, everyone: Boolean, stranger: Boolean, hour: Int, words: String) = ask("quiet_text") {
        flag(plugin)
        flag(hours)
        flag(everyone)
        flag(stranger)
        u32(hour)
        text(words)
    }.flag()

    fun textNotice(thread: Long, open: Boolean, muted: Boolean, bubble: Boolean = false, latest: String? = null,
                   hush: String = "", senders: List<String> = emptyList(), stranger: Boolean = false) =
        TextNotice.entries[ask("text_notice") {
            i64(thread)
            flag(open)
            flag(muted)
            flag(bubble)
            flag(latest != null)
            if (latest != null) text(latest)
            text(hush)
            texts(senders)
            flag(stranger)
        }.get().toInt()]

    private fun Request.lines(rows: List<Pair<String, Long>>) {
        u32(rows.size)
        for ((body, at) in rows) {
            text(body)
            i64(at)
        }
    }

    fun recentCodes(rows: List<Pair<String, Long>>, now: Long) = ask("recent_codes") {
        lines(rows)
        i64(now)
    }.run { List(int) { Codes.Held(String(bytes()), long) } }

    fun phoneLines(body: String, rows: List<Pair<String, Long>>, previews: Boolean, now: Long) = ask("phone_lines") {
        text(body)
        lines(rows)
        flag(previews)
        i64(now)
    }.run { List(int) { String(bytes()) to long } }

    fun plain(words: String) = String(ask("words_plain") { text(words) }.bytes())

    fun peekFriends(buddies: String) = ask("peek_friends") { text(buddies) }.flag()

    fun peekAction(held: Int, told: Int, here: Boolean, running: Boolean, chatsOpen: Boolean?) = Peek.entries[ask("peek_action") {
        u32(held)
        u32(told)
        flag(here)
        flag(running)
        optional(chatsOpen) { flag(it) }
    }.get().toInt()]

    fun peekTaken(said: Boolean, held: Int?, here: Boolean, chatsOpen: Boolean?): Boolean? = ask("peek_taken") {
        flag(said)
        optional(held) { u32(it) }
        flag(here)
        optional(chatsOpen) { flag(it) }
    }.optional { flag() }

    fun peekDone(elapsed: Long, since: Long, least: Long, most: Long, quiet: Long) = ask("peek_done") {
        i64(elapsed)
        i64(since)
        i64(least)
        i64(most)
        i64(quiet)
    }.flag()
}
