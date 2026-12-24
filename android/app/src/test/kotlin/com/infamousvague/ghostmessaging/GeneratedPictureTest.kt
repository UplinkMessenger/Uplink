// Which files the app may send as pictures made by an assistant (generatedPicture in Store.kt): PNGs named as Uplink
// names them, straight in its own cache folder, and no other path.
package com.infamousvague.ghostmessaging

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class GeneratedPictureTest {
    @Test fun onlyGeneratedPngsInTheAppCacheAreLocalPictures() {
        val cache = File("cache").canonicalFile
        val suffix = "1234567890abcd1234567890.png"
        for (prefix in listOf("mcp-image", "ghost-sticker-mcp-reaction", "ghost-sticker-mcp-sticker")) {
            val file = File(cache, "$prefix-$suffix")
            assertEquals(file, generatedPicture(cache, file.path))
        }
        for (name in listOf("../mcp-image-$suffix", "other.png", "mcp-image-1.png", "mcp-image-$suffix.jpg")) {
            assertThrows(IllegalArgumentException::class.java) { generatedPicture(cache, File(cache, name).path) }
        }
    }
}
