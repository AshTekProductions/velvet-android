# Velvet

*Dark in appearance. Caring by design.*

Velvet is an offline Android app that controls a compatible Bluetooth personal wellness device. It has an independent safety controller, optional local profiles, aftercare, and an encrypted local archive. It has no accounts, no analytics and no backend. Internet access is off by default and every time it starts; you can turn it on only to fetch verified official updates from GitHub (see `docs/UPDATES.md`).

| | |
|---|---|
| Platform | Android 11+ (minSdk 30, targetSdk 36), Flutter 3.50 / Dart 3.14, Kotlin |
| Application ID | `app.velvet` |
| Release | `Releases/Velvet_v<version>.apk` (signed) |
| Status | See [docs/STATUS.md](docs/STATUS.md). **Hardware testing has not been done yet.** |

## Quick start (Windows)

```bat
Setup.bat        :: check Flutter, Dart, Java 17, Android SDK, adb; flutter pub get
Test.bat         :: format check, analyzer, Dart tests, Kotlin unit tests (non-zero on failure)
Run.bat          :: pick a connected phone/emulator and run (add --release for release mode)
Build_APK.bat    :: run Test.bat, build, verify signature and permissions, copy to Releases\
```

Every script resolves paths from its own location, and none needs a server or database service.

## Documentation

| Document | Contents |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Layers, the safety architecture, the background service, storage and privacy |
| [docs/BLUETOOTH.md](docs/BLUETOOTH.md) | Supported devices, the Lovense protocol, the Buttplug.io evaluation, adding adapters, hardware limitations |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Prerequisites, building, running on a phone or emulator, testing procedures |
| [docs/RELEASE_SIGNING.md](docs/RELEASE_SIGNING.md) | Creating, protecting and reusing the signing key; installing the APK |
| [docs/BACKUP_FORMAT.md](docs/BACKUP_FORMAT.md) | The `.velvet` backup file format |
| [docs/STATUS.md](docs/STATUS.md) | What is done, what is unverified, known limitations, deviations from the specification |

## Project layout

```text
android/app/src/main/kotlin/app/velvet/
  core/        session runtime, safety controller, pattern engine (pure Kotlin, unit-tested)
  bluetooth/   scanner, device hub, lovense/ (protocol, command pipeline, GATT adapter)
  service/     foreground service, notifications, notification stop receiver
  platform/    battery monitor, encrypted session outbox, Android-specific helpers
  security/    Keystore cipher, portable backup crypto (PBKDF2 + AES-GCM)
lib/
  app/ core/ engine/ safety/ learning/ profiles/ aftercare/ storage/ backup/ bluetooth/ services/
  ui/ theme/ components/ animations/ screens/
assets/        fonts (OFL), ornaments (original SVG), icons, smoke shader, licences
test/          Dart unit and widget tests      android/app/src/test/  Kotlin unit tests
integration_test/  on-device tests            Velvet_UI_Kit/  approved design reference (unchanged)
```
