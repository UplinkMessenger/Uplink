package com.infamousvague.ghostmessaging

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.random.Random

/**
 * What a voice of a recorded call takes in memory as it is read out of the recording, and what the time someone missed
 * costs the file they are recorded to (the performance audit of 2026-12-21, batch "media"; the Mac's and the iPhone's
 * are in tool/ci/mac_media.test.mjs). Each measurement is a line `PERF|<finding>|<what>|<number>|<unit>` of its output.
 */
class RecordedVoiceTest {
    @get:Rule val folder = TemporaryFolder()

    private fun perf(what: String, n: Long, unit: String) = println("PERF|media1|$what|$n|$unit")

    @Test fun aVoiceOfTwelveMinutes() {
        for ((what, toRate) in listOf("opened in the mixer" to 48000, "read for its words" to 16000)) {
            var taken = 0L
            var given = 0L
            var most = 0L
            val voice = MonoVoice(toRate) { given += it.size * 2L * (48000 / toRate) }
            voice.format(48000, 1)
            // As the phone's decoder gives it: 1,024 samples at a time.
            val buffer = ByteArray(2048)
            repeat(12 * 60 * 96000 / buffer.size) {
                voice.take(buffer)
                taken += buffer.size
                most = maxOf(most, taken - given)
            }
            perf("a voice of 12 minutes $what: the most of it, as it is in the recording, held before any is handed on", most, "bytes")
            assertEquals(12 * 60 * toRate, voice.end())
            assertEquals(taken, given)
            assertTrue("$most bytes held", most <= 8)
        }
    }

    @Test fun aVoiceOfTwentyFiveMinutesInTheMemoryAPhoneGivesAnApp() {
        val out = File(folder.root, "v.raw")
        val own = listOf(MonoVoice::class.java, LongVoice::class.java, Unit::class.java).joinToString(File.pathSeparator) { File(it.protectionDomain!!.codeSource.location.toURI()).path }
        val run = ProcessBuilder(File(System.getProperty("java.home"), "bin/java").path, "-Xmx256m", "-cp", own, LongVoice::class.java.name, out.path).redirectErrorStream(true).start()
        val said = run.inputStream.bufferedReader().readText()
        val failed = run.waitFor() != 0
        perf("a voice of 25 minutes opened in the mixer by an app that may have 256 MB: runs out of memory", if (failed) 1 else 0, "times")
        assertEquals(said, false, failed)
        assertEquals(25 * 60 * 96000L / 2048 * 2048, out.length())
    }

    /** A voice turned to mono samples at [toRate] while all of it was held, to hold it to. */
    private fun whole(all: ByteArray, rate: Int, channels: Int, toRate: Int): ShortArray {
        val frames = all.size / 2 / channels.coerceAtLeast(1)
        val n = (frames.toLong() * toRate / rate).toInt()
        val out = ShortArray(n)
        for (i in 0 until n) {
            val at = (i.toLong() * rate / toRate).toInt().coerceAtMost(frames - 1)
            var v = 0
            for (c in 0 until channels) {
                val k = (at * channels + c) * 2
                v += (all[k].toInt() and 0xff) or (all[k + 1].toInt() shl 8)
            }
            out[i] = (v / channels).toShort()
        }
        return out
    }

    @Test fun howeverItComesTheSamplesAreTheSame() {
        val chance = Random(160)
        for (rate in listOf(48000, 44100, 32000, 22050, 16000, 8000)) for (channels in 1..3) for (toRate in listOf(48000, 16000)) for (most in listOf(3, 50, 5000, 100_000)) {
            val all = chance.nextBytes(chance.nextInt(if (most < 100) 4000 else 60_000))
            val got = ArrayList<Short>()
            val voice = MonoVoice(toRate) { got.addAll(it.asList()) }
            voice.format(rate, channels)
            var at = 0
            while (at < all.size) {
                val n = minOf(all.size - at, chance.nextInt(most + 1))
                voice.take(all.copyOfRange(at, at + n))
                at += n
                // A decoder says once more what it has said.
                if (chance.nextInt(9) == 0) voice.format(rate, channels)
            }
            val want = whole(all, rate, channels, toRate)
            assertEquals(want.size, voice.end())
            assertArrayEquals("$rate Hz, $channels channels, to $toRate, up to $most bytes at a time", want, got.toShortArray())
        }
    }

    @Test fun aDecoderThatChangesItsMindPartway() {
        val chance = Random(162)
        // Each part is what it was said to be; a frame left unfinished by the one before is let go.
        val parts = listOf(Triple(24000, 1, 5001), Triple(48000, 2, 40_003), Triple(48000, 1, 6000), Triple(44100, 1, 0), Triple(44100, 2, 9002))
        val got = ArrayList<Short>()
        val want = ArrayList<Short>()
        val voice = MonoVoice(48000) { got.addAll(it.asList()) }
        for ((rate, channels, size) in parts) {
            val all = chance.nextBytes(size)
            voice.format(rate, channels)
            for (piece in all.asList().chunked(1024)) voice.take(piece.toByteArray())
            want.addAll(whole(all, rate, channels, 48000).asList())
        }
        assertEquals(want.size, voice.end())
        assertEquals(want, got)
    }

    @Test fun aVoiceKeptForItsWords() {
        val chance = Random(163)
        val pcm = Samples()
        val all = ShortArray(2_500_000) { (it * 31 % 65521 - 32768).toShort() }
        var at = 0
        while (at < all.size) {
            val n = minOf(all.size - at, chance.nextInt(if (chance.nextInt(50) == 0) 1_300_000 else 5000))
            pcm.add(all.copyOfRange(at, at + n))
            at += n
        }
        assertEquals(all.size, pcm.size)
        assertArrayEquals(all, ShortArray(pcm.size) { pcm[it] })
        assertEquals(0, Samples().size)
    }

    /** What the disk gives [file], in bytes. */
    private fun room(file: File) =
        ProcessBuilder("du", "-k", file.path).start().inputStream.bufferedReader().readText().substringBefore('\t').trim().toLong() * 1024

    private fun samples(file: File): ShortArray =
        file.readBytes().let { b -> ShortArray(b.size / 2).also { ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(it) } }

    @Test fun theTimeSomeoneMissed() {
        val minute = 60 * 48000L
        for ((what, begin, end) in listOf(
            Triple("someone first heard half an hour in", 30 * minute, 30 * minute + 480),
            Triple("someone who left 55 minutes before the end", 480L, 55 * minute + 480),
        )) {
            val file = File(folder.root, "$begin.pcm")
            val track = CallRecorder.Track(file)
            val from = System.nanoTime()
            track.write(begin, 480, 48000, 1) { i, _ -> i + 1f }
            track.pad(end)
            val took = (System.nanoTime() - from) / 1000
            track.close()
            perf("$what, of whom 10 ms are heard: the room their file takes on the disk", room(file), "bytes")
            perf("$what: how long the thread of the sound, or Stop, is held up by the time they missed (a noisy timing)", took, "microseconds")
            assertEquals(end, track.written)
            assertEquals(end * 2, file.length())
            assertTrue("${room(file)} bytes of the disk", room(file) <= 65536)
        }
    }

    @Test fun whateverOrderBlocksAndGapsComeInTheFileIsTheSame() {
        val chance = Random(161)
        for (round in 0 until 12) {
            val file = File(folder.root, "r$round.pcm")
            // A file that was there before is begun anew.
            file.writeBytes(chance.nextBytes(5000))
            val track = CallRecorder.Track(file)
            val want = ArrayList<Short>()
            fun silence(to: Long) = repeat((to - want.size).coerceAtLeast(0).toInt()) { want.add(0) }
            var due = 0L
            repeat(200) {
                // The clock goes on by a block, by a gap, or not at all (a voice that runs ahead).
                due += listOf(480, 480, 480, 480, 0, 4700, 4801, 5280, 5281, 48000, 200_000).random(chance)
                if (chance.nextInt(20) == 0) {
                    track.pad(due)
                    silence(due)
                }
                val first = chance.nextInt(-20000, 20000)
                track.write(due, 480, 48000, 1) { i, _ -> (first + i).toFloat() }
                if (due - want.size > 4800) silence(due - 480)
                if (want.size - due <= 4800) for (i in 0 until 480) want.add((first + i).toShort())
            }
            due += chance.nextInt(100_000)
            track.pad(due)
            track.pad(due - 1)
            silence(due)
            track.close()
            assertEquals(want.size.toLong(), track.written)
            assertArrayEquals("round $round", want.toShortArray(), samples(file))
            assertTrue(file.delete())
        }
    }
}

/** A voice of 25 minutes read out of a recording into a file, in a program of its own with little memory. */
internal object LongVoice {
    @JvmStatic
    fun main(args: Array<String>) {
        FileOutputStream(args[0]).use { out ->
            val voice = MonoVoice(48000) { pcm ->
                out.write(ByteBuffer.allocate(pcm.size * 2).order(ByteOrder.LITTLE_ENDIAN).also { it.asShortBuffer().put(pcm) }.array())
            }
            voice.format(48000, 1)
            val buffer = ByteArray(2048)
            repeat(25 * 60 * 96000 / buffer.size) { voice.take(buffer) }
            voice.end()
        }
    }
}
