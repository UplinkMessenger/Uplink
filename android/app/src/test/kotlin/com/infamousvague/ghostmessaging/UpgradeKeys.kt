package com.infamousvague.ghostmessaging

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.Key
import java.security.KeyStoreSpi
import java.security.Provider
import java.security.Security
import java.security.cert.Certificate
import java.util.Collections
import java.util.Date
import javax.crypto.spec.SecretKeySpec
import org.json.JSONArray

// Only the test JVM sees this provider. The wrapping keys, like the rest of
// the fixture, are public test inputs. Never consult a computer's key store.
class UpgradeKeys : KeyStoreSpi() {
    private val keys = mapOf(
        "ghost_account_wrap" to SecretKeySpec(ByteArray(32) { (it + 17).toByte() }, "AES"),
        "uplink_local_texts_v1" to SecretKeySpec(ByteArray(32) { (it + 83).toByte() }, "AES")
    )
    override fun engineGetKey(alias: String, password: CharArray?): Key = keys.getValue(alias)
    override fun engineGetCertificateChain(alias: String): Array<Certificate>? = null
    override fun engineGetCertificate(alias: String): Certificate? = null
    override fun engineGetCreationDate(alias: String) = Date(0)
    override fun engineSetKeyEntry(alias: String, key: Key, password: CharArray?, chain: Array<out Certificate>?) { error("fixture") }
    override fun engineSetKeyEntry(alias: String, key: ByteArray, chain: Array<out Certificate>?) { error("fixture") }
    override fun engineSetCertificateEntry(alias: String, cert: Certificate) { error("fixture") }
    override fun engineDeleteEntry(alias: String) { error("fixture") }
    override fun engineAliases() = Collections.enumeration(keys.keys)
    override fun engineContainsAlias(alias: String) = alias in keys
    override fun engineSize() = keys.size
    override fun engineIsKeyEntry(alias: String) = alias in keys
    override fun engineIsCertificateEntry(alias: String) = false
    override fun engineGetCertificateAlias(cert: Certificate): String? = null
    override fun engineStore(stream: OutputStream?, password: CharArray?) { error("fixture") }
    override fun engineLoad(stream: InputStream?, password: CharArray?) = Unit
}

@Suppress("DEPRECATION")
internal fun withUpgradeKeys(test: () -> Unit) {
    val fixture = object : Provider("UplinkFixture0166", 1.0, "Synthetic recording") {
        init { put("KeyStore.AndroidKeyStore", UpgradeKeys::class.java.name) }
    }
    check(Security.insertProviderAt(fixture, 1) == 1)
    try {
        check(java.security.KeyStore.getInstance("AndroidKeyStore").provider === fixture)
        test()
    } finally {
        Security.removeProvider(fixture.name)
    }
}

internal val upgradeRoot = File("../../test/upgrade_v0166/recording").canonicalFile
internal const val WHEN = 1_790_000_000_000L

// The input is the released Dart writer's synthetic identity for this same
// profile. Keep every actually present value, including the recovery in progress.
internal fun savedSecrets(): Map<String, String> {
    val identity = File(upgradeRoot, "identity")
    val dir = File(identity, "device")
    val names = JSONArray(File(dir, "secret-names.json").readText())
    return buildMap {
        for (i in 0 until names.length()) {
            val name = names.getString(i)
            val key = name.replace(Regex("[^a-z0-9_]"), "")
            val file = File(dir, "secret-$key.key")
            if (file.isFile) put(name, file.readText())
        }
        put("app_lock", File(identity, "lock/app-lock.json").readText())
    }
}
