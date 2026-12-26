// App updates fetched in changed pieces (UpdateChunks.kt), falling back on the whole file where a piece is wrong. By the
// core itself, which app/build.gradle.kts builds for this computer before the tests.
package com.infamousvague.ghostmessaging

import com.sun.net.httpserver.HttpServer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.URL
import java.nio.file.Files
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

class UpdateChunksTest {

    private fun deterministicBytes(length: Int, seed: Int = 0x12345678): ByteArray {
        val out = ByteArray(length)
        var s = seed
        for (i in 0 until length) {
            s = s * 1664525 + 1013904223
            out[i] = (s ushr 24).toByte()
        }
        return out
    }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    /** The map of [data], by the program that makes a release's. */
    private fun mapOf(data: ByteArray): ByteArray {
        val file = Files.createTempFile("package", ".apk").toFile().apply { writeBytes(data) }
        try {
            val made = ProcessBuilder(System.getProperty("uplink.core") + "/update_map", file.path).start()
            return made.inputStream.readBytes().also { assertEquals(0, made.waitFor()) }
        } finally {
            file.delete()
        }
    }

    @Test
    fun aMapReadsAsItWasMade() {
        val data = deterministicBytes(200_000)
        val map = UpdateChunks.parse(mapOf(data), expectedSize = data.size.toLong(), expectedSha256 = sha256Hex(data))
        assertEquals("963f21c518dd9b178077d6e9124a0a716d9b3b7115f994ee8eaf2c5f18c16652", map.fileSha256)
        assertEquals(listOf(72931, 39793, 68919, 18357), map.chunks.map { it.length })
        assertEquals(data.size.toLong(), map.fileSize)
    }

    @Test
    fun aRetryClearsAbandonedApkPartialsAndKeepsCompleteBases() {
        val dir = Files.createTempDirectory("android-update-retry").toFile()
        try {
            val base = File(dir, "ghost-messaging-10.apk").apply { writeText("complete") }
            val old = File(dir, "ghost-messaging-11.apk.part").apply { writeText("interrupted") }
            val retry = File(dir, "ghost-messaging-12.apk.part").apply { writeText("interrupted") }
            clearPartialApks(dir)
            assertEquals("complete", base.readText())
            assertFalse(old.exists())
            assertTrue(retry.createNewFile())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun thePiecesOfAPackageAlreadyHereAreTaken() {
        val dir = Files.createTempDirectory("android-ucm").toFile()
        try {
            val data = deterministicBytes(1200000)
            val map = mapOf(data)
            val base = File(dir, "old ü.apk").apply { writeBytes(data) }
            val partial = File(dir, "ghost-messaging-12.apk.part").apply { writeText("interrupted") }
            clearPartialApks(dir)
            val had = Core.stageUpdate(map, partial, listOf(base))
            assertArrayEquals(ByteArray(UpdateChunks.parse(map).chunks.size) { 1 }, had)
            assertArrayEquals(data, partial.readBytes())
            val said = runCatching { Core.stageUpdate(ByteArray(3), partial, listOf(base)) }.exceptionOrNull()
            assertTrue("$said", said is IllegalStateException)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun incrementalReconstructionSavesBandwidthAndFallsBackOnErrors() {
        val dir = Files.createTempDirectory("android-inc-test").toFile()
        val head = deterministicBytes(900 * 1024, 0x10101010)
        val mid1 = deterministicBytes(150 * 1024, 0x20202020)
        val mid2 = deterministicBytes(220 * 1024, 0x30303030)
        val tail = deterministicBytes(1000 * 1024, 0x40404040)
        val v1 = head + mid1 + tail
        val v2 = head + mid2 + tail

        val encodedMap = mapOf(v2)
        val map = UpdateChunks.parse(encodedMap)
        val mapSha = sha256Hex(encodedMap)

        val mapStatus = AtomicInteger(200)
        val corruptMap = AtomicBoolean(false)
        val ignoreRange = AtomicBoolean(false)
        val corruptRangeOnce = AtomicBoolean(false)
        val bytesServed = AtomicLong(0L)
        val rangeCount = AtomicInteger(0)

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/chunks/${map.fileSha256}.ucm") { ex ->
            val st = mapStatus.get()
            if (st != 200) {
                ex.sendResponseHeaders(st, -1)
            } else {
                val payload = if (corruptMap.get()) encodedMap.copyOf().also { it[0] = 0 } else encodedMap
                ex.sendResponseHeaders(200, payload.size.toLong())
                ex.responseBody.use { it.write(payload) }
            }
            ex.close()
        }
        server.createContext("/app.apk") { ex ->
            val range = ex.requestHeaders.getFirst("Range")
            if (range == null || ignoreRange.get()) {
                bytesServed.addAndGet(v2.size.toLong())
                ex.sendResponseHeaders(200, v2.size.toLong())
                ex.responseBody.use { it.write(v2) }
            } else {
                rangeCount.incrementAndGet()
                val parts = range.removePrefix("bytes=").split("-").map { it.toInt() }
                val start = parts[0]
                val end = parts[1]
                val slice = v2.copyOfRange(start, end + 1)
                if (corruptRangeOnce.compareAndSet(true, false)) {
                    slice[0] = (slice[0].toInt() xor 0xFF).toByte()
                }
                bytesServed.addAndGet(slice.size.toLong())
                ex.responseHeaders.add("ETag", "\"v2\"")
                ex.responseHeaders.add("Content-Range", "bytes $start-$end/${v2.size}")
                ex.sendResponseHeaders(206, slice.size.toLong())
                ex.responseBody.use { it.write(slice) }
            }
            ex.close()
        }
        server.start()
        try {
            val baseUrl = "http://127.0.0.1:${server.address.port}"
            val opener: (String) -> HttpURLConnection = { u ->
                (URL(u).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 5_000
                    readTimeout = 10_000
                    useCaches = false
                    instanceFollowRedirects = false
                }
            }
            val baseFile = File(dir, "base.apk").apply { writeBytes(v1) }
            val wrongBase = File(dir, "wrong.apk").apply { writeBytes(deterministicBytes(v1.size, 0x77777777)) }
            val outFile = File(dir, "out.apk.part")

            // Happy path: reconstruct from baseFile (even when wrongBase is listed first).
            val progress = ArrayList<Long>()
            val ok = UpdateChunks.downloadIncremental(
                artifactUrl = "$baseUrl/app.apk",
                expectedBytes = v2.size.toLong(),
                expectedSha256 = map.fileSha256,
                chunkMapUrl = "$baseUrl/chunks/${map.fileSha256}.ucm",
                chunkMapBytes = encodedMap.size.toLong(),
                chunkMapSha256 = mapSha,
                baseFiles = listOf(wrongBase, baseFile),
                outFile = outFile,
                openConnection = opener,
                onProgress = { progress.add(it) },
            )
            assertTrue("Expected incremental success, got ${ok.fallbackReason}", ok.usedIncremental)
            assertTrue(rangeCount.get() > 0)
            assertTrue("Expected >65% savings, served ${bytesServed.get()} of ${v2.size}", bytesServed.get() < (v2.size * 0.35).toLong())
            assertArrayEquals(v2, outFile.readBytes())
            assertEquals(v2.size.toLong(), progress.last())
            for (i in 1 until progress.size) assertTrue(progress[i] >= progress[i - 1])

            fun runFallback(bases: List<File> = listOf(baseFile)) = UpdateChunks.downloadIncremental(
                artifactUrl = "$baseUrl/app.apk",
                expectedBytes = v2.size.toLong(),
                expectedSha256 = map.fileSha256,
                chunkMapUrl = "$baseUrl/chunks/${map.fileSha256}.ucm",
                chunkMapBytes = encodedMap.size.toLong(),
                chunkMapSha256 = mapSha,
                baseFiles = bases,
                outFile = File(dir, "fallback.part"),
                openConnection = opener,
                onProgress = {},
            )

            // 404 chunk map -> fallback
            mapStatus.set(404)
            assertFalse(runFallback().usedIncremental)
            mapStatus.set(200)

            // Corrupt chunk map -> fallback
            corruptMap.set(true)
            assertFalse(runFallback().usedIncremental)
            corruptMap.set(false)

            // Server ignores Range -> fallback
            ignoreRange.set(true)
            assertFalse(runFallback().usedIncremental)
            ignoreRange.set(false)

            // Wrong base alone -> fallback
            assertFalse(runFallback(listOf(wrongBase)).usedIncremental)

            // Tampered range bytes -> fails final SHA-256 -> fallback
            corruptRangeOnce.set(true)
            assertFalse(runFallback().usedIncremental)
        } finally {
            server.stop(0)
            dir.deleteRecursively()
        }
    }
}
