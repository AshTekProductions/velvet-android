package app.velvet.security

import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.SecureRandom
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * Portable, password-protected backup envelope using standard JCA primitives:
 * PBKDF2-HMAC-SHA256 key derivation and AES-256-GCM authenticated encryption.
 * Not bound to this device, so backups restore on another phone.
 *
 * Layout (big-endian):
 *   magic "VELVETBK" (8) | format version (1) | kdf id (1) | iterations (4)
 *   | salt (16) | nonce (12) | ciphertext + GCM tag
 * The whole header is authenticated as associated data.
 */
object BackupCrypto {
    const val FORMAT_VERSION: Int = 1
    const val KDF_PBKDF2_SHA256: Int = 1
    const val DEFAULT_ITERATIONS: Int = 600_000
    const val MIN_ITERATIONS: Int = 100_000
    const val MAX_ITERATIONS: Int = 5_000_000
    const val MAX_PAYLOAD_BYTES: Int = 16 * 1024 * 1024
    const val MIN_PASSWORD_LENGTH: Int = 8

    private val MAGIC = "VELVETBK".toByteArray(Charsets.US_ASCII)
    private const val SALT_BYTES = 16
    private const val NONCE_BYTES = 12
    private const val TAG_BITS = 128
    private val HEADER_BYTES = MAGIC.size + 1 + 1 + 4 + SALT_BYTES + NONCE_BYTES

    enum class Failure { WRONG_PASSWORD_OR_CORRUPT, NOT_A_BACKUP, UNSUPPORTED_VERSION, TOO_LARGE, INVALID_PASSWORD }

    class BackupCryptoException(val failure: Failure) : Exception(failure.name)

    fun encrypt(
        plain: ByteArray,
        password: CharArray,
        iterations: Int = DEFAULT_ITERATIONS,
        random: SecureRandom = SecureRandom(),
    ): ByteArray {
        if (password.size < MIN_PASSWORD_LENGTH) throw BackupCryptoException(Failure.INVALID_PASSWORD)
        if (plain.size > MAX_PAYLOAD_BYTES) throw BackupCryptoException(Failure.TOO_LARGE)
        require(iterations in MIN_ITERATIONS..MAX_ITERATIONS)
        val salt = ByteArray(SALT_BYTES).also(random::nextBytes)
        val nonce = ByteArray(NONCE_BYTES).also(random::nextBytes)
        val header = ByteBuffer.allocate(HEADER_BYTES)
            .put(MAGIC)
            .put(FORMAT_VERSION.toByte())
            .put(KDF_PBKDF2_SHA256.toByte())
            .putInt(iterations)
            .put(salt)
            .put(nonce)
            .array()
        val key = deriveKey(password, salt, iterations)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(TAG_BITS, nonce))
        cipher.updateAAD(header)
        return header + cipher.doFinal(plain)
    }

    fun decrypt(blob: ByteArray, password: CharArray): ByteArray {
        if (blob.size > MAX_PAYLOAD_BYTES + HEADER_BYTES + TAG_BITS / 8) throw BackupCryptoException(Failure.TOO_LARGE)
        if (blob.size < HEADER_BYTES + TAG_BITS / 8) throw BackupCryptoException(Failure.NOT_A_BACKUP)
        val buffer = ByteBuffer.wrap(blob)
        val magic = ByteArray(MAGIC.size).also { buffer.get(it) }
        if (!magic.contentEquals(MAGIC)) throw BackupCryptoException(Failure.NOT_A_BACKUP)
        val version = buffer.get().toInt() and 0xFF
        val kdf = buffer.get().toInt() and 0xFF
        val iterations = buffer.int
        if (version != FORMAT_VERSION || kdf != KDF_PBKDF2_SHA256) throw BackupCryptoException(Failure.UNSUPPORTED_VERSION)
        // Bounded so a crafted file cannot make the phone spin for minutes.
        if (iterations !in MIN_ITERATIONS..MAX_ITERATIONS) throw BackupCryptoException(Failure.NOT_A_BACKUP)
        val salt = ByteArray(SALT_BYTES).also { buffer.get(it) }
        val nonce = ByteArray(NONCE_BYTES).also { buffer.get(it) }
        val key = deriveKey(password, salt, iterations)
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, nonce))
            cipher.updateAAD(blob, 0, HEADER_BYTES)
            return cipher.doFinal(blob, HEADER_BYTES, blob.size - HEADER_BYTES)
        } catch (e: AEADBadTagException) {
            throw BackupCryptoException(Failure.WRONG_PASSWORD_OR_CORRUPT)
        } catch (e: GeneralSecurityException) {
            throw BackupCryptoException(Failure.WRONG_PASSWORD_OR_CORRUPT)
        }
    }

    private fun deriveKey(password: CharArray, salt: ByteArray, iterations: Int): SecretKeySpec {
        val spec = PBEKeySpec(password, salt, iterations, 256)
        try {
            val bytes = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
            val key = SecretKeySpec(bytes, "AES")
            bytes.fill(0)
            return key
        } finally {
            spec.clearPassword()
        }
    }
}
