package com.infamousvague.ghostmessaging

import android.app.Activity
import android.content.Intent
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.ClearTokenRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Only the native host calls this channel. Never accept scopes from a downloaded program. */
internal class GoogleAuthorization(private val activity: Activity, private val requestCode: Int) {
    private var pending: MethodChannel.Result? = null
    private var resolving = false
    private val client by lazy { Identity.getAuthorizationClient(activity) }

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "ghost_messaging/google_authorization").setMethodCallHandler { call, reply ->
            if (call.method != "authorize") {
                reply.notImplemented()
                return@setMethodCallHandler
            }
            val scope = call.argument<String>("scope")
            if (pending != null || scope != READ_ONLY || activity.isFinishing || activity.isDestroyed) {
                reply.success(null)
                return@setMethodCallHandler
            }
            pending = reply
            val interactive = call.argument<Boolean>("interactive") == true
            val invalid = call.argument<String>("invalidToken")
            try {
                if (invalid.isNullOrEmpty()) {
                    authorize(reply, interactive)
                } else {
                    client.clearToken(ClearTokenRequest.builder().setToken(invalid).build())
                        .addOnCompleteListener { task ->
                            if (pending === reply) {
                                if (task.isSuccessful) authorize(reply, false) else finish(null)
                            }
                        }
                }
            } catch (_: Exception) {
                finish(null)
            }
        }
    }

    private fun authorize(reply: MethodChannel.Result, interactive: Boolean) {
        try {
            val request = AuthorizationRequest.builder().setRequestedScopes(listOf(Scope(READ_ONLY))).build()
            client.authorize(request).addOnCompleteListener { task ->
                if (pending !== reply) return@addOnCompleteListener
                if (!task.isSuccessful || activity.isFinishing || activity.isDestroyed) {
                    finish(null)
                    return@addOnCompleteListener
                }
                val result = task.result
                if (!result.hasResolution()) {
                    finish(result)
                } else if (!interactive) {
                    // Background refresh must never open an account chooser.
                    finish(null)
                } else {
                    val sender = result.pendingIntent?.intentSender ?: return@addOnCompleteListener finish(null)
                    try {
                        resolving = true
                        activity.startIntentSenderForResult(sender, requestCode, null, 0, 0, 0)
                    } catch (_: Exception) {
                        finish(null)
                    }
                }
            }
        } catch (_: Exception) {
            finish(null)
        }
    }

    fun onResult(resultCode: Int, data: Intent?) {
        if (!resolving || pending == null) return
        val result = if (resultCode == Activity.RESULT_OK && data != null) {
            try { client.getAuthorizationResultFromIntent(data) } catch (_: Exception) { null }
        } else null
        finish(result)
    }

    fun close() = finish(null)

    private fun finish(result: AuthorizationResult?) {
        val reply = pending ?: return
        pending = null
        resolving = false
        reply.success(result?.takeIf { READ_ONLY in it.grantedScopes }?.accessToken)
    }

    private companion object {
        const val READ_ONLY = "https://www.googleapis.com/auth/youtube.readonly"
    }
}
