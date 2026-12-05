package app.velvet.update

import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import java.util.concurrent.Executor

const val TRUSTED_CERT = "1b1024ca779cde1ae87dddcf1b94f1aa44e43cca217333b4106f42c57396d460"
const val OTHER_CERT = "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"

/** A scripted response. [failAfter] simulates a connection dropping mid-body. */
data class FakeReply(
    val code: Int = 200,
    val body: ByteArray = ByteArray(0),
    val location: String? = null,
    val contentLength: Long = body.size.toLong(),
    val failAfter: Int? = null,
)

/** Records every request (URL and headers) and serves scripted replies. */
class FakeTransport(private val replies: MutableMap<String, FakeReply> = mutableMapOf()) : HttpTransport {
    val requests = mutableListOf<Pair<String, Map<String, String>>>()
    var closed = 0
    var onRead: (() -> Unit)? = null

    operator fun set(url: String, reply: FakeReply) {
        replies[url] = reply
    }

    override fun get(url: String, headers: Map<String, String>): HttpResponse {
        requests += url to headers
        val reply = replies[url] ?: throw IOException("unreachable: $url")
        val fake = this
        return object : HttpResponse {
            override val code = reply.code
            override val location = reply.location
            override val contentLength = reply.contentLength
            override val body: InputStream = object : InputStream() {
                private val inner = ByteArrayInputStream(reply.body)
                private var read = 0

                override fun read(): Int = throw UnsupportedOperationException()

                override fun read(b: ByteArray, off: Int, len: Int): Int {
                    onRead?.invoke()
                    val limit = reply.failAfter
                    if (limit != null && read >= limit) throw IOException("connection reset")
                    val n = inner.read(b, off, if (limit != null) minOf(len, limit - read) else minOf(len, 4096))
                    if (n > 0) read += n
                    return n
                }
            }

            override fun close() {
                fake.closed++
            }
        }
    }
}

class RecordingGate(var busy: Boolean = false, var unconfirmed: Boolean = false) : UpdateGate {
    var inProgress = false
    var acknowledged = 0

    override fun sessionBusy() = busy

    override fun stopUnconfirmed() = unconfirmed

    override fun acknowledgeDeviceOff() {
        acknowledged++
        unconfirmed = false
    }

    override fun tryBeginUpdate(): Boolean {
        if (busy) return false
        inProgress = true
        return true
    }

    override fun endUpdate() {
        inProgress = false
    }
}

class FakeInstaller(var allowed: Boolean = true) : PackageInstallLauncher {
    val installed = mutableListOf<File>()
    var outcome: InstallOutcome? = InstallOutcome.Succeeded
    var onInstall: (() -> Unit)? = null

    override fun canRequestInstalls() = allowed

    override fun install(apk: File, onOutcome: (InstallOutcome) -> Unit) {
        onInstall?.invoke()
        installed += apk
        outcome?.let(onOutcome)
    }
}

class MemoryPrefs : UpdatePrefs {
    override var lastCheckWallMs: Long? = null
}

val directExecutor = Executor { it.run() }

fun newKeyPair(): KeyPair = KeyPairGenerator.getInstance("EC").apply {
    initialize(ECGenParameterSpec("secp256r1"))
}.generateKeyPair()

fun KeyPair.publicBase64(): String = Base64.getEncoder().encodeToString(public.encoded)

fun KeyPair.sign(bytes: ByteArray): ByteArray = Base64.getEncoder().encode(
    Signature.getInstance("SHA256withECDSA").run {
        initSign(private)
        update(bytes)
        sign()
    },
)

fun sha256Hex(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

fun manifestJson(
    apk: ByteArray,
    versionCode: Long = 3,
    versionName: String = "1.1.1",
    packageName: String = "app.velvet",
    minSdk: Int = 30,
    cert: String = TRUSTED_CERT,
    sha: String = sha256Hex(apk),
    size: Long = apk.size.toLong(),
): ByteArray = """
    {"format":"velvet-release-manifest","formatVersion":1,"packageName":"$packageName",
     "versionName":"$versionName","versionCode":$versionCode,"minSdk":$minSdk,
     "apk":{"name":"Velvet_v$versionName.apk","size":$size,"sha256":"$sha"},
     "signingCertSha256":"$cert","releaseNotes":"Fixes.","publishedAt":"2026-12-05"}
""".trimIndent().toByteArray()
