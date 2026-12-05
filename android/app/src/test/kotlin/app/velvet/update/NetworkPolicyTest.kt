package app.velvet.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.nio.file.Files

class NetworkPolicyTest {
    private fun github() = NetworkPolicy(UpdateEndpoint.GITHUB_HOSTS)

    private fun expectCode(code: String, block: () -> Unit) {
        try {
            block()
            fail("expected $code")
        } catch (e: NetworkPolicyException) {
            assertEquals(code, e.code)
        } catch (e: UpdateException) {
            assertEquals(code, e.code)
        }
    }

    @Test fun `offline by default and every request is refused`() {
        val policy = github()
        assertFalse(policy.enabled)
        val transport = FakeTransport()
        expectCode("offline") { PolicedHttpClient(policy, transport).fetch("https://api.github.com/x", 10) }
        assertTrue("nothing may reach the transport while offline", transport.requests.isEmpty())
    }

    @Test fun `only https to allowlisted hosts on 443`() {
        val p = github()
        p.checkUrl("https://api.github.com/repos/a/b/releases/latest")
        p.checkUrl("https://release-assets.githubusercontent.com/x")
        expectCode("insecure-url") { p.checkUrl("http://api.github.com/x") }
        expectCode("host-not-allowed") { p.checkUrl("https://evil.example/x") }
        expectCode("host-not-allowed") { p.checkUrl("https://api.github.com.evil.example/x") }
        expectCode("host-not-allowed") { p.checkUrl("https://gist.github.com/x") }
        expectCode("port-not-allowed") { p.checkUrl("https://api.github.com:8443/x") }
        expectCode("invalid-url") { p.checkUrl("https://user:pw@api.github.com/x") }
        expectCode("insecure-url") { p.checkUrl("file:///data/x") }
        expectCode("insecure-url") { p.checkUrl("/relative") }
    }

    @Test fun `redirects are validated hop by hop`() {
        val p = github().apply { enable() }
        val t = FakeTransport()
        t["https://github.com/a/b/releases/download/v1/x"] =
            FakeReply(302, location = "https://release-assets.githubusercontent.com/x")
        t["https://release-assets.githubusercontent.com/x"] = FakeReply(body = "ok".toByteArray())
        assertEquals("ok", String(PolicedHttpClient(p, t).fetch("https://github.com/a/b/releases/download/v1/x", 100)))

        t["https://github.com/bad"] = FakeReply(302, location = "https://attacker.example/apk")
        expectCode("host-not-allowed") { PolicedHttpClient(p, t).fetch("https://github.com/bad", 100) }
        assertFalse(t.requests.any { it.first.contains("attacker") })

        t["https://github.com/downgrade"] = FakeReply(301, location = "http://github.com/x")
        expectCode("insecure-url") { PolicedHttpClient(p, t).fetch("https://github.com/downgrade", 100) }

        t["https://github.com/loop"] = FakeReply(302, location = "https://github.com/loop")
        expectCode("bad-redirect") { PolicedHttpClient(p, t).fetch("https://github.com/loop", 100) }
    }

    @Test fun `disabling cancels an active download and removes nothing else`() {
        val p = github().apply { enable() }
        val body = ByteArray(200_000) { 1 }
        val t = FakeTransport()
        t["https://github.com/apk"] = FakeReply(body = body)
        var reads = 0
        t.onRead = { if (++reads == 3) p.disable() }
        val dest = Files.createTempFile("velvet", ".part").toFile()
        expectCode("offline") {
            PolicedHttpClient(p, t).download("https://github.com/apk", dest, body.size.toLong(), { false }) {}
        }
        assertFalse(p.enabled)
        assertEquals(0, p.activeRequestCount)
        assertTrue("connection was closed", t.closed > 0)
        dest.delete()
    }

    @Test fun `only fixed, non-identifying headers are ever sent`() {
        val p = github().apply { enable() }
        val t = FakeTransport()
        t["https://api.github.com/x"] = FakeReply(body = "{}".toByteArray())
        PolicedHttpClient(p, t).fetch("https://api.github.com/x", 100)
        val headers = t.requests.single().second
        assertEquals(setOf("Accept", "User-Agent"), headers.keys)
        assertEquals("Velvet-Updater", headers["User-Agent"])
        assertFalse(t.requests.single().first.contains("?"))
    }

    @Test fun `oversized documents are refused`() {
        val p = github().apply { enable() }
        val t = FakeTransport()
        t["https://api.github.com/big"] = FakeReply(body = ByteArray(5000))
        expectCode("too-large") { PolicedHttpClient(p, t).fetch("https://api.github.com/big", 1000) }
        t["https://api.github.com/lying"] = FakeReply(body = ByteArray(5000), contentLength = -1)
        expectCode("too-large") { PolicedHttpClient(p, t).fetch("https://api.github.com/lying", 1000) }
    }

    @Test fun `interrupted and short downloads fail`() {
        val p = github().apply { enable() }
        val t = FakeTransport()
        t["https://github.com/drop"] = FakeReply(body = ByteArray(10_000), failAfter = 4000)
        t["https://github.com/short"] = FakeReply(body = ByteArray(5_000), contentLength = -1)
        val dest = File.createTempFile("velvet", ".part")
        expectCode("interrupted") { PolicedHttpClient(p, t).download("https://github.com/drop", dest, 10_000, { false }) {} }
        expectCode("interrupted") { PolicedHttpClient(p, t).download("https://github.com/short", dest, 10_000, { false }) {} }
        expectCode("size-mismatch") {
            PolicedHttpClient(p, t).download("https://github.com/drop", dest, 9_999, { false }) {}
        }
        dest.delete()
    }

    @Test fun `unconfigured repository is reported, not invented`() {
        assertFalse(UpdateEndpoint.github("").isConfigured)
        assertFalse(UpdateEndpoint.github("only-owner").isConfigured)
        assertFalse(UpdateEndpoint.github("a/b/c").isConfigured)
        assertFalse(UpdateEndpoint.github("../x/y").isConfigured)
        val ok = UpdateEndpoint.github("someone/velvet-android")
        assertTrue(ok.isConfigured)
        assertEquals("https://api.github.com/repos/someone/velvet-android/releases/latest", ok.latestReleaseUrl)
    }
}
