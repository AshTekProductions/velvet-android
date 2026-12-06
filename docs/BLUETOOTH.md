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
| Edge | `P` | 2 vibration | `Vibrate1:N;` + `Vibrate2:N;` (Buttplug `LovenseDualActuator`) | Protocol implemented | Each motor driven independently since 1.3.0 (1.2.x drove both at one level) |
| Edge 2 | `P` (believed) | 2 vibration | as Edge | Protocol implemented | Buttplug has one Edge entry; Edge 2 reporting `P` is **unverified** |
| Lush 2 | `S` | 1 vibration | `Vibrate:N;` | Protocol implemented | One Lush entry covers all revisions; unverified per revision |
| Lush Anal | `AN` | 1 vibration | `Vibrate:N;` | Protocol implemented | |
| Ridge | `EL` | 1 vibration + rotation | `Vibrate:N;` | Protocol implemented (vibration only) | Velvet never sends `Rotate`; rotation stays off |
| Hush | `Z` | 1 vibration | `Vibrate:N;` | Protocol implemented | |
| Hush 2 | `Z` (believed) | 1 vibration | `Vibrate:N;` | Protocol implemented | Hush 2 reporting `Z` is **unverified** |
| Glint | unknown | unknown | — | Under investigation | No identifier or protocol record found; never commanded |
| Ferri | `X` | 1 vibration | `Vibrate:N;` | Protocol implemented | Already supported in 1.1.1 |
| Flexer | `EI` (firmware ≥ 3) | 2 vibration + finger motion | `Mply:A:B:0;` (Buttplug `LovenseMultiActuator`) | Protocol implemented | Finger motion is always 0. Firmware < 3 (Buttplug: "firmware update needed") is refused |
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
  - Each output frame has one level per motor. Only motors whose level changed are written (`Vibrate1:N;` and/or `Vibrate2:N;`); an unfinished frame is replaced by the newest one, never sent late.
  - Any level write that fails or is not acknowledged within 1 s ends the session (`DEVICE_ERROR`), and every motor is told to stop.
  - Stop writes `Vibrate1:0;` then `Vibrate2:0;`, each retried independently.
  - The stop is reported **acknowledged** only if both motors replied `OK;`. It's **command sent** if both were written but not both acknowledged, and **unconfirmed** if either was never written (for example if the link drops between them).
  - A stop can't be followed by a stale level on the second motor, because the session token is revoked.
  - Pineapples, the 60-minute limit, battery cutoff, disconnection handling and the update interlock are all unchanged, since they act through the same `stop()`.
- **Ridge:** only vibration is ever commanded. Velvet can't see the rotation state. Rotation is never started, so it stays off unless another app started it. If unsure, switch the Ridge off by hand.
- **Flexer:**
  - One `Mply:A:B:0;` packet sets each vibrator to its own level and keeps finger motion at 0. Both vibrators are written together because the packet always carries both.
  - Stop is `Mply:0:0:0;`.
  - Old firmware is refused rather than guessed at.
- **Edge 2, Hush 2 and Lush 2:** controlled through their family's identifier. Any revision-specific differences (for example in acknowledgements) are unknown until tested. A reported Edge 2 identified and connected under 1.3.1 but its sessions ended with unconfirmed stops; the likely cause is that it does not answer motor commands with `OK;` (unconfirmed; see Acknowledgements).

### Physical tests required for each model before "Hardware validated"
1. It's discovered and identified as the expected model (the identifier appears in Supported devices).
2. Battery reading matches the Lovense indicator.
3. Levels 1, 10 and 20 change the intensity of every motor; on Edge and Dolce, both motors respond.
   - **Two-motor models (1.3.0):** with motor 1 switched off in Preferences › Motors, only one motor runs, and vice versa. Record which physical motor is "Motor 1" (this fills in the unverified `placement`). During a session, both motors are felt to move independently, not in lockstep.
   - **Transitions:** with *Smooth* or *Flowing*, changes are gradual; with *Instant* they are abrupt. Pineapples stops every motor at once in every transition setting, with no ramp down.
4. Pineapples stops every motor, and the stop shows as acknowledged.
5. A time-limit stop and a low-battery stop work.
6. With the screen locked, the notification Stop works.
7. Turn off Bluetooth mid-session: note what the device does, and check the user is warned.
8. Walk out of range mid-session: same as above, and note whether the device stops on its own.
9. For Ridge, confirm rotation never starts. For Flexer, confirm finger motion never starts.
10. Record the firmware reported, and any unexpected replies.
## Multi-actuator management (v1.3.0)

**Channel mapping.** `LovenseModels` derives each controllable model's channels from its command scheme, so there is one source of truth for what a device can do and how each motor is addressed:

| Scheme | Models | Channel 0 ("Motor 1") | Channel 1 ("Motor 2") | One write sets |
|---|---|---|---|---|
| `SINGLE` | Lush, Hush, Ferri, Ridge (vibration), Ambi, Domi, … | `Vibrate:N;` ("Motor") | — | the one motor |
| `DUAL` | Edge (`P`), Dolce (`J`) | `Vibrate1:N;` | `Vibrate2:N;` | one motor |
| `FLEXER_MPLY` | Flexer (`EI`, FW ≥ 3) | `Mply` slot 1 | `Mply` slot 2 | both vibrators (finger slot always 0) |

Labels are neutral ("Motor 1", "Motor 2"). `ActuatorChannel.placement` (where a motor physically sits) stays `null` until it is verified on the real device; the app never guesses it.

**Pipeline, per session tick (every 250 ms):**
1. `ChannelChoreography` gives each channel its own level from the session pattern. Channel 0 follows the pattern exactly. Each further channel shares the same build-up, but with its flow cycle offset (rises overlap rather than coincide) and its own texture period, so motors never simply mirror each other.
2. `SafetyController.channelCaps` caps every channel at *overall cap × that motor's share* (Preferences › Motors: on/off and 10–100 % of the overall limit). No channel can exceed the overall cap.
3. `TransitionShaper` eases each channel toward its capped target at a bounded rate (Instant, Gentle, Smooth or Flowing). A late tick is integrated as at most 500 ms, so it can never cause a jump.
4. `SafetyController.clampFrame` applies the caps again as the final word, then converts to device steps.
5. The frame goes to the adapter only if it differs from the last one, and the pipeline writes only the motors whose confirmed level differs.

**Stops** never pass through steps 1–3: `SessionRuntime.stop` revokes the session token and discards the shaper, and the pipeline drops queued output and queries, preempts the in-flight write as soon as the radio allows, and sends a stop to every motor (`Vibrate1:0;` and `Vibrate2:0;`, each retried, or `Mply:0:0:0;`).

**Partial failures.** If any motor's write fails or goes unacknowledged during a session, that motor's state is unknown, so the pipeline refuses further output, the session ends with `DEVICE_ERROR`, and every motor is told to stop. The stop is reported **acknowledged** only if every motor acknowledged. A command acknowledgement (`OK;`) shows the device accepted the command; it does **not** prove a motor physically moved or stopped. A changed channel layout mid-session also ends the session. Nothing is ever resumed automatically. A device that has never acknowledged any motor command can instead be learned as write-only (see Acknowledgements below); it must then keep answering a check-in every second.

**Single-motor devices** are a one-channel frame: the same `Vibrate:N;` commands as 1.2.x, per-motor settings are ignored, and nothing about their behaviour changed apart from the optional transition smoothing.

**Archive and learning.** Records from multi-motor sessions carry one trace per motor (label, peak, average and samples, on the same time base as the overall graph, which holds the strongest motor). Feedback records how many motors the session drove; feedback about a different layout counts at half weight, except "Never again", which always counts fully.

## Protocol (Lovense BLE)

Velvet uses a deliberately small subset of the protocol:

| Command | Reply | Use |
|---|---|---|
| `DeviceType;` | `S:11:0082059AD3BD;` | Identify the model. Up to 5 attempts, 500 ms each |
| `Battery;` | `85;` / `s85;` | Read the device battery on connect and every 10 minutes during a session |
| `Vibrate:N;` (0–20) | `OK;` | Single-motor models. `Vibrate:0;` is the stop command |
| `Vibrate1:N;` / `Vibrate2:N;` | `OK;` each | Two-motor models (Edge, Dolce), each motor addressed on its own. Stop is both at 0 |
| `Mply:A:B:0;` | `OK;` | Flexer firmware 3+, one level per vibrator. Stop is `Mply:0:0:0;` |

Service and characteristic UUIDs, and model identifiers, come from Buttplug.io's `lovense.yml` (BSD-3-Clause; the licence ships in the app under About › Licences).

**No output command is ever sent until the device has answered `DeviceType;` with a supported model.** Unknown or unsupported hardware is disconnected without receiving any motor command; it has only been sent identification requests. Being able to connect over Bluetooth is not treated as being controllable.

**Reply handling (since the Edge identification investigation, December 2026).**
- **Replies before the write callback.** A reply that arrives before Android reports its write as complete is kept, then used once the write is confirmed. The next write still waits for the confirmation. Before this, such a reply was dropped. On a device that answers before Android delivers the write callback, every `DeviceType;` would then time out, and every `OK;` would be lost.
- **Missing terminator.** A reply with no `;` terminator is taken as complete after 150 ms of silence. NUL padding and CR/LF are ignored.
- **Write type.** Writes use "write without response" when the characteristic offers it, as Buttplug does for every Lovense write. Otherwise they use "write with response".

**Acknowledgements (since the Edge 2 session investigation, December 2026).** Buttplug.io never waits for `OK;` after a motor command (see the upstream comparison below). Velvet still does by default, and learns per connection, from evidence only, whether the device sends it:
- **Reply mode (default).** Each motor and stop command must be answered `OK;` within 1 s. A device that has answered even one motor or stop command on this connection and then misses one ends the session (`COMMAND_UNACKNOWLEDGED`), exactly as before.
- **Learning write-only.** Suppose a motor command goes unanswered and *no* motor or stop command has ever been answered on this connection. Output is then held, and the device is asked `DeviceType;`.
  - If it answers with the model it identified as, it is responsive but does not acknowledge motor commands, so the connection becomes **write-only**.
  - If it does not answer, answers as another model, or an `OK;` turns up late, the session ends as before.
- **Write-only mode.**
  - A motor or stop command counts as *sent* once Android confirms the write. It is never counted as *acknowledged*.
  - Each stop command is written twice, and a stop is reported as **command sent**, never **acknowledged**.
  - During a session the device must answer `DeviceType;` every second, like Buttplug's Lovense keepalive. Two missed answers in a row end the session (`DEVICE_UNRESPONSIVE`), within about 2 s.
  - An `OK;` arriving during a session means the device does acknowledge, just slowly. That ends the session and returns the connection to reply mode for good.
  - Link loss is still detected by Android, as before.
- Developer diagnostics shows the mode, commands sent without acknowledgement, and missed check-ins.

None of this proves a motor physically moved or stopped. Write-only mode is untested on physical hardware.

None of these fixes is confirmed on physical hardware yet.

### Connection stages and error codes

| Code | Stage | What was sent |
|---|---|---|
| `CONNECT_FAILED` | Android reported the connection failed (GATT status in the report) | Nothing |
| `CONNECT_TIMEOUT` | No connection within 20 s | Nothing |
| `DISCOVERY_FAILED` | Service discovery could not start or failed | Nothing |
| `NO_KNOWN_SERVICE` | No Lovense service among those offered | Nothing |
| `MISSING_CHARACTERISTIC` | The Lovense service lacks its TX, its RX or the RX notification descriptor | Nothing |
| `NOTIFY_FAILED` | Enabling notifications failed | Nothing |
| `DISCONNECTED_DURING_SETUP` / `SETUP_TIMEOUT` | The link dropped, or setup did not finish in 20 s, after connecting | No motor commands |
| `IDENTIFY_WRITE_FAILED` | No identification request was confirmed written | No motor commands |
| `IDENTIFY_NO_REPLY` | Requests were written; no notification came back | Identification requests only |
| `IDENTIFY_MALFORMED` | Notifications came back but no model could be read | Identification requests only |
| `MODEL_UNKNOWN` / `MODEL_NOT_SUPPORTED` / `MODEL_FIRMWARE_UNSUPPORTED` | Identified, but not controllable | Identification requests only |

### Connection report

Pairing › Connection report (shown with any connection failure), and Settings › Developer diagnostics › Connection report.

The report shows a plain-text record of the latest attempt:
- the Velvet, Android and phone model;
- connection state changes with GATT status codes;
- every discovered service and characteristic, with its properties and descriptors;
- the chosen write type and notification setup;
- each identification request and raw reply, with write callbacks;
- timeouts, the parsed model code and firmware;
- the result, and whether any motor command was sent.

It is held in memory only, and is not written to disk or sent anywhere. The person can copy it.

The device address is never included. Long hexadecimal runs in replies (the serial number in the `DeviceType` reply) and anything shaped like a Bluetooth address are replaced before they are stored. Once a device is ready, motor commands, write callbacks and replies are logged in full for the first 40 commands of each session and the 20 after a stop or fault begins, and counted otherwise. The report also shows the acknowledgement mode, each stop result and any output fault. The log keeps the first 150 events (connection and identification) and the most recent 250, so the end of a session is never lost.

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

### Upstream comparison for the Edge 2 (December 2026)

Examined:
- `buttplugio/buttplug` at `179b0d9` (2026-10-03);
- `intiface/intiface-central` at `5413bf0` (2026-10-05);
- `buttplugio/stpihkal` at `195bdcd` (2023, archived);
- the Lovense page on buttplug.io/stpihkal.

Files read in Buttplug:
- `crates/buttplug_server/src/device/protocol_impl/lovense/mod.rs` and `lovense_dual_actuator.rs`;
- `crates/buttplug_server/src/device/device_task.rs`;
- `crates/buttplug_server_hwmgr_btleplug/src/btleplug_hardware.rs`;
- `crates/buttplug_server_device_config/device-config/protocols/lovense.yml`;
- `crates/buttplug_tests/.../test_lovense_edge.yaml`.

| Aspect | Buttplug | Velvet | Same? |
|---|---|---|---|
| Edge identifier | `P`; no separate Edge 2 entry (Edge 2 reports `P`) | `P` | Yes |
| Motor commands | `Vibrate1:N;`, `Vibrate2:N;` (0–20), one write per motor | Same bytes | Yes |
| Stop | `Vibrate1:0;` and `Vibrate2:0;` | Same, each retried | Yes |
| Write type | Without response for every Lovense write. Write-with-response for identification was tried and reverted the next day (`5325f52a`, 2023-11-04) | Without response when offered (since 1.3.1) | Yes |
| Identification | Subscribe, write `DeviceType;`, accept the first notification, 500 ms × 5 retries, then fall back to the advertised name | Same retries. No name fallback, because an unidentified device is never commanded | Deliberately stricter |
| `OK;` after motor commands | **Never read.** Writes are fire-and-forget; no handler waits for a reply | Required within 1 s; now learned per connection (see Acknowledgements) | **Was the discrepancy** |
| Keepalive | `DeviceType;` repeated every 5 s, only when the platform requires keepalive (iOS) | `DeviceType;` every 1 s in write-only mode, as a liveness check | Adapted |
| Battery | `Battery;` with a 500 ms timeout; some devices treat it as a subscription (issue #865) | Same query; unsolicited battery replies are accepted | Yes |

The protocol page documents `OK;` as the reply to motor commands, and `ERR;` on error. Upstream code doesn't depend on either, and upstream issues contain no Edge 2 compatibility reports (searched December 2026). Nothing has been copied from Intiface Central, which is GPL-3.0/commercial. Buttplug is BSD-3-Clause: its licence ships under About › Licences, and the files that follow its behaviour say so.

## Adding a device adapter

1. Implement `core/DeviceAdapter` (connect, beginSession(token), setOutput(token, steps) with one step per channel, stop(onComplete), requestBattery, disconnect). Describe every independently addressable output as an `ActuatorChannel` in `DeviceCapabilities.channels`, in frame order, with `placement` left null until physically verified. Keep protocol encoding pure so it can be unit-tested, as `LovenseProtocol` and `LovenseCommandPipeline` are.
2. Report only verified `DeviceCapabilities`. Leave `safetyValidated = false` until physical failure testing is done.
3. Add discovery matching in `BleScanner` and adapter selection in `DeviceHub.connect`.
4. Reject output for any token other than the current one. `stop()` must invoke its callback exactly once, within a bounded time.
5. Add tests modelled on `LovenseCommandPipelineTest`: stop priority, coalescing, stale-token rejection, timeouts and link loss.

## Known hardware limitations

- Velvet cannot observe whether a motor has physically stopped. It reports whether the stop command was delivered and acknowledged.
- Android cannot guarantee a final Bluetooth command after a force-stop, a crash, a reboot or a lost connection. Many devices keep their last level when the link drops. Velvet warns the user to switch the device off manually whenever a stop is not acknowledged, and after any interrupted session.
- No Lovense device-side watchdog or timeout is documented, and none has been verified.
- Android 11 needs location services switched on for BLE scanning. Velvet requests location permission only on Android 11, and declares `neverForLocation` on Android 12 and later.
