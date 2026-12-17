package io.github.ccch1mneyyy.dsh_app.authority

import java.io.File
import java.nio.ByteBuffer
import java.nio.file.Files
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.X509EncodedKeySpec
import org.junit.Assert.*
import org.junit.Test

/** JVM-only checks of the G3 test entry's pure logic. No Android runtime, Keystore or socket here. */
class AuthorityTestEntryTest {
    private class JvmSigner : AuthoritySigner {
        private val kp = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
        override fun sign(data: ByteArray) = Signature.getInstance("SHA256withECDSA").run { initSign(kp.private); update(data); sign() }
        override fun publicKeySpki(): ByteArray = kp.public.encoded
    }
    private fun verify(spki: ByteArray, data: ByteArray, sig: ByteArray) =
        Signature.getInstance("SHA256withECDSA").run {
            initVerify(KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(spki))); update(data); verify(sig)
        }

    private val scope = "session:g3-test-session"
    private val epoch = ByteArray(16) { 0xA1.toByte() }
    private fun dir() = Files.createTempDirectory("auth").toFile()
    private fun enrolled(d: File = dir()) = AuthorityStore(d).also { it.enrol(epoch) }
    private fun issuer(store: AuthorityStore, s: AuthoritySigner, yes: Boolean = true, onConfirm: (ConfirmDisplay) -> Unit = {}) =
        AuthorityIssuer(store, s, { onConfirm(it); yes }, "g3-test-instance", now = { 1_800_000_000_000L })
    private fun request(nonce: ByteArray, scope: String): ByteArray {
        val s = scope.toByteArray()
        return ByteBuffer.allocate(8 + 16 + 2 + s.size).put("DSHREQ01".toByteArray()).put(nonce).putShort(s.size.toShort()).put(s).array()
    }
    private fun splitOk(resp: ByteArray): Pair<ByteArray, ByteArray> {
        val b = ByteBuffer.wrap(resp); assertEquals(0, b.get().toInt())
        val rec = ByteArray(b.int).also(b::get); val sig = ByteArray(b.short.toInt() and 0xffff).also(b::get)
        assertFalse(b.hasRemaining()); return rec to sig
    }

    @Test fun recordRoundTripAndStrictParse() {
        val r = AuthorityRecord(epoch, "g3-test-instance", scope, 1, 1, 7, 1, 100, 200, ByteArray(16) { 3 })
        val back = AuthorityRecord.parseBody(r.body())
        assertEquals(scope, back.scope); assertEquals(7L, back.generation)
        assertThrows(IllegalArgumentException::class.java) { AuthorityRecord.parseBody(r.body() + 0) }
        val badOp = r.body().also { it[8 + 1 + 16 + 2 + 16 + 2 + scope.length] = 2 }
        assertThrows(IllegalArgumentException::class.java) { AuthorityRecord.parseBody(badOp) }
        assertThrows(IllegalArgumentException::class.java) {
            AuthorityRecord(epoch, "i", "session:", 1, 1, 1, 1, 1, 2, ByteArray(16)) // empty id
        }
        assertThrows(IllegalArgumentException::class.java) {
            AuthorityRecord(epoch, "i", "Session:x", 1, 1, 1, 1, 1, 2, ByteArray(16)) // no case rewriting / prefix only
        }
    }

    @Test fun unconfirmedProducesNoRecord() {
        val store = enrolled(); val s = JvmSigner()
        assertTrue(issuer(store, s, yes = false).grant(scope, 60_000) is AuthorityIssuer.Result.Declined)
        assertNull(store.latest(scope))
    }

    @Test fun confirmShowsSignedDataAndSignatureVerifies() {
        val store = enrolled(); val s = JvmSigner(); var shown: ConfirmDisplay? = null
        val res = issuer(store, s, onConfirm = { shown = it }).grant(scope, 60_000) as AuthorityIssuer.Result.Issued
        assertEquals(scope, shown!!.scope); assertEquals("g3-test-instance", shown!!.instanceId); assertEquals(1_800_000_060_000L, shown!!.validUntilMs)
        val rec = AuthorityRecord.parseBody(res.signedRecord.copyOfRange(0, locateBodyEnd(res.signedRecord)))
        val end = locateBodyEnd(res.signedRecord)
        val sigLen = ((res.signedRecord[end].toInt() and 0xff) shl 8) or (res.signedRecord[end + 1].toInt() and 0xff)
        val sig = res.signedRecord.copyOfRange(end + 2, end + 2 + sigLen)
        assertEquals(end + 2 + sigLen, res.signedRecord.size)
        assertTrue(verify(s.publicKeySpki(), rec.body(), sig))
        assertEquals(1L, rec.generation); assertEquals(AuthorityRecord.AUTH_GRANTED, rec.auth)
    }
    private fun locateBodyEnd(signed: ByteArray): Int {
        // body length is derivable from its own header: 8+1+16 | 2+inst | 2+scope | 1+2+8+1+8+8+16
        val b = ByteBuffer.wrap(signed); b.position(25)
        val i = b.short.toInt() and 0xffff; b.position(b.position() + i)
        val s = b.short.toInt() and 0xffff; return b.position() + s + 1 + 2 + 8 + 1 + 8 + 8 + 16
    }

    @Test fun unknownOperationOrSpecRefusedBeforeConfirmAsks() {
        var asked = false; val store = enrolled()
        val i = issuer(store, JvmSigner(), onConfirm = { asked = true })
        assertTrue(i.grant(scope, 1000, operation = 2) is AuthorityIssuer.Result.Invalid)
        assertTrue(i.grant(scope, 1000, spec = 2) is AuthorityIssuer.Result.Invalid)
        assertTrue(i.grant("other:x", 1000) is AuthorityIssuer.Result.Invalid)
        assertFalse(asked); assertNull(store.latest(scope))
    }

    @Test fun revokeNeedsNoConfirmAndBumpsGeneration() {
        val store = enrolled(); val s = JvmSigner(); var asks = 0
        val i = issuer(store, s, onConfirm = { asks++ })
        i.grant(scope, 60_000); i.revoke(scope, 60_000)
        assertEquals(1, asks)
        val rec = store.latest(scope)!!; val body = AuthorityRecord.parseBody(rec.copyOfRange(0, locateBodyEnd(rec)))
        assertEquals(2L, body.generation); assertEquals(AuthorityRecord.AUTH_REVOKED, body.auth)
    }

    @Test fun notEnrolledAndDamagedNeverSignOrAnswerAsFirstUse() {
        val s = JvmSigner(); val mark = ByteArray(16) { 9 }
        val fresh = AuthorityStore(dir())
        assertTrue(fresh.registered() is AuthorityStore.Registered.No)
        assertTrue(issuer(fresh, s).grant(scope, 1000) is AuthorityIssuer.Result.RefusedNotEnrolled)
        assertEquals(2, AuthorityProtocol(fresh, s, mark).handle(request(ByteArray(16), scope))[0].toInt())

        val d = dir(); val store = enrolled(d); issuer(store, s).grant(scope, 60_000)
        File(d, "enrolment.bin").delete() // registered earlier; marker lost
        assertTrue(AuthorityStore(d).registered() is AuthorityStore.Registered.Damaged)
        assertTrue(issuer(AuthorityStore(d), s).grant(scope, 1000) is AuthorityIssuer.Result.RefusedNotEnrolled)
        assertEquals(2, AuthorityProtocol(AuthorityStore(d), s, mark).handle(request(ByteArray(16), scope))[0].toInt())
        assertThrows(IllegalStateException::class.java) { AuthorityStore(d).enrol(epoch) } // no silent re-enrol

        val d2 = dir(); enrolled(d2); File(d2, "generation.bin").delete()
        assertTrue(AuthorityStore(d2).registered() is AuthorityStore.Registered.Damaged)
    }

    @Test fun currentReadReceiptBindsNonceAndLaunchMark() {
        val store = enrolled(); val s = JvmSigner(); issuer(store, s).grant(scope, 60_000)
        val markA = ByteArray(16) { 1 }; val nonce = ByteArray(16) { 5 }
        val (rec, sig) = splitOk(AuthorityProtocol(store, s, markA).handle(request(nonce, scope)))
        assertTrue(verify(s.publicKeySpki(), AuthorityReceipt.body(nonce, markA, rec), sig))
        assertFalse("other nonce", verify(s.publicKeySpki(), AuthorityReceipt.body(ByteArray(16) { 6 }, markA, rec), sig))
        assertFalse("other launch", verify(s.publicKeySpki(), AuthorityReceipt.body(nonce, ByteArray(16) { 2 }, rec), sig))
        // the receipt is not a record signature: its body can never parse as a record
        assertThrows(Exception::class.java) { AuthorityRecord.parseBody(AuthorityReceipt.body(nonce, markA, rec)) }
    }

    @Test fun noRecordForScopeIsSignedAsNothingAndRestartKeepsRevocation() {
        val store = enrolled(); val s = JvmSigner(); val i = issuer(store, s); i.grant(scope, 60_000); i.revoke(scope, 60_000)
        val nonce = ByteArray(16) { 7 }; val mark = ByteArray(16) { 4 }
        val none = AuthorityProtocol(store, s, mark).handle(request(nonce, "session:unrelated"))
        assertEquals(1, none[0].toInt())
        val sigLen = ((none[1].toInt() and 0xff) shl 8) or (none[2].toInt() and 0xff)
        assertTrue(verify(s.publicKeySpki(), AuthorityReceipt.body(nonce, mark, null), none.copyOfRange(3, 3 + sigLen)))
        // "restart": new launch mark, same on-disk store: still the revoked latest, generation 2
        val (rec, _) = splitOk(AuthorityProtocol(AuthorityStore(File(dirOf(store))), s, ByteArray(16) { 8 }).handle(request(nonce, scope)))
        assertEquals(AuthorityRecord.AUTH_REVOKED, AuthorityRecord.parseBody(rec.copyOfRange(0, locateBodyEnd(rec))).auth)
    }
    private fun dirOf(store: AuthorityStore): String = AuthorityStore::class.java.getDeclaredField("dir").also { it.isAccessible = true }.get(store).let { (it as File).path }

    @Test fun garbageRequestIsRefusedNotFirstUse() {
        val store = enrolled()
        val p = AuthorityProtocol(store, JvmSigner(), ByteArray(16))
        assertEquals(2, p.handle(ByteArray(3))[0].toInt())
        assertEquals(2, p.handle(request(ByteArray(16), "other:x"))[0].toInt())
    }

    @Test fun writeVectorForNodeWhenAsked() {
        val out = System.getenv("DSH_AUTH_VECTOR_OUT") ?: return
        val store = enrolled(); val s = JvmSigner(); val i = issuer(store, s)
        val g = (i.grant(scope, 900_000) as AuthorityIssuer.Result.Issued).signedRecord
        val r = (i.revoke(scope, 900_000) as AuthorityIssuer.Result.Issued).signedRecord
        fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }
        val nonce = ByteArray(16) { 5 }; val mark = ByteArray(16) { 4 }
        val resp = AuthorityProtocol(store, s, mark).handle(request(nonce, scope))
        File(out).writeText("""{"layout":"DSHAUTH2 (AuthorityRecord.kt) + DSHRCPT1 receipt","scope":"JVM test key via Kotlin test entry; not Android Keystore","publicKeySpkiHex":"${hex(s.publicKeySpki())}","scope_id":"$scope","requestNonceHex":"${hex(nonce)}","launchMarkHex":"${hex(mark)}","grantedSignedRecordHex":"${hex(g)}","revokedSignedRecordHex":"${hex(r)}","getLatestResponseHex":"${hex(resp)}"}""")
    }
}
