# Development

## Prerequisites (as set up on the build machine)

| Tool | Version | Notes |
|---|---|---|
| Flutter | 3.50.1 stable (Dart 3.14.0) | On PATH. Analytics disabled. |
| JDK | Microsoft OpenJDK 17 | `JAVA_HOME`. Also set with `flutter config --jdk-dir`. |
| Android SDK | platform 36, build-tools 36.0.0, platform-tools | `ANDROID_HOME`. CMake 3.22.1 is installed automatically by Gradle. |
| Git | 2.56 | Optional. |

Run `Setup.bat` to check all of this; it installs nothing system-wide. Dependency versions are pinned in `pubspec.lock` and in Gradle (AGP 9.3.1, Kotlin 2.4.20, AndroidX Core 1.17.0, JUnit 4.13.2). Downloads are needed at build time only, including the SQLite3MultipleCiphers binary, which is fetched and verified by SHA-256 through `package:sqlite3` hooks. The app never needs a network connection at runtime.

## Running

- **Physical phone:** enable *Developer options › USB debugging*, connect over USB, accept the prompt, then run `Run.bat`. Pass `--release` to run with release performance characteristics.
- **Emulator:** create an AVD (API 30+, x86_64), start it, then run `Run.bat`. Emulators have no usable BLE device, so pairing and sessions can't be exercised there. Use an emulator for UI, storage, backup and lifecycle checks only.

## Testing procedures

`Test.bat` runs these, in order:

1. `dart format --set-exit-if-changed`
2. `flutter analyze` with strict casts, inference and raw types
3. `flutter test`: 84 Dart unit and widget tests
4. `gradlew :app:testDebugUnitTest`: 74 Kotlin tests covering the safety controller, session runtime, Lovense protocol and pipeline, pattern engine, recorder and backup crypto

On a device: `flutter test integration_test -d <id>` checks a cold start with no automatic session, readable battery, and a native refusal to start without a device.

| Area | Where it is tested |
|---|---|
| 60-minute cutoff (exact), shorter limits, mid-session changes | `SessionRuntimeTest`, `SafetyControllerTest` |
| 15% cutoff (exact), start refusal at or below 15%, charging does not resume | `SessionRuntimeTest` |
| Emergency stop priority, duplicate stops, stale commands, cancellation | `SessionRuntimeTest`, `LovenseCommandPipelineTest`, `widgets_test` |
| Connection loss, reconnect without resume, hung stop guard | `SessionRuntimeTest` |
| Profiles, per-profile learning, boundaries, cumulative daily use, profile change mid-session | `storage_test`, `session_controller_test`, `safety_limits_test` |
| Minimal view, check-ins, stop reachable in every view, 2x text on a small phone | `widgets_test` |
| Migrations, encryption, wrong key, interrupted writes, newer schema | `storage_test` |
| Backup round trip, selection, wrong password, corrupt or malicious files, transactional restore, no loosening of limits | `backup_test`, `BackupCryptoTest` |

## Not yet measured

Startup time, frame times on a Pixel 5, CPU, memory, background battery drain and emergency-stop latency need a physical device with `flutter run --profile`, DevTools, Android Studio Profiler, `adb shell dumpsys batterystats` and Perfetto. **No performance figures have been measured or claimed.** See [STATUS.md](STATUS.md).
