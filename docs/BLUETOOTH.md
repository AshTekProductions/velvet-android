# Bluetooth and devices

## Device compatibility (v1.2.0)

**Evidence source:** Buttplug.io (BSD-3-Clause), commit `7f0c06e` (2026-07-22):
- `crates/buttplug_server_device_config/device-config/protocols/lovense.yml` gives identifiers and actuators;
- `crates/buttplug_server/src/device/protocol_impl/lovense/*.rs` gives the command formats.

No official Lovense BLE documentation was found. The registry lives in `bluetooth/lovense/LovenseModels.kt` and is the single source of truth: the same table decides what Velvet controls and what Settings › About › Supported devices shows.

**No model is hardware-validated.** Every model below needs the physical checks at the end of this section before it may be marked validated.

### Why the Edge was rejected in 1.1.1

Edge advertises as `LVS-Edge` and offers the `5030…` Lovense service, so scanning found it. On connection it answered `DeviceType;` with identifier **`P`**. Lovense Edge has **two** vibration motors, and 1.1.1 deliberately allowed only single-motor models, so `P` was not in its list. Velvet therefore disconnected without sending a command. That was correct behaviour for 1.1.1. It was reported as a general notice rather than against the device, which 1.2.0 fixes.

### Requested models

| Model | Reports | Motors / other actuators | Velvet command scheme | Status | Notes |
|---|---|---|---|---|---|
| Edge | `P` | 2 vibration | `Vibrate1:N;` + `Vibrate2:N;` (Buttplug `LovenseDualActuator`) | Protocol implemented | Both motors always at the same level |
| Edge 2 | `P` (believed) | 2 vibration | as Edge | Protocol implemented | Buttplug has one Edge entry; Edge 2 reporting `P` is **unverified** |
| Lush 2 | `S` | 1 vibration | `Vibrate:N;` | Protocol implemented | One Lush entry covers all revisions; unverified per revision |
| Lush Anal | `AN` | 1 vibration | `Vibrate:N;` | Protocol implemented | |
| Ridge | `EL` | 1 vibration + rotation | `Vibrate:N;` | Protocol implemented (vibration only) | Velvet never sends `Rotate`; rotation stays off |
| Hush | `Z` | 1 vibration | `Vibrate:N;` | Protocol implemented | |
| Hush 2 | `Z` (believed) | 1 vibration | `Vibrate:N;` | Protocol implemented | Hush 2 reporting `Z` is **unverified** |
| Glint | unknown | unknown | — | Under investigation | No identifier or protocol record found; never commanded |
| Ferri | `X` | 1 vibration | `Vibrate:N;` | Protocol implemented | Already supported in 1.1.1 |
| Flexer | `EI` (firmware ≥ 3) | 2 vibration + finger motion | `Mply:N:N:0;` (Buttplug `LovenseMultiActuator`) | Protocol implemented | Finger motion is always 0. Firmware < 3 (Buttplug: "firmware update needed") is refused |
| Lush Mini | unknown | unknown | — | Under investigation | No identifier or protocol record found; never commanded |
| Dolce | `J` | 2 vibration | `Vibrate1:N;` + `Vibrate2:N;` | Protocol implemented | |

The models supported in 1.1.1 are unchanged: Ambi `L`, Domi `W`, Osci `O`, Mission `V`, Mission 2 `CA`, Diamo `R`, Gush `ED`, Gush 2 `EZ`, Calor `T`, Tenera `Q`, Vulse `SD`.

**Other known models are not controlled:**
- **Under investigation:** Nora `A`/`C`, Velvo `CB`, Gemini `N`, Hyphy `EB`, Osci 3 `OC`, Lapis `U`, Synth `ZA`.
- **Unsupported by design:** Max `B` (air pump); Sex Machine `F`, Mini Sex Machine `FS`, Solace `H`, Solace Pro `BA`, Spinel `WD` and Gravity `EA` (motorised).
- **Unknown identifiers** are refused, and the identifier is shown to the user so the model can be researched.

### Identification rules
- A device is identified **only** by its own `DeviceType;` reply, with an exact, case-sensitive identifier. Advertised names are never used to decide the model; unlike Buttplug, Velvet has no name fallback.
- Firmware is taken from the same reply (`P:<firmware>:<address>`). It is used only for Flexer's minimum firmware.
- Until identification succeeds, the pipeline has no command scheme. It refuses output, and a stop sends nothing (reported as unconfirmed), so unidentified hardware never receives a speculative command.

### Per-model safety review
- **Single motor (`Vibrate:N;`):** behaviour unchanged from 1.1.1. Stop is `Vibrate:0;`, acknowledged by `OK;`.
- **Two motors (Edge, Dolce):**
  - A level is written motor by motor, and a newer level restarts from motor 1.
  - Stop writes `Vibrate1:0;` then `Vibrate2:0;`, each retried independently.
  - The stop is reported **acknowledged** only if both motors replied `OK;`. It's **command sent** if both were written but not both acknowledged, and **unconfirmed** if either was never written (for example if the link drops between them).
  - A stop can't be followed by a stale level on the second motor, because the session token is revoked.
  - Pineapples, the 60-minute limit, battery cutoff, disconnection handling and the update interlock are all unchanged, since they act through the same `stop()`.
- **Ridge:** only vibration is ever commanded. Velvet can't see the rotation state. Rotation is never started, so it stays off unless another app started it. If unsure, switch the Ridge off by hand.
- **Flexer:**
  - One `Mply` packet sets both vibrators and keeps finger motion at 0.
  - Stop is `Mply:0:0:0;`.
  - Old firmware is refused rather than guessed at.
- **Edge 2, Hush 2 and Lush 2:** controlled through their family's identifier. Any revision-specific differences (for example in acknowledgements) are unknown until tested.

### Physical tests required for each model before "Hardware validated"
1. It's discovered and identified as the expected model (the identifier appears in Supported devices).
2. Battery reading matches the Lovense indicator.
3. Levels 1, 10 and 20 change the intensity of every motor; on Edge and Dolce, both motors respond.
4. Pineapples stops every motor, and the stop shows as acknowledged.
5. A time-limit stop and a low-battery stop work.
6. With the screen locked, the notification Stop works.
7. Turn off Bluetooth mid-session: note what the device does, and check the user is warned.
8. Walk out of range mid-session: same as above, and note whether the device stops on its own.
9. For Ridge, confirm rotation never starts. For Flexer, confirm finger motion never starts.
10. Record the firmware reported, and any unexpected replies.
## Protocol (Lovense BLE)

Velvet uses a deliberately small subset of the protocol:

| Command | Reply | Use |
|---|---|---|
| `DeviceType;` | `S:11:0082059AD3BD;` | Identify the model. Up to 5 attempts, 500 ms each |
| `Battery;` | `85;` / `s85;` | Read the device battery on connect and every 10 minutes during a session |
| `Vibrate:N;` (0–20) | `OK;` | Single-motor models. `Vibrate:0;` is the stop command |
| `Vibrate1:N;` / `Vibrate2:N;` | `OK;` each | Two-motor models (Edge, Dolce). Stop is both at 0 |
| `Mply:N:N:0;` | `OK;` | Flexer firmware 3+. Stop is `Mply:0:0:0;` |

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
