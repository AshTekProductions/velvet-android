package app.velvet.update

import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.Locale

/** Facts read from an APK file by the platform (PackageManager on Android). */
data class ApkInfo(
    val packageName: String,
    val versionCode: Long,
    val minSdk: Int?,
    val signerCertSha256: Set<String>,
)

fun interface ApkInspector {
    /** Null if the file is not a readable, signed APK. */
    fun inspect(file: File): ApkInfo?
}

/** The running installation, as reported by the platform. */
data class InstalledApp(
    val packageName: String,
    val versionCode: Long,
    val versionName: String,
    val signerCertSha256: Set<String>,
    val sdkInt: Int,
)

/**
 * Every condition that must hold before an update may be installed. The
 * manifest is trusted only because its signature was verified; the APK is
 * checked independently against the manifest, the embedded trusted signing
 * certificate and the running installation.
 */
class UpdateVerifier(
    trustedCertSha256: String,
    private val installed: InstalledApp,
) {
    private val trusted = trustedCertSha256.lowercase(Locale.ROOT)

    /** Throws unless the release is for this app, newer, compatible and signed by Velvet's key. */
    fun checkManifest(m: ReleaseManifest) {
        if (m.packageName != installed.packageName) {
            throw UpdateException("wrong-package", "This release is for a different app")
        }
        if (m.signingCertSha256 != trusted || trusted !in installed.signerCertSha256.map { it.lowercase(Locale.ROOT) }) {
            throw UpdateException("untrusted-signer", "This release is not signed with Velvet's signing key")
        }
    }

    fun isNewer(m: ReleaseManifest): Boolean = m.versionCode > installed.versionCode

    fun isCompatible(m: ReleaseManifest): Boolean = m.minSdk <= installed.sdkInt

    /** Full check of a downloaded file. Throws [UpdateException] on any mismatch. */
    fun checkApk(file: File, m: ReleaseManifest, inspector: ApkInspector) {
        checkManifest(m)
        if (!isNewer(m)) throw UpdateException("not-newer", "This release is not newer than the installed version")
        if (!isCompatible(m)) throw UpdateException("incompatible", "This release needs a newer version of Android")
        if (!file.isFile || file.length() != m.apkSize) {
            throw UpdateException("size-mismatch", "The download is incomplete or the wrong size")
        }
        if (sha256(file) != m.apkSha256) {
            throw UpdateException("checksum-mismatch", "The download is corrupted or was modified")
        }
        val info = inspector.inspect(file)
            ?: throw UpdateException("apk-invalid", "The download is not a valid signed app")
        if (info.packageName != installed.packageName) {
            throw UpdateException("wrong-package", "The download is a different app")
        }
        if (info.versionCode != m.versionCode) {
            throw UpdateException("version-mismatch", "The download does not match the release description")
        }
        if (info.versionCode <= installed.versionCode) {
            throw UpdateException("not-newer", "This release is not newer than the installed version")
        }
        if ((info.minSdk ?: 0) > installed.sdkInt) {
            throw UpdateException("incompatible", "This release needs a newer version of Android")
        }
        val signers = info.signerCertSha256.map { it.lowercase(Locale.ROOT) }.toSet()
        if (signers != setOf(trusted)) {
            throw UpdateException("untrusted-signer", "The download is not signed with Velvet's signing key")
        }
    }

    companion object {
        fun sha256(file: File): String {
            val digest = MessageDigest.getInstance("SHA-256")
            FileInputStream(file).use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    digest.update(buffer, 0, n)
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) }
        }
    }
}

/**
 * Application-private temporary storage for downloaded updates
 * (noBackupFilesDir/updates). No broad storage access is ever needed.
 */
class DownloadStore(
    private val dir: File,
    private val usableSpace: (File) -> Long = { it.usableSpace },
    private val reserveBytes: Long = 50L * 1024 * 1024,
) {
    fun partFile(m: ReleaseManifest): File = File(dir, "velvet-${m.versionCode}.apk.part")

    fun readyFile(m: ReleaseManifest): File = File(dir, "velvet-${m.versionCode}.apk")

    /** Creates the directory and checks free space. Returns the partial-download file. */
    fun prepare(m: ReleaseManifest): File {
        if (m.apkSize > ReleaseManifest.MAX_APK_BYTES) throw UpdateException("too-large", "The update is too large")
        if (!dir.isDirectory && !dir.mkdirs()) throw UpdateException("storage", "Could not prepare storage for the update")
        clear()
        if (usableSpace(dir) < m.apkSize + reserveBytes) {
            throw UpdateException("insufficient-storage", "Not enough free storage for the update")
        }
        return partFile(m)
    }

    fun promote(m: ReleaseManifest): File {
        val ready = readyFile(m)
        if (!partFile(m).renameTo(ready)) throw UpdateException("storage", "Could not store the update")
        return ready
    }

    /** Removes every temporary update file. */
    fun clear() {
        dir.listFiles()?.forEach { it.delete() }
    }

    fun isEmpty(): Boolean = dir.listFiles().isNullOrEmpty()
}
