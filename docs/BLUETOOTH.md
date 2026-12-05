# Bluetooth and devices

## Supported devices (protocol-verified, hardware-unverified)

These are Lovense models with a single vibration motor, which use the default single-vibrate feature set in the Buttplug.io device configuration:

Lush, Hush, Ambi, Domi, Osci, Mission, Mission 2, Ferri, Diamo, Gush, Gush 2, Calor, Tenera, Vulse.

**None of these has been tested on physical hardware yet.** Every model reports `safetyValidated = false` and `verifiedDeviceSideTimeout = false`.

**Not supported:** multi-motor models (Edge, Dolce, Osci 3, Hyphy, Lapis, Gemini), rotating models (Nora, Velvo, Ridge), air-pump models (Max), motorised or thrusting machines (Sex Machine, Mini Sex Machine, Solace, Solace Pro, Gravity, Spinel), and Flexer. Motorised hardware needs its own safety specification and is out of scope for this milestone.

## Protocol (Lovense BLE)

Velvet uses a deliberately small subset of the protocol:

| Command | Reply | Use |
|---|---|---|
| `DeviceType;` | `S:11:0082059AD3BD;` | Identify the model. Up to 5 attempts, 500 ms each |
| `Battery;` | `85;` / `s85;` | Read the device battery on connect and every 10 minutes during a session |
| `Vibrate:N;` (0–20) | `OK;` | Set the output level. `Vibrate:0;` is the stop command |

Service and characteristic UUIDs, and model identifiers, come from Buttplug.io's `lovense.yml` (BSD-3-Clause; the licence ships in the app under About › Licences).

**No output command is ever sent until the device has answered `DeviceType;` with a supported model.** Unknown or unsupported hardware is disconnected without receiving any command. Being able to connect over Bluetooth is not treated as being controllable.

## Evaluation of Buttplug.io

| Criterion | Finding |
|---|---|
| Licence | BSD-3-Clause. Fine to reuse with attribution. |
| Maintenance | Active (repository pushed November 2026). |
| Offline / local | Yes. |
| Android | The library is Rust (`buttplug` with `btleplug`). Android needs JNI glue and a Rust toolchain in the build. There is no maintained Flutter binding. |
| Size | Pulling in a Rust async runtime and the full device database, for one protocol, is disproportionate. |
| Safety mechanisms | Generic `StopDeviceCmd`. Nothing device-specific beyond the protocol. |

**Decision:** Velvet does not embed the library. It implements the small Lovense subset natively in Kotlin on Android's GATT API, and uses Buttplug's *device configuration data* as the verified source for UUIDs and model codes. Behaviour follows Buttplug's own implementation: write commands, read replies from the RX notification characteristic, and retry identification.

## Adding a device adapter

1. Implement `core/DeviceAdapter` (connect, beginSession(token), setIntensity(token, step), stop(onComplete), requestBattery, disconnect). Keep protocol encoding pure so it can be unit-tested, as `LovenseProtocol` and `LovenseCommandPipeline` are.
2. Report only verified `DeviceCapabilities`. Leave `safetyValidated = false` until physical failure testing is done.
3. Add discovery matching in `BleScanner` and adapter selection in `DeviceHub.connect`.
4. Reject output for any token other than the current one. `stop()` must invoke its callback exactly once, within a bounded time.
5. Add tests modelled on `LovenseCommandPipelineTest`: stop priority, coalescing, stale-token rejection, timeouts and link loss.

## Known hardware limitations

- Velvet cannot observe whether a motor has physically stopped. It reports whether the stop command was delivered and acknowledged.
- Android cannot guarantee a final Bluetooth command after a force-stop, a crash, a reboot or a lost connection. Many devices keep their last level when the link drops. Velvet warns the user to switch the device off manually whenever a stop is not acknowledged, and after any interrupted session.
- No Lovense device-side watchdog or timeout is documented, and none has been verified.
- Android 11 needs location services switched on for BLE scanning. Velvet requests location permission only on Android 11, and declares `neverForLocation` on Android 12 and later.
