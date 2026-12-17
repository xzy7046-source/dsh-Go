package io.github.ccch1mneyyy.dsh_app.authority

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer

/**
 * GET latest, one request per connection.
 * Request : "DSHREQ01" | requestNonce 16B | scopeLen u16 | scope(UTF-8)
 * Response: status u8 (0 record, 1 no record for scope, 2 refused/error)
 *           status 0: recLen u32 | signedRecord | rcptSigLen u16 | rcptSig
 *           status 1: rcptSigLen u16 | rcptSig   (receipt over a zero digest: "nothing for this scope")
 *           status 2: nothing more (Node must answer AUTHORITY_UNAVAILABLE / unknown)
 * The receipt binds this request's nonce and this launch's mark, so an old or recorded response
 * cannot pass as the current read. It proves the key holder answered this nonce; not isolation.
 */
class AuthorityProtocol(
    private val store: AuthorityStore,
    private val signer: AuthoritySigner,
    private val launchMark: ByteArray,
) {
    init { require(launchMark.size == 16) }

    fun handle(request: ByteArray): ByteArray = try {
        val b = ByteBuffer.wrap(request)
        val magic = ByteArray(8).also(b::get)
        require(String(magic, Charsets.US_ASCII) == "DSHREQ01")
        val nonce = ByteArray(16).also(b::get)
        val scope = ByteArray(b.short.toInt() and 0xffff).also(b::get).toString(Charsets.UTF_8)
        require(!b.hasRemaining() && scope.startsWith(AuthorityRecord.SCOPE_PREFIX))
        if (store.registered() !is AuthorityStore.Registered.Yes) byteArrayOf(2) // unregistered or damaged: never "first use"
        else {
            val rec = store.latest(scope)
            val sig = signer.sign(AuthorityReceipt.body(nonce, launchMark, rec))
            val out = ByteArrayOutputStream()
            DataOutputStream(out).apply {
                if (rec == null) { writeByte(1) } else { writeByte(0); writeInt(rec.size); write(rec) }
                writeShort(sig.size); write(sig)
            }
            out.toByteArray()
        }
    } catch (_: Exception) { byteArrayOf(2) }
}
