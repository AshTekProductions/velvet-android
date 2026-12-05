package app.velvet.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class UpdateCoordinatorTest {
    private val keys = newKeyPair()
    private val apk = ByteArray(50_000) { (it % 253).toByte() }
    private val endpoint = UpdateEndpoint.github("someone/velvet-android")
    private val installed = InstalledApp("app.velvet", 2, "1.1.0", setOf(TRUSTED_CERT), 34)
    private val dir = File.createTempFile("velvet", "updates").apply { delete(); mkdirs() }

    private val transport = FakeTransport()
    private val policy = NetworkPolicy(endpoint.allowedHosts)
    private val gate = RecordingGate()
    private val installer = FakeInstaller()
    private val prefs = MemoryPrefs()
    private var inspector = ApkInspector { ApkInfo("app.velvet", 3, 30, setOf(TRUSTED_CERT)) }
    private val statuses = mutableListOf<UpdateStatus>()

    private val coordinator = UpdateCoordinator(
        endpoint = endpoint,
        policy = policy,
        http = PolicedHttpClient(policy, transport),
        manifestVerifier = ManifestVerifier(keys.publicBase64()),
        verifier = UpdateVerifier(TRUSTED_CERT, installed),
        installed = installed,
        inspector = { inspector.inspect(it) },
        store = DownloadStore(dir, usableSpace = { Long.MAX_VALUE }),
        installer = installer,
        gate = gate,
        prefs = prefs,
        worker = directExecutor,
        clock = { 1_000L },
        onStatus = { statuses += it },
    )

    private fun publish(manifest: ByteArray = manifestJson(apk), apkBytes: ByteArray = apk, signature: ByteArray = keys.sign(manifest)) {
        val dl = "https://github.com/someone/velvet-android/releases/download/v1.1.1"
        transport[endpoint.latestReleaseUrl] = FakeReply(
            body = """
                {"tag_name":"v1.1.1","draft":false,"prerelease":false,"assets":[
                 {"name":"velvet-release.json","browser_download_url":"$dl/velvet-release.json","size":${manifest.size}},
                 {"name":"velvet-release.json.sig","browser_download_url":"$dl/velvet-release.json.sig","size":${signature.size}},
                 {"name":"Velvet_v1.1.1.apk","browser_download_url":"$dl/Velvet_v1.1.1.apk","size":${apkBytes.size}}]}
            """.trimIndent().toByteArray(),
        )
        transport["$dl/velvet-release.json"] = FakeReply(302, location = "https://release-assets.githubusercontent.com/m")
        transport["https://release-assets.githubusercontent.com/m"] = FakeReply(body = manifest)
        transport["$dl/velvet-release.json.sig"] = FakeReply(body = signature)
        transport["$dl/Velvet_v1.1.1.apk"] = FakeReply(302, location = "https://release-assets.githubusercontent.com/apk")
        transport["https://release-assets.githubusercontent.com/apk"] = FakeReply(body = apkBytes)
    }

    private val status get() = coordinator.status()

    @Test fun `starts offline and makes no request without consent`() {
        coordinator.onProcessStart()
        assertFalse(status.online)
        assertEquals("offline", coordinator.check())
        assertTrue(transport.requests.isEmpty())
    }

    @Test fun `no update available returns to offline automatically`() {
        publish(manifestJson(apk, versionCode = 2, versionName = "1.1.0"))
        coordinator.enableConnectivity()
        assertNull(coordinator.check())
        assertEquals(UpdatePhase.UP_TO_DATE, status.phase)
        assertFalse("offline again after finding nothing", status.online)
        assertEquals(1_000L, status.lastCheckWallMs)
    }

    @Test fun `full update path verifies, installs and goes offline before handover`() {
        publish()
        coordinator.enableConnectivity()
        coordinator.check()
        assertEquals(UpdatePhase.AVAILABLE, status.phase)
        assertTrue("stays online so the person can choose to download", status.online)
        assertEquals("1.1.1", status.latest?.versionName)
        assertEquals(apk.size.toLong(), status.latest?.apkSize)

        assertNull(coordinator.download(deviceOffConfirmed = false))
        assertEquals(UpdatePhase.READY, status.phase)
        assertFalse("no network needed after the download", status.online)
        assertEquals(apk.size.toLong(), status.downloadedBytes)
        assertTrue("sessions are blocked while an update is ready", gate.inProgress)
        assertTrue(statuses.any { it.phase == UpdatePhase.DOWNLOADING && it.downloadedBytes in 1 until apk.size })

        var onlineAtHandover = true
        installer.onInstall = { onlineAtHandover = policy.enabled }
        assertNull(coordinator.install())
        assertFalse("offline before Android's installer takes over", onlineAtHandover)
        assertEquals(1, installer.installed.size)
        assertTrue("temporary files removed after success", dir.listFiles().isNullOrEmpty())
    }

    @Test fun `no download or install while a session is active`() {
        publish()
        coordinator.enableConnectivity()
        coordinator.check()
        gate.busy = true
        assertEquals("session-active", coordinator.download(false))
        assertEquals(UpdatePhase.AVAILABLE, status.phase)
        assertFalse(transport.requests.any { it.first.endsWith(".apk") })

        gate.busy = false
        coordinator.download(false)
        gate.busy = true
        assertEquals("session-active", coordinator.install())
        assertTrue(installer.installed.isEmpty())
    }

    @Test fun `unconfirmed previous stop needs manual switch-off confirmation`() {
        publish()
        gate.unconfirmed = true
        coordinator.enableConnectivity()
        coordinator.check()
        assertTrue(status.stopUnconfirmed)
        assertEquals("confirm-device-off", coordinator.download(false))
        assertEquals(0, gate.acknowledged)
        assertNull(coordinator.download(deviceOffConfirmed = true))
        assertEquals(1, gate.acknowledged)
        assertEquals(UpdatePhase.READY, status.phase)
    }

    @Test fun `corrupted download is deleted and connectivity turned off`() {
        val tampered = apk.copyOf().also { it[10] = 99 }
        publish(apkBytes = tampered)
        coordinator.enableConnectivity()
        coordinator.check()
        coordinator.download(false)
        assertEquals(UpdatePhase.FAILED, status.phase)
        assertEquals("checksum-mismatch", status.errorCode)
        assertFalse(status.online)
        assertFalse(gate.inProgress)
        assertTrue(dir.listFiles().isNullOrEmpty())
    }

    @Test fun `wrongly signed APK and wrong package are rejected`() {
        publish()
        inspector = ApkInspector { ApkInfo("app.velvet", 3, 30, setOf(OTHER_CERT)) }
        coordinator.enableConnectivity()
        coordinator.check()
        coordinator.download(false)
        assertEquals("untrusted-signer", status.errorCode)

        inspector = ApkInspector { ApkInfo("com.evil", 3, 30, setOf(TRUSTED_CERT)) }
        coordinator.enableConnectivity()
        coordinator.check()
        coordinator.download(false)
        assertEquals("wrong-package", status.errorCode)
        assertTrue(installer.installed.isEmpty())
    }

    @Test fun `bad manifest signature fails the check and goes offline`() {
        publish(signature = newKeyPair().sign(manifestJson(apk)))
        coordinator.enableConnectivity()
        coordinator.check()
        assertEquals(UpdatePhase.FAILED, status.phase)
        assertEquals("signature-invalid", status.errorCode)
        assertFalse(status.online)
        assertNull(status.lastCheckWallMs)
    }

    @Test fun `interrupted download cleans up and goes offline`() {
        publish()
        transport["https://release-assets.githubusercontent.com/apk"] = FakeReply(body = apk, failAfter = 20_000)
        coordinator.enableConnectivity()
        coordinator.check()
        coordinator.download(false)
        assertEquals("interrupted", status.errorCode)
        assertFalse(status.online)
        assertTrue(dir.listFiles().isNullOrEmpty())
    }

    @Test fun `going offline mid-download cancels it and removes the partial file`() {
        publish()
        coordinator.enableConnectivity()
        coordinator.check()
        var reads = 0
        transport.onRead = { if (++reads == 4) coordinator.goOffline() }
        coordinator.download(false)
        assertEquals(UpdatePhase.IDLE, status.phase)
        assertNull(status.errorCode)
        assertFalse(status.online)
        assertFalse(gate.inProgress)
        assertTrue(dir.listFiles().isNullOrEmpty())
    }

    @Test fun `cancel while ready removes the file and frees sessions`() {
        publish()
        coordinator.enableConnectivity()
        coordinator.check()
        coordinator.download(false)
        coordinator.cancel()
        assertEquals(UpdatePhase.IDLE, status.phase)
        assertFalse(gate.inProgress)
        assertTrue(dir.listFiles().isNullOrEmpty())
    }

    @Test fun `duplicate downloads are refused`() {
        publish()
        coordinator.enableConnectivity()
        coordinator.check()
        coordinator.download(false)
        assertEquals("no-update", coordinator.download(false))
        assertEquals(1, transport.requests.count { it.first.endsWith("/apk") })
    }

    @Test fun `declined and failed installation are handled`() {
        publish()
        coordinator.enableConnectivity()
        coordinator.check()
        coordinator.download(false)
        installer.outcome = InstallOutcome.Declined
        coordinator.install()
        assertEquals(UpdatePhase.READY, status.phase)
        assertEquals("install-declined", status.errorCode)
        assertFalse(gate.inProgress)

        installer.outcome = InstallOutcome.Failed("install-conflict")
        coordinator.install()
        assertEquals(UpdatePhase.FAILED, status.phase)
        assertTrue(dir.listFiles().isNullOrEmpty())
    }

    @Test fun `install permission must be granted first`() {
        publish()
        coordinator.enableConnectivity()
        coordinator.check()
        coordinator.download(false)
        installer.allowed = false
        assertEquals("install-permission", coordinator.install())
        assertTrue(installer.installed.isEmpty())
    }

    @Test fun `incompatible release is shown but not downloaded and connectivity ends`() {
        publish(manifestJson(apk, minSdk = 99))
        coordinator.enableConnectivity()
        coordinator.check()
        assertEquals(UpdatePhase.AVAILABLE, status.phase)
        assertFalse(status.latestCompatible)
        assertFalse(status.online)
        assertEquals("incompatible", coordinator.download(false))
    }

    @Test fun `new process starts offline and clears leftovers`() {
        File(dir, "velvet-3.apk").writeBytes(apk)
        policy.enable() // state of a previous process is irrelevant: a new policy is created per process
        val fresh = NetworkPolicy(endpoint.allowedHosts)
        assertFalse(fresh.enabled)
        coordinator.onProcessStart()
        assertTrue(dir.listFiles().isNullOrEmpty())
    }

    @Test fun `release metadata pointing elsewhere is rejected`() {
        transport[endpoint.latestReleaseUrl] = FakeReply(
            body = """{"assets":[{"name":"velvet-release.json","browser_download_url":"https://evil.example/m"}]}""".toByteArray(),
        )
        coordinator.enableConnectivity()
        coordinator.check()
        assertEquals("host-not-allowed", status.errorCode)
        assertFalse(transport.requests.any { it.first.contains("evil") })
    }

    @Test fun `unsigned release is rejected`() {
        transport[endpoint.latestReleaseUrl] = FakeReply(
            body = """{"assets":[{"name":"Velvet.apk","browser_download_url":"https://github.com/x.apk"}]}""".toByteArray(),
        )
        coordinator.enableConnectivity()
        coordinator.check()
        assertEquals("unsigned-release", status.errorCode)
    }

    @Test fun `status exposes no personal data`() {
        val keys = coordinator.status().toMap().keys
        assertEquals(
            setOf(
                "online", "configured", "phase", "installedVersionName", "installedVersionCode", "latest",
                "latestCompatible", "downloadedBytes", "lastCheckWallMs", "errorCode", "sessionBusy",
                "stopUnconfirmed", "canRequestInstalls",
            ),
            keys,
        )
    }
}
