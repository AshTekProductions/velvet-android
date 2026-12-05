package app.velvet.update

import java.io.Closeable
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.URL
import javax.net.ssl.HttpsURLConnection

/** One HTTP response. [close] must abort the underlying connection, from any thread. */
interface HttpResponse : Closeable {
    val code: Int
    val location: String?
    val contentLength: Long
    val body: InputStream
}

/** Opens a single GET request with no redirect following. */
fun interface HttpTransport {
    fun get(url: String, headers: Map<String, String>): HttpResponse
}

/** Failures reported to the user. Codes are stable; messages contain no personal data. */
class UpdateException(val code: String, message: String) : Exception(message)

/**
 * Every updater request goes through here: policy check on the first URL and on
 * every redirect hop, size limits, cancellation when connectivity is turned off.
 */
class PolicedHttpClient(
    private val policy: NetworkPolicy,
    private val transport: HttpTransport,
    private val maxRedirects: Int = 5,
) {
    /** Small JSON/text documents (release metadata, manifest, signature). */
    fun fetch(url: String, maxBytes: Int): ByteArray {
        val generation = policy.generation
        policy.ensureActive(generation)
        return withResponse(url, generation) { response ->
            if (response.contentLength > maxBytes) throw UpdateException("too-large", "Response too large")
            val out = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(8 * 1024)
            while (true) {
                policy.ensureActive(generation)
                val n = response.body.read(buffer)
                if (n < 0) break
                if (out.size() + n > maxBytes) throw UpdateException("too-large", "Response too large")
                out.write(buffer, 0, n)
            }
            out.toByteArray()
        }
    }

    /**
     * Streams [url] into [destination] (overwritten). Fails unless exactly
     * [expectedSize] bytes arrive. [onProgress] receives bytes written so far.
     */
    fun download(
        url: String,
        destination: File,
        expectedSize: Long,
        isCancelled: () -> Boolean,
        onProgress: (Long) -> Unit,
    ) {
        val generation = policy.generation
        policy.ensureActive(generation)
        withResponse(url, generation) { response ->
            if (response.contentLength >= 0 && response.contentLength != expectedSize) {
                throw UpdateException("size-mismatch", "Download size does not match the release")
            }
            var written = 0L
            FileOutputStream(destination).use { out ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    if (isCancelled()) throw UpdateException("cancelled", "Download cancelled")
                    policy.ensureActive(generation)
                    val n = try {
                        response.body.read(buffer)
                    } catch (e: IOException) {
                        if (isCancelled()) throw UpdateException("cancelled", "Download cancelled")
                        policy.ensureActive(generation)
                        throw UpdateException("interrupted", "The download was interrupted")
                    }
                    if (n < 0) break
                    written += n
                    if (written > expectedSize) throw UpdateException("size-mismatch", "Download larger than expected")
                    out.write(buffer, 0, n)
                    onProgress(written)
                }
                out.fd.sync()
            }
            if (written != expectedSize) throw UpdateException("interrupted", "The download was incomplete")
        }
    }

    private fun <T> withResponse(url: String, generation: Long, block: (HttpResponse) -> T): T {
        var current = url
        var hops = 0
        while (true) {
            policy.checkUrl(current)
            policy.ensureActive(generation)
            val response = try {
                transport.get(current, REQUEST_HEADERS)
            } catch (e: IOException) {
                policy.ensureActive(generation)
                throw UpdateException("network", "Could not reach the update server")
            }
            val registration = try {
                policy.register(response, generation)
            } catch (e: NetworkPolicyException) {
                response.close()
                throw e
            }
            try {
                when (response.code) {
                    in 200..299 -> return block(response)
                    301, 302, 303, 307, 308 -> {
                        val next = response.location
                            ?: throw UpdateException("bad-redirect", "Redirect without destination")
                        if (++hops > maxRedirects) throw UpdateException("bad-redirect", "Too many redirects")
                        // Resolve relative redirects against the current URL, then re-check policy.
                        current = URL(URL(current), next).toString()
                    }
                    404 -> throw UpdateException("not-found", "No release was found")
                    else -> throw UpdateException("http-${response.code}", "The update server returned an error")
                }
            } finally {
                registration.close()
                response.close()
            }
        }
    }

    companion object {
        /** The only headers Velvet ever sends. No identifiers, cookies or tokens. */
        val REQUEST_HEADERS: Map<String, String> = mapOf(
            "Accept" to "application/vnd.github+json, application/octet-stream",
            "User-Agent" to "Velvet-Updater",
        )
    }
}

/** Real transport: HTTPS with platform TLS validation, no redirects, no cookies, timeouts. */
class UrlConnectionTransport(
    private val connectTimeoutMs: Int = 15_000,
    private val readTimeoutMs: Int = 30_000,
) : HttpTransport {
    override fun get(url: String, headers: Map<String, String>): HttpResponse {
        val connection = URL(url).openConnection() as? HttpsURLConnection
            ?: throw IOException("Not HTTPS")
        connection.instanceFollowRedirects = false
        connection.useCaches = false
        connection.connectTimeout = connectTimeoutMs
        connection.readTimeout = readTimeoutMs
        connection.requestMethod = "GET"
        headers.forEach { (k, v) -> connection.setRequestProperty(k, v) }
        connection.connect()
        val code = connection.responseCode
        return object : HttpResponse {
            override val code: Int = code
            override val location: String? = connection.getHeaderField("Location")
            override val contentLength: Long = connection.contentLengthLong
            override val body: InputStream by lazy {
                if (code in 200..299) connection.inputStream else (connection.errorStream ?: InputStream.nullInputStream())
            }

            override fun close() {
                runCatching { connection.disconnect() }
            }
        }
    }
}
