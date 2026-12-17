package io.github.ccch1mneyyy.dsh_app.authority

import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

/**
 * Test-only issuer-side store: an enrolment marker, a generation counter and the latest signed
 * record per scope, in a caller-supplied directory (an isolated test directory, never SIWC's).
 * "Enrolled but a file is missing/corrupt" is reported as [Registered.Damaged], never as first use.
 */
class AuthorityStore(private val dir: File) {
    sealed class Registered {
        object No : Registered()
        class Yes(val issuerEpoch: ByteArray) : Registered()
        object Damaged : Registered()
    }

    private val enrolment get() = File(dir, "enrolment.bin")
    private val counter get() = File(dir, "generation.bin")
    private fun recordFile(scope: String) =
        File(dir, "rec-" + MessageDigest.getInstance("SHA-256").digest(scope.toByteArray()).take(12).joinToString("") { "%02x".format(it) })

    fun registered(): Registered {
        val e = enrolment.exists(); val c = counter.exists()
        if (!e && !c) return if (dir.listFiles()?.any { it.name.startsWith("rec-") } == true) Registered.Damaged else Registered.No
        if (e != c) return Registered.Damaged
        val bytes = runCatching { enrolment.readBytes() }.getOrNull()
        return if (bytes != null && bytes.size == 16) Registered.Yes(bytes) else Registered.Damaged
    }

    /** Explicit, test-only establishment. Refuses if anything already exists (no silent re-enrol). */
    fun enrol(issuerEpoch: ByteArray) {
        require(issuerEpoch.size == 16)
        check(registered() is Registered.No) { "already enrolled or damaged" }
        dir.mkdirs()
        write(counter, longBytes(0)); write(enrolment, issuerEpoch)
    }

    /** Next generation, persisted before use so a crash can never reissue a number. */
    fun nextGeneration(): Long {
        check(registered() is Registered.Yes) { "not enrolled or damaged" }
        val next = readLong(counter) + 1
        write(counter, longBytes(next))
        return next
    }

    fun put(scope: String, signedRecord: ByteArray) = write(recordFile(scope), signedRecord)

    /** null = no record for the scope. A corrupt file throws (caller answers "error", not "no record"). */
    fun latest(scope: String): ByteArray? = recordFile(scope).takeIf { it.exists() }?.readBytes()

    private fun write(f: File, b: ByteArray) {
        val tmp = File(f.path + ".new"); tmp.writeBytes(b)
        Files.move(tmp.toPath(), f.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
    }
    private fun longBytes(v: Long) = java.nio.ByteBuffer.allocate(8).putLong(v).array()
    private fun readLong(f: File): Long = java.nio.ByteBuffer.wrap(f.readBytes().also { check(it.size == 8) }).long
}
