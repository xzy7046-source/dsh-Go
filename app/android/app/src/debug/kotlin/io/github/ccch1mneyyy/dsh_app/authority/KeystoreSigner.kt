package io.github.ccch1mneyyy.dsh_app.authority

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * Test alias only. Non-exportable EC P-256 in AndroidKeyStore. Keystore authorises by UID, not by
 * caller: any code in this UID can sign with this alias (see proposal r2-4). Unverified on device.
 */
class KeystoreSigner(private val alias: String = ALIAS) : AuthoritySigner {
    private fun ks() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    fun ensureKey() {
        if (ks().containsAlias(alias)) return
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply {
            initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .build())
        }.generateKeyPair()
    }

    fun delete() = ks().deleteEntry(alias)
    fun privateKey(): PrivateKey = ks().getKey(alias, null) as PrivateKey

    override fun sign(data: ByteArray): ByteArray = Signature.getInstance("SHA256withECDSA").run {
        initSign(privateKey()); update(data); sign()
    }
    override fun publicKeySpki(): ByteArray = ks().getCertificate(alias).publicKey.encoded

    companion object { const val ALIAS = "dsh-app.autonomy-issuer.test.v1" }
}
