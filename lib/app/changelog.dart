import 'package:flutter/foundation.dart';

/// One release's "What's new" notes, shown once after updating.
@immutable
class ChangelogEntry {
  const ChangelogEntry({
    required this.versionName,
    required this.versionCode,
    required this.changes,
  });

  final String versionName;

  /// Must match the `+N` build number in pubspec.yaml for this release.
  final int versionCode;
  final List<String> changes;
}

/// Newest first. Add an entry for every release that has user-visible
/// changes; the first entry is the one shown after an update.
const List<ChangelogEntry> changelog = <ChangelogEntry>[
  ChangelogEntry(
    versionName: '1.7.0',
    versionCode: 13,
    changes: <String>[
      'Follow Music now works with the Lovense Edge 2 (beta). Its emergency '
          'stop has been checked on a real Edge 2; music timing on the device '
          'is still being checked. Pineapples stops it at once.',
      'Start it from Now Playing or Home with "Follow music (beta)". Music '
          'never starts a session by itself, and pausing the music stills the '
          'motors.',
      'Every other device stays on patterns only until its stop has been '
          'checked on real hardware.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.6.0',
    versionCode: 12,
    changes: <String>[
      'Pineapples: the stop now reaches Bluetooth faster. Velvet asks Android '
          'for a fast connection during sessions, and motor writes no longer '
          'pile up ahead of a stop.',
      'Pineapples is also in the profile switcher during a session, and '
          'Diagnostics shows a millisecond timeline of every stop.',
      'Resonance is now a plain music player: Songs, Albums, Artists and '
          'Playlists (with Favourites and Recently played), search, and a '
          'cleaner Now Playing screen with queue, volume and Silent Resonance.',
      'Analysis details moved to Settings › Developer diagnostics.',
      'Home shows the preferences your next session will use.',
      'Still a controlled-validation beta: nothing has been checked on a '
          'physical device. Following the music works only with the simulated '
          'device. Always be ready to switch your device off by hand.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.5.1',
    versionCode: 11,
    changes: <String>[
      'Echo\'s explanation now says plainly that hearing a voice often during '
          'intimate moments can build an association with it, and that this can '
          'last after Echo is turned off, recordings are deleted or Velvet is '
          'uninstalled.',
      'You can read the explanation again at any time in Echo › Voice settings.',
      'Still a controlled-validation beta: stopping has been tested only in '
          'automated tests and on the simulated device, not with a physical '
          'device. Always be ready to switch your device off by hand.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.5.0',
    versionCode: 10,
    changes: <String>[
      'Controlled-validation beta. The stop has been tested only in automated '
          'tests and on a simulated device, not with a physical device. Always be '
          'ready to switch your device off by hand.',
      'Pineapples rebuilt: one press ends the session, cancels every queued '
          'motor command, sends the stop to every motor twice and stops any '
          'voice. Pressing again is always safe. The stopped screen says '
          'plainly whether the device answered the stop.',
      'Sessions vary more: patterns now build towards your limit, change '
          'shape over time and use both motors independently on two-motor '
          'devices. Preferences now say when each change takes effect.',
      'New: Echo, your own voice recordings. Import audio files, trim, rename '
          'and set each clip\'s level. Master volume, a maximum, mute, a limiter '
          'and fades. Preview starts quiet and Echo never raises your volume. '
          'Headphones-only by default; it stops if headphones disconnect or a '
          'call starts. Off until you agree to it, per profile.',
      'New: Home shows a plain summary of your device, profile, music and '
          'voice. A clearly labelled simulated device in Developer diagnostics '
          'lets you try everything without controlling anything physical.',
      'Developer diagnostics now shows what the session engine is doing, an '
          'output graph, every command and its answer, and each stop step, '
          'with an export that leaves out personal data.',
      'Following the music works only with the simulated device in this '
          'build. Your profiles, preferences, history, music and settings are kept.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.4.0',
    versionCode: 9,
    changes: <String>[
      'New: Resonance, a music player for music already on your phone. Add a '
          'folder or single tracks; Velvet reads them where they are and never '
          'copies, uploads or streams them. MP3, FLAC, WAV, AAC, M4A, Ogg and Opus.',
      'Library with search, sorting, albums, artists, favourites, recently '
          'played, playlists and a queue. Missing or damaged files are marked, '
          'not silently dropped.',
      'Playback continues in the background and on the lock screen, with '
          'notification and headphone controls, its own volume and an equaliser.',
      'Resonance analyses rhythm, bass, dynamics and tempo as music plays and '
          'shows it as a visualiser. Silent Resonance mutes the music without '
          "pausing it; your phone's volume is never changed.",
      'Music is independent of device sessions: it never starts, resumes or '
          'stops one, and Pineapples always comes first. You can hide the '
          'Resonance tab in its settings.',
      'Beta. No device has been tested on physical hardware yet. Your '
          'profiles, preferences, history and settings are kept.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.3.2',
    versionCode: 8,
    changes: <String>[
      'Beta build for testing with real devices. It has not yet been '
          'confirmed to work with a physical device.',
      'Some devices may not answer motor commands with "OK". If a device has '
          'never answered one but still answers Velvet\'s check, Velvet keeps '
          'driving it. It checks the device every second and ends the session '
          'if two checks in a row go unanswered. Stops are sent twice and shown '
          'as sent, not confirmed.',
      'A device that has answered before and then goes quiet still ends the '
          'session at once.',
      'The Connection report now covers sessions too: motor commands, replies, '
          'stops and faults.',
      'No model has been tested on physical hardware yet. Always be ready to '
          'switch your device off by hand.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.3.1',
    versionCode: 7,
    changes: <String>[
      'Beta build for testing a Bluetooth fix. It has not yet been confirmed '
          'to work with a physical device.',
      'Velvet now keeps a device\'s reply even when it arrives before Android '
          'confirms the request was sent. Previously this could make '
          'identification fail every time.',
      'New Connection report: each step of the last connection attempt, with '
          'a Copy button. Find it under a failed connection on Let\'s Connect or '
          'in Settings › Developer diagnostics. It stays on this phone and leaves '
          'out the device address and serial number.',
      'Each kind of connection failure now has its own message saying exactly '
          'what was sent. No motor commands are sent before a device is identified.',
      'No model has been tested on physical hardware yet. Your profiles, '
          'preferences, history and settings are kept.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.3.0',
    versionCode: 6,
    changes: <String>[
      'Two-motor devices (Edge, Dolce, Flexer) now drive each motor on its own, '
          'with overlapping rises instead of one shared level. In Preferences › '
          'Motors you can switch a motor off or give it a lower limit; neither '
          'can ever go above your overall intensity limit.',
      'Changes in intensity are smoothed. Choose Instant, Gentle, Smooth or '
          'Flowing in Preferences › Transitions. Pineapples and safety stops are never '
          'smoothed: all motors are told to stop at once.',
      'Session history shows what each motor did, and learning takes into '
          'account whether your feedback was given on a one- or two-motor device. '
          '"Never again" always applies to every device.',
      'Turning Bluetooth on from Velvet is more reliable: one prompt, and Velvet '
          'waits until Android confirms Bluetooth is on before looking for devices.',
      'No model has been tested on physical hardware yet. Your profiles, '
          'preferences, history and settings are kept.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.2.1',
    versionCode: 5,
    changes: <String>[
      'Turning Bluetooth on from Velvet is more reliable. Velvet asks once, waits '
          'until Android confirms Bluetooth is fully on, and only then looks for '
          'devices. Declining simply leaves Bluetooth off.',
      'Velvet no longer restarts from the home screen when a Bluetooth accessory '
          'connects or a display setting changes while it is open.',
      'If Bluetooth is switched off while Velvet is looking for devices, it says '
          'so instead of continuing to show "Scanning".',
      'Your profiles, preferences, history and settings are unchanged.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.2.0',
    versionCode: 4,
    changes: <String>[
      'More Lovense models can be connected: Edge and Edge 2, Dolce, Lush Anal, '
          'Ridge (vibration only) and Flexer (firmware 3 or later).',
      'Two-motor models are driven together. A stop is only reported as confirmed '
          'when every motor confirms it.',
      'Settings › About › Supported devices lists every known model with an honest '
          'status. None has been tested on physical hardware yet, so please be ready '
          'to switch your device off by hand.',
      'If a device can’t be used, the reason now appears next to that device when '
          'pairing, and Velvet confirms nothing was sent to it.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.1.1',
    versionCode: 3,
    changes: <String>[
      'Landscape works properly: every screen has a dedicated sideways layout, '
          'with navigation down the side and decorations scaled to fit. Turning '
          'your phone never interrupts a session, and Pineapples stays in view.',
      'Optional software updates. Velvet is still offline by default and every '
          'time it starts. If you choose, Settings › Internet access & updates can '
          'check the official Velvet releases on GitHub. Updates are verified '
          'before Android asks you to install them, and your data is kept.',
      'Velvet never uploads your profiles, preferences, devices or history. '
          'GitHub only sees ordinary connection details, such as your IP address, '
          'when you check.',
      'Larger text no longer makes the Pineapples label wrap.',
    ],
  ),
  ChangelogEntry(
    versionName: '1.1.0',
    versionCode: 2,
    changes: <String>[
      'Fixed a layout fault where the navigation bar filled the screen and '
          'hid the Home, Archive, Preferences and Settings content.',
      'Screens now match the approved design more closely: page titles are '
          'centred under the crest, the Velvet title sits clear of the chains, '
          'and preference options line up evenly.',
      'If Velvet cannot finish starting, it now shows a recovery screen with '
          'Try again and Pineapples instead of loading forever. Your data is '
          'never changed by this.',
      'If part of a screen ever fails to draw, Velvet now shows a short '
          'message in its place instead of a blank area.',
      'Your safety limits, encrypted data and settings are unchanged.',
    ],
  ),
];
