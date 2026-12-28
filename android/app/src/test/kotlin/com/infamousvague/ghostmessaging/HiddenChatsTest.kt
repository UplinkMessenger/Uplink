package com.infamousvague.ghostmessaging

import org.junit.Assert.assertEquals
import org.junit.Test

class HiddenChatsTest {
    @Test fun nativePreviewsRespectTheFlutterPrivacyIndex() {
        val record = """{"lock":"verifier","groups":{"t:12":[],"n:linked:sam":["t:-4","n:signal:device:chat"]}}"""
        assertEquals(setOf("t:12", "n:linked:sam", "t:-4", "n:signal:device:chat"), HiddenChats.keys(record))
        assertEquals(emptySet<String>(), HiddenChats.keys(null))
        assertEquals(emptySet<String>(), HiddenChats.keys("""{"lock":"verifier","groups":{}}"""))
    }
}
