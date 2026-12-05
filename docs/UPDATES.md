# Optional connectivity and the integrated updater

**Privacy by design. Connectivity by choice.**

Velvet is a complete offline app. Internet access exists only so that people who choose to can fetch official updates from GitHub, without a computer, USB or Google Play.

## The offline guarantee, and its honest limit

- Android grants an app's `INTERNET` permission at install time and offers no ordinary setting to revoke it per app. From 1.1.1 Velvet declares it, and Android lists it in App info.
- Velvet enforces offline mode itself. Every application-originated request goes through one native gate, `update/NetworkPolicy.kt`, which:
  - is **off by default** and held in memory only, so every process start is offline, including existing installations and the first start after an update;
  - permits only HTTPS to an exact host allowlist on port 443: `api.github.com`, `github.com`, `objects.githubusercontent.com` and `release-assets.githubusercontent.com`;
  - checks every redirect hop again;
  - refuses `http`, other hosts, other ports and URLs with embedded credentials;
  - cancels requests in flight when switched off.
- No Dart code can open a connection. A test fails the build if `HttpClient`, `package:http`, sockets or analytics/crash libraries appear. Flutter, the plugins and the Bluetooth stack do not use the network.
- Velvet never contacts anything to "test" connectivity, and it does not request `ACCESS_NETWORK_STATE`.

## When connectivity turns itself off

Turning internet access on requires the person to confirm this dialog: "Velvet works entirely offline. Enabling internet access allows Velvet to retrieve official software updates from GitHub. Your personal profiles, preferences, connected devices and session history are never uploaded." The options are **Enable update access** and **Stay offline**. Velvet never asks on its own.

Connectivity switches off automatically:
- after a check that finds no update, or finds an update incompatible with this phone;
- after a download completes (installing needs no network);
- on Cancel, on any failure, or when **Return to offline mode** is chosen;
- before handing over to Android's installer;
- when Velvet's activity is destroyed;
- whenever the process restarts, because the enabled state is never stored.

## What GitHub sees

GitHub sees an ordinary HTTPS request: the IP address, TLS details and the fixed headers `Accept` and `User-Agent: Velvet-Updater`. There are no cookies, tokens, identifiers or query parameters. Velvet says plainly that this is **not anonymous**.

Nothing personal is reachable from the updater:
- **Native side:** it sees only `UpdateGate` (is a session busy, is a stop unconfirmed, block or unblock session start).
- **Dart side:** `UpdateController` depends only on `UpdateBridge`, whose calls carry at most one boolean.
- Tests check both the imports and the arguments.

## Release verification

Every official GitHub release carries these assets:

| Asset | Purpose |
|---|---|
| `Velvet_vX.Y.Z.apk` | The APK, signed with Velvet's release key |
| `velvet-release.json` | Manifest: package, versionName, versionCode, minSdk, APK name, size and SHA-256, signing certificate SHA-256, release notes |
| `velvet-release.json.sig` | Detached ECDSA P-256 / SHA-256 signature over the exact manifest bytes |
| `SHA256SUMS.txt`, `RELEASE_NOTES.txt` | For people verifying by hand |

Before anything is installed, Velvet checks:
1. The manifest signature against the public key embedded at build time (`android/update-manifest-public-key.txt`). A checksum downloaded next to an APK is **not** treated as proof of authenticity: an attacker could publish both, but cannot sign the manifest.
2. The manifest matches this app: package `app.velvet`, a versionCode **higher** than the installed one (no downgrades or reinstalls), and `minSdk` no higher than this phone's Android.
3. The manifest's signing certificate equals the embedded trusted certificate (`velvet.signing.certSha256`), which also equals the running app's own certificate.
4. After download, the exact size, the SHA-256, and what Android reads from the file itself: package name, versionCode, minSdk and the signer. There must be exactly one signer, Velvet's.
5. All checks run again immediately before handover to Android.

Installation uses Android's `PackageInstaller` with `USER_ACTION_REQUIRED`, so Android always shows its own confirmation. The first time, Android asks the person to allow Velvet to install updates. Updating keeps the package name and signing key, so all data survives: the encrypted database, Keystore keys, profiles, learning, history, limits and settings. No database migration is needed for 1.1.1.

**1.3.0 upgrades the private database from schema v2 to v3** on first start. The migration only adds two nullable columns (`sessions.channels_json` for per-motor history, `feedback_events.motor_count` for learning) inside one transaction with the version bump, so an interrupted upgrade leaves v2 intact and every existing row keeps its meaning. After the upgrade, an older Velvet cannot open the database (Android also refuses to install an older version over a newer one). **Before updating, create an encrypted backup** in Settings › Backup & restore › Export Backup; backups from 1.3.0 also restore in earlier versions, without the per-motor data.

## Safety interlock

- A software update can't begin while a session is active or stopping. While an update is downloading, ready or installing, the native core refuses to start sessions (`StartRefusal.UPDATE_IN_PROGRESS`). Both checks happen atomically under one lock (`core/UpdateInterlock.kt`).
- If the last device stop was never acknowledged, or a session was cut off by process death, the person must confirm they switched the device off by hand before downloading.
- The updater never sends Bluetooth commands, never touches timers or limits, and never resumes or starts anything. Pineapples and every other stop path are unchanged.

## Downloads

- Downloads go to app-private `noBackupFilesDir/updates`, with no storage permissions.
- Velvet checks free space first (size plus a 50 MB reserve) and caps downloads at 200 MB.
- Duplicate downloads are refused.
- Interrupted, oversized, short or corrupted downloads are deleted with a plain message.
- Leftovers are removed at every process start, including the first start of the updated app.

## Configuring the repository

`android/gradle.properties`:

```properties
velvet.updates.repository=OWNER/velvet-android
velvet.signing.certSha256=1b1024ca779cde1ae87dddcf1b94f1aa44e43cca217333b4106f42c57396d460
```

If the repository is empty, Velvet shows "Updates are not set up" rather than guessing.

## Preparing a release

1. Increase `version: X.Y.Z+N` in `pubspec.yaml`. `N` must be higher than in every previous release.
2. Add `release-notes/X.Y.Z.txt` (at most 4,000 characters; it is signed into the manifest) and a `ChangelogEntry` in `lib/app/changelog.dart`.
3. Run `Build_APK.bat`. It:
   - runs all Dart and Kotlin tests;
   - builds and verifies the APK;
   - requires the exact release certificate and rejects any permission not in `tools/release/allowed-permissions.txt`;
   - checks that no staging endpoint is present;
   - checks that the versionCode increased;
   - generates and signs the manifest, then verifies it against the embedded public key;
   - writes everything to `Releases\vX.Y.Z\`.
4. Publishing, only when you decide: create a GitHub release tagged `vX.Y.Z`, not a pre-release, and upload every file from `Releases\vX.Y.Z\`. For example: `gh release create vX.Y.Z Releases\vX.Y.Z\* --title "Velvet X.Y.Z" --notes-file release-notes\X.Y.Z.txt`.

## Keys (outside the repository, never regenerate)

| Key | Location | Used for |
|---|---|---|
| APK signing key | `%USERPROFILE%\.velvet-signing\velvet-release.jks` and `key.properties` | Signing the APK. Android only accepts updates signed with it. |
| Manifest signing key (ECDSA P-256) | `%USERPROFILE%\.velvet-signing\velvet-update-manifest.p12` and `update-manifest.properties` | Signing `velvet-release.json` |

**Back up both.** If the manifest key is lost, installed copies can no longer verify new releases through the updater, though sideloading still works. Rotating it requires shipping a build with the new public key first.

## Testing tiers

| Tier | What | Status |
|---|---|---|
| Automated: Kotlin | Policy, redirects, cancellation, manifest signatures, tampering, wrong signer or package, downgrade, size and checksum, interrupted download, storage, coordinator state machine, auto-offline, session interlock | Runs in `Test.bat` |
| Automated: Dart | Consent wording, offline default, unconfigured repository, session block, unconfirmed-stop confirmation, privacy of bridge calls, no Dart networking | Runs in `Test.bat` |
| Emulator, end to end | A `staging` build (release-signed, local HTTPS server standing in for GitHub via `tools/dev/StagingReleaseServer.java`) updates itself to the real signed release, keeping restored test data | See `docs/STATUS.md` |
| Physical phone against real GitHub | Not yet done | Outstanding |
