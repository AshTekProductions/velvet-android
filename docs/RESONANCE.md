# Resonance (music), v1.4.0

Resonance is a local music player inside Velvet. It plays files already on the phone, analyses them as they play and draws a visualiser from the analysis. It is independent of device sessions: music never starts, resumes or stops a session, and nothing in Resonance can reach the session core. (Since 1.5.0 the core can read Resonance's analysis for a follow-music session, on the simulated device only.)

## Architecture

```
Dart UI (lib/ui/resonance/*)
  └─ ResonanceController (lib/resonance)      library, queue, playlists, settings, notices
       ├─ MusicRepository (encrypted DB, schema v4)
       └─ ResonanceBridge ── method channel velvet/resonance
                            ├─ event channel …/state   player snapshots (on change only)
                            ├─ event channel …/scan    indexer batches
                            └─ event channel …/visual  ~30 analysis frames/s while visible and playing
Kotlin (android/…/resonance)
  ResonanceBridge (activity)  ── MediaController ──►  ResonanceService (MediaSessionService)
  ResonanceLibrary (SAF indexer, worker thread)          └─ ExoPlayer (ResonancePlayerFactory)
                                                              audio: decoder → ResonanceProcessor → AudioTrack (volume)
                                                                              ├─ MusicAnalyser → AnalysisHub
                                                                              └─ Equaliser
```

- **Playback:** AndroidX Media3 1.11.1 (`ExoPlayer` and `MediaSessionService`). This gives background playback, the media notification, lock-screen and Bluetooth/headset controls, audio focus (`handleAudioFocus = true`, so music pauses for calls and resumes when they end) and `handleAudioBecomingNoisy` (music pauses when headphones are unplugged or a Bluetooth headset disconnects). The service is a `mediaPlayback` foreground service, used only while music plays.
- **Local only:** `ContentOnlyDataSource` refuses any URI that isn't `content://`, before any I/O. There is no network data source.
- **Processing order:** decoder → `ResonanceProcessor` (mono mix → `MusicAnalyser`, then the 6-band `Equaliser`) → `AudioTrack`. Player volume is applied after the processors, in the audio sink. Silent Resonance therefore sets the player's volume to 0: analysis sees the full signal, position keeps advancing, and Android's media volume is never read or written. Resonance's own volume slider uses the same player volume.
- **Timing:** analysis runs ahead of what is heard (audio is buffered). `AnalysisHub` keeps a short history keyed to the item timeline, and the visual feed reads the frame for the position being heard now. Transient flags (onsets) between two reads are merged, so a 33 ms reader doesn't miss hits. After a seek or track change, old analysis is discarded.
- **State:** the bridge publishes a snapshot when the player reports a change (`Player.Listener.onEvents`, session extras). There is no polling, and the UI interpolates the position between snapshots. The queue is sent only when it changes. The first snapshot after the controller connects always includes it.
- **Library:** `ResonanceLibrary` walks granted folder trees with `DocumentsContract` on one low-priority worker thread. It reads tags and duration with `MediaMetadataRetriever` and caches embedded cover art as small JPEGs in app storage. Files whose size and modification time haven't changed since the last scan are not reopened.

## Storage (schema v4)

The v3 → v4 migration adds four tables to the encrypted database: `music_sources`, `music_tracks`, `music_playlists` and `music_playlist_items`. It changes no existing table. Favourites, play counts, last played and long-track resume positions are columns on `music_tracks`.

- **Missing files:** files that disappear are marked `missing`, not deleted, so playlists survive a moved SD card. A file that returns at the same place is restored, and a moved file is matched by name, size and modification time.
- **Unreadable files:** `unreadable` files (corrupt, or a codec the phone lacks) are kept, marked and skipped during playback.
- **Settings:** Resonance settings (volume, Silent, equaliser, visualiser, tab visibility) are a JSON entry in the settings table.
- **Backups and wipes:** the music library is **not** included in encrypted backups, because it points at files on this phone. *Remove music library* and *Wipe All Data* delete the music tables and artwork, and release every persisted SAF grant. Music files are never modified or deleted.
- **Player resume state:** the native `ResumeState` file holds the queue and position so playback can be restored after the process ends. It only accepts `content://` URIs, and a wipe deletes it.

## Privacy

- No new permissions except `FOREGROUND_SERVICE_MEDIA_PLAYBACK`.
- No storage-wide permission: access is per folder or file, through the system picker, and persisted only for what the person chose.
- No `RECORD_AUDIO` and no microphone use: analysis reads only the decoded audio of the file being played.
- No streaming, accounts, online lookups or telemetry, and no Dart networking. `Build_APK.bat` rejects any permission that isn't in `tools/release/allowed-permissions.txt`.

## Safety relationship to sessions

- Resonance's player and service have no reference to `VelvetCore`. The tests check that every music action makes no core call. Since 1.5.0 the core may read the analysis for a follow-music session (below), on the simulated device only.
- Music never starts, resumes or stops a session. Ending a session doesn't stop music, and music doesn't keep a session alive.
- During a session, compact music controls appear at the end of the scrollable session details. They are never pinned and never placed near Pineapples, and Pineapples works the same with music queued (tested on several screen sizes).
- Audio runs on Media3's own playback thread and the main thread. The session tick, limits, emergency stop and BLE pipeline run on the core thread, so music cannot delay them.

## Following the music: simulated device, and the Edge 2 since 1.7.0 (beta)

A session can be started with *Follow music* (Now Playing or Home, shown only when the connected device may follow music). Output then follows the analysis of the music being heard: low hits and bass on motor 1, snare-like and cymbal-like hits plus mid and treble on motor 2, over a floor set by the music's loudness. Every session cap applies as usual, and paused music drives nothing (0%).

- **Physical devices: only models whose stop has been checked on real hardware.** Since 1.7.0 that is the Edge ("P"; an Edge 2 passed the stop checks on 2026-12-07; the original Edge reports the same code). Every other model is refused by the native core whatever the UI asks. Music timing on the Edge 2 has not been physically checked yet (PHYSICAL_VALIDATION.md, E-H), so it is labelled beta.
- Music still never starts a session. Starting music during a normal session doesn't change the pattern, and pausing music in a follow-music session drops output to 0 without ending the session.
- The follower reads the analysis through its own cursor, so the visualiser keeps working unchanged.
- Diagnostics show the music signal path: follower status, analysis frames and hits used, frames committed and held, the newest analysis position, the player position, and whether music on physical devices is allowed (false).
- Verified: automated (`follow-music sessions are refused on physical devices and allowed on the simulation`, Dart `follow music asks the core for a music-sourced session`) and on the emulator with the simulated device (paused music → both motors 0%). Not verified with real hardware, and real-world timing is not measured.

## Analysis accuracy (synthetic fixtures, JVM tests)

These are estimates from the sound alone. "Low hit", "snare-like" and "cymbal-like" describe where a hit's energy sits in the spectrum, not which instrument played it.

| Measure | Result | Fixture |
|---|---|---|
| Onset timing | mean −6.5 ms, worst 11.6 ms (one hop is 11.6 ms at 44.1 kHz) | click track |
| Onset recall | ≥ 95% with ≤ 1 false detection | click track |
| Tempo, steady clicks | 90 → 90.1, 120 → 120.1, 140 → 139.9 BPM | 14 s click patterns |
| Tempo change 100 → 132 BPM | reported 4.75 s after the change | click pattern |
| Kick / snare / hat separation | recall 1.0 each; snares flagged as cymbal-like 12% | isolated synthetic hits |
| Drum loop, 110 BPM | kick and snare recall 1.0, tempo 110.0 | synthetic loop |
| Drums over a sustained chord and noise | kick, snare and hats 1.0, no false kicks, **tempo 191.7 (wrong octave)** | synthetic mix |
| End to end (analyser → hub → 33 ms reader 200 ms behind) | 540 reads, 0 misses, 36 low hits for about 35 beats | 120 BPM click |

**Known limitations**

- Tempo can lock onto double or half time on dense material (see above). The UI shows tempo only when confidence is at least 0.3, and otherwise says "Finding the tempo…".
- Real recordings are more varied than synthetic fixtures. Bass-heavy electronic music can light "Low hit" on sustained bass notes, and soft acoustic music may not trigger hits at all. Accuracy on real music has not been measured.
- FFT size is 2048 (4096 above 48 kHz), with a 75% overlap (hop = 512).

## Performance (emulator only; not a Pixel 5 measurement)

These measurements come from an x86_64 emulator (Pixel 5 profile, host GPU). Emulator graphics run through translation, so rendering costs are overstated. CPU is a percentage of one core.

| Situation | App CPU |
|---|---|
| Music playing, screen off (analysis running, no frames sent) | ~1% |
| Music playing, Home or Settings, ambient effects off | ~1% |
| Music playing, Now Playing or Resonance tab visualiser | ~40% (raster thread) |
| Any screen with the existing ambient smoke background (pre-existing since 1.1) | ~60–70% |
| Analyser alone, JVM | 60 s of audio in 1.08 s (≈ 56× real time) |

- **Memory:** total PSS is about 136–144 MB while playing, with 610 tracks indexed.
- **Scanning:** indexing 600 new MP3s took under 95 s on the emulator. A rescan of unchanged files took under 10 s.
- **Battery:** the visualiser redraws only when an analysis frame arrives (≤ 30/s), inside a `RepaintBoundary`. Frames are sent only while Velvet is visible, music is playing and a visualiser is on screen. Hidden tabs and covered routes unsubscribe. With the screen off, only decoding and analysis run.
- **Outstanding:** Pixel 5 CPU, battery-drain and thermal measurements on real hardware.

## Verified on the emulator (Android 14, release-signed build)

- Upgrading from 1.2.0 keeps all data and shows What's new.
- Folder import via SAF works. Non-audio files are ignored, and a corrupt MP3 is marked "Can't be read".
- These formats played: MP3, FLAC (with embedded art), WAV, AAC, M4A, Ogg Vorbis and Opus.
- Queue restoration, Silent Resonance on and off (position continuous, system media stream never muted), lock-screen playback, and an incoming call (paused, then resumed after the call).
- Remove a folder: Velvet's persisted grant is released.
- The visualiser and analysis read-out track the click fixture (≈ 120 BPM, low hits lit) while Silent Resonance is on.
- Emulator verification found two bugs, both fixed:
  - Event streams were shared incorrectly, so the visualiser froze.
  - The queue was lost after reopening Velvet, so the mini-player vanished.

**Not verified (needs physical hardware):**

- Real Bluetooth headsets and car controls.
- Wired headphone unplugging.
- Performance and battery on a Pixel 5.
- Real music libraries on SD cards or USB storage.
- TalkBack: the emulator's accessibility snapshot via uiautomator lagged one dump behind. The rendered screen was correct, but this has not been checked with TalkBack itself.
- An emulator is not proof of hardware compatibility.

## Licences

Media3 and its runtime dependencies (Guava 33.3.1-android, failureaccess, JSpecify, Error Prone annotations) are Apache-2.0. The full text ships in `assets/licences/Apache-2.0-Media3.txt` and is listed under Settings › About › Licences.
