package com.infamousvague.ghostmessaging

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.security.MessageDigest

/**
 * An update fetched in the pieces that changed. The release says of each piece how long it is and what it hashes to (a
 * chunk map, tool/lib/update_chunks.mjs); the core (native/core/src/update) takes those that are in a package already
 * here, and the rest are fetched by their place in the file.
 */
object UpdateChunks {
    const val HEADER_BYTES = 64
    const val MAX_MAP_BYTES = 4 * 1024 * 1024

    data class ChunkMapRef(val url: String, val bytes: Long, val sha256: String)
    data class ChunkEntry(val offset: Long, val length: Int)
    data class ByteRange(val start: Long, val end: Long) {
        val length: Long get() = end - start + 1L
    }

    data class ChunkMap(
        val fileSize: Long,
        val fileSha256: String,
        val chunks: List<ChunkEntry>,
    )

    data class Outcome(
        val usedIncremental: Boolean,
        val fallbackReason: String? = null,
    )

    fun parse(raw: ByteArray, expectedSize: Long? = null, expectedSha256: String? = null): ChunkMap =
        Core.updateMapInfo(raw, expectedSize, expectedSha256)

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

        val mapRaw = try {
            fetchChunkMap(chunkMapUrl, chunkMapBytes, chunkMapSha256.lowercase(), openConnection)
        } catch (e: Exception) {
            return Outcome(false, fallbackReason = "chunk map unavailable: ${e.message}")
        }

        try {
            val plan = Core.prepareUpdate(mapRaw, outFile, baseFiles, expectedBytes, targetSha, gapMergeBytes, minReuseRatio)
            val netReused = plan.reused
            if (!plan.incremental) return Outcome(false, fallbackReason = "insufficient net reuse ($netReused/$expectedBytes bytes)")
            val outcome = RandomAccessFile(outFile, "rw").use { out ->
                var got = netReused
                onProgress(got)

                // Pass 2: fetch only missing byte ranges with strict 206 Partial Content verification.
                var validator: String? = null
                val ioBuf = ByteArray(64 * 1024)
                for ((index, range) in plan.ranges.withIndex()) {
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
                            if (!Core.acceptsRange(code, cr, offset, range.end, expectedBytes, index == 0 && attempt == 0)) {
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
                            if (Core.retryRange(offset, range.end, attempt)) {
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
                Outcome(true)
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
