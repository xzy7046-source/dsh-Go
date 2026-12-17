package io.github.ccch1mneyyy.dsh_app.authority

import android.net.LocalServerSocket
import android.net.LocalSocket
import android.os.Process
import android.system.Os
import android.system.OsConstants
import java.io.DataInputStream
import kotlin.concurrent.thread

/**
 * Test-only local transport (abstract unix socket, same pull pattern as SiwcStoreBridge, but its
 * own address/state and no shared key). UID check only drops other apps; it is NOT isolation from
 * same-UID code, and the receipt (not the channel) is what Node must verify.
 * Not started by RuntimeController; only a test or debug harness may call [start].
 */
class AuthorityTestBridge(private val protocol: AuthorityProtocol, val address: String) : AutoCloseable {
    private val server = LocalServerSocket(address)
    @Volatile private var closed = false

    fun start() { thread(name = "dsh-authority-test", isDaemon = true) { serve() } }

    private fun serve() {
        try {
            while (!closed) {
                val s = server.accept()
                try { handle(s) } catch (_: Exception) {} finally { runCatching { s.close() } }
            }
        } catch (_: Exception) {}
    }

    private fun handle(s: LocalSocket) {
        if (s.peerCredentials.uid != Process.myUid()) return
        s.soTimeout = 2_000
        val input = DataInputStream(s.inputStream)
        val head = ByteArray(8 + 16 + 2).also(input::readFully)
        val scopeLen = ((head[24].toInt() and 0xff) shl 8) or (head[25].toInt() and 0xff)
        require(scopeLen in 1..512)
        val scope = ByteArray(scopeLen).also(input::readFully)
        s.outputStream.write(protocol.handle(head + scope))
    }

    override fun close() {
        closed = true
        runCatching { Os.shutdown(server.fileDescriptor, OsConstants.SHUT_RDWR) } // wakes accept(), as in SiwcStoreBridge
        runCatching { server.close() }
    }
}
