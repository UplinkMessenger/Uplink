package com.infamousvague.ghostmessaging

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import java.util.UUID

/** One user-approved verification of the Google sign-in already supplied to Pair.
 * This is not a browser. Only the Messages config page is loaded. The libgm
 * browser step comes from the signed APK and can only answer for that page. */
internal class GmVerification(
    private val activity: Activity,
    private val complete: (String?, String?) -> Unit,
) {
    companion object {
        private const val ORIGIN = "https://messages.google.com"
        private const val PAGE = "$ORIGIN/web/config"
        private const val RESOURCE = "messages-verification.js"
        private const val PREFIX = "UplinkMessagesCheck_"
        private const val ERROR = "The Google security check didn’t finish. Update Android System WebView and try again."
        private val required = setOf("SID", "HSID", "SSID", "OSID", "APISID", "SAPISID")

        internal fun validLogin(login: Map<String, String>): Boolean =
            login.keys.containsAll(required) && login.all { (name, value) ->
                (name in required || name == "__Secure-1PSIDTS") &&
                    value.length in 1..8192 && value.all { it in '!'..'~' && it != ';' }
            }

        internal fun acceptsReply(initialized: Boolean, main: Boolean, origin: String, page: String?): Boolean =
            initialized && main && origin.trimEnd('/') == ORIGIN && page == PAGE
        private var active = false

        fun available(activity: Activity): Boolean = runCatching {
            WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) &&
                WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) &&
                activity.assets.list("")?.contains(RESOURCE) == true
        }.getOrDefault(false)
    }

    private val handler = Handler(Looper.getMainLooper())
    private val profile = PREFIX + UUID.randomUUID()
    private var window: AlertDialog? = null
    private var browser: WebView? = null
    private var finished = false
    private var started = false
    private var ownsCheck = false

    fun begin(login: Map<String, String>) {
        if (active || activity.isFinishing || activity.isDestroyed) return close()
        if (!validLogin(login)) return finish(null, "The Google sign-in is incomplete.")
        active = true
        ownsCheck = true
        try {
            window = AlertDialog.Builder(activity)
                .setTitle("Verify with Google")
                .setMessage("Allow Google Messages to check this sign-in on your phone? Uplink uses a separate browser profile for this check, then removes it. You’ll still approve an emoji.")
                .setPositiveButton("Verify", null)
                .setNegativeButton("Cancel") { _, _ -> close() }
                .setOnCancelListener { close() }
                .show()
            window?.getButton(AlertDialog.BUTTON_POSITIVE)?.setOnClickListener {
                it.isEnabled = false
                window?.setMessage("Google is verifying your sign-in at messages.google.com…")
                try { verify(login) } catch (_: Exception) { finish(null, ERROR) }
            }
        } catch (_: Exception) { close() }
    }

    @SuppressLint("SetJavaScriptEnabled", "RequiresFeature")
    private fun verify(login: Map<String, String>) {
        val store = ProfileStore.getInstance()
        // Clean up after an interrupted process without touching any other profiles.
        store.allProfileNames.filter { it.startsWith(PREFIX) }.forEach { runCatching { store.deleteProfile(it) } }
        val web = WebView(activity)
        browser = web
        WebViewCompat.setProfile(web, profile)
        val cookies = WebViewCompat.getProfile(web).cookieManager
        cookies.setAcceptThirdPartyCookies(web, false)
        web.settings.apply {
            allowFileAccess = false
            allowContentAccess = false
            javaScriptEnabled = true
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
        }
        handler.postDelayed({ finish(null, ERROR) }, 45000)
        WebViewCompat.addWebMessageListener(web, "uplinkVerification", setOf(ORIGIN)) { view, message, source, main, _ ->
            if (finished || view !== browser || !acceptsReply(started, main, source.toString(), view.url)) return@addWebMessageListener
            val reply = runCatching {
                val value = message.data ?: return@runCatching null
                if (value.length !in 1..262144 || JSONObject(value).has("error")) null else value
            }.getOrNull()
            if (reply == null) finish(null, ERROR) else finish(reply, null)
        }
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame || request.url == Uri.parse(PAGE)) return false
                handler.post { finish(null, ERROR) }
                return true
            }
            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) handler.post { finish(null, ERROR) }
            }
            override fun onPageFinished(view: WebView, url: String) {
                if (finished || started || browser !== view) return
                if (url != PAGE || view.url != PAGE) return finish(null, ERROR)
                started = true
                try {
                    val step = activity.assets.open(RESOURCE).bufferedReader().use { it.readText() }
                    view.evaluateJavascript(
                        "if (location.href === '$PAGE') { Promise.resolve($step).then(r => window.uplinkVerification.postMessage(r.botguard_token)); }",
                        null
                    )
                } catch (_: Exception) { finish(null, ERROR) }
            }
        }
        var remaining = login.size
        for ((name, value) in login) {
            // A host-only, session-only sign-in cannot travel to another Google service.
            cookies.setCookie(PAGE, "$name=$value; Secure; HttpOnly; Path=/web/") { accepted ->
                if (finished) return@setCookie
                if (!accepted) finish(null, ERROR)
                else if (--remaining == 0) web.loadUrl(PAGE)
            }
        }
    }

    fun close() = finish(null, "Google verification cancelled.")

    @SuppressLint("RequiresFeature")
    private fun finish(check: String?, error: String?) {
        if (finished) return
        finished = true
        handler.removeCallbacksAndMessages(null)
        runCatching { window?.dismiss() }
        window = null
        browser?.let { web ->
            runCatching { WebViewCompat.getProfile(web).cookieManager.removeAllCookies(null) }
            runCatching { web.stopLoading() }
            runCatching { web.destroy() }
            runCatching { ProfileStore.getInstance().deleteProfile(profile) }
        }
        browser = null
        if (ownsCheck) active = false
        complete(check, error)
    }
}
