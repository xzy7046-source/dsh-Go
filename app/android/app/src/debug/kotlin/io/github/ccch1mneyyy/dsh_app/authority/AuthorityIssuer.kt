package io.github.ccch1mneyyy.dsh_app.authority

import java.security.SecureRandom

interface AuthoritySigner {
    fun sign(data: ByteArray): ByteArray            // ECDSA-P256-SHA256, DER
    fun publicKeySpki(): ByteArray
}

/** Exactly what the native confirmation must show; built from the same data that gets signed. */
class ConfirmDisplay(val instanceId: String, val scope: String, val operation: Int, val validUntilMs: Long)

/** Native confirmation seam. The production UI is not written; tests supply a fixed decision. */
fun interface AuthorityConfirmer { fun confirm(display: ConfirmDisplay): Boolean }

/**
 * Signing only happens here. Grant requires the confirmer's yes; revoke is a downgrade and does not.
 * Not exposed through any MethodChannel, Intent or exported component.
 */
class AuthorityIssuer(
    private val store: AuthorityStore,
    private val signer: AuthoritySigner,
    private val confirmer: AuthorityConfirmer,
    private val instanceId: String,
    private val now: () -> Long = System::currentTimeMillis,
    private val random: SecureRandom = SecureRandom(),
) {
    sealed class Result {
        class Issued(val signedRecord: ByteArray) : Result()
        object Declined : Result()
        object RefusedNotEnrolled : Result()   // never enrolled, or damaged: no signing either way
        class Invalid(val reason: String) : Result()
    }

    fun grant(scope: String, validForMs: Long, operation: Int = AuthorityRecord.OP_AUTONOMOUS_SEND, spec: Int = AuthorityRecord.CONFIRM_SPEC_1): Result {
        val epoch = (store.registered() as? AuthorityStore.Registered.Yes)?.issuerEpoch ?: return Result.RefusedNotEnrolled
        val t = now()
        val probe = try { build(epoch, scope, operation, spec, 1, AuthorityRecord.AUTH_GRANTED, t, t + validForMs) } catch (e: IllegalArgumentException) { return Result.Invalid(e.message ?: "invalid") }
        if (!confirmer.confirm(ConfirmDisplay(instanceId, probe.scope, probe.operation, probe.validUntilMs))) return Result.Declined
        return issue(epoch, scope, operation, spec, AuthorityRecord.AUTH_GRANTED, t, t + validForMs)
    }

    fun revoke(scope: String, validForMs: Long): Result {
        val epoch = (store.registered() as? AuthorityStore.Registered.Yes)?.issuerEpoch ?: return Result.RefusedNotEnrolled
        val t = now()
        return try { issue(epoch, scope, AuthorityRecord.OP_AUTONOMOUS_SEND, AuthorityRecord.CONFIRM_SPEC_1, AuthorityRecord.AUTH_REVOKED, t, t + validForMs) }
        catch (e: IllegalArgumentException) { Result.Invalid(e.message ?: "invalid") }
    }

    private fun issue(epoch: ByteArray, scope: String, op: Int, spec: Int, auth: Int, t: Long, until: Long): Result {
        val rec = build(epoch, scope, op, spec, store.nextGeneration(), auth, t, until)
        val signed = AuthorityRecord.seal(rec.body(), signer.sign(rec.body()))
        store.put(scope, signed)
        return Result.Issued(signed)
    }

    private fun build(epoch: ByteArray, scope: String, op: Int, spec: Int, gen: Long, auth: Int, t: Long, until: Long) =
        AuthorityRecord(epoch, instanceId, scope, op, spec, gen, auth, t, until, ByteArray(16).also(random::nextBytes))
}
