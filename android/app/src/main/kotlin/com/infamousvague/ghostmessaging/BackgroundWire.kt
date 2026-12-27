package com.infamousvague.ghostmessaging

import com.infamousvague.ghostmessaging.Core.optional
import com.infamousvague.ghostmessaging.Core.text

/**
 * A chat's background as it travels between phones that both run Uplink (Matt, 2026-11-13: "I want the
 * background to sync for everyone in a chat if they're all using ghost messaging"). There is no server: it goes as a
 * text in the conversation itself, which this app draws as a line ("Maya changed the chat background") and wears,
 * and which any other app would show as its letters. Pure JVM, so [BackgroundWireTest] holds it.
 *
 * `ghost:bg1:` and one of:
 * - `none`: the plain page.
 * - `preset:dusk`: one of the app's washes, by its name (lib/appearance/backgrounds.dart).
 * - `color:#RRGGBB`: one colour.
 * - `wash:#RRGGBB,#RRGGBB,#RRGGBB,#RRGGBB`: a wash's top and bottom in the light theme, then in the dark: what
 *   "Match my wallpaper" is on the phone that sent it, since the other phone's wallpaper is its own.
 * - `image`: the picture is the picture of the same message (an MMS).
 */
object BackgroundWire {
    const val TAG = "ghost:bg1:"
    const val NOTE = "Uplink chat background (satellite.im)"

    private fun encoded(value: String, bare: Boolean) = Core.ask("sms_background") {
        this.text(value)
        flag(bare)
    }.optional { this.text() }

    fun valid(value: String): Boolean = encoded(value, true) != null

    fun valueIn(body: String): String? =
        Core.ask("sms_background_in") { this.text(body) }.optional { this.text() }

    fun text(value: String, bare: Boolean = false): String =
        requireNotNull(encoded(value, bare)) { "Not a background: $value" }
}
