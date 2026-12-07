# Preference coverage matrix (1.5.0)

Each setting the user can change, where it is stored, what the engine actually receives, which code uses it, when it takes effect, and how that is verified. "Next session" means a running session keeps its pattern; "Immediate" means it reaches a running session within one tick (250 ms) or at once.

Verification kinds: **A** = automated test, **S** = simulated device on the emulator, **P** = physical device. No row is physically verified (P) in this build.

## Session preferences (Preferences tab, per profile)

| Preference | UI control | Stored as | Effective value sent | Consumer | Expected behaviour | Applies | Verified |
|---|---|---|---|---|---|---|---|
| Intensity style | 3 tiles: Slow Build, Medium, High | `profiles.preferences_json` `style` | `PatternSpec.style` | `PatternEngine` build curve | Rises from the starting level towards the limit over about 5 min (Slow Build), 2½ min (Medium) or under 1 min (High) | Next session | A: `styles build up at different speeds`, `every session preference reaches the engine request`; S: levels rose over a session |
| Vibration pattern | 3 tiles: Steady, Fluctuating, Intense | `waveform` | `PatternSpec.waveform` | `PatternEngine` texture | Clearly different textures: smooth, varying, sharp pulses | Next session | A: `each waveform has clearly different texture`, `every session preference reaches the engine request` |
| Pattern flow | 3 tiles: Rising, Falling, Wave | `flow` | `PatternSpec.flow` | `PatternEngine` cycle shape | Rising and falling cycles move in opposite directions; wave swells and ebbs. Cycle length and depth vary, so the rhythm never repeats exactly | Next session | A: `rising and falling flows move in opposite directions within a cycle`, `flow cycles differ in length and depth…` |
| Session mode | 2 tiles: Adaptive, Sadistic | `mode` | `PatternSpec.mode`; Adaptive also changes `targetLevel` from learned feedback | `PreferenceLearner.adaptiveTarget` (Dart, between sessions); `PatternEngine` surges (Sadistic) | Adaptive learns from ratings between sessions and never surges to the limit; Sadistic adds brief surges up to the limit | Next session | A: `sadistic surges to the limit and adaptive never does`, learner tests |
| Transitions | 4 tiles: Instant, Gentle, Smooth, Flowing | `transition` | `transition` argument of `startSession` | `SessionRuntime` per-channel shaper | How quickly output moves between levels. Pineapples and every safety stop bypass it | Next session | A: `smooth transitions never jump`, `instant transitions keep the old abrupt behaviour available`, `Pineapples during a coordinated transition stops both motors at once` |
| Starting intensity | Slider 10–100% of the limit | `startingIntensityPercent` | `PatternSpec.targetLevel` (as sent for Sadistic; adjusted by learning for Adaptive) | `PatternEngine` opening level | Session opens at that share of the limit, then builds | Next session | A: `the starting level changes the opening of a session`, `every session preference reaches the engine request` |
| Motor on/off (two-motor devices) | Switch per motor | `channels[model][i].enabled` | `SessionLimitsRequest.channelShares[i]` = 0 | `SafetyController.channelCaps` | A motor switched off receives 0. All off refuses to start | Immediate on save | A: `switching motor 1 off drives only motor 2`, `every motor switched off refuses to start` |
| Motor limit (two-motor devices) | Slider 10–100% per motor | `channels[model][i].limitPercent` | `channelShares[i]` | `SafetyController.channelCaps` (overall cap × share) | That motor never exceeds its share of the overall limit; the pattern keeps its shape inside it | Immediate on save | A: `every channel stays under the global cap and its own limit`, `a channel limit lowered mid-session applies immediately`, `a lower motor limit keeps the pattern's shape` |

## Session controls (during a session)

| Control | Effect sent | Applies | Verified |
|---|---|---|---|
| Intensity − / + | `updateSpec(targetLevel ± step)`; never above the limit | Immediate | A |
| More Like That | Records explicit positive feedback (used by Adaptive from the next session) | Next session | A |
| Never Again | Records negative feedback and switches to a different pattern now | Immediate | A |
| Surprise Me | Switches to a different texture now; not recorded as feedback | Immediate | A |
| Follow music | Output follows Resonance analysis. Allowed on the simulated device and on models whose stop is physically validated (the Edge since 1.7.0); refused on every other physical device | Chosen at start | A: `follow-music sessions are refused on physical devices…`; S: motors at 0% with music paused |
| Pineapples | Ends the session, revokes the output token, stops every motor, stops Echo | Immediate | A: `EmergencyStopTest`; S: emulator |

## Safety settings (Settings › Safety, profile boundaries)

| Setting | Stored as | Effective value | Applies | Verified |
|---|---|---|---|---|
| Intensity limit | settings / profile boundaries (minimum of both) | `SessionLimitsRequest.intensityCap` | Immediate (can rise or fall mid-session) | A |
| Session length | settings / profile boundaries | `sessionLimit` | Immediate, but can only shorten a running session | A |
| Daily allowance | settings / profile boundaries | `dailyRemaining`, summed across all profiles | Fixed at session start | A |
| Check-in interval | wellbeing settings | `checkInInterval` | Immediate | A |
| 60-minute hard limit, battery ≤ 15% stop | not configurable | `SafetyController` constants | Always | A |

## Echo settings (Echo › Settings, per profile)

All Echo settings apply immediately to the clip playing, without touching sessions: master volume, maximum, mute, normalise, limiter, fade in, fade out, headphones only. Per-recording volume and preview level apply immediately to that recording. Verified: A (`test/echo_test.dart`, `EchoDspTest`, `EchoMixTest`); S (emulator).

## Where to see effective values

Settings › Developer diagnostics › *Effective preferences* lists each preference as the engine will receive it and whether it applies now or next session. *Engine* shows the running pattern's build progress, cycle, flow and texture factors and surges, and the output graph shows requested and actual level per motor.
