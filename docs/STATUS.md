# Implementation status, 2026-12-07 (v1.7.0+13, controlled-validation beta)

## v1.7.0: Follow Music on the Edge 2 (beta)

The user ran checks A-D of `PHYSICAL_VALIDATION.md` on a physical Edge 2 with 1.6.0 and reported all four passed (2026-12-07). The Edge model ("P") is now `HARDWARE_VALIDATED`, which unlocks Follow Music for it only. Every other model stays locked. Music timing on the device is not yet physically verified (checks E-H), so the UI labels it beta. Diagnostics reports for A-D were not received by the developer; the result rests on the user's observations.

### Per-model gate (built before the checks)

The global `MUSIC_ON_PHYSICAL_DEVICES` switch is replaced by a per-model rule: music may drive a physical device only if its model is `HARDWARE_VALIDATED`. (At the time, no model was.) Now Playing states the lock plainly and offers "Follow music" where allowed. `FollowMusicPhysicalPathTest` drives Follow Music through the real Lovense pipeline and a simulated Edge 2 (test-only validated copy): about 15 commands per second, no faults over 60 s, pause gives 0 on both motors, Pineapples stops both within 60 ms (virtual time), disabled motor never moves. Not physical evidence. Unlock checks: `PHYSICAL_VALIDATION.md` section 0.

## v1.6.0: corrective milestone

**Physical validation: none.** `safetyValidated` stays `false`. Checklist: `PHYSICAL_VALIDATION.md`.

| Defect | Root cause | Fix | Evidence |
|---|---|---|---|
| Edge 2 kept vibrating briefly after Pineapples (reported on hardware) | Software path was already front-of-queue and token-gated. Likely transport causes: no connection-priority request (slow default BLE interval) and write-without-response motor commands, which Android reports done when queued, so several could sit ahead of the stop. | `requestConnectionPriority(HIGH)` during sessions (BALANCED after); motor levels use write-with-response when the device supports it so at most one is outstanding; stops keep the fastest write. | Kotlin `EmergencyStopTest`: both motor stops transmitted within 200 ms (virtual time). **Not physically verified.** |
| No way to tell app, Bluetooth and device delay apart | — | Stop lifecycle timeline in ms from the touch: touch→native, invalidation, per-motor transmitted/answered, result. | `EmergencyStopTest` lifecycle test |
| Pineapples missing on the profile switcher during a session | — | Added. | Widget tests |
| Resonance confusing | Analysis panels and sources mixed into the player | Songs/Albums/Artists/Playlists (Favourites, Recently played), search, import sheet; simpler Now Playing; analysis moved to Developer diagnostics; mini-player on every tab. | `resonance_ui_test`, layout tests |
| Follow Music sampled only every 250 ms | Session tick shared with patterns; hits last ~300 ms | Music sessions tick every 100 ms. | `FollowMusicPathTest`: analyser → hub → follower → runtime → simulated device; follows the beat, 0 when paused, no stale analysis after seek or track change |
| Active preferences not visible before starting | — | Home status summary lists the preferences the next session uses. | `repair_milestone_test` |


## v1.5.1: Echo consent wording

Echo's explanation now warns that associations with a voice can last after Echo is turned off, recordings are deleted or Velvet is uninstalled. This was an agreed Echo requirement that 1.5.0 missed. The explanation can be reread from Echo settings. Tested: `test/echo_test.dart`. Everything below for 1.5.0 still applies.

## v1.5.0: repair, integration and usability milestone

**Physical validation: none.** All results below are automated, simulated-device or emulator results. `safetyValidated` stays `false` for every model. The physical checklist is in `PHYSICAL_VALIDATION.md`.

### Defects, root causes and fixes

| Defect | Root cause | Fix | Evidence | Done? |
|---|---|---|---|---|
| Emergency stop unreliable on two motors (release blocker) | The stop for motor 2 waited behind motor 1's reply, and a lost first stop was not retried in time. A press after the session ended did nothing. | Token revoked first; queued output dropped; two-pass stop (deliver to every motor back to back, then confirm); write retries with back-off; standalone stop after a session; no start while a stop is pending; Echo stopped by emergency listener. | `EmergencyStopTest` (12), `MultiActuatorSessionTest`; emulator with simulated device: one press ended the session, stop ACKNOWLEDGED (simulated), voice track gone within 0.3 s | Automated + simulated only. **Not physically verified** |
| Honest stop reporting | — (kept) | Stopped screen states the reason and whether the device answered; adds "(simulated device: nothing physical)"; warns to switch off by hand when unconfirmed. | `repair_milestone_test` ("never claims the device is physically stopped") | Yes (automated) |
| Sessions repetitive / preferences had little effect | The starting level was applied as an absolute level, then clipped flat by the cap. The cycle shape repeated identically. Textures were too similar. | Start level is a share of the limit, scaled inside each channel cap; per-cycle variation of length and depth; retuned textures and transitions. | `PatternExecutionTest` (10 tests: distinct textures, opposite flows, build speeds, seeds, not pinned flat) | Automated + simulated |
| Preferences not clearly applied | No indication of when changes take effect; motor settings and pattern settings behave differently. | Preferences screen and diagnostics state "next session" (pattern) vs "as soon as saved" (motors). Coverage matrix in `PREFERENCES.md`. | `every session preference reaches the engine request` | Yes (automated) |
| Edge 2 dual-motor state | There was no way to see, per motor, whether a command was requested, sent, written or answered. | Diagnostics count every command by stage (to radio, written, answered, no reply, failed, dropped); per-motor requested vs actual output graph. | `MultiActuatorSessionTest`, diagnostics tests | Automated + simulated. **Not physically verified** |
| Music sync could be misread as physical | — | Follow-music exists only for the simulated device (`MUSIC_ON_PHYSICAL_DEVICES = false`, enforced natively); labelled everywhere; music never starts a session. | Kotlin + Dart tests; emulator (paused music → 0%) | Yes (simulated only by design) |
| Simulated session stopped by Android | Android 14 refuses a `connectedDevice` foreground service without `BLUETOOTH_CONNECT`. | Simulated sessions continue while Velvet is open and record why; real devices still stop with `SERVICE_UNAVAILABLE`. | Emulator | Emulator only |
| Voice picker covered Pineapples; only the small ▶ played | Modal sheet over the session screen | Sheet carries its own Pineapples during a session; tapping a row plays and closes the sheet. | `echo_test` widget test; emulator | Yes |
| Status unclear on Home | — | Status summary: device (real or simulated), profile, music, voice, restrictions; icon + text. | `repair_milestone_test`, layout tests | Yes |
| Accessibility: buttons merged with nearby text | `VelvetButton` semantics not a container | `Semantics(container: true)` | Emulator UI dump | Yes |

### New: Echo (see `ECHO.md`)

Import, library, rename, delete, preview, trim; master, maximum, per-recording volume, mute, normalise, limiter, fades; per profile with consent; in encrypted backups; independent of Resonance and sessions; preview at 10%; headphones-only by default; stops on disconnect, calls and Pineapples (no fade). Schema v5 adds two tables; no existing table changed. No new permissions.

### New: diagnostics centre

Engine and pattern state, requested vs actual output graph per motor, commands by stage, stop lifecycle, transitions, errors, music signal path, Echo state, effective preferences and limits, and a redacted Copy/Save export. Simulated two-motor device (never transmits) connectable from diagnostics.

### Tests

- **Automated:** 329 Dart tests pass (1 tool test skipped); 307 Kotlin unit tests pass; analyzer and formatting clean.
- **Emulator (Android 14, release-signed APK):**
  - Upgrading 1.4.0 → 1.5.0 kept profiles, music library and resume state. "What's new" showed once.
  - Simulated device: sessions ran with varied, independent motor levels.
  - Pineapples: one press ended the session, and pressing again on the stopped screen re-sent the stop.
  - Echo: import accepted good files and refused bad ones; playback was refused without headphones; voice playback and its Pineapples stop both worked.
  - Follow music was at 0% while the music was paused.
- **Physical:** none.

### Not verified

Physical stopping on any device; Edge 2 motor independence and placement; command acknowledgement behaviour on real firmware; Echo with real headphones and calls; TalkBack on a phone; battery and performance on a Pixel 5.

### Open question

Whether to enable *Follow music* for physical devices in a later validation build. It stays off until physical stop validation passes.

# Implementation status, 2026-12-06 (v1.4.0+9 Resonance beta)

## v1.4.0: Resonance, local music with analysis (see `RESONANCE.md`)

- **Feature:** a local SAF music library with the following:
  - Media3 playback: background, notification, lock screen and headset controls, audio focus, pause on unplug.
  - Real-time analysis: onsets, kick/snare/cymbal-like hits, bass/mid/treble, dynamics and tempo.
  - Four visualiser styles.
  - Silent Resonance: player volume 0, analysis and position continue, and the system volume is never touched.
  - Playlists, favourites, recently played, queue editing, a six-band EQ, and an optional tab.
- **Data:**
  - Database schema v4 adds four music tables and changes no existing table. The v3 → v4 migration is tested with existing data.
  - Music is excluded from backups; Wipe All Data and *Remove music library* remove it and release SAF grants.
- **Permissions:** only `FOREGROUND_SERVICE_MEDIA_PLAYBACK` is new. No storage, microphone or network additions.
- **Safety:**
  - No core references from Resonance.
  - Music never starts, resumes or stops a session.
  - Session music controls sit in the scrollable details, never near Pineapples (tested).
  - `safetyValidated` is unchanged (false).
- **Tests:** 273 Dart tests (1 tool test skipped) and 269 Kotlin tests pass, including the analyser accuracy fixtures and end-to-end analyser → hub → visual-reader timing. Format and analyzer are clean.
- **Emulator:** the release-signed build was verified on an Android 14 emulator; see `RESONANCE.md` › Verified on the emulator. Two bugs found there are fixed:
  - Shared event streams: the visualiser froze when a second listener left.
  - The queue was lost after reopening Velvet.
- **Not verified:** Pixel 5 performance and battery, Bluetooth headsets, wired unplugging, TalkBack, and real-world music accuracy.
- **Next:** Velvet Echo (custom voice cues, including the voice volume mixer requirements), planned as 1.5.0.

# Implementation status, 2026-12-05 (v1.3.0+6 built and signed, NOT published; v1.2.0+4 is the published release; the 1.2.1 hotfix is merged into 1.3.0)

## v1.3.0: multi-actuator management, session engine upgrade, Bluetooth activation fixes (built, awaiting review; not published)

**Branches (local only, nothing pushed):**
- `hotfix/1.2.1` was merged into `main` (merge commit). Its signed build in `Releases/v1.2.1/` is preserved but superseded: 1.3.0 contains every hotfix change.
- `milestone/multi-actuator` was rebased onto that `main` with no conflicts (only `VelvetCore.kt` and `PlatformBridge.kt` overlapped; both sides' changes are kept). It was then completed and merged into `main`.
- The pre-rebase milestone commit is kept as `backup/milestone-pre-rebase`.

**Multi-actuator manager** (see `BLUETOOTH.md` › Multi-actuator management):
- **Channels:** a device describes each independently addressable output as an `ActuatorChannel`, derived from the verified command scheme in `LovenseModels` (one for single-motor models; two for Edge `P`, Dolce `J` and Flexer `EI`). Physical placement is left unverified.
- **Independent motors:** `ChannelChoreography` gives every motor its own level with overlapping flow cycles; two-motor devices are never reduced to one mirrored level. Single-motor devices keep exactly the 1.2.x commands.
- **Per-motor limits:** Preferences › Motors (per profile, per model). Each motor's cap is the overall cap × its share and can never exceed the overall cap. Learning never changes these settings.
- **Transitions:** `TransitionShaper` provides Instant, Gentle, Smooth (default) or Flowing, at a bounded rate per motor. Caps are applied before and after smoothing. Stops never pass through it.
- **Traffic:** only changed frames reach the adapter, and only changed motors are written. Superseded frames are dropped, never sent late.
- **Archive (new in this completion):** each multi-motor session records one trace per motor (label, peak, average, samples), aligned with the overall graph (strongest motor). They are stored in `sessions.channels_json` (database v3), included in backups (optional `channels` key), and shown in session details.
- **Adaptive learning (new):** feedback records the motor count of the session it was about (`feedback_events.motor_count`). Feedback about a different motor layout counts at half weight; "Never again" always counts fully, so a banned combination stays banned on every device. Feedback from before 1.3 counts fully.
- **Diagnostics:** optional and off by default. They show link health (acknowledgement latency, failures, queue depth, faults) and stop polling when closed or in the background.

**Safety and reliability:**
- **Every interlock is unchanged:** Pineapples (front of queue), the 60-minute hard limit, 15% battery cutoff, stop on Bluetooth off or link loss, the update interlock, honest stop reporting and no automatic resumption.
- **Pineapples:** the session token is revoked first, and queued output and queries are dropped. The in-flight write is preempted as soon as the radio allows, and a stop goes to every motor (`Vibrate1:0;`, `Vibrate2:0;` each retried, or `Mply:0:0:0;`). There is no ramp down in any transition setting.
- **Partial failures:** any motor's write that fails or goes unacknowledged ends the session (`DEVICE_ERROR`) and stops every motor. A stop is reported acknowledged only if every motor acknowledged it. An acknowledgement proves only that the command was accepted, not that a motor moved or stopped.
- **Background throttling is UI-only:** while hidden, native state is published every 2 s instead of 100 ms. The tick, timers, cutoffs, stop paths and pipeline run on the core thread under the session's partial wake lock, and nothing in them reads published state.
- **Bluetooth activation hotfix:** every 1.2.1 change is preserved, and its 14 Kotlin and 10 Dart tests still pass.

**Data compatibility:**
- Database migration v3 only adds two nullable columns; existing rows keep their meaning.
- Preferences saved by 1.2.x read with the default transition (Smooth) and no per-motor settings, so every motor is on at full share.
- Outbox records and backups gained only optional keys (the record schema and backup version stay 1). 1.2.x records and backups are read unchanged.
- An installed 1.3.0 database cannot be opened by an older Velvet; Android also refuses version downgrades.

**Automated tests (merged codebase):**
- **Kotlin: 203/203.** New since the hotfix:
  - the milestone's channel engine, frame pipeline and simulated-hardware session tests (simulated Lush, Edge and Flexer in virtual time);
  - per-motor archive alignment and caps;
  - single-motor records without traces;
  - Flexer independence (never mirrored);
  - Pineapples dropping a queued battery read;
  - the record encoding.
- **Dart: 225 passed, 1 skipped** (the opt-in tool test). New:
  - `multi_actuator_test.dart`: preferences storage, wire format, session requests, the Motors, active-session and diagnostics screens, and lifecycle pause;
  - `multi_actuator_history_test.dart` (14): v2→v3 migration with 1.2.x-shaped data, the archive round-trip and damaged-trace tolerance, outbox and backup parsing, old backups, and learning layout weighting including "Never again";
  - `multi_actuator_layout_test.dart` (21): the dual-motor active session, Motors section and per-motor session details on all seven portrait and landscape configurations, with Pineapples inside the safe area and ≥ 72 dp.
- `flutter analyze` is clean. `Build_APK.bat` ran every check: format, analysis, Dart and native tests, signature, permission allowlist (unchanged), update endpoint, and the signed manifest.

**Emulator (API 34, Pixel 5 AVD), in-place update from the published 1.2.0:**
1. The published 1.2.0 APK (SHA-256 6a8b965a…) was installed fresh and onboarded. A 1.2.0-format backup was restored *by 1.2.0 itself*. It contained the Raven profile (emblem, colour, 50% boundary, minimal view, 3 learning events) and 3 sessions with ratings, notes, a favourite and an interrupted session. The Velvet profile's preferences were changed and saved in 1.2.0.
2. The signed 1.3.0 was installed over it (`adb install -r`, data kept).
3. **Result:**
   - "What's new 1.3.0" was shown.
   - The database opened and migrated (no recovery screen).
   - The archive list was **byte-for-byte identical** to the 1.2.0 listing. Session details kept rating, notes, feedback, profile and stop confirmation.
   - Preferences were unchanged (Save disabled), and the Transitions section showed Smooth.
   - Raven was intact with 3 feedback entries, and the safety limits were unchanged.
   - Logcat showed no crash.
4. **Landscape:** session details and Preferences › Transitions lay out correctly.
5. **Bluetooth activation on 1.3.0:** with Bluetooth off, opening pairing asked for Nearby devices once, showed one "turn on Bluetooth" prompt, and scanning started only after Bluetooth was on. No crash.
6. Screenshots are in `docs/verification/v1.3.0/`.

**Not verified (physical hardware is required):**
- **Hotfix crash:** the physical phone's original Bluetooth activation crash; its logcat or stack trace has still not been captured.
- **Every model:** every model remains unvalidated (`safetyValidated = false`; status "protocol implemented"). For each model, run the checklist in `BLUETOOTH.md` › Physical tests, including the new two-motor items:
  - independent motor movement;
  - motor-off per motor;
  - which physical motor is "Motor 1" (placement);
  - smoothing feel;
  - Pineapples stopping both motors at once in every transition setting.
- **Failure behaviour on a real device:**
  - partial failure, where one motor stops acknowledging;
  - Bluetooth off mid-session;
  - walking out of range;
  - what each device does when the link drops.
- **Screen locked:** a real phone with the screen locked for a full session (wake lock, notification Stop, limit timer). The emulator does not model Doze faithfully.
- **Updater:** the production updater path 1.2.0 → 1.3.0 can only be tested after publishing, as was done for 1.2.0. Updating with `adb install -r` exercises the same in-place replacement and data retention.
- **Other phones:** Android 11 and 12, and vendor Bluetooth prompts.

**Release files:** `Releases/v1.3.0/`. Not uploaded, tagged or pushed.
- **APK:** `Velvet_v1.3.0.apk`, SHA-256 49028ed7afb163ea403123cbc3bcddc372253f083038ad9f5c3f366ea45f1ba4, 62,069,495 bytes, versionCode 6. Signer 1b1024ca…d460 (production key); the manifest signature verifies.
- **Updater assets:** `velvet-release.json`, `.sig`, `SHA256SUMS.txt` and `RELEASE_NOTES.txt`.
- **GitHub release notes:** `release-notes/1.3.0-github.md`.

## v1.2.1: Bluetooth activation hotfix (built and signed; never published; merged into main and superseded by 1.3.0)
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
