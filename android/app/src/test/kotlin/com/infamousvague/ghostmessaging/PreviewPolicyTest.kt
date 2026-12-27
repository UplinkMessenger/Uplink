// When notifications and home screen widgets may show a message's words (previewsAllowed in AppLock.kt).
// In the delay before the app lock closes, a notification still may and a widget may not.
package com.infamousvague.ghostmessaging

import org.junit.Assert.*
import org.junit.Test

class PreviewPolicyTest {
    @Test fun aPreviewPreferenceDoesNotChangeAnUnlock() {
        assertEquals(AppLock.Change.Open, AppLock.change(AppLock.PREF, "open"))
        assertEquals(AppLock.Change.Refresh, AppLock.change(AppLock.PREVIEWS, "off"))
        assertEquals(AppLock.Change.Close, AppLock.change(AppLock.PREF, null))
        assertEquals(AppLock.Change.Ignore, AppLock.change("theme", "open"))
    }

    private fun show(lock: String, active: Boolean = false, enabled: Boolean = true, widget: Boolean = true, now: Long = 50L) =
        AppLock.previewsAllowed(enabled, lock, active, widget, now)

    @Test fun unlockedAndDisabledPreviews() {
        for (widget in listOf(false, true)) {
            assertTrue(show("", widget = widget))
            assertTrue(show("open", active = true, widget = widget))
            assertFalse(show("open", active = true, enabled = false, widget = widget))
            assertFalse(show("on", active = true, widget = widget))
            assertFalse(show("unknown", widget = widget))
            assertFalse(show("open", active = false, widget = widget)) // restart
        }
    }

    @Test fun launcherGetsNoWordsToCacheDuringTheGracePeriod() {
        assertTrue(show("100", widget = false))
        assertFalse(show("100", widget = false, now = 100))
        assertFalse(show("100"))
        assertFalse(show("100", now = 100))
        assertTrue(show("open", active = true))
    }
}
