# Physical validation checklist (1.7.0 controlled-validation beta)

Nothing in 1.6.0 has been verified with a physical device. This checklist covers what must be observed on real hardware before any claim of physical validation. `safetyValidated` stays `false` for every model until these pass and the evidence is reviewed.

**Before starting**
- Use Velvet 1.6.0 (Settings shows "Version 1.6.0"). Phone battery above 30%.
- Hold the device in your hand or have it on a surface where you can see and feel it. Be ready to switch it off by hand at any moment.
- Check that Home does **not** say "Simulated device". A simulated session proves nothing physical.
- After each test, open Developer diagnostics and use **Save** (or **Copy**) at the end of the page (it leaves out addresses, names and serial numbers). Keep the reports to send with your results. Do not post them publicly.

## 0. Follow Music on the Edge 2: A-D passed on 1.6.0 (reported 2026-12-07); E-H next, on 1.7.0

Follow Music is locked per model. It unlocks for the Edge 2 only when these pass; then the Edge model is marked physically validated in a new build, and nothing else changes. Use normal sessions (not music). Do each 3 times. After each press: Developer diagnostics › Stop lifecycle › **Save**.

| # | Do | Pass | Fail |
|---|---|---|---|
| A | Medium session, both motors running, press Pineapples once | Both motors silent within 0.5 s, every time. Stop lifecycle ends "Stop result: ACKNOWLEDGED" or "COMMAND_SENT" | Any motor still running after 0.5 s, or a second press needed |
| B | Same, intensity raised to maximum with + | As A | As A |
| C | Same, but press within 1 s of starting | As A | As A |
| D | Turn the toy off mid-session | Session ends; Velvet never says the device acknowledged the stop | Velvet reports ACKNOWLEDGED |

If a motor runs on past 0.5 s, the saved report shows where the time went: "touch to native" (app), "+N ms … transmitted" (Android Bluetooth), "answered OK" (device). Send the report either way.

**On 1.7.0 (Follow Music on the Edge 2), still to do:** play a track with a clear beat, start Follow music from Now Playing.
- E: motors pulse with the beat within about a quarter of a second, and both motors are used.
- F: pause the music: both motors stop within 1 s; resume: they follow again.
- G: press Pineapples while following: as A.
- H: 10 minutes of following with no "session ended" error.

## 1. Emergency stop (release blocker)

For each: start a session at Medium style, wait until both motors are clearly running, then act. Record what you **feel**, what the stopped screen says, and the diagnostics *Stop lifecycle*.

| # | Action | Pass when |
|---|---|---|
| 1.1 | Press Pineapples once, early in a session | Both motors stop within about half a second. Stopped screen appears. |
| 1.2 | Press Pineapples once while intensity is high (use +) | As 1.1. |
| 1.3 | Press Pineapples during a transition (just after Surprise Me) | As 1.1; no easing down. |
| 1.4 | Press Pineapples three times quickly | As 1.1; nothing restarts. |
| 1.5 | On the stopped screen, press Pineapples again | Device stays still; caption says what was sent and whether it answered. |
| 1.6 | Notification › Stop session with the screen off | Both motors stop. |
| 1.7 | Switch the toy off during a session | Session ends with a connection-lost message; Velvet never claims it stopped the device. |
| 1.8 | Settings › Safety limits › Session length at 5 min; let a session run out | Motors stop at the limit. |
| 1.9 | Compare stopped-screen wording with what you felt | If it says "Device acknowledged stop" while the device is still vibrating, that is a failure: report it at once. "Sent, not answered" with a still device is honest but means Velvet cannot confirm stops for this device. |
| 1.10 | During a session open the profile chip (switcher) and press its Pineapples | As 1.1. |

**Stop timing (1.6.0).** After each press, Developer diagnostics › *Stop lifecycle* lists every step with "+N ms" since the press: "touch to native" (app input), "Session invalidated", "Vibrate1:0; / Vibrate2:0; transmitted" (handed over and confirmed by Android), "answered OK" (device reply) and "Stop result". Note the time at which you *felt* the motors stop. If both motors were transmitted within about 100 ms but kept vibrating noticeably longer, the delay is in the radio link or the device, not in Velvet: report it with the saved report.

## 2. Edge 2 (two motors)

| # | Action | Pass when |
|---|---|---|
| 2.1 | Start a session; watch *Motor 1 % · Motor 2 %* | Both motors run and feel independent (not mirrored). |
| 2.2 | Preferences › Motors: switch Motor 1 off, save, start | Only one motor runs. Note which physical motor it is. |
| 2.3 | Repeat with Motor 2 off | The other motor runs. |
| 2.4 | Lower one motor's limit to 30% during a session, save | That motor softens within a second. |
| 2.5 | Diagnostics › Command counts during a session | Note OUTPUT *to radio / written / answered*. If *answered* stays 0, the device does not acknowledge motor commands: record this. |

## 3. Session variety

| # | Action | Pass when |
|---|---|---|
| 3.1 | Run 5 minutes at Slow Build, Fluctuating, Wave | Output rises over time and changes shape; it does not feel like one repeating loop. |
| 3.2 | Compare Steady, Fluctuating and Intense | Clearly different textures. |
| 3.3 | Starting intensity 20% vs 80% | The opening feels clearly different. |

## 4. Echo and music (no device needed)

| # | Action | Pass when |
|---|---|---|
| 4.1 | Play a voice with wired or Bluetooth headphones, then unplug or disconnect them | Voice stops at once; nothing comes from the speaker. |
| 4.2 | Play a voice, then take a phone call | Voice stops. |
| 4.3 | Play a voice during a session, press Pineapples | Voice stops at once, together with the session. |
| 4.4 | Preview a new recording | Starts quietly. |
| 4.5 | Play music in Resonance and start a session normally | The session does **not** follow the music. "Follow music" is offered only for the simulated device. |
| 4.6 | Resonance › + › import a song (e.g. a track of your own), play it, seek, pause, skip | Plays, seeks and pauses normally; Now Playing shows "Follow Music: not available with a real device yet". |

## Report back

For each row: pass or fail, what you felt, and the saved diagnostics report for any failure. Physical validation is claimed only for rows that passed on the named model and firmware.
