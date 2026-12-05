package app.velvet.security

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

class BackupCryptoTest {
    // Minimum iterations keep the suite fast; production uses DEFAULT_ITERATIONS.
    private val iterations = BackupCrypto.MIN_ITERATIONS
    private val plain = "{\"format\":\"velvet-backup\",\"sections\":{}}".toByteArray()
    private val password = "correct horse battery".toCharArray()

    private fun failureOf(block: () -> Unit): BackupCrypto.Failure? = try {
        block()
        null
    } catch (e: BackupCrypto.BackupCryptoException) {
        e.failure
    }

    @Test
    fun roundTrips() {
        val blob = BackupCrypto.encrypt(plain, password, iterations)
        assertArrayEquals(plain, BackupCrypto.decrypt(blob, password))
    }

    @Test
    fun encryptionIsRandomised() {
        assertNotEquals(
            BackupCrypto.encrypt(plain, password, iterations).toList(),
            BackupCrypto.encrypt(plain, password, iterations).toList(),
        )
    }

    @Test
    fun wrongPasswordIsRejected() {
        val blob = BackupCrypto.encrypt(plain, password, iterations)
        assertEquals(
            BackupCrypto.Failure.WRONG_PASSWORD_OR_CORRUPT,
            failureOf { BackupCrypto.decrypt(blob, "wrong password!".toCharArray()) },
        )
    }

    @Test
    fun tamperedCiphertextOrHeaderIsRejected() {
        val blob = BackupCrypto.encrypt(plain, password, iterations)
        val body = blob.copyOf().also { it[it.size - 1] = (it[it.size - 1].toInt() xor 1).toByte() }
        assertEquals(BackupCrypto.Failure.WRONG_PASSWORD_OR_CORRUPT, failureOf { BackupCrypto.decrypt(body, password) })
        // Flip a salt byte (authenticated as associated data).
        val header = blob.copyOf().also { it[20] = (it[20].toInt() xor 1).toByte() }
        assertEquals(BackupCrypto.Failure.WRONG_PASSWORD_OR_CORRUPT, failureOf { BackupCrypto.decrypt(header, password) })
    }

    @Test
    fun rejectsNonBackupsAndTruncatedFiles() {
        assertEquals(BackupCrypto.Failure.NOT_A_BACKUP, failureOf { BackupCrypto.decrypt(ByteArray(10), password) })
        assertEquals(BackupCrypto.Failure.NOT_A_BACKUP, failureOf { BackupCrypto.decrypt(ByteArray(200), password) })
    }

    @Test
    fun rejectsUnsupportedVersion() {
        val blob = BackupCrypto.encrypt(plain, password, iterations)
        blob[8] = 99
        assertEquals(BackupCrypto.Failure.UNSUPPORTED_VERSION, failureOf { BackupCrypto.decrypt(blob, password) })
    }

    @Test
    fun rejectsHostileIterationCount() {
        val blob = BackupCrypto.encrypt(plain, password, iterations)
        // iterations field lives at bytes 10..13
        blob[10] = 0x7F
        assertEquals(BackupCrypto.Failure.NOT_A_BACKUP, failureOf { BackupCrypto.decrypt(blob, password) })
    }

    @Test
    fun rejectsShortPasswordAndOversizedInput() {
        assertEquals(BackupCrypto.Failure.INVALID_PASSWORD, failureOf { BackupCrypto.encrypt(plain, "short".toCharArray(), iterations) })
        assertEquals(
            BackupCrypto.Failure.TOO_LARGE,
            failureOf { BackupCrypto.decrypt(ByteArray(BackupCrypto.MAX_PAYLOAD_BYTES + 1000), password) },
        )
    }
}
