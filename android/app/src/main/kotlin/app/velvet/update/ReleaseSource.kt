package app.velvet.update

import org.json.JSONException
import org.json.JSONObject

/**
 * Where releases come from. Configured centrally at build time
 * (android/gradle.properties: velvet.updates.repository=owner/name).
 */
data class UpdateEndpoint(
    val owner: String,
    val repo: String,
    /** API root, e.g. https://api.github.com */
    val apiBase: String,
    val allowedHosts: Set<String>,
    val allowedPorts: Set<Int> = setOf(443),
) {
    val isConfigured: Boolean get() = OWNER_OR_REPO.matches(owner) && OWNER_OR_REPO.matches(repo)

    val latestReleaseUrl: String get() = "$apiBase/repos/$owner/$repo/releases/latest"

    companion object {
        private val OWNER_OR_REPO = Regex("^[A-Za-z0-9](?:[A-Za-z0-9._-]{0,98}[A-Za-z0-9])?$")

        /**
         * Official GitHub release endpoints. Asset downloads redirect from github.com
         * to GitHub's release-asset storage hosts; nothing else is reachable.
         */
        val GITHUB_HOSTS: Set<String> = setOf(
            "api.github.com",
            "github.com",
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com",
        )

        fun github(repository: String): UpdateEndpoint {
            val parts = repository.trim().split('/')
            val (owner, repo) = if (parts.size == 2) parts[0] to parts[1] else "" to ""
            return UpdateEndpoint(owner, repo, "https://api.github.com", GITHUB_HOSTS)
        }
    }
}

/** Asset locations from the latest stable release. Not trusted until verified. */
data class ReleaseAssets(
    val tag: String,
    val manifestUrl: String,
    val signatureUrl: String,
    /** Asset name to download URL and published size. */
    val apks: Map<String, Pair<String, Long>>,
)

object GithubReleaseParser {
    const val MAX_RELEASE_JSON_BYTES = 1024 * 1024

    fun parse(bytes: ByteArray, policy: NetworkPolicy): ReleaseAssets {
        fun invalid(): Nothing = throw UpdateException("release-invalid", "The release information is malformed")
        try {
            val root = JSONObject(String(bytes, Charsets.UTF_8))
            // /releases/latest already excludes drafts and pre-releases; check anyway.
            if (root.optBoolean("draft", false) || root.optBoolean("prerelease", false)) {
                throw UpdateException("no-stable-release", "No stable release is available")
            }
            val assets = root.getJSONArray("assets")
            var manifest: String? = null
            var signature: String? = null
            val apks = mutableMapOf<String, Pair<String, Long>>()
            for (i in 0 until minOf(assets.length(), 50)) {
                val asset = assets.getJSONObject(i)
                val name = asset.getString("name")
                val url = asset.getString("browser_download_url")
                // Reject asset links that point anywhere unexpected.
                policy.checkUrl(url)
                when {
                    name == ReleaseManifest.MANIFEST_ASSET -> manifest = url
                    name == ReleaseManifest.SIGNATURE_ASSET -> signature = url
                    name.endsWith(".apk") -> apks[name] = url to asset.optLong("size", -1)
                }
            }
            if (manifest == null || signature == null) {
                throw UpdateException("unsigned-release", "The latest release is not a signed Velvet release")
            }
            return ReleaseAssets(root.optString("tag_name", ""), manifest, signature, apks)
        } catch (e: JSONException) {
            invalid()
        }
    }
}
