package com.infamousvague.ghostmessaging

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.DialogInterface
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.nfc.NfcAdapter
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.util.TypedValue
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import com.yubico.yubikit.android.YubiKitManager
import com.yubico.yubikit.android.transport.nfc.NfcConfiguration
import com.yubico.yubikit.android.transport.nfc.NfcNotAvailable
import com.yubico.yubikit.android.transport.usb.DeviceFilter
import com.yubico.yubikit.android.transport.usb.UsbConfiguration
import com.yubico.yubikit.android.transport.usb.UsbYubiKeyDevice
import com.yubico.yubikit.core.YubiKeyDevice
import com.yubico.yubikit.core.application.CommandState
import com.yubico.yubikit.core.fido.CtapException
import com.yubico.yubikit.core.fido.FidoConnection
import com.yubico.yubikit.core.smartcard.SmartCardConnection
import com.yubico.yubikit.fido.ctap.ClientPin
import com.yubico.yubikit.fido.ctap.Ctap2Session
import com.yubico.yubikit.fido.ctap.PinUvAuthProtocol
import com.yubico.yubikit.fido.ctap.PinUvAuthProtocolV1
import com.yubico.yubikit.fido.ctap.PinUvAuthProtocolV2
import java.io.IOException
import java.security.MessageDigest
import java.util.Base64
import java.util.concurrent.Executors

/**
 * A security key (a YubiKey, or any FIDO2 key) as the app lock's optional second step (Matt, 2026-12-16: "the yubikey
 * is an optional 2FA just like authy"; lib/app_lock/security_key.dart, which holds the channel's contract and checks
 * every signature itself). Here is only the talking to the key, held to the back of the phone (NFC) or plugged in
 * (USB), by Yubico's own yubikit-android: FIDO2's CTAP2 straight to the key. Straight to the key, so Android's
 * Credential Manager and Play's FIDO service aren't in it, and satellite.im's assetlinks.json needn't name the app: the
 * key signs its authenticator data and the client data hash it is handed, and never knows who asked.
 *
 * - [can]: whether the phone has NFC or a USB host at all.
 * - [make]: a credential made on the key for the relying party: ES256 (COSE -7) only, no resident key, the key touched
 *   (user presence) and no user verification asked for (the PIN or fingerprint was the lock's first step). Its id and
 *   its public key (the COSE_Key out of the authenticator data) go back to Dart, which keeps them in the lock's record.
 * - [ask]: the key's signature over a fresh challenge's client data hash, made in Dart, for one of the ids kept.
 *
 * While it waits, a small dialog says to hold the key to the phone or plug it in, with Cancel. Where the key has a FIDO
 * PIN and wants it (a key of CTAP 2.0 with a PIN makes nothing without it; some ask it for every signature), the same
 * dialog asks for it: kept only as long as the dialog is up, never written anywhere, and wiped when it closes. After
 * [TIMEOUT_MS] with nothing, or Cancel, the answer is null.
 */
object SecurityKey {
    const val TIMEOUT_MS = 60_000L

    /** COSE's ES256 (ECDSA on P-256 with SHA-256): the one kind of key asked for, the one Dart can check. */
    private const val ES256 = -7

    /** Whether this phone can talk to a security key: an NFC chip (even switched off: the dialog says so) or a USB host. */
    fun can(context: Context): Boolean = try {
        NfcAdapter.getDefaultAdapter(context) != null || context.packageManager.hasSystemFeature(PackageManager.FEATURE_USB_HOST)
    } catch (_: Exception) { false }

    /**
     * `lockKeyMake` {rpId, rpName, userId, userName, challenge} → {id, pub, authData, clientData}, all base64url; [done]
     * once, on the main thread, with null where it was cancelled, timed out or the arguments were wrong. The client data
     * is made here ({type: "webauthn.create", challenge, origin: "https://" + rpId}) and its SHA-256 is what the key
     * signs into its attestation; it goes back too, though Dart doesn't need it to read the key.
     */
    fun make(activity: Activity, args: Map<String, Any?>, done: (Map<String, Any?>?) -> Unit) {
        val rpId = args["rpId"] as? String
        val challenge = args["challenge"] as? String
        val userId = (args["userId"] as? String)?.let { runCatching { SecurityKeyData.unb64(it) }.getOrNull() }
        if (rpId.isNullOrEmpty() || challenge.isNullOrEmpty() || userId == null) return done(null)
        val rpName = args["rpName"] as? String ?: rpId
        val userName = args["userName"] as? String ?: ""
        val clientData = SecurityKeyData.clientData("webauthn.create", challenge, "https://$rpId")
        val hash = SecurityKeyData.sha256(clientData)
        val ws = words(args)
        KeyPrompt(activity, ws["titleAdd"] ?: "Add a security key", rpId, hash, ClientPin.PIN_PERMISSION_MC, ws, done,
            // A key with a PIN set makes a credential only with it, unless it says it needn't (CTAP 2.1's makeCredUvNotRqd).
            needsPin = { info -> info.options["clientPin"] == true && info.options["makeCredUvNotRqd"] != true },
        ) { ctap, pinParam, pinProtocol, state ->
            val made = ctap.makeCredential(
                hash,
                mapOf("id" to rpId, "name" to rpName),
                mapOf("id" to userId, "name" to userName, "displayName" to userName),
                listOf(mapOf("type" to "public-key", "alg" to ES256)),
                null,
                null,
                // rk and uv left out: CTAP's defaults are false, and some CTAP 2.0 keys refuse an option they don't
                // know. User presence is always asked for in makeCredential.
                null,
                pinParam,
                pinProtocol,
                null,
                state,
            )
            val auth = made.authenticatorData
            val id = SecurityKeyData.credentialId(auth) ?: throw IOException("no attested credential")
            mapOf(
                "id" to SecurityKeyData.b64(id),
                "pub" to SecurityKeyData.coseFromAuthData(auth)?.let { SecurityKeyData.b64(it) },
                "authData" to SecurityKeyData.b64(auth),
                "clientData" to SecurityKeyData.b64(clientData),
            )
        }.start()
    }

    /**
     * `lockKeyAsk` {rpId, challenge, clientDataHash, ids} → {id, authData, sig, clientData: null}, all base64url; [done]
     * once, on the main thread, null where cancelled or timed out. The key signs authData ‖ clientDataHash, the hash
     * Dart made of its own client data, so no client data is made here and none goes back.
     */
    fun ask(activity: Activity, args: Map<String, Any?>, done: (Map<String, Any?>?) -> Unit) {
        val rpId = args["rpId"] as? String
        val hash = (args["clientDataHash"] as? String)?.let { runCatching { SecurityKeyData.unb64(it) }.getOrNull() }
        val ids = (args["ids"] as? List<*>)?.mapNotNull { (it as? String)?.let { s -> runCatching { SecurityKeyData.unb64(s) }.getOrNull() } } ?: emptyList()
        if (rpId.isNullOrEmpty() || hash == null || hash.size != 32 || ids.isEmpty()) return done(null)
        val ws = words(args)
        KeyPrompt(activity, ws["titleKey"] ?: "Security key", rpId, hash, ClientPin.PIN_PERMISSION_GA, ws, done,
            // A signature needs only a touch, unless the key is set to want its PIN for everything (alwaysUv).
            needsPin = { info -> info.options["clientPin"] == true && info.options["alwaysUv"] == true },
        ) { ctap, pinParam, pinProtocol, state ->
            val got = ctap.getAssertions(
                rpId,
                hash,
                ids.map { mapOf("type" to "public-key", "id" to it) },
                null,
                null, // up true, uv false: CTAP's defaults.
                pinParam,
                pinProtocol,
                state,
            ).first()
            // A key may leave the credential out where the list had only the one.
            val id = (got.credential?.get("id") as? ByteArray) ?: ids.singleOrNull() ?: throw IOException("no credential id")
            mapOf(
                "id" to SecurityKeyData.b64(id),
                "authData" to SecurityKeyData.b64(got.authenticatorData),
                "sig" to SecurityKeyData.b64(got.signature),
                "clientData" to null,
            )
        }.start()
    }

    /**
     * The dialog's words in the app's language, where Dart sends them (`words`: titleAdd, titleKey, hold, touch,
     * keepHolding, nfcOff, pin, pinWrong with {n}, pinWrongNoCount, pinTooMany, pinBlocked, tapAgain, wrongKey, tooSlow,
     * tooSoon, noEs256, noFido2, failed, cancel, ok); what isn't sent, or is empty, stays in English.
     */
    private fun words(args: Map<String, Any?>): Map<String, String> =
        (args["words"] as? Map<*, *>)?.entries?.mapNotNull { (k, v) -> (v as? String)?.takeIf { it.isNotEmpty() }?.let { k.toString() to it } }?.toMap() ?: emptyMap()

    /**
     * USB makers of FIDO keys: a plugged-in device is asked for (and Android asks the person's leave for) only where it
     * is one of these, so the LoRa board (LoraUsb.kt) or anything else on the plug is let be. Over NFC any FIDO2 key is
     * spoken to, as the FIDO applet is the same on all.
     */
    private val fidoVendors = setOf(
        0x1050, // Yubico
        0x096e, // Feitian
        0x18d1, // Google (Titan)
        0x20a0, // Nitrokey
        0x1209, // pid.codes (SoloKeys, Trezor, others)
        0x0483, // STMicroelectronics (SoloKeys' first)
        0x349e, // Token2
        0x1ea8, // Thetis
        0x2ccf, // HyperFIDO
        0x1d50, // OpenMoko (OnlyKey)
        0x2c97, // Ledger
        0x311f, // Excelsecu
        0x2581, // Plug-up
    )

    private object FidoVendorFilter : DeviceFilter() {
        override fun checkVendorProductIds(vendorId: Int, productId: Int): Boolean = vendorId in fidoVendors
    }

    /**
     * One wait for a key, with its dialog: NFC and USB listened to until a key answers [op], Cancel is pressed, or
     * [TIMEOUT_MS] goes by. Everything said on screen is set on the main thread; the key is spoken to on [work], one
     * attempt at a time.
     */
    private class KeyPrompt(
        private val activity: Activity,
        private val title: String,
        private val rpId: String,
        /** The client data hash [op] hands the key, which a PIN's token is made over (pinUvAuthParam). */
        private val hash: ByteArray,
        private val permission: Int,
        private val words: Map<String, String>,
        private val done: (Map<String, Any?>?) -> Unit,
        private val needsPin: (Ctap2Session.InfoData) -> Boolean,
        private val op: (Ctap2Session, ByteArray?, Int?, CommandState) -> Map<String, Any?>,
    ) {
        private val main = Handler(Looper.getMainLooper())
        private val work = Executors.newSingleThreadExecutor()
        private val kit = YubiKitManager(activity)
        @Volatile private var over = false
        @Volatile private var busy = false
        /** The PIN typed, for this dialog only; wiped in [finish]. */
        @Volatile private var pin: CharArray? = null
        /** The key on the plug, kept so a PIN typed after it said it wanted one goes to it without another plug. */
        @Volatile private var usb: UsbYubiKeyDevice? = null
        @Volatile private var state: CommandState? = null
        /** The dialog waits for the PIN to be typed: a key coming meanwhile is let be. */
        @Volatile private var wantsPin = false
        private val timeout = Runnable { finish(null) }

        /** [key]'s word from Dart, or [english]. */
        private fun w(key: String, english: String): String = words[key] ?: english

        private lateinit var dialog: AlertDialog
        private lateinit var said: TextView
        private lateinit var pinBox: EditText

        fun start() {
            val dark = (activity.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
            val theme = if (dark) android.R.style.Theme_DeviceDefault_Dialog_Alert else android.R.style.Theme_DeviceDefault_Light_Dialog_Alert
            fun dp(v: Int) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), activity.resources.displayMetrics).toInt()
            said = TextView(activity).apply { text = w("hold", HOLD); setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f) }
            pinBox = EditText(activity).apply {
                hint = "PIN"
                // A FIDO PIN may hold letters as well as digits.
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
                imeOptions = EditorInfo.IME_ACTION_DONE
                isSingleLine = true
                visibility = View.GONE
                setOnEditorActionListener { _, action, _ -> if (action == EditorInfo.IME_ACTION_DONE) { takePin(); true } else false }
            }
            val bar = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply { isIndeterminate = true }
            val body = LinearLayout(activity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(24), dp(12), dp(24), dp(4))
                addView(said)
                addView(pinBox, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(12) })
                addView(bar, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(12) })
            }
            dialog = AlertDialog.Builder(activity, theme)
                .setTitle(title)
                .setView(body)
                .setNegativeButton(w("cancel", "Cancel")) { _, _ -> finish(null) }
                // Its own click below: the builder's would put the dialog away.
                .setPositiveButton(w("ok", "Continue"), null)
                .setOnCancelListener { finish(null) }
                .create()
            dialog.setCanceledOnTouchOutside(false)
            dialog.setOnShowListener {
                dialog.getButton(DialogInterface.BUTTON_POSITIVE)?.apply { visibility = View.GONE; setOnClickListener { takePin() } }
            }
            // The PIN is typed here: kept out of the app switcher's picture and screenshots, as the lock's own window is.
            dialog.window?.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
            try {
                dialog.show()
            } catch (_: Exception) {
                return finish(null)
            }
            try {
                kit.startUsbDiscovery(UsbConfiguration().setDeviceFilter(FidoVendorFilter)) { device -> usb = device; offer(device) }
            } catch (_: Exception) {}
            try {
                kit.startNfcDiscovery(NfcConfiguration().timeout(TIMEOUT_MS.toInt()), activity) { device -> offer(device) }
            } catch (e: NfcNotAvailable) {
                if (e.isDisabled) say(w("nfcOff", "NFC is off, so plug your security key in, or turn NFC on in the phone's settings."))
            } catch (_: Exception) {}
            main.postDelayed(timeout, TIMEOUT_MS)
        }

        /** A key came, by NFC or the plug: spoken to unless one already is, or the dialog waits for its PIN. */
        private fun offer(device: YubiKeyDevice) {
            if (over || busy || wantsPin) return
            busy = true
            work.execute { try { attempt(device) } finally { busy = false } }
        }

        private fun attempt(device: YubiKeyDevice) {
            if (over) return
            val s = object : CommandState() {
                override fun onKeepAliveStatus(status: Byte) {
                    if (status == STATUS_UPNEEDED) say(w("touch", TOUCH))
                }
            }
            state = s
            try {
                connect(device) { ctap ->
                    val info = ctap.cachedInfo
                    var pinParam: ByteArray? = null
                    var pinProtocol: Int? = null
                    val typed = pin
                    if (typed == null && needsPin(info)) return@connect askPin(w("pin", "Enter your security key's PIN."))
                    if (typed != null) {
                        val protocol: PinUvAuthProtocol = if (2 in info.pinUvAuthProtocols) PinUvAuthProtocolV2() else PinUvAuthProtocolV1()
                        val token = ClientPin(ctap, protocol).getPinToken(typed, permission, rpId)
                        try {
                            pinParam = protocol.authenticate(token, hash)
                            pinProtocol = protocol.version
                        } finally { token.fill(0) }
                    }
                    say(if (device is UsbYubiKeyDevice) w("touch", TOUCH) else w("keepHolding", "Keep holding it there…"))
                    val r = op(ctap, pinParam, pinProtocol, s)
                    finish(r)
                }
            } catch (e: CtapException) {
                if (over) return
                when (e.ctapError) {
                    CtapException.ERR_PUAT_REQUIRED -> askPin(w("pin", "Enter your security key's PIN."))
                    CtapException.ERR_PIN_INVALID -> {
                        val left = try { connect(device) { ClientPin(it, PinUvAuthProtocolV1()).pinRetries.count } } catch (_: Exception) { -1 }
                        askPin(if (left > 0) words["pinWrong"]?.replace("{n}", "$left") ?: "That PIN isn't right ($left ${if (left == 1) "try" else "tries"} left)." else w("pinWrongNoCount", "That PIN isn't right."))
                    }
                    CtapException.ERR_PIN_AUTH_BLOCKED -> { wipePin(); say(w("pinTooMany", "Too many wrong PINs. Take the key away or unplug it, then try again.")) }
                    CtapException.ERR_PIN_BLOCKED -> { wipePin(); say(w("pinBlocked", "This key's PIN is blocked, so it can't be used until it is reset.")) }
                    CtapException.ERR_NO_CREDENTIALS, CtapException.ERR_INVALID_CREDENTIAL -> say(w("wrongKey", "This isn't the security key that was added. Try the one you added."))
                    CtapException.ERR_KEEPALIVE_CANCEL -> {}
                    CtapException.ERR_USER_ACTION_TIMEOUT, CtapException.ERR_ACTION_TIMEOUT, CtapException.ERR_OPERATION_DENIED -> say(w("tooSlow", "The key wasn't touched in time. Try again."))
                    CtapException.ERR_UNSUPPORTED_ALGORITHM -> say(w("noEs256", "This key can't make the kind of key Uplink checks (ES256)."))
                    else -> say(w("failed", AGAIN))
                }
            } catch (e: IOException) {
                if (over) return
                if (device is UsbYubiKeyDevice) usb = null
                say(w("tooSoon", "The key went away too soon. Hold it still against the phone, or plug it in again, and try again."))
            } catch (_: UnsupportedOperationException) {
                say(w("noFido2", NOT_FIDO2))
            } catch (_: Exception) {
                if (!over) say(w("failed", AGAIN))
            }
        }

        /**
         * A CTAP2 session on [device]: by its FIDO interface where it has one (a key on the plug), else by the FIDO
         * applet over the smart card interface (NFC, or a plugged key without FIDO HID).
         */
        private fun <T> connect(device: YubiKeyDevice, use: (Ctap2Session) -> T): T {
            if (device.supportsConnection(FidoConnection::class.java)) {
                device.openConnection(FidoConnection::class.java).use { c -> return use(ctap(c)) }
            }
            device.openConnection(SmartCardConnection::class.java).use { c -> return use(ctap(c)) }
        }

        private fun ctap(c: FidoConnection) = try { Ctap2Session(c) } catch (e: IOException) { throw e } catch (_: Exception) { throw UnsupportedOperationException() }
        private fun ctap(c: SmartCardConnection) = try { Ctap2Session(c) } catch (e: IOException) { throw e } catch (_: Exception) { throw UnsupportedOperationException() }

        /** The PIN is wanted: the box shown with Continue, and [said] saying why. The wait starts again for typing. */
        private fun askPin(why: String) {
            wipePin()
            wantsPin = true
            main.post {
                if (over) return@post
                said.text = if (usb != null) why else "$why ${w("tapAgain", "Then hold the key to the back of the phone again.")}"
                pinBox.setText("")
                pinBox.visibility = View.VISIBLE
                dialog.getButton(DialogInterface.BUTTON_POSITIVE)?.visibility = View.VISIBLE
                pinBox.requestFocus()
                dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE)
                main.removeCallbacks(timeout)
                main.postDelayed(timeout, TIMEOUT_MS)
            }
        }

        /** Continue: the PIN taken from the box (and the box emptied), and sent to the key on the plug, or the next tap. */
        private fun takePin() {
            val e = pinBox.text
            if (e.isNullOrEmpty()) return
            val typed = CharArray(e.length).also { e.getChars(0, e.length, it, 0) }
            pinBox.setText("")
            pinBox.visibility = View.GONE
            dialog.getButton(DialogInterface.BUTTON_POSITIVE)?.visibility = View.GONE
            pin = typed
            wantsPin = false
            val plugged = usb
            if (plugged != null) {
                said.text = w("touch", TOUCH)
                offer(plugged)
            } else {
                said.text = w("hold", HOLD)
            }
        }

        private fun wipePin() {
            pin?.fill('\u0000')
            pin = null
        }

        private fun say(text: String) = main.post { if (!over) said.text = text }

        /** Once: the listening stopped, the PIN wiped, the dialog put away and [done] told, on the main thread. */
        private fun finish(r: Map<String, Any?>?) {
            main.post {
                if (over) return@post
                over = true
                main.removeCallbacks(timeout)
                state?.cancel()
                wipePin()
                try { kit.stopUsbDiscovery() } catch (_: Exception) {}
                try { kit.stopNfcDiscovery(activity) } catch (_: Exception) {}
                try { usb?.close() } catch (_: Exception) {}
                usb = null
                try { if (dialog.isShowing) dialog.dismiss() } catch (_: Exception) {}
                work.shutdown()
                done(r)
            }
        }
    }

    private const val TOUCH = "Touch your security key."
    private const val HOLD = "Hold your security key to the back of the phone, or plug it in."
    private const val AGAIN = "That didn't work. Try again."
    private const val NOT_FIDO2 = "This key doesn't do FIDO2, so it can't be used here."
}

/** What can be worked out without a key or a phone: base64url, the client data, and reading authenticator data. */
object SecurityKeyData {
    /** Base64url without padding, as security_key.dart writes it. */
    fun b64(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

    /** Base64url, with its padding or without. */
    fun unb64(s: String): ByteArray = Base64.getUrlDecoder().decode(s.trimEnd('='))

    fun sha256(bytes: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(bytes)

    /**
     * WebAuthn's client data JSON, its members in the order a browser writes them: {"type", "challenge", "origin"},
     * as Dart's jsonEncode writes the same map for a signature ([SecurityKeyPlatform.ask]).
     */
    fun clientData(type: String, challenge: String, origin: String): ByteArray =
        "{\"type\":${quote(type)},\"challenge\":${quote(challenge)},\"origin\":${quote(origin)}}".toByteArray(Charsets.UTF_8)

    private fun quote(s: String): String = buildString {
        append('"')
        for (c in s) when {
            c == '"' -> append("\\\"")
            c == '\\' -> append("\\\\")
            c < ' ' -> append("\\u%04x".format(c.code))
            else -> append(c)
        }
        append('"')
    }

    /**
     * The credential id in authenticator data with attested credential data (flag AT, 0x40): rpIdHash (32), flags (1),
     * counter (4), aaguid (16), the id's length (2), the id. Null where there is none.
     */
    fun credentialId(auth: ByteArray): ByteArray? {
        if (auth.size < 55 || auth[32].toInt() and 0x40 == 0) return null
        val n = ((auth[53].toInt() and 0xff) shl 8) or (auth[54].toInt() and 0xff)
        if (auth.size < 55 + n) return null
        return auth.copyOfRange(55, 55 + n)
    }

    /**
     * The credential's COSE_Key: the one CBOR item after the id, and only it (extensions may follow it, flag ED). Null
     * where the data is short or not CBOR.
     */
    fun coseFromAuthData(auth: ByteArray): ByteArray? {
        val id = credentialId(auth) ?: return null
        val start = 55 + id.size
        if (auth.size <= start) return null
        val end = try { cborEnd(auth, start) } catch (_: Exception) { return null }
        if (end > auth.size) return null
        return auth.copyOfRange(start, end)
    }

    /** Where the CBOR item starting at [at] ends: definite lengths only, which is all CTAP2's canonical CBOR has. */
    fun cborEnd(b: ByteArray, at: Int): Int {
        var p = at
        val head = b[p++].toInt() and 0xff
        val major = head shr 5
        val info = head and 31
        fun arg(): Long {
            val bytes = when (info) {
                in 0..23 -> return info.toLong()
                24 -> 1
                25 -> 2
                26 -> 4
                27 -> 8
                else -> throw IllegalArgumentException("cbor: indefinite or reserved length")
            }
            var n = 0L
            repeat(bytes) { n = (n shl 8) or (b[p++].toLong() and 0xff) }
            return n
        }
        val n = arg()
        when (major) {
            0, 1 -> {}
            2, 3 -> { require(n <= b.size - p) { "cbor: too long" }; p += n.toInt() }
            4 -> repeat(n.toInt()) { p = cborEnd(b, p) }
            5 -> repeat(n.toInt()) { p = cborEnd(b, p); p = cborEnd(b, p) }
            6 -> p = cborEnd(b, p)
            7 -> {} // simple values and floats: their bytes were the argument.
        }
        require(p <= b.size) { "cbor: short" }
        return p
    }
}
