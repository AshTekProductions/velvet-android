# Echo: personal voice recordings (1.5.0)

Echo plays audio recordings the user imports. It is user-controlled: nothing plays unless the user presses play. It is independent of device sessions and of Resonance music, and Pineapples stops it at once.

## Rules

- **Consent, per profile.** Echo is off until the user accepts a plain explanation on the Echo screen. Consent is stored per profile (`echo_profiles.consented_at`). Withdrawing consent stops playback and keeps the recordings. Switching profile stops playback. The explanation also says that associations with a voice can last after Echo is turned off, recordings are deleted or Velvet is uninstalled (1.5.1), and it can be read again from Echo › Voice settings.
- **Never automatic.** Echo never starts on its own and is never triggered by a session, a pattern, music, a timer or learning. There are no hidden, subliminal or scheduled cues. Playback is always shown: a "Voice playing" strip with a stop button appears on the session screen and the Echo screens, and Home's status summary names the playing clip.
- **Never records.** There is no microphone permission. Recordings come only from Android's file picker (SAF `OpenDocument`).
- **Volume never rises by itself.** Previews start at 10% of the recording's level. Echo never changes the phone's media volume. Gain is computed fresh for each clip and never carried upwards.
- **No speaker surprise.** "Headphones only" is on by default: playback is refused without wired, USB or Bluetooth headphones, and a disconnect stops playback immediately (`AUDIO_BECOMING_NOISY` and `AudioDeviceCallback`). Echo also stops when a call starts (audio mode not `NORMAL`, checked every 250 ms while playing).
- **Pineapples.** `EchoEngine` registers an emergency listener on `VelvetCore`. Pineapples calls `stopNow("pineapples")`: the queue is cleared, the processor is silenced, player volume is set to 0 and the player stops. There is no fade. This happens on every Pineapples press, with or without a session.
- **Independent of Resonance.** Echo uses its own ExoPlayer with `handleAudioFocus = false` (`USAGE_MEDIA`, `CONTENT_TYPE_SPEECH`), so it never pauses or ducks music and music never pauses it. It has no reference to the session runtime except the emergency listener and a diagnostics provider.

## Volume mixer

All levels are dB, computed identically in Dart (`EchoMixer`) and Kotlin (`EchoMix`), and tested on both sides.

- Percent to dB: 0% is silence; otherwise `40 × (p/100 − 1)` dB (100% = 0 dB, 50% = −20 dB, 10% = −36 dB).
- Clip gain = recording volume + level matching ("Normalise", on by default: towards −20 dBFS RMS, clamped to ±12 dB, measured at import).
- Applied gain = `min(master + clip, maximum)`; mute or a 0% level is silence. A preview uses the preview level (10% unless changed) plus level matching, ignores master and is still capped by the maximum, so it is always quiet. Mute does not silence a preview the user starts deliberately.
- `EchoDsp` (pure Kotlin, unit-tested) applies the gain with 60 ms smoothing, a fade-in/out envelope (0–3000 ms, defaults 150/250 ms), a peak limiter at −1 dBFS (instant attack, smooth release, then clamped so `peak × gain ≤ limit`) and a final hard clip.

## Import and storage

- Files are copied into `noBackupFilesDir/echo/<random32>.<ext>`. The original is never modified. Limits: 25 MB and 10 minutes. Unreadable, corrupt or unsupported files are refused with a plain message.
- Peak and RMS are measured at import by decoding with `MediaExtractor` and `MediaCodec`.
- Native code accepts only file names matching `^[A-Za-z0-9_-]{8,64}\.[a-z0-9]{2,5}$` inside the Echo directory (`EchoFileDataSource`), so no other path can be played.
- Database schema v5 adds `echo_profiles` (settings and consent per profile) and `echo_recordings` (name, file, length, levels, trim, volume, preview level). No existing table is changed.
- Orphan files are pruned when Echo starts and when profiles are deleted. Wipe All Data removes the directory.

## Backups

Encrypted backups can include Echo (a separate checkbox): settings, consent and recordings, with audio as base64 within an 8 MiB budget. Restored files are written before the database transaction and deleted again if it fails. Restoring the same backup twice does not duplicate recordings (matched by name and length).

## Diagnostics

The diagnostics centre's Echo section shows whether a clip is playing or previewing, the queue, clips played, the last stop reason (for example `pineapples`, `headphones-disconnected`, `call`), the last error, the route, headphones-only, mute, master and maximum levels, target and applied gain, and audio focus. It contains no file names.

## Verified

- **Automated:** `EchoDspTest` and `EchoMixTest` (Kotlin) cover gain, fades, the limiter and mix rules. `test/echo_test.dart` (Dart) covers the mixer, consent per profile, import errors, rename and delete, backup round-trip with audio, profile switching, layouts at text ×1 and ×2 on six screen shapes, and the session voice picker with Pineapples.
- **Emulator (Android 14, release-signed build, no physical device):**
  - Import of AAC and WAV clips worked. A 20-minute WAV was refused as too large and a corrupt MP3 as unreadable.
  - Playback was refused with "headphones only" on and no headphones.
  - With headphones-only turned off, the clip played as a `CONTENT_TYPE_SPEECH` track alongside the paused music track.
  - During a simulated session, one Pineapples press removed the speech track within 0.3 s, and diagnostics recorded "Last stop: pineapples".
- **Not verified:** real headphones (wired unplug, Bluetooth disconnect), a real phone call, TalkBack on a phone, perceived loudness.
