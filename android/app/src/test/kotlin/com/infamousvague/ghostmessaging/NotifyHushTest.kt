package com.infamousvague.ghostmessaging

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * No notification for a text the list hides (GMFB-18, Matt, Android 0.12.3: "If we dont have a specific kind of message
 * enabled like political messages we shouldn't get notified via sms for those messages"). Which it hides is the core's
 * to say, and tested there and in test/plugins/notify_hush_test.dart: here, that it is asked with what was meant.
 */
class NotifyHushTest {
    private val choices = """{"kinds": {"groups": false, "networks": true, "spamFirst": true, "weakNeeded": 2,
        "list": [{"id": "political", "hide": true, "words": []}]}, "spam": null, "filed": {"41": false}}"""

    private fun hushed(choices: String = this.choices, thread: Long = 7, group: Boolean = false, stranger: Boolean = true, text: String = "Paid for by Friends of Pat Rivera") =
        Core.hushesText(choices, thread, listOf("+15559870001", "promo@example.com"), group, stranger, text)

    @Test fun theListIsAskedAboutTheText() {
        assertTrue(hushed())
        assertFalse(hushed(text = "See you at 7 \uD83D\uDE0A"))
        assertFalse(hushed(thread = 41))
        assertFalse(hushed(group = true))
        assertFalse(hushed(stranger = false))
    }

    @Test fun nothingIsHeldBackBeforeTheAppHasWrittenWhatIsChosen() {
        assertFalse(hushed(choices = ""))
        assertFalse(hushed(choices = "not json"))
    }
}
