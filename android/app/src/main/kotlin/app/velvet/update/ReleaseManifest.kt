package app.velvet.update

import org.json.JSONException
import org.json.JSONObject
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.PublicKey
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.util.Base64
import java.util.Locale

/** A release description, trusted only after its signature has been verified. */
data class ReleaseManifest(
    val packageName: String,
    val versionName: String,
    val versionCode: Long,
    val minSdk: Int,
    val apkName: String,
    val apkSize: Long,
    val apkSha256: String,
    val signingCertSha256: String,
    val releaseNotes: String,
    val publishedAt: String,
) {
    companion object {
        const val FORMAT = "velvet-release-manifest"
        const val FORMAT_VERSION = 1
        const val MANIFEST_ASSET = "velvet-release.json"
        const val SIGNATURE_ASSET = "velvet-release.json.sig"
        const val MAX_MANIFEST_BYTES = 64 * 1024
        const val MAX_SIGNATURE_BYTES = 1024
        const val MAX_NOTES_CHARS = 4_000
        const val MAX_APK_BYTES = 200L * 1024 * 1024

        private val HEX_SHA256 = Regex("^[0-9a-f]{64}$")
        private val VERSION_NAME = Regex("^[0-9]+\\.[0-9]+\\.[0-9]+$")
        private val APK_NAME = Regex("^[A-Za-z0-9._-]{1,100}\\.apk$")

        /** Strict parser. Call only on bytes whose signature has already been verified. */
        fun parse(bytes: ByteArray): ReleaseManifest {
            val root = try {
                JSONObject(String(bytes, Charsets.UTF_8))
            } catch (e: JSONException) {
                throw UpdateException("manifest-invalid", "The release description is malformed")
            }
            fun invalid(): Nothing = throw UpdateException("manifest-invalid", "The release description is malformed")
            try {
                if (root.getString("format") != FORMAT || root.getInt("formatVersion") != FORMAT_VERSION) invalid()
                val apk = root.getJSONObject("apk")
                val manifest = ReleaseManifest(
                    packageName = root.getString("packageName"),
                    versionName = root.getString("versionName"),
                    versionCode = root.getLong("versionCode"),
                    minSdk = root.getInt("minSdk"),
                    apkName = apk.getString("name"),
                    apkSize = apk.getLong("size"),
                    apkSha256 = apk.getString("sha256").lowercase(Locale.ROOT),
                    signingCertSha256 = root.getString("signingCertSha256").lowercase(Locale.ROOT),
                    releaseNotes = root.getString("releaseNotes"),
                    publishedAt = root.optString("publishedAt", ""),
                )
                if (!VERSION_NAME.matches(manifest.versionName)) invalid()
                if (manifest.versionCode < 1 || manifest.minSdk < 1) invalid()
                if (!APK_NAME.matches(manifest.apkName)) invalid()
                if (manifest.apkSize <= 0 || manifest.apkSize > MAX_APK_BYTES) invalid()
                if (!HEX_SHA256.matches(manifest.apkSha256)) invalid()
                if (!HEX_SHA256.matches(manifest.signingCertSha256)) invalid()
                if (manifest.releaseNotes.length > MAX_NOTES_CHARS) invalid()
                return manifest
            } catch (e: JSONException) {
                invalid()
            }
        }
    }
}

/**
 * Verifies the detached ECDSA P-256 / SHA-256 signature of a release manifest
 * against the public key embedded in Velvet. The matching private key never
 * leaves the release machine.
 */
class ManifestVerifier(publicKeyBase64: String) {
    private val publicKey: PublicKey? = try {
        if (publicKeyBase64.isBlank()) {
            null
        } else {
            KeyFactory.getInstance("EC").generatePublic(
                X509EncodedKeySpec(Base64.getDecoder().decode(publicKeyBase64.trim())),
            )
        }
    } catch (e: GeneralSecurityException) {
        null
    } catch (e: IllegalArgumentException) {
        null
    }

    val isConfigured: Boolean get() = publicKey != null

    /** Returns the parsed manifest only if [signature] is valid for exactly these bytes. */
    fun verify(manifestBytes: ByteArray, signature: ByteArray): ReleaseManifest {
        val key = publicKey ?: throw UpdateException("not-configured", "No release verification key is configured")
        val sigBytes = try {
            Base64.getDecoder().decode(String(signature, Charsets.US_ASCII).trim())
        } catch (e: IllegalArgumentException) {
            throw UpdateException("signature-invalid", "The release signature is not valid")
        }
        val valid = try {
            Signature.getInstance("SHA256withECDSA").run {
                initVerify(key)
                update(manifestBytes)
                verify(sigBytes)
            }
        } catch (e: GeneralSecurityException) {
            false
        }
        if (!valid) throw UpdateException("signature-invalid", "The release signature is not valid")
        return ReleaseManifest.parse(manifestBytes)
    }
}
