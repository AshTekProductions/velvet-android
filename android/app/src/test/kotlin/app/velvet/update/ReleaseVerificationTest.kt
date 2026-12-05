package app.velvet.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

class ReleaseVerificationTest {
    private val keys = newKeyPair()
    private val verifier = ManifestVerifier(keys.publicBase64())
    private val apk = ByteArray(4096) { (it % 251).toByte() }
    private val installed = InstalledApp("app.velvet", 2, "1.1.0", setOf(TRUSTED_CERT), 34)

    private fun expectCode(code: String, block: () -> Unit) {
        try {
            block()
            fail("expected $code")
        } catch (e: UpdateException) {
            assertEquals(code, e.code)
        }
    }

    private fun goodInspector(versionCode: Long = 3, pkg: String = "app.velvet", certs: Set<String> = setOf(TRUSTED_CERT)) =
        ApkInspector { ApkInfo(pkg, versionCode, 30, certs) }

    private fun apkFile(bytes: ByteArray = apk): File = File.createTempFile("velvet", ".apk").apply { writeBytes(bytes) }

    @Test fun `valid signature yields the parsed manifest`() {
        val m = manifestJson(apk)
        val parsed = verifier.verify(m, keys.sign(m))
        assertEquals(3L, parsed.versionCode)
        assertEquals("1.1.1", parsed.versionName)
        assertEquals(sha256Hex(apk), parsed.apkSha256)
    }

    @Test fun `tampered, unsigned or foreign-signed manifests are rejected`() {
        val m = manifestJson(apk)
        val sig = keys.sign(m)
        val tampered = manifestJson(apk, versionCode = 99)
        expectCode("signature-invalid") { verifier.verify(tampered, sig) }
        expectCode("signature-invalid") { verifier.verify(m, ByteArray(0)) }
        expectCode("signature-invalid") { verifier.verify(m, "not base64!".toByteArray()) }
        expectCode("signature-invalid") { verifier.verify(m, newKeyPair().sign(m)) }
        expectCode("not-configured") { ManifestVerifier("").verify(m, sig) }
        assertFalse(ManifestVerifier("garbage").isConfigured)
    }

    @Test fun `a checksum alone is never enough`() {
        // An attacker can publish an APK with a matching checksum file, but cannot sign the manifest.
        val evilApk = ByteArray(4096) { 7 }
        val evil = manifestJson(evilApk)
        expectCode("signature-invalid") { verifier.verify(evil, sha256Hex(evilApk).toByteArray()) }
    }

    @Test fun `malformed manifest is rejected even when signed`() {
        val bad = """{"format":"velvet-release-manifest","formatVersion":1}""".toByteArray()
        expectCode("manifest-invalid") { verifier.verify(bad, keys.sign(bad)) }
        val wrongFormat = String(manifestJson(apk)).replace("velvet-release-manifest", "other").toByteArray()
        expectCode("manifest-invalid") { verifier.verify(wrongFormat, keys.sign(wrongFormat)) }
        val hugeSize = manifestJson(apk, size = ReleaseManifest.MAX_APK_BYTES + 1)
        expectCode("manifest-invalid") { verifier.verify(hugeSize, keys.sign(hugeSize)) }
        val badSha = manifestJson(apk, sha = "abc")
        expectCode("manifest-invalid") { verifier.verify(badSha, keys.sign(badSha)) }
    }

    @Test fun `manifest identity, signer, version and compatibility checks`() {
        val v = UpdateVerifier(TRUSTED_CERT, installed)
        fun parse(bytes: ByteArray) = verifier.verify(bytes, keys.sign(bytes))
        expectCode("wrong-package") { v.checkManifest(parse(manifestJson(apk, packageName = "com.other"))) }
        expectCode("untrusted-signer") { v.checkManifest(parse(manifestJson(apk, cert = OTHER_CERT))) }
        assertFalse(v.isNewer(parse(manifestJson(apk, versionCode = 2))))
        assertFalse(v.isNewer(parse(manifestJson(apk, versionCode = 1))))
        assertTrue(v.isNewer(parse(manifestJson(apk, versionCode = 3))))
        assertFalse(v.isCompatible(parse(manifestJson(apk, minSdk = 35))))
        // Installed app not signed by the trusted key: refuse everything.
        val foreignInstall = UpdateVerifier(TRUSTED_CERT, installed.copy(signerCertSha256 = setOf(OTHER_CERT)))
        expectCode("untrusted-signer") { foreignInstall.checkManifest(parse(manifestJson(apk))) }
    }

    @Test fun `downloaded APK must match manifest, identity and signing certificate`() {
        val v = UpdateVerifier(TRUSTED_CERT, installed)
        val m = verifier.verify(manifestJson(apk), keys.sign(manifestJson(apk)))
        v.checkApk(apkFile(), m, goodInspector()) // passes

        val corrupted = apk.copyOf().also { it[100] = (it[100] + 1).toByte() }
        expectCode("checksum-mismatch") { v.checkApk(apkFile(corrupted), m, goodInspector()) }
        expectCode("size-mismatch") { v.checkApk(apkFile(apk.copyOf(4000)), m, goodInspector()) }
        expectCode("apk-invalid") { v.checkApk(apkFile(), m, ApkInspector { null }) }
        expectCode("wrong-package") { v.checkApk(apkFile(), m, goodInspector(pkg = "com.evil")) }
        expectCode("untrusted-signer") { v.checkApk(apkFile(), m, goodInspector(certs = setOf(OTHER_CERT))) }
        expectCode("untrusted-signer") { v.checkApk(apkFile(), m, goodInspector(certs = setOf(TRUSTED_CERT, OTHER_CERT))) }
        expectCode("version-mismatch") { v.checkApk(apkFile(), m, goodInspector(versionCode = 4)) }
    }

    @Test fun `downgrades and same-version reinstalls are refused`() {
        val v = UpdateVerifier(TRUSTED_CERT, installed)
        val older = manifestJson(apk, versionCode = 1, versionName = "1.0.0")
        val m = verifier.verify(older, keys.sign(older))
        expectCode("not-newer") { v.checkApk(apkFile(), m, goodInspector(versionCode = 1)) }
        val same = manifestJson(apk, versionCode = 2, versionName = "1.1.0")
        val m2 = verifier.verify(same, keys.sign(same))
        expectCode("not-newer") { v.checkApk(apkFile(), m2, goodInspector(versionCode = 2)) }
    }

    @Test fun `storage checks`() {
        val dir = File.createTempFile("velvet", "dir").apply { delete(); mkdirs() }
        val m = verifier.verify(manifestJson(apk), keys.sign(manifestJson(apk)))
        expectCode("insufficient-storage") { DownloadStore(dir, usableSpace = { 1000 }).prepare(m) }
        val store = DownloadStore(dir, usableSpace = { Long.MAX_VALUE })
        File(dir, "stale.apk.part").writeBytes(ByteArray(10))
        val part = store.prepare(m)
        assertFalse("stale files are cleaned before a new download", File(dir, "stale.apk.part").exists())
        part.writeBytes(apk)
        assertTrue(store.promote(m).isFile)
        store.clear()
        assertTrue(store.isEmpty())
    }
}
