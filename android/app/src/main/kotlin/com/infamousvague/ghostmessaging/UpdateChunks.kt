package com.infamousvague.ghostmessaging

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import kotlin.math.min

/**
 * Content-defined chunk map (`UCMAP01`) reader, FastCDC-32 chunker, and incremental HTTP Range
 * reconstructor shared with `tool/lib/update_chunks.mjs` and desktop `update_chunks.dart`.
 *
 * Pure JVM (no Android framework dependencies) so it can be unit-tested directly on the JVM.
 */
object UpdateChunks {
    val MAGIC = "UCMAP01\n".toByteArray(Charsets.US_ASCII)
    const val VERSION = 1
    const val ALGO_FASTCDC32_SHA256 = 1
    const val HEADER_BYTES = 64
    const val ENTRY_BYTES = 36
    const val MAX_MAP_BYTES = 4 * 1024 * 1024
    const val DEFAULT_MIN_CHUNK = 16384
    const val DEFAULT_AVG_BITS = 16
    const val DEFAULT_MAX_CHUNK = 262144
    private val nativeAvailable by lazy {
        try {
            System.loadLibrary("uplink_update")
            true
        } catch (_: UnsatisfiedLinkError) {
            false // Local builds may omit the release library.
        }
    }

    private external fun nativeStage(paths: ByteArray, map: ByteArray): ByteArray?

    internal fun stageNative(output: File, bases: List<File>, map: ByteArray): ByteArray? {
        if (!nativeAvailable) return null
        val paths = (listOf(output) + bases).map { it.absolutePath }
        if (paths.any { it.contains('\u0000') }) return null
        return try {
            nativeStage(paths.joinToString("\u0000").toByteArray(), map)
        } catch (_: UnsatisfiedLinkError) {
            null
        }
    }

    private const val MAX_BASE_SIZE = 500L * 1024L * 1024L

    data class ChunkMapRef(val url: String, val bytes: Long, val sha256: String)
    data class ChunkEntry(val offset: Long, val length: Int, val sha256Hex: String)
    data class ByteRange(val start: Long, val end: Long) {
        val length: Long get() = end - start + 1L
    }

    data class ChunkMap(
        val avgBits: Int,
        val minChunk: Int,
        val maxChunk: Int,
        val fileSize: Long,
        val fileSha256: String,
        val chunks: List<ChunkEntry>,
    )

    data class Outcome(
        val usedIncremental: Boolean,
        val reusedBytes: Long = 0L,
        val downloadedBytes: Long = 0L,
        val rangesFetched: Int = 0,
        val fallbackReason: String? = null,
    )

    val gearTable: IntArray by lazy {
        val table = IntArray(256)
        val md = MessageDigest.getInstance("SHA-256")
        for (block in 0 until 32) {
            md.reset()
            val d = md.digest("uplink-cdc-gear-v1:$block".toByteArray(Charsets.UTF_8))
            for (i in 0 until 8) {
                val o = i * 4
                table[block * 8 + i] =
                    (d[o].toInt() and 0xFF) or
                    ((d[o + 1].toInt() and 0xFF) shl 8) or
                    ((d[o + 2].toInt() and 0xFF) shl 16) or
                    ((d[o + 3].toInt() and 0xFF) shl 24)
            }
        }
        table
    }

    fun validateParams(minChunk: Int, avgBits: Int, maxChunk: Int) {
        if (avgBits < 12 || avgBits > 20) throw IllegalArgumentException("Invalid avgBits: $avgBits")
        val avgChunk = 1 shl avgBits
        if (minChunk < 4096 || minChunk > avgChunk) throw IllegalArgumentException("Invalid minChunk: $minChunk")
        if (maxChunk < avgChunk || maxChunk > MAX_MAP_BYTES) throw IllegalArgumentException("Invalid maxChunk: $maxChunk")
    }

    fun nextChunkLength(buf: ByteArray, pos: Int, avail: Int, minChunk: Int, avgBits: Int, maxChunk: Int): Int {
        if (avail <= minChunk) return avail
        val lim = min(avail, maxChunk)
        val normal = min(lim, 1 shl avgBits)
        val maskS = ((1 shl (avgBits + 1)) - 1) shl (32 - (avgBits + 1))
        val maskL = ((1 shl (avgBits - 1)) - 1) shl (32 - (avgBits - 1))
        val gear = gearTable
        var h = 0
        var i = minChunk - 32
        while (i < minChunk - 1) {
            h = (h shl 1) + gear[buf[pos + i].toInt() and 0xFF]
            i++
        }
        while (i < normal) {
            h = (h shl 1) + gear[buf[pos + i].toInt() and 0xFF]
            if ((h and maskS) == 0) return i + 1
            i++
        }
        while (i < lim) {
            h = (h shl 1) + gear[buf[pos + i].toInt() and 0xFF]
            if ((h and maskL) == 0) return i + 1
            i++
        }
        return lim
    }

    fun chunkBytes(
        data: ByteArray,
        minChunk: Int = DEFAULT_MIN_CHUNK,
        avgBits: Int = DEFAULT_AVG_BITS,
        maxChunk: Int = DEFAULT_MAX_CHUNK,
    ): ChunkMap {
        validateParams(minChunk, avgBits, maxChunk)
        val md = MessageDigest.getInstance("SHA-256")
        val chunks = ArrayList<ChunkEntry>()
        var pos = 0
        while (pos < data.size) {
            val len = nextChunkLength(data, pos, data.size - pos, minChunk, avgBits, maxChunk)
            md.reset()
            md.update(data, pos, len)
            chunks.add(ChunkEntry(pos.toLong(), len, md.digest().toHex()))
            pos += len
        }
        md.reset()
        val fileSha = md.digest(data).toHex()
        return ChunkMap(avgBits, minChunk, maxChunk, data.size.toLong(), fileSha, chunks)
    }

    fun encode(map: ChunkMap): ByteArray {
        validateParams(map.minChunk, map.avgBits, map.maxChunk)
        val out = ByteArray(HEADER_BYTES + map.chunks.size * ENTRY_BYTES)
        val bb = ByteBuffer.wrap(out).order(ByteOrder.BIG_ENDIAN)
        bb.put(MAGIC)
        bb.put(VERSION.toByte())
        bb.put(ALGO_FASTCDC32_SHA256.toByte())
        bb.put(map.avgBits.toByte())
        bb.put(0.toByte())
        bb.putInt(map.minChunk)
        bb.putInt(map.maxChunk)
        bb.putLong(map.fileSize)
        bb.putInt(map.chunks.size)
        bb.put(hexToBytes(map.fileSha256))

        var total = 0L
        for (chunk in map.chunks) {
            if (chunk.length <= 0 || chunk.length > map.maxChunk) {
                throw IllegalArgumentException("Invalid chunk length: ${chunk.length}")
            }
            bb.putInt(chunk.length)
            bb.put(hexToBytes(chunk.sha256Hex))
            total += chunk.length.toLong()
        }
        if (total != map.fileSize) throw IllegalArgumentException("Chunk sum $total != fileSize ${map.fileSize}")
        return out
    }

    fun parse(raw: ByteArray, expectedSize: Long? = null, expectedSha256: String? = null): ChunkMap {
        if (raw.size < HEADER_BYTES || raw.size > MAX_MAP_BYTES) {
            throw IllegalArgumentException("Chunk map size out of bounds: ${raw.size}")
        }
        for (i in MAGIC.indices) {
            if (raw[i] != MAGIC[i]) throw IllegalArgumentException("Invalid chunk map magic")
        }
        val ver = raw[8].toInt() and 0xFF
        val algo = raw[9].toInt() and 0xFF
        val avgBits = raw[10].toInt() and 0xFF
        val flags = raw[11].toInt() and 0xFF
        if (ver != VERSION || algo != ALGO_FASTCDC32_SHA256 || flags != 0) {
            throw IllegalArgumentException("Unsupported chunk map header: v=$ver algo=$algo flags=$flags")
        }
        val bb = ByteBuffer.wrap(raw).order(ByteOrder.BIG_ENDIAN)
        bb.position(12)
        val minChunkLong = bb.int.toLong() and 0xFFFFFFFFL
        val maxChunkLong = bb.int.toLong() and 0xFFFFFFFFL
        if (minChunkLong > Int.MAX_VALUE || maxChunkLong > Int.MAX_VALUE) {
            throw IllegalArgumentException("Chunk bounds overflow")
        }
        val minChunk = minChunkLong.toInt()
        val maxChunk = maxChunkLong.toInt()
        validateParams(minChunk, avgBits, maxChunk)

        val fileSize = bb.long
        if (fileSize < 0L) throw IllegalArgumentException("Negative fileSize")
        val chunkCountLong = bb.int.toLong() and 0xFFFFFFFFL
        val expectedLen = HEADER_BYTES.toLong() + chunkCountLong * ENTRY_BYTES.toLong()
        if (raw.size.toLong() != expectedLen) {
            throw IllegalArgumentException("Chunk map length ${raw.size} != expected $expectedLen")
        }
        val fileShaBytes = ByteArray(32)
        bb.get(fileShaBytes)
        val fileSha = fileShaBytes.toHex()
        if (expectedSize != null && fileSize != expectedSize) {
            throw IllegalArgumentException("Chunk map fileSize $fileSize != expected $expectedSize")
        }
        if (expectedSha256 != null && fileSha != expectedSha256.lowercase()) {
            throw IllegalArgumentException("Chunk map fileSha256 mismatch")
        }

        val chunkCount = chunkCountLong.toInt()
        val chunks = ArrayList<ChunkEntry>(chunkCount)
        var offset = 0L
        val shaBuf = ByteArray(32)
        for (i in 0 until chunkCount) {
            val lenLong = bb.int.toLong() and 0xFFFFFFFFL
            if (lenLong <= 0L || lenLong > maxChunk.toLong()) {
                throw IllegalArgumentException("Invalid chunk $i length: $lenLong")
            }
            bb.get(shaBuf)
            val len = lenLong.toInt()
            chunks.add(ChunkEntry(offset, len, shaBuf.toHex()))
            offset += len.toLong()
        }
        if (offset != fileSize) throw IllegalArgumentException("Chunk sum $offset != fileSize $fileSize")
        return ChunkMap(avgBits, minChunk, maxChunk, fileSize, fileSha, chunks)
    }

    fun planMissingRanges(
        chunks: List<ChunkEntry>,
        filled: BooleanArray,
        gapMergeBytes: Long = 32768L,
        maxRangeBytes: Long = 4L * 1024L * 1024L,
    ): List<ByteRange> {
        val merged = ArrayList<ByteRange>()
        for (i in chunks.indices) {
            if (filled[i]) continue
            val start = chunks[i].offset
            val end = start + chunks[i].length.toLong() - 1L
            if (merged.isNotEmpty() && start - (merged.last().end + 1L) <= gapMergeBytes) {
                merged[merged.lastIndex] = ByteRange(merged.last().start, end)
            } else {
                merged.add(ByteRange(start, end))
            }
        }
        val split = ArrayList<ByteRange>()
        for (r in merged) {
            var cursor = r.start
            while (cursor <= r.end) {
                val blockEnd = min(cursor + maxRangeBytes - 1L, r.end)
                split.add(ByteRange(cursor, blockEnd))
                cursor = blockEnd + 1L
            }
        }
        return split
    }

    /**
     * Attempts to assemble the target artifact into [outFile] by reusing matching chunks from
     * [baseFiles] and fetching only missing byte ranges from [artifactUrl].
     *
     * Returns `Outcome(usedIncremental = false, ...)` on any recoverable issue so the caller can
     * fall back cleanly to a full download.
     */
    fun downloadIncremental(
        artifactUrl: String,
        expectedBytes: Long,
        expectedSha256: String,
        chunkMapUrl: String,
        chunkMapBytes: Long,
        chunkMapSha256: String,
        baseFiles: List<File>,
        outFile: File,
        openConnection: (String) -> HttpURLConnection,
        onProgress: (Long) -> Unit,
        gapMergeBytes: Long = 32768L,
        minReuseRatio: Double = 0.05,
    ): Outcome {
        val targetSha = expectedSha256.lowercase()
        if (baseFiles.isEmpty()) return Outcome(false, fallbackReason = "no local base package")

        val mapRaw: ByteArray
        val map = try {
            mapRaw = fetchChunkMap(chunkMapUrl, chunkMapBytes, chunkMapSha256.lowercase(), openConnection)
            parse(mapRaw, expectedSize = expectedBytes, expectedSha256 = targetSha)
        } catch (e: Exception) {
            return Outcome(false, fallbackReason = "chunk map unavailable: ${e.message}")
        }

        try {
            val flags = stageNative(outFile, baseFiles, mapRaw)
            val outcome = RandomAccessFile(outFile, "rw").use { out ->
                val filled = if (flags != null && flags.size == map.chunks.size) {
                    BooleanArray(flags.size) { flags[it] == 1.toByte() }
                } else {
                    stagePortable(out, map, baseFiles)
                }
                val ranges = planMissingRanges(map.chunks, filled, gapMergeBytes = gapMergeBytes)
                val plannedDownload = ranges.sumOf { it.length }
                val netReused = expectedBytes - plannedDownload
                if (netReused <= 0L || (expectedBytes >= 256L * 1024L && netReused < (expectedBytes * minReuseRatio).toLong())) {
                    return Outcome(false, fallbackReason = "insufficient net reuse ($netReused/$expectedBytes bytes)")
                }

                var got = netReused
                onProgress(got)

                // Pass 2: fetch only missing byte ranges with strict 206 Partial Content verification.
                var validator: String? = null
                val ioBuf = ByteArray(64 * 1024)
                for ((index, range) in ranges.withIndex()) {
                    var offset = range.start
                    var attempt = 0
                    while (offset <= range.end) {
                        val conn = openConnection(artifactUrl)
                        try {
                            conn.setRequestProperty("Accept-Encoding", "identity")
                            conn.setRequestProperty("Range", "bytes=$offset-${range.end}")
                            if (validator != null) conn.setRequestProperty("If-Range", validator)
                            val code = conn.responseCode
                            val cr = conn.getHeaderField("Content-Range")
                            if (code != HttpURLConnection.HTTP_PARTIAL || cr != "bytes $offset-${range.end}/$expectedBytes") {
                                return Outcome(false, fallbackReason = "server refused byte range ($code, $cr)")
                            }
                            if (index == 0 && attempt == 0) {
                                val etag = conn.getHeaderField("ETag")
                                if (etag != null && etag.startsWith("\"")) validator = etag
                            }
                            conn.inputStream.use { input ->
                                while (true) {
                                    val n = input.read(ioBuf)
                                    if (n < 0) break
                                    if (offset + n > range.end + 1L) {
                                        return Outcome(false, fallbackReason = "range response exceeded bounds")
                                    }
                                    out.seek(offset)
                                    out.write(ioBuf, 0, n)
                                    offset += n.toLong()
                                    got += n.toLong()
                                    onProgress(got)
                                }
                            }
                            if (offset <= range.end) {
                                throw IOException("range stopped short at $offset/${range.end}")
                            }
                        } catch (e: IOException) {
                            if (attempt == 0 && offset <= range.end) {
                                attempt++
                            } else {
                                return Outcome(false, fallbackReason = "range transfer failed: ${e.message}")
                            }
                        } finally {
                            conn.disconnect()
                        }
                    }
                }
                out.fd.sync()
                Outcome(true, reusedBytes = netReused, downloadedBytes = plannedDownload, rangesFetched = ranges.size)
            }

            if (outFile.length() != expectedBytes) {
                return Outcome(false, fallbackReason = "assembled size mismatch")
            }
            if (sha256File(outFile) != targetSha) {
                return Outcome(false, fallbackReason = "assembled SHA-256 mismatch")
            }
            return outcome
        } catch (e: Exception) {
            return Outcome(false, fallbackReason = "incremental error: ${e.message}")
        }
    }

    private fun stagePortable(out: RandomAccessFile, map: ChunkMap, baseFiles: List<File>): BooleanArray {
        val wanted = HashMap<String, MutableList<Int>>(map.chunks.size)
        val wantedLengths = HashSet<Int>()
        for (i in map.chunks.indices) {
            val c = map.chunks[i]
            wanted.getOrPut(c.sha256Hex) { ArrayList(1) }.add(i)
            wantedLengths.add(c.length)
        }
        val filled = BooleanArray(map.chunks.size)

        out.setLength(0L)
        val scanBuf = ByteArray(map.maxChunk * 2)
        val md = MessageDigest.getInstance("SHA-256")

        // Pass 1: stream each local base file once in bounded memory and copy matched chunks.
        for (base in baseFiles) {
            if (wanted.isEmpty()) break
            if (!base.isFile || !base.canRead()) continue
            val baseSize = base.length()
            if (baseSize <= 0L || baseSize > MAX_BASE_SIZE) continue
            try {
                base.inputStream().use { input ->
                    var bufLen = 0
                    var pos = 0
                    var eof = false
                    while (wanted.isNotEmpty()) {
                        if (bufLen - pos < map.maxChunk && !eof) {
                            if (pos > 0) {
                                System.arraycopy(scanBuf, pos, scanBuf, 0, bufLen - pos)
                                bufLen -= pos
                                pos = 0
                            }
                            while (bufLen < map.maxChunk) {
                                val n = input.read(scanBuf, bufLen, scanBuf.size - bufLen)
                                if (n < 0) {
                                    eof = true
                                    break
                                }
                                bufLen += n
                            }
                        }
                        val avail = bufLen - pos
                        if (avail == 0) break
                        val len = nextChunkLength(scanBuf, pos, avail, map.minChunk, map.avgBits, map.maxChunk)
                        if (wantedLengths.contains(len)) {
                            md.reset()
                            md.update(scanBuf, pos, len)
                            val key = md.digest().toHex()
                            val indices = wanted.remove(key)
                            if (indices != null) {
                                for (idx in indices) {
                                    val entry = map.chunks[idx]
                                    if (entry.length != len || filled[idx]) continue
                                    out.seek(entry.offset)
                                    out.write(scanBuf, pos, len)
                                    filled[idx] = true
                                }
                            }
                        }
                        pos += len
                    }
                }
            } catch (_: Exception) {
                // Skip an unreadable candidate and continue with remaining bases.
            }
        }
        return filled
    }

    private fun fetchChunkMap(
        url: String,
        expectedBytes: Long,
        expectedSha256: String,
        openConnection: (String) -> HttpURLConnection,
    ): ByteArray {
        if (expectedBytes < HEADER_BYTES.toLong() || expectedBytes > MAX_MAP_BYTES.toLong()) {
            throw IllegalArgumentException("Chunk map size out of bounds: $expectedBytes")
        }
        val conn = openConnection(url)
        try {
            if (conn.responseCode != HttpURLConnection.HTTP_OK) {
                throw IOException("Chunk map answered ${conn.responseCode}")
            }
            val out = ByteArrayOutputStream(expectedBytes.toInt())
            val buf = ByteArray(16 * 1024)
            var got = 0L
            conn.inputStream.use { input ->
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    got += n.toLong()
                    if (got > expectedBytes || got > MAX_MAP_BYTES.toLong()) {
                        throw IOException("Chunk map larger than declared")
                    }
                    out.write(buf, 0, n)
                }
            }
            if (got != expectedBytes) throw IOException("Chunk map stopped short")
            val bytes = out.toByteArray()
            val actualSha = MessageDigest.getInstance("SHA-256").digest(bytes).toHex()
            if (actualSha != expectedSha256) throw IOException("Chunk map SHA-256 mismatch")
            return bytes
        } finally {
            conn.disconnect()
        }
    }

    fun sha256File(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                digest.update(buf, 0, n)
            }
        }
        return digest.digest().toHex()
    }

    private fun ByteArray.toHex(): String {
        val hex = "0123456789abcdef"
        val chars = CharArray(size * 2)
        for (i in indices) {
            val b = this[i].toInt() and 0xFF
            chars[i * 2] = hex[b ushr 4]
            chars[i * 2 + 1] = hex[b and 0x0F]
        }
        return String(chars)
    }

    private fun hexToBytes(hex: String): ByteArray {
        if (hex.length != 64) throw IllegalArgumentException("Expected 64 hex chars")
        val out = ByteArray(32)
        for (i in 0 until 32) {
            out[i] = hex.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
        return out
    }
}
