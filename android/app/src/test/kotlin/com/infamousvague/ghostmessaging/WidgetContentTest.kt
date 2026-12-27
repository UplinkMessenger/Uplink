// Which rows and layout each home screen widget gets (WidgetContent.kt, WidgetCatalog.kt). A pinned space or chat
// that is gone leaves its widget empty: another never takes its place.
package com.infamousvague.ghostmessaging

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WidgetContentTest {
    @Test fun choosingNetworksKeepsTheirOrderUntilSave() {
        assertFalse(widgetMenu("networks", true, true, "a,b")!!.show)
        val menu = widgetMenu("networks", false, true, "a,b")!!
        assertTrue(menu.show && menu.multiple)
        assertEquals(listOf("a", "b"), menu.checked)
        assertEquals(WidgetPick(false, "b"), widgetPick("networks", "a,b", "a"))
        assertEquals(WidgetPick(true, "b,c"), widgetPick("networks", "b,c", null))
        assertEquals(WidgetPick(true, null), widgetPick("space", "a", null))
        assertNull(widgetMenu("people", false, true, ""))
    }

    @Test fun consultLocalStoreOnlyForFreshAdmittedRows() {
        val data = JSONObject("""{"generatedAt":10,"chats":[{"thread":1}]}""")
        assertEquals(80, widgetLocalLimit(data, listOf("chats"), true, 10))
        assertNull(widgetLocalLimit(data, listOf("map"), true, 10))
        assertNull(widgetLocalLimit(data, listOf("chats"), false, 10))
        assertNull(widgetLocalLimit(data, listOf("chats"), true, 9))
    }

    private fun feed(kind: String): JSONObject = JSONObject().put("generatedAt",0).put(kind, JSONArray(
        listOf("a","b","c").mapIndexed { i, tap -> JSONObject().put("tap",tap).put("at",100+i).put("count",i+1) }
    ))

    @Test fun everyProviderHasFourResponsiveLayouts() {
        assertEquals(15, WidgetCatalog.all.map { it.key }.distinct().size)
        assertEquals(15, WidgetCatalog.all.map { it.provider }.distinct().size)
        assertEquals(WidgetSize.COMPACT, widgetSize(110f, 48f))
        assertEquals(WidgetSize.SQUARE, widgetSize(169f, 110f))
        assertEquals(WidgetSize.STRIP, widgetSize(225f, 109f))
        assertEquals(WidgetSize.FULL, widgetSize(350f, 192f))
    }

    @Test fun iconsAndTextKeepTheirAspectRatioOnDifferentLauncherGrids() {
        for ((w,h) in listOf(320f to 65f, 350f to 90f, 290f to 105f, 425f to 73f)) {
            val fit = WidgetFit(w, h, 350f, 90f)
            assertEquals(w/350f * fit.x, h/90f * fit.y, 0.0001f)
            assertTrue(fit.x <= 1.101f && fit.y <= 1.101f)
        }
    }

    @Test fun aRemovedPinNeverFallsBackToADifferentConversation() {
        for (kind in listOf("space","lounge","map")) {
            val data = feed(kind)
            assertEquals("c", widgetRows(data,kind,"c",0,true).single().tap)
            assertTrue(widgetRows(data,kind,"d",0,true).isEmpty())
            assertTrue(widgetRows(data,kind,null,0,false).isEmpty())
        }
    }

    @Test fun pinnedNetworksKeepTheirOrderAndMissingOnesAreSkipped() {
        assertEquals(listOf("c","a","b"), widgetRows(feed("networks"),"networks","c,d,a",0,true).map { it.tap })
    }

    @Test fun anIdleVoiceRoomCanBePinnedWithoutBeingShownAsLive() {
        val data = feed("lounge").put("generatedAt",100)
        data.rows("lounge").first().put("count",0)
        assertTrue(widgetRows(data,"lounge","a",101,true).isEmpty())
        assertEquals(2, widgetRows(data,"lounge",null,101,true).size)
        assertTrue(widgetRows(data,"lounge",null,1800100,true).isEmpty())
    }

    @Test fun expiredPlansAndStaleDataDisappear() {
        assertEquals("c", widgetRows(feed("next"),"next",null,101,true).single().tap)
        val data = feed("chats").put("generatedAt",300).toString()
        assertNull(widgetSnapshot("invalid",500))
        assertNull(widgetSnapshot(data,299))
        assertNull(widgetSnapshot(data,86400300))
        assertEquals(data, widgetSnapshot(data,500))
    }
}
