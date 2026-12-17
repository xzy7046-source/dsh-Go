package io.github.ccch1mneyyy.dsh_app.authority

import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.test.InstrumentationTestCase
import java.io.DataInputStream
import java.io.File
import java.nio.ByteBuffer
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue

/**
 * Device/emulator-only checks (NOT run in this environment): real AndroidKeyStore + real local
 * socket, test alias and isolated cache dir, no app data touched. Same-UID attacker cases are
 * deliberately absent: this suite cannot show isolation.
 */
class AuthorityDeviceTest : InstrumentationTestCase() {
    private val scope = "session:g3-device-session"
    private val alias = "dsh-app.autonomy-issuer.test.v1.${UUID.randomUUID()}"

    private fun verify(spki: ByteArray, data: ByteArray, sig: ByteArray) = Signature.getInstance("SHA256withECDSA").run {
        initVerify(KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(spki))); update(data); verify(sig)
    }

    fun testKeyIsNotExportableAndSignsOnlyThroughKeystore() {
        val k = KeystoreSigner(alias); k.ensureKey()
        try {
            assertNull("private key material must not be exportable", k.privateKey().encoded)
            val sig = k.sign(byteArrayOf(1, 2, 3))
            assertTrue(verify(k.publicKeySpki(), byteArrayOf(1, 2, 3), sig))
        } finally { k.delete() }
    }

    fun testUnconfirmedMakesNoRecordAndBridgeAnswersCurrentRead() {
        val k = KeystoreSigner(alias); k.ensureKey()
        val dir = File(instrumentation.targetContext.cacheDir, "g3-" + UUID.randomUUID()).also { it.mkdirs() }
        val store = AuthorityStore(dir); store.enrol(ByteArray(16) { 0xA1.toByte() })
        val mark = ByteArray(16) { 4 }
        val address = "dsh-app.authority-test." + UUID.randomUUID()
        val bridge = AuthorityTestBridge(AuthorityProtocol(store, k, mark), address).also { it.start() }
        try {
            assertTrue(AuthorityIssuer(store, k, { false }, "g3-test-instance").grant(scope, 60_000) is AuthorityIssuer.Result.Declined)
            val nonce = ByteArray(16) { 5 }
            assertEquals(1, read(address, nonce)[0].toInt()) // no record, signed as "nothing"
            assertTrue(AuthorityIssuer(store, k, { true }, "g3-test-instance").grant(scope, 60_000) is AuthorityIssuer.Result.Issued)
            val resp = ByteBuffer.wrap(read(address, nonce)); assertEquals(0, resp.get().toInt())
            val rec = ByteArray(resp.int).also(resp::get); val sig = ByteArray(resp.short.toInt() and 0xffff).also(resp::get)
            assertTrue(verify(k.publicKeySpki(), AuthorityReceipt.body(nonce, mark, rec), sig))
        } finally { bridge.close(); k.delete(); dir.deleteRecursively() }
    }

    private fun read(address: String, nonce: ByteArray): ByteArray {
        val s = LocalSocket(); s.connect(LocalSocketAddress(address, LocalSocketAddress.Namespace.ABSTRACT)); s.soTimeout = 3000
        val sc = scope.toByteArray()
        s.outputStream.write(ByteBuffer.allocate(8 + 16 + 2 + sc.size).put("DSHREQ01".toByteArray()).put(nonce).putShort(sc.size.toShort()).put(sc).array())
        val out = s.inputStream.readBytes(); s.close(); return out
    }
}
