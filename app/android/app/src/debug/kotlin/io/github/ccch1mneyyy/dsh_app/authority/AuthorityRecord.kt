package io.github.ccch1mneyyy.dsh_app.authority

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer
import java.security.MessageDigest

/**
 * G3 test-only (debug source set, not in release). DSHAUTH2 record body, big-endian:
 *
 * "DSHAUTH2"(8) | ver u8=2 | issuerEpoch 16B | instLen u16 | instanceId | scopeLen u16 | scope
 * | operation u8 | confirmSpecVersion u16 | generation u64 | auth u8 | issuedAtMs u64
 * | validUntilMs u64 | nonce 16B
 *
 * Signature = ECDSA-P256-SHA256 (DER) over the body. Record = body | u16 sigLen | sig.
 * No launchMark and no budget: persisted records bind the issuer epoch, not a launch
 * (restart must not clear revocation); budget stays with Node.
 */
class AuthorityRecord(
    val issuerEpoch: ByteArray,
    val instanceId: String,
    val scope: String,
    val operation: Int,
    val confirmSpecVersion: Int,
    val generation: Long,
    val auth: Int,
    val issuedAtMs: Long,
    val validUntilMs: Long,
    val nonce: ByteArray,
) {
    init {
        require(issuerEpoch.size == 16 && nonce.size == 16)
        require(operation == OP_AUTONOMOUS_SEND) { "unknown operation" }
        require(confirmSpecVersion == CONFIRM_SPEC_1) { "unknown confirm spec" }
        require(auth == AUTH_GRANTED || auth == AUTH_REVOKED)
        require(scope.startsWith(SCOPE_PREFIX) && scope.length > SCOPE_PREFIX.length) { "scope must be session:<id>" }
        require(instanceId.isNotEmpty() && generation > 0 && validUntilMs > issuedAtMs)
    }

    fun body(): ByteArray {
        val out = ByteArrayOutputStream()
        DataOutputStream(out).apply {
            write(MAGIC); writeByte(2); write(issuerEpoch)
            val i = instanceId.toByteArray(Charsets.UTF_8); writeShort(i.size); write(i)
            val s = scope.toByteArray(Charsets.UTF_8); writeShort(s.size); write(s)
            writeByte(operation); writeShort(confirmSpecVersion); writeLong(generation); writeByte(auth)
            writeLong(issuedAtMs); writeLong(validUntilMs); write(nonce)
        }
        return out.toByteArray()
    }

    companion object {
        val MAGIC = "DSHAUTH2".toByteArray(Charsets.US_ASCII)
        const val SCOPE_PREFIX = "session:"
        const val OP_AUTONOMOUS_SEND = 1
        const val CONFIRM_SPEC_1 = 1
        const val AUTH_GRANTED = 1
        const val AUTH_REVOKED = 2

        /** Strict parse; any deviation (magic, version, trailing bytes, unknown op/spec) throws. */
        fun parseBody(bytes: ByteArray): AuthorityRecord {
            val b = ByteBuffer.wrap(bytes)
            val magic = ByteArray(8).also(b::get)
            require(magic.contentEquals(MAGIC) && b.get().toInt() == 2) { "bad magic/version" }
            val epoch = ByteArray(16).also(b::get)
            val inst = ByteArray(b.short.toInt() and 0xffff).also(b::get).toString(Charsets.UTF_8)
            val scope = ByteArray(b.short.toInt() and 0xffff).also(b::get).toString(Charsets.UTF_8)
            val op = b.get().toInt() and 0xff
            val spec = b.short.toInt() and 0xffff
            val gen = b.long
            val auth = b.get().toInt() and 0xff
            val issued = b.long
            val until = b.long
            val nonce = ByteArray(16).also(b::get)
            require(!b.hasRemaining()) { "trailing bytes" }
            return AuthorityRecord(epoch, inst, scope, op, spec, gen, auth, issued, until, nonce)
        }

        /** Signed record = body | u16 sigLen | sig. */
        fun seal(body: ByteArray, sig: ByteArray): ByteArray {
            require(sig.size in 1..0xffff)
            return ByteBuffer.allocate(body.size + 2 + sig.size).put(body).putShort(sig.size.toShort()).put(sig).array()
        }

        fun sha256(x: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(x)
    }
}

/** Separate signature domain for the current-read receipt; never signs a record body. */
object AuthorityReceipt {
    private val MAGIC = "DSHRCPT1".toByteArray(Charsets.US_ASCII)

    /** "DSHRCPT1" | requestNonce 16B | launchMark 16B | SHA-256(full signed record) — or 32 zero bytes when no record. */
    fun body(requestNonce: ByteArray, launchMark: ByteArray, signedRecordOrNull: ByteArray?): ByteArray {
        require(requestNonce.size == 16 && launchMark.size == 16)
        val digest = signedRecordOrNull?.let(AuthorityRecord::sha256) ?: ByteArray(32)
        return ByteBuffer.allocate(8 + 16 + 16 + 32).put(MAGIC).put(requestNonce).put(launchMark).put(digest).array()
    }
}
