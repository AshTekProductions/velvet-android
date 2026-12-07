# Architecture

## Overview

```text
┌──────────────── Flutter UI (Dart) ─────────────────┐      ┌──────── Native core (Kotlin, own thread) ───────┐
│ Screens ─ Controllers ─ Repositories (SQLite3MC)   │      │ VelvetCore                                       │
│   SessionController  ──── MethodChannel ─────────────────▶│   SessionRuntime ── SafetyController (pure)      │
│   ProfileController       EventChannel ◀──── state ───────│   PatternEngine     ActivityRecorder             │
│   DeviceController                                  │      │   DeviceHub ── LovenseGattAdapter ── Pipeline    │
│   PreferenceLearner (explicit feedback only)       │      │   BatteryMonitor (broadcast, no polling)         │
│   BackupService / OutboxIngestor                   │◀─────│   SessionOutbox (encrypted, atomic files)        │
└────────────────────────────────────────────────────┘      │ SessionService (foreground, connectedDevice)     │
                                                            │ StopSessionReceiver (notification Stop)          │
                                                            └──────────────────────────────────────────────────┘
```

Everything that has to keep working when the UI is gone runs natively, independent of the Flutter lifecycle: the session clock, output loop, safety checks, battery cutoff, Bluetooth link monitoring, the notification Stop action and the foreground service. The Dart side builds requests from preferences, shows state, and owns persistence, profiles, learning and backups.

## Safety architecture

- **`SafetyController`** (`core/SafetyController.kt`) is a pure, stateless object. It knows nothing about the UI, preferences, profiles, learning, persona, history or backups. It decides whether a session may start, what the effective limit is, how a requested level becomes a device step, and whether a tick must stop the session.
  - Hard limits: 60 minutes maximum, and phone battery ≤ 15% (including exactly 15%) ends a session and blocks a new one. Neither can be configured.
  - The user's intensity cap is applied by flooring, so rounding can never exceed it.
  - A limit change mid-session can shorten the session but never lengthen it. The daily allowance is fixed when the session starts.
- **`SessionRuntime`** is the only owner of a session. It is a single-threaded state machine: `IDLE → ACTIVE → STOPPING → STOPPED | STOP_UNCONFIRMED`.
  - Each session gets a fresh **token**. Every scheduled callback checks its token. `stop()` revokes the token *first*, so no queued or late event can resume or extend a stopped session.
  - Time comes from `SystemClock.elapsedRealtime()` (monotonic, and it counts during sleep). A dedicated timer fires at the exact limit, and every 250 ms tick re-checks it.
  - `stop()` is idempotent, so duplicate or rapid stops do nothing extra. A 4-second guard resolves a stop that never reports back as `STOP_UNCONFIRMED`.
- **Emergency stop (Pineapples)** fires on pointer-down with no dialog. Native code posts it with `postAtFrontOfQueue`, so it runs before any other queued work. Since 1.5.0 the sequence is:
  1. `SessionRuntime.stop` revokes the session token, cancels every timer and discards the transition shaper, so no tick, late callback or smoothing can produce output again.
  2. Every emergency listener runs (Echo stops its voice with no fade).
  3. `LovenseCommandPipeline` drops all queued output and queries and runs a two-pass stop. In the **deliver** pass every motor is sent its stop back to back, without waiting for replies, so the second motor is never held up by the first. Failed writes are retried with back-off. In the **confirm** pass the stops are sent again and replies are attributed. Only a reply to a stop counts as an acknowledgement.
  4. Pineapples works in every phase. After a session has ended, a press re-sends the stop to an identified device (a "standalone stop", reported as pending, acknowledged, sent or unconfirmed). No session can start while one is being sent. A press never starts or resumes output.
  Each step is recorded in the diagnostics stop lifecycle. Tested in `EmergencyStopTest` and `MultiActuatorSessionTest`.
- **Honest stop reporting:** `ACKNOWLEDGED` (device replied "OK;"), `COMMAND_SENT` (written, no reply), `UNCONFIRMED` (not delivered). Unless the stop is acknowledged, the UI and the notification tell the user to switch the device off manually. A late "OK" from an earlier command is never counted as the stop acknowledgement, so the reporting errs towards under-confirming.
- **Never interpreted as feedback:** stops of every kind (emergency, notification, time, battery, daily, connection loss, profile change, wellbeing check-in, wipe, uninstall). The learner can only receive explicit `FeedbackKind` values, and the type system has no kind for these events.
- **No automatic resumption:** nothing calls `start` except an explicit user action through `beginSession`. Reconnecting, charging, restoring a backup, switching profile and relaunching the app never start a session.

## Multi-actuator devices

Since 1.3.0 a device reports its independently addressable outputs as `ActuatorChannel`s, and every frame carries one step per channel. Per-channel caps (overall cap × the motor's share), per-channel transition smoothing and per-channel choreography are applied in `SessionRuntime.tick`; stops bypass all of it. See `BLUETOOTH.md` › Multi-actuator management.

## Profiles and shared safety

Profiles are optional local records, not accounts. Each one has its own name, emblem, colour, preferences, minimal-view choice, stricter boundaries and learning events.

- Effective limits are `global.restrictedBy(profile.boundaries)`, a per-field minimum, so a profile can only tighten them.
- Daily usage is the sum across **all** profiles (`SessionRepository.usedSince`), so switching profile cannot reset it.
- Changing profile calls `stopForReason(PROFILE_CHANGE)` before the new preferences are applied, and the next start asks for explicit confirmation.
- Velvet never guesses who is using the phone and never infers anything from behaviour.

## Background service

`SessionService` is a foreground service of type `connectedDevice`, started only when a session starts. It holds a partial wake lock that is bounded by the session limit plus 2 minutes and released when the session ends. The wake lock is needed because the output loop and the limit timer must run with the screen off. The service uses `START_NOT_STICKY` and never restarts. If the system destroys it mid-session, the session ends with `SERVICE_UNAVAILABLE`.

Android 14 refuses a `connectedDevice` foreground service when Bluetooth permission has not been granted. A real session then ends with `SERVICE_UNAVAILABLE`, as before. A session on the simulated device (which needs no Bluetooth) continues while Velvet is open, and diagnostics record why (`VelvetCore.onForegroundUnavailable`).

The notification uses a system chronometer, so it needs no per-second updates. Its **Stop session** action is a non-exported broadcast that reaches `VelvetCore` without the UI.

While a session runs, `SessionOutbox` writes an encrypted "active" marker every 30 seconds. If the process is killed, the next launch records the session as `APP_TERMINATED`, with an approximate duration and an unconfirmed stop, and warns the user.

## Storage

- **Database:** SQLite3MultipleCiphers (via `package:sqlite3` build hooks), encrypted with ChaCha20-Poly1305. The 256-bit random key lives in `flutter_secure_storage` (RSA-OAEP-wrapped in the Android Keystore). The file is in `noBackupFilesDir`.
- **Schema:** versioned with `PRAGMA user_version`. Migrations are append-only, and each runs in a transaction with its version bump. v1 holds settings, sessions, feedback and devices; v2 adds profiles and moves existing data to the default profile; v3 (1.3.0) adds two nullable columns, `sessions.channels_json` (per-motor traces) and `feedback_events.motor_count`, so every existing row keeps its meaning. v4 (1.4.0) adds the four Resonance music tables and touches no existing table. v5 (1.5.0) adds `echo_profiles` and `echo_recordings` and touches no existing table. A newer schema is refused, never "repaired".
- **Bad data:** if the database cannot be decrypted, nothing is deleted. The user sees a recovery screen with *Try again* or a confirmed *Reset*, and Pineapples is still available there.
- **Outbox:** finished sessions written natively (AES-GCM, Keystore key, `AtomicFile`) are committed to the database in one transaction and acknowledged only afterwards. Ingestion is idempotent.

## Privacy

- Since 1.1.1 the APK declares INTERNET for the optional updater only. Every request passes through `update/NetworkPolicy.kt`, which is off by default and on every start and allows only HTTPS to GitHub release hosts; no Dart code can open connections. `Build_APK.bat` rejects any permission outside `tools/release/allowed-permissions.txt`. See `docs/UPDATES.md`.
- Data is excluded from cloud backup and device transfer (`allowBackup=false`, `dataExtractionRules`, `fullBackupContent`).
- Lock-screen notifications show only "Velvet · Session active".
- Recents previews are hidden by default (`setRecentsScreenshotEnabled(false)` on Android 13+, `FLAG_SECURE` on 11–12). Screenshot blocking and the biometric or device-credential app lock are optional. The lock screen still offers Pineapples during a session.
- Resonance (1.4.0) adds only `FOREGROUND_SERVICE_MEDIA_PLAYBACK`. Music is read through per-folder or per-file SAF grants, with no storage-wide permission, no microphone and no network data source; see `docs/RESONANCE.md`.
- Echo (1.5.0) adds no permission: recordings come from the SAF file picker and are copied into `noBackupFilesDir`. There is no microphone access.
- The diagnostics export (1.5.0) is built on the phone, leaves out device addresses, model names and serial numbers, and is only copied or saved by the user.
- Release builds log nothing (`logDiagnostic` is compiled out), and debug logs carry operation names only.

## Resonance (music)

Resonance (1.4.0) is a separate subsystem: its player and service have no reference to `VelvetCore`, and since 1.5.0 the core only reads its analysis (see Following the music below). `ResonanceService` is a Media3 `MediaSessionService` running ExoPlayer, with a custom audio processor that feeds the music analyser before volume is applied. The activity talks to it through a `MediaController` in `ResonanceBridge`. The UI talks to the bridge through its own method and event channels (`velvet/resonance*`). Playback runs on Media3's thread and the session pipeline runs on the core thread, so music cannot delay emergency stop, BLE or cutoffs. Rendering follows the same rules as the rest of the app: the visualiser redraws only when an analysis frame arrives, frames are sent only while a visualiser is visible and music plays, and nothing is sent with the screen off. Full details, accuracy and measurements are in `docs/RESONANCE.md`.

### Following the music (simulated device; Edge 2 since 1.7.0)

A session started with *Follow music* uses `PatternSource.MUSIC`. `MusicFollower` reads Resonance's analysis through its own `AnalysisHub` read cursor (so the visualiser and the follower never take each other's onsets), using `MusicClock` to find the frame being heard now. It returns a requested level per channel, and `SessionRuntime` applies every cap exactly as for patterns. Paused music or missing analysis gives 0. Music never starts a session.

`SafetyController.musicAllowed`: the core refuses a music-sourced session on any physical device whose model is not `HARDWARE_VALIDATED` (stop checked on real hardware). Only the Edge ("P") is, since 1.7.0. The UI mirrors this rule (`DeviceState.followMusicAvailable`).

## Echo (voice recordings)

Echo (1.5.0) is a separate process-wide `EchoEngine` (its own ExoPlayer, no audio focus) behind `EchoBridge` (`velvet/echo*` channels). Its only links to the core are an emergency listener (Pineapples → `stopNow("pineapples")`) and a diagnostics provider. It never starts from a session or from music. See `docs/ECHO.md`.

## Simulated device and diagnostics

- `SimulatedDeviceAdapter` (1.5.0) is a pretend two-motor device behind the same `DeviceAdapter` interface. It never transmits anything: there is no Bluetooth link. Every screen that shows a device labels it as simulated, and the stopped screen adds "(simulated device: nothing physical)". It is connected only from Developer diagnostics.
- `Diagnostics` (core) is a bounded recorder of the requested and actual output per tick, commands by stage (to radio, written, answered, no reply, failed, dropped), stop-lifecycle events, transitions and errors. The diagnostics centre shows it with the pattern's internal state, music path and Echo state, and builds a redacted text export.

## Rendering and battery

- While no Velvet screen is visible, native state is published to the UI every 2 s instead of every 100 ms, and the diagnostics screen stops polling. This affects presentation only: the session tick, limit timer, battery cutoff, stop paths and command pipeline run on the core thread under the session wake lock regardless of visibility, and nothing in them reads published state.
- There is one shared backdrop (`VelvetBackground`) under every route. Its smoke shader (4-octave value noise) updates at about 30 fps, only while the app is resumed, effects are enabled and motion isn't reduced.
- Ornaments are SVG inside `RepaintBoundary`s. Hidden tabs use `TickerMode(false)`, and the session clock uses a Ticker throttled to whole seconds.
- When idle there is no service, no scanning (scans stop after 20 seconds and when the screen is left), no timers and no polling. An idle Bluetooth link is dropped 2 minutes after the UI is hidden.
