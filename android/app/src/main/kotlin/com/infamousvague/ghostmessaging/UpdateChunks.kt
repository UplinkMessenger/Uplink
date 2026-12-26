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
 * An update fetched in the pieces that changed. The release says of each piece how long it is and what it hashes to (a
 * chunk map, tool/lib/update_chunks.mjs); the core (native/core/src/update) takes those that are in a package already
 * here, and the rest are fetched by their place in the file.
 */
object UpdateChunks {
    val MAGIC = "UCMAP01\n".toByteArray(Charsets.US_ASCII)
    const val VERSION = 1
    const val ALGO_FASTCDC32_SHA256 = 1
    const val HEADER_BYTES = 64
    const val ENTRY_BYTES = 36
    const val MAX_MAP_BYTES = 4 * 1024 * 1024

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

    fun validateParams(minChunk: Int, avgBits: Int, maxChunk: Int) {
        if (avgBits < 12 || avgBits > 20) throw IllegalArgumentException("Invalid avgBits: $avgBits")
        val avgChunk = 1 shl avgBits
        if (minChunk < 4096 || minChunk > avgChunk) throw IllegalArgumentException("Invalid minChunk: $minChunk")
        if (maxChunk < avgChunk || maxChunk > MAX_MAP_BYTES) throw IllegalArgumentException("Invalid maxChunk: $maxChunk")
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
            val filled = Core.stageUpdate(mapRaw, outFile, baseFiles).let { had -> BooleanArray(had.size) { had[it] == 1.toByte() } }
            val outcome = RandomAccessFile(outFile, "rw").use { out ->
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
        } catch (e: LinkageError) {
            // An app without its core is one an update should reach all the same.
            return Outcome(false, fallbackReason = "no core: ${e.message}")
        }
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
}
