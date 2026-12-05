package app.velvet.update

import java.io.Closeable
import java.net.URI
import java.util.Locale

/** Thrown for every request the policy refuses. Never contains personal data. */
class NetworkPolicyException(val code: String, message: String) : Exception(message)

/**
 * The single gate every application-originated network request must pass.
 *
 * - Disabled by default, and held in memory only: every process start is offline,
 *   including the first start after an update.
 * - Only HTTPS to an explicit host allowlist (and port allowlist) is permitted.
 * - Disabling cancels every request in flight.
 *
 * Android's INTERNET permission cannot be revoked at runtime; this class is how
 * Velvet keeps itself offline while that permission exists.
 */
class NetworkPolicy(
    allowedHosts: Set<String>,
    private val allowedPorts: Set<Int> = setOf(443),
) {
    private val hosts: Set<String> = allowedHosts.map { it.lowercase(Locale.ROOT) }.toSet()
    private val lock = Any()
    private val active = mutableSetOf<Closeable>()

    @Volatile var enabled: Boolean = false
        private set

    /** Increments whenever connectivity is turned off; in-flight work compares it. */
    @Volatile var generation: Long = 0
        private set

    fun enable() {
        synchronized(lock) { enabled = true }
    }

    /** Turns connectivity off and aborts every request in flight. Safe from any thread. */
    fun disable() {
        val toClose: List<Closeable>
        synchronized(lock) {
            enabled = false
            generation++
            toClose = active.toList()
            active.clear()
        }
        toClose.forEach { runCatching { it.close() } }
    }

    /** Validates a destination. Throws [NetworkPolicyException] if it is not allowed. */
    fun checkUrl(url: String): URI {
        val uri = try {
            URI(url)
        } catch (e: java.net.URISyntaxException) {
            throw NetworkPolicyException("invalid-url", "Malformed URL")
        }
        if (!uri.isAbsolute || uri.scheme?.lowercase(Locale.ROOT) != "https") {
            throw NetworkPolicyException("insecure-url", "Only HTTPS is allowed")
        }
        if (uri.rawUserInfo != null) throw NetworkPolicyException("invalid-url", "Credentials in URL")
        val host = uri.host?.lowercase(Locale.ROOT)
            ?: throw NetworkPolicyException("invalid-url", "Missing host")
        if (host !in hosts) throw NetworkPolicyException("host-not-allowed", "Destination not allowed")
        val port = if (uri.port == -1) 443 else uri.port
        if (port !in allowedPorts) throw NetworkPolicyException("port-not-allowed", "Port not allowed")
        return uri
    }

    /**
     * Registers an in-flight request. Fails if connectivity is off or was turned off
     * since [expectedGeneration] was read. The returned handle must be released.
     */
    fun register(request: Closeable, expectedGeneration: Long): Closeable {
        synchronized(lock) {
            if (!enabled || generation != expectedGeneration) {
                throw NetworkPolicyException("offline", "Internet access is off")
            }
            active += request
        }
        return Closeable { synchronized(lock) { active -= request } }
    }

    /** Throws if connectivity is off or was cycled since [expectedGeneration]. */
    fun ensureActive(expectedGeneration: Long) {
        if (!enabled || generation != expectedGeneration) {
            throw NetworkPolicyException("offline", "Internet access is off")
        }
    }

    val activeRequestCount: Int get() = synchronized(lock) { active.size }
}
