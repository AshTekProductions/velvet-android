# Implementation status, 2026-12-05 (v1.2.1+5 hotfix built and signed, NOT published; v1.2.0+4 is the published release)

## v1.2.1: Bluetooth activation hotfix (built, awaiting review; not published)
Reported on a physical phone: Bluetooth was off, the person allowed Velvet to turn it on in Android's prompt, and Velvet then repeatedly crashed or stopped.

- **Evidence status:** no logcat or stack trace from the affected phone has been captured yet, because no phone was connected to this machine. The emulator (API 34) does **not** produce a process crash on this path under any scenario tried. The causes below were established by code inspection and emulator reproduction. **Confirming the physical crash's stack trace is still outstanding.**
- **Reproduced defect 1: Velvet restarts under the prompt.** If the activity is recreated while the prompt is open (a configuration change Velvet did not declare, such as `navigation`, `touchscreen`, font weight or colour mode; a Bluetooth accessory connecting when Bluetooth comes on can change input configuration), the whole Flutter UI restarted at Home. To the person this looks exactly like Velvet stopping. Android's prompt result was then delivered to the new activity, whose bridge had no pending request, so the answer was dropped. Screenshot `docs/verification/v1.2.1/00_v1.2.0_ui_restarted_under_prompt.png`.
- **Defect 2: no wait for Bluetooth to be fully on.** 1.2.0 answered the prompt with `isEnabled()` the moment it closed. Many phones close the prompt while the radio is still `TURNING_ON`, so Velvet reported "Bluetooth off" after the person had allowed it.
- **Defect 3: not single-flight.** Each "Scan again" tap or repeated call started a new permission → prompt → scan sequence. A sequence still waiting on the prompt would start scanning even after the screen closed,. A second request while a prompt was open got "Bluetooth off" (`BUSY`) for the Bluetooth prompt and an uncaught `PlatformException` for the permission prompt.
- **Defect 4: unhandled race.** `BluetoothLeScanner.startScan` throws `IllegalStateException` if the adapter leaves `STATE_ON` between the check and the call. That exception was not handled, and an uncaught exception on the core thread kills the process. Separately, a scan cut off by Bluetooth going off kept reporting "scanning" until its 20 s timeout.
- **Fix:**
  - `platform/BluetoothActivation` is process-wide. It shows one prompt at a time, later requests join the open prompt, and it answers `true` only once Android broadcasts `STATE_ON`. Declining, cancelling, or the radio falling back off answers `false`. A radio that never reports is bounded at 10 s.
  - `platform/BluetoothPowerMonitor` is the single adapter-state receiver, registered once on the application context.
  - The scanner maps the `IllegalStateException` to `BLUETOOTH_OFF`, and ends and reports a scan when Bluetooth turns off.
  - `DeviceController` discovery is single-flight, and leaving the screen cancels any pending scan start.
  - The manifest declares the remaining declarable configuration changes, so the activity is no longer recreated by them.
  - A destroyed activity's bridge only releases the event sinks it installed itself.
- **Unchanged:** session safety core, Pineapples, limits, battery cutoff, the update interlock, `DeviceHub`'s own Bluetooth-off stop path (sessions still stop on `STATE_TURNING_OFF` and never resume by themselves), data schema and device registry.
- **Automated tests:**
  - Kotlin 145/145, including 14 new `BluetoothActivationTest` cases.
  - Dart 174 passed plus the opt-in tool skipped, including 10 new tests in `bluetooth_activation_test.dart`. 4 of those fail against the 1.2.0 controller.
  - `flutter analyze` is clean.
- **Emulator (API 34, signed 1.2.1 installed over 1.2.0):** each scenario below ended with no crash. Screenshots are in `docs/verification/v1.2.1/`.
  - Bluetooth off, then allowed: scanning starts once, only after it is on.
  - A configuration change while the prompt is open: no restart, and the same process.
  - Declined: a clear "Bluetooth is off" message and no re-prompt.
  - Home during the prompt with "Don't keep activities" on, then allowed: one prompt and one scan.
  - Rotation during the prompt.
  - Bluetooth switched off during a scan: "Bluetooth is off" shown at once.
  - Bluetooth toggled 5 times while scanning: no rescan by itself.
  - Restart with Bluetooth off: no prompt, and data kept.
- **Not verified:**
  - The physical phone's crash (stack trace still to be captured).
  - Bluetooth switched off during an active session on real hardware.
  - Android 11 / 12 devices.
  - Vendor prompts (Samsung, Xiaomi and others).
- **Release files:** `Releases/v1.2.1/`. The APK is SHA-256 6f5177b2…f768, 61,840,119 bytes, versionCode 5, signer 1b1024ca…d460, and the manifest signature verifies. Not uploaded, tagged or pushed.


## v1.2.0: expanded Lovense compatibility (see `BLUETOOTH.md`)
- **Why Edge was refused in 1.1.1:** it identifies as `P` (two motors), and 1.1.1 allowed single-motor models only.
- **Model registry:** `LovenseModels`, built from Buttplug.io commit 7f0c06e. Identification is by exact DeviceType identifier only, with firmware gating for Flexer.
- **Command schemes:** single, dual (per motor) and Flexer `Mply`.
- **Multi-part pipeline:** a stop is reported **acknowledged** only when every motor acknowledges; otherwise **command sent** or **unconfirmed**. Before identification nothing is ever sent.
- **Newly controllable** (protocol implemented, physical testing outstanding): Edge (and Edge 2, believed same identifier), Dolce, Lush Anal, Ridge (vibration only), Flexer FW3+.
- **Already supported:** Lush (Lush 2), Hush (Hush 2), Ferri.
- **Under investigation:** Glint and Lush Mini (no identifier found), plus several unrequested models. Machines and pump models remain unsupported by design.
- **Supported devices page:** rendered from the native registry with the four statuses. It says plainly that no model is hardware-validated.
- **Pairing:** refusal reasons appear on the refused device's own row and always state that nothing was sent; unknown identifiers are shown.
- **Data:** no schema change, so profiles, preferences, history and settings are untouched.
- **Automated tests:** 131/131 Kotlin and 164/164 Dart, plus the opt-in tool. New tests cover registry matching (exact identifiers, firmware gating, unknown and ambiguous IDs, no-validation-claim guard), two-motor and Flexer stops (partial acknowledgement, link loss between motors, stale levels after a stop, nothing sent before identification), the Supported devices page and per-device pairing messages.
- **Not verified:** everything on hardware. Edge 2, Hush 2 and Lush 2 identifiers are unconfirmed; Glint and Lush Mini identifiers are unknown.

### Published release (2026-12-05)
- https://github.com/AshTekProductions/velvet-android/releases/tag/v1.2.0. It is the official latest release, not a draft or pre-release, tagged on commit 73387cb. The existing signed build was published unchanged. v1.1.1 is retained.
- Assets: APK (SHA-256 6a8b965a…c115, 61,840,119 bytes, versionCode 4), `velvet-release.json`, `.sig`, `SHA256SUMS.txt` and `RELEASE_NOTES.txt`.
- The downloaded copies, fetched anonymously, verify: checksum, manifest signature against the embedded public key (a tampered copy is rejected), and APK signer 1b1024ca…d460. GitHub's own asset digest matches.
- `api.github.com/.../releases/latest` returns `v1.2.0`.
- **Emulator, production update path:**
  1. The published 1.1.1 APK (byte-identical) was installed fresh.
  2. Consent was given, and the app checked real GitHub. It found "Velvet 1.2.0", 59.0 MB, with its signed notes.
  3. It downloaded and verified the APK, then returned to offline by itself.
  4. Android's install permission was granted, and Android's "update this app?" dialog was confirmed.
  5. Result: 1.2.0 (versionCode 4) installed in place, and the one-time 1.2.0 "What's new" screen appeared. Screenshots are in `docs/verification/v1.2.0/update-e2e/`.
- When the install permission is granted, Android restarts Velvet, which comes back offline. The user then re-enables access and checks again. This is expected.
- Every device compatibility status still reads "physical testing outstanding".

# Implementation status, 2026-12-05 (v1.1.1+3)

## v1.1.1: optional updater and landscape layouts

### Integrated updater (see `UPDATES.md`)
- **Network gate:** one native `NetworkPolicy`. It is off by default and on every start, allows HTTPS to the GitHub release hosts only, validates every redirect, cancels requests in flight, and applies timeouts and size limits.
- **Consent:** explicit, with the exact wording from the spec.
- **Automatic return to offline:** after finding no update, after a download, on cancel, on failure, before installer handover, when the activity closes, and on restart.
- **Verification:** a signed manifest (ECDSA P-256, key embedded at build time), checksum, exact size, the APK signer equal to Velvet's certificate, package identity, minSdk and a strictly newer versionCode.
- **Installation:** Android `PackageInstaller` with its own confirmation. Temporary files are removed on success, on failure and at every start.
- **Session interlock:** enforced atomically in the native core (`UpdateInterlock`), with no update during a session and no session during an update. An unconfirmed stop needs manual switch-off confirmation.
- **Isolation:** the updater can't reach storage, profiles, learning or Bluetooth, and its bridge calls carry only booleans.
- **Build checks:** `Build_APK.bat` now checks an explicit permission allowlist instead of failing on INTERNET; ACCESS_NETWORK_STATE and anything else still fail. It also requires the exact release certificate, rejects staging endpoints, enforces an increasing versionCode, and generates, signs and verifies the manifest.
- **New manifest signing key:** created outside the repo. The APK signing key was not touched.
- **Update source:** `AshTekProductions/velvet-android`. **Nothing has been published.**

### Landscape and responsive layouts
- **Root cause of the half-width landscape layout:** `GothicFrame`'s loose `Stack` let scrollable content shrink-wrap to its widest child. It now expands.
- **Navigation:** a side rail in landscape, respecting cutouts. A `GlobalKey` keeps every tab's state across rotation.
- **Dedicated landscape layouts:**
  - Home: details left, sigil right.
  - Active session: two columns, with Pineapples pinned and never in a scroll view.
  - Onboarding and app lock.
  - Session details: graph beside the info.
  - Page footers scroll on short screens.
- **Scaling and width:** ornaments, crest, chains and roses scale from the shortest side. Reading width is capped on tablets.
- **Pineapples label:** stays on one line at large text sizes instead of wrapping.
- **Rotation:** the activity already handles orientation changes itself (no restart), and the session core is a process singleton.

### Results
- **Automated:** 112/112 Kotlin and 156/156 Dart tests pass (plus one opt-in tool, skipped). The analyzer reports no issues.
- **Regression tests:**
  - `test/responsive_layout_test.dart` measures clipping, overlap, centring, inset handling and Pineapples visibility for 7 device configurations, both orientations, 2x text and rotation. It caught two real bugs, which are fixed.
  - `test/updates_test.dart` and the Kotlin `update/*Test.kt` cover the updater.
- **Emulator (Android 14, Pixel 5 profile), end to end:**
  1. A clean v1.1.0 install, with test data restored from a real encrypted backup (a profile, preferences, limits of 20 min and 45%, three history sessions).
  2. The staging updater build installed over it.
  3. Consent shown; offline before it, with zero server requests.
  4. The check verified the signed manifest and the download showed progress. Android's install permission was granted, and Android's own "update this app?" dialog was confirmed.
  5. Result: the real signed 1.1.1 (versionCode 3) installed in place, with all test data preserved, offline after restart, and `no_backup/updates` empty.
  - The server log shows only fixed headers and no query strings. Screenshots are in `docs/verification/v1.1.1/`.
  - The test found and fixed one bug: the status didn't refresh when returning from Android's settings.
- **Screens captured in portrait and landscape:** 16 screens each.
- **Not captured in screenshots:** the active session, stopped, onboarding and app-lock screens need a connected device or a fresh install. They are covered by the geometry tests only.

### Published release (2026-12-05)
- https://github.com/AshTekProductions/velvet-android/releases/tag/v1.1.1. It is the official latest release, not a draft or pre-release, tagged on commit d9c71bc.
- Assets: APK (SHA-256 f14dfb6f…77de, 61,758,195 bytes), `velvet-release.json`, `.sig`, `SHA256SUMS.txt` and `RELEASE_NOTES.txt`.
- All assets download anonymously, through redirects to release-assets.githubusercontent.com, which is on the allowlist. The downloaded copies verify: checksum, manifest signature, and APK signer 1b1024ca…d460.
- The production APK contains the real GitHub repository and no staging host or certificate.
- Emulator: the published APK (byte-identical) checked real GitHub. It verified the signed manifest, reported up to date, and returned to offline.
- The git history contains no keys, credential values, APKs or backups.

### Not verified
- On a physical phone: updater, landscape and Bluetooth.
- The staging build uses versionCode 2, so on the emulator the 1.1.1 "What's new" screen appeared at the staging step rather than after the final update.

# Implementation status, 2026-12-05 (v1.1.0+2)

## v1.1.0: fix for the blank Home screen on physical hardware

- **Root cause:** each navigation bar item used a max-sized `Column`. Scaffold gives `bottomNavigationBar` loose constraints up to the full screen height, so the bar expanded to about 827 of 851 logical pixels, and every tab body got zero height. Low battery played no part: the 15% rule only blocks session start.
- **Fixed:** the Column is now min-sized. Regression tests in `test/app_shell_layout_test.dart` measure real geometry at Pixel 5 size with 11% battery, at 1x and 2x text, and fail on the old code.
- **Also fixed:**
  - `VelvetPage` titles hugged the left edge and collided with the crest. They are now centred, and a test checks this.
  - The Home wordmark sat under the chains.
  - Preference tiles had uneven heights, and detail text used the wrong font.
  - The onboarding caption overlapped the corner ornaments.
- **Hardening:**
  - A startup failure that isn't a database error now shows recovery (Try again and Pineapples, with no option to delete data) instead of an endless spinner.
  - In release builds, a widget that fails to build shows a short message instead of a grey box.
- **One-time "What's new" screen:** shown after an update, never on a fresh install, and never over an active session.
- **Runtime evidence (Android 14 emulator, Pixel 5 profile, battery set to 11% and unplugged):** the bug reproduced on v1.0.0. The signed v1.1.0 APK installed over it as an update and kept its data. The changelog showed once, all four tabs rendered, and a relaunch skipped the changelog. Screenshots are in `docs/verification/v1.1.0/`.
- **Emulator caveat:** SwiftShader software GPU emulation crashed the *emulator process* (exit 5) when Home rendered. With `-gpu host` it ran without problems. This has not been seen on hardware, but it is worth watching on low-end GPUs.
- **Results: 93/93 Dart tests and all Kotlin tests pass; the analyzer reports no issues.** Bluetooth and hardware behaviour remain unverified, as below.

# Implementation status, 2026-11-28 (v1.0.0+1)

## Completed and tested (automated)

- **Native session core:** state machine, session tokens, 60-minute hard limit, shorter user limits, daily allowance, 15% battery cutoff and start refusal, emergency-stop priority, idempotent stops, stop guard, connection-loss handling, no resumption, real activity recording. Covered by Kotlin tests.
- **Lovense adapter:** identification-gated control, coalesced output, stop preemption with retry, acknowledgement tracking that errs towards under-confirming, bounded queues and timeouts. The protocol and pipeline are unit-tested; the GATT layer compiles but has had no hardware testing.
- **Foreground service (`connectedDevice`):** bounded wake lock, chronometer notification, a discreet public version for the lock screen, a Stop action that works without the UI, aftercare and check-in notifications, and crash-interruption reporting. Compiles. Lifecycle testing on a device is still to do.
- **UI:** onboarding, pairing, home, active session (full and minimal), stopped, feedback, archive, details, preferences, settings, devices, profiles, safety limits, check-ins, appearance, privacy, backup and restore, data management, about and licences, app lock, and unreadable-data recovery.
- **Profiles:** create, rename, duplicate, delete, emblem and colour, stricter boundaries, per-profile learning (inspect and reset), copying preferences, and safe switching (stops any session first, then asks for explicit confirmation).
- **Storage:** encrypted SQLite3MultipleCiphers with a Keystore-protected key, migrations v1→v2, transactional writes, bounded tables.
- **Backup:** PBKDF2 + AES-GCM envelope, per-section and per-profile selection, strict validation, transactional restore that never loosens limits.
- **Wipe All Data** and **Uninstall** flows.
- **Privacy:** no INTERNET permission, verified on the release APK by `Build_APK.bat`. Backup and device-transfer exclusions, recents hiding, optional screenshot blocking.
- **Builds:** signed, reproducible release APK; Windows scripts; this documentation.

**Automated results at release: 74 of 74 Kotlin tests and 84 of 84 Dart tests pass, and the analyzer reports no issues.**

## Not verified: physical hardware needed

No supported device and no physical Android phone were available during this milestone. **None** of the following has been tested:

- BLE discovery, connection reliability, identification, command delivery, stop and acknowledgement behaviour, battery reporting
- Behaviour on connection loss, device-side timeouts (believed to be absent), Bluetooth being turned off mid-session
- Screen locked or off, switching to another app, incoming calls, Android killing the process, force-stop, phone restart
- Low-battery cutoff on a real battery, the notification Stop action, the biometric lock prompt
- Rendering on a Pixel 5 (60 fps target), startup time, memory, CPU, background battery drain, emergency-stop latency

Until these are done, every device integration has `safetyValidated = false`, and the app says so.

## Known limitations

- Velvet cannot confirm physical stopping, or deliver a stop after a process death, force-stop or link loss. The user is warned in each case.
- The release APK is universal (arm, arm64 and x86_64) at 58.7 MB. `flutter build apk --split-per-abi` would give about 20 MB per ABI if size matters.
- On Android 11 and 12, "Hide in recent apps" also blocks screenshots, because there is no separate API before Android 13.
- Flutter's package licence page uses default Material styling.

## Deviations from the specification

| Specification | Decision | Reason |
|---|---|---|
| Optional password for backups | Backups are always encrypted (minimum 8 characters) | The session history is sensitive, and one strong option is simpler and safer. |
| Buttplug.io as a library | Its device config is reused as data; the protocol is implemented natively | See BLUETOOTH.md: a Rust, JNI and FFI stack is disproportionate for one protocol. |
| Lovense support | 1.0–1.1.1: single-motor only. 1.2.0: adds two-motor (Edge, Dolce), Ridge (vibration only) and Flexer FW3+ (finger motion held at 0) | Commands follow Buttplug's implementation; every motor must acknowledge for a stop to count as acknowledged. Rotation, pumps and motorised hardware are still never commanded. |
| Session controls | Added −/+ intensity steps, which stay within the cap | The approved mockup had no direct intensity control. |
| Mid-session limit changes | Shortening applies immediately; lengthening waits for the next session | Prevents extending a running session. |
| Deleting an archive entry | Keeps its learning data and explains this; learning is reset separately | Spec asked only for an explanation, not a specific behaviour. |

## Next steps

1. Hardware test plan (see BLUETOOTH.md) on a Pixel 5 running Android 14 with a supported Lovense model.
2. Profiling and battery measurements, recorded in DEVELOPMENT.md.
3. Run the on-device integration tests.
