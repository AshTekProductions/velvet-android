import 'package:flutter/services.dart';

import 'resonance_models.dart';

/// A track handed to the player. [id] is the library id; the URI is the
/// content:// URI the person granted.
class QueueEntry {
  const QueueEntry({
    required this.id,
    required this.uri,
    required this.title,
    this.artist,
    this.album,
    this.artPath,
    this.durationMs,
  });

  final int id;
  final String uri;
  final String title;
  final String? artist;
  final String? album;
  final String? artPath;
  final int? durationMs;

  Map<String, Object?> toMap() => <String, Object?>{
    'id': '$id',
    'uri': uri,
    'title': title,
    'artist': artist,
    'album': album,
    'art': artPath,
    'durationMs': durationMs,
  };
}

class ScanResult {
  const ScanResult({
    required this.found,
    required this.unreadable,
    required this.cancelled,
  });

  final int found;
  final int unreadable;
  final bool cancelled;
}

/// A batch of indexer results for one folder.
class ScanBatch {
  const ScanBatch(this.folderUri, this.tracks, this.scanned);
  final String folderUri;
  final List<ScannedTrack> tracks;
  final int scanned;
}

/// Resonance's native side: the Storage Access Framework, the indexer and the
/// Media3 playback service. Nothing here can reach the device core.
abstract interface class ResonanceBridge {
  /// Connects to the playback service. Returns false if it couldn't.
  Future<bool> connect();

  /// Player snapshots (see [PlayerSnapshot.fromMap]). Snapshots after a queue
  /// change also carry the queue include the queue as library ids (`queue`) and the
  /// playback order (`order`); see [MethodChannelResonanceBridge].
  Stream<Map<Object?, Object?>> get rawStates;
  Stream<ScanBatch> get scanBatches;

  /// About 30 frames a second while listened to, Velvet is visible and music
  /// plays. Cancel the subscription when the visualiser isn't on screen.
  Stream<VisualFrame> get visualFrames;

  /// Opens the system picker for audio files. Empty if cancelled.
  Future<List<ScannedTrack>> pickFiles();

  /// Opens the system folder picker. Null if cancelled or refused.
  Future<({String uri, String name})?> pickFolder();
  Future<ScanResult> scanFolder(
    String folderUri,
    Map<String, (int, int)> known,
  );
  Future<void> cancelScan();
  Future<Map<String, bool>> available(List<String> uris);
  Future<List<String>> grants();
  Future<void> release(String uri);
  Future<void> pruneArtwork(Set<String> keep);
  Future<String> artDirectory();

  Future<void> setQueue(
    List<QueueEntry> items, {
    int index = 0,
    int positionMs = 0,
    bool play = true,
  });
  Future<void> addToQueue(List<QueueEntry> items, {required bool next});
  Future<void> removeFromQueue(int index);
  Future<void> moveInQueue(int from, int to);
  Future<void> play();
  Future<void> pause();
  Future<void> next();
  Future<void> previous();
  Future<void> seek(int positionMs);
  Future<void> seekToIndex(int index);
  Future<void> setShuffle(bool enabled);
  Future<void> setRepeat(RepeatMode mode);
  Future<void> setAudio({
    double? volume,
    bool? muted,
    double? sensitivity,
    bool? equaliserEnabled,
    List<double>? equaliserGains,
  });

  /// Stops playback, clears the queue, releases every folder and file grant
  /// and deletes artwork and the resume file.
  Future<void> wipe();
}

class MethodChannelResonanceBridge implements ResonanceBridge {
  static const MethodChannel _m = MethodChannel('velvet/resonance');
  static const EventChannel _state = EventChannel('velvet/resonance/state');
  static const EventChannel _scan = EventChannel('velvet/resonance/scan');
  static const EventChannel _visual = EventChannel('velvet/resonance/visual');

  late final Stream<Map<Object?, Object?>> _raw = _state
      .receiveBroadcastStream()
      .map((Object? e) => e! as Map<Object?, Object?>);

  @override
  Future<bool> connect() async =>
      (await _m.invokeMethod<bool>('connect')) ?? false;

  @override
  Stream<Map<Object?, Object?>> get rawStates => _raw;

  // One Dart stream per event channel, shared by every listener. Each
  // receiveBroadcastStream() call subscribes natively again, and the first of
  // several listeners to cancel would then stop the events for all of them
  // (found on the emulator: hiding the Resonance tab froze Now Playing).
  late final Stream<ScanBatch> _scans = _scan.receiveBroadcastStream().map((
    Object? e,
  ) {
    final Map<Object?, Object?> m = e! as Map<Object?, Object?>;
    return ScanBatch(m['folder']! as String, <ScannedTrack>[
      for (final Object? t in m['tracks']! as List<Object?>)
        ScannedTrack.fromMap(t! as Map<Object?, Object?>),
    ], (m['scanned'] as int?) ?? 0);
  });

  late final Stream<VisualFrame> _visuals = _visual
      .receiveBroadcastStream()
      .map((Object? e) => VisualFrame.fromMap(e! as Map<Object?, Object?>));

  @override
  Stream<ScanBatch> get scanBatches => _scans;

  @override
  Stream<VisualFrame> get visualFrames => _visuals;

  @override
  Future<List<ScannedTrack>> pickFiles() async {
    final List<Object?> list =
        await _m.invokeMethod<List<Object?>>('pickFiles') ?? const <Object?>[];
    return <ScannedTrack>[
      for (final Object? t in list)
        ScannedTrack.fromMap(t! as Map<Object?, Object?>),
    ];
  }

  @override
  Future<({String uri, String name})?> pickFolder() async {
    final Map<Object?, Object?>? m = await _m
        .invokeMethod<Map<Object?, Object?>>('pickFolder');
    if (m == null) return null;
    return (uri: m['uri']! as String, name: m['name']! as String);
  }

  @override
  Future<ScanResult> scanFolder(
    String folderUri,
    Map<String, (int, int)> known,
  ) async {
    final Map<Object?, Object?> m =
        await _m.invokeMethod<Map<Object?, Object?>>(
          'scanFolder',
          <String, Object?>{
            'uri': folderUri,
            'known': <String, List<int>>{
              for (final MapEntry<String, (int, int)> e in known.entries)
                e.key: <int>[e.value.$1, e.value.$2],
            },
          },
        ) ??
        const <Object?, Object?>{};
    return ScanResult(
      found: (m['found'] as int?) ?? 0,
      unreadable: (m['unreadable'] as int?) ?? 0,
      cancelled: m['cancelled'] == true,
    );
  }

  @override
  Future<void> cancelScan() => _m.invokeMethod<void>('cancelScan');

  @override
  Future<Map<String, bool>> available(List<String> uris) async {
    final Map<Object?, Object?> m =
        await _m.invokeMethod<Map<Object?, Object?>>(
          'available',
          <String, Object?>{'uris': uris},
        ) ??
        const <Object?, Object?>{};
    return <String, bool>{
      for (final MapEntry<Object?, Object?> e in m.entries)
        e.key! as String: e.value == true,
    };
  }

  @override
  Future<List<String>> grants() async =>
      (await _m.invokeMethod<List<Object?>>('grants'))?.cast<String>() ??
      const <String>[];

  @override
  Future<void> release(String uri) =>
      _m.invokeMethod<void>('release', <String, Object?>{'uri': uri});

  @override
  Future<void> pruneArtwork(Set<String> keep) => _m.invokeMethod<void>(
    'pruneArtwork',
    <String, Object?>{'keep': keep.toList()},
  );

  @override
  Future<String> artDirectory() async =>
      (await _m.invokeMethod<String>('artDirectory')) ?? '';

  @override
  Future<void> setQueue(
    List<QueueEntry> items, {
    int index = 0,
    int positionMs = 0,
    bool play = true,
  }) => _m.invokeMethod<void>('setQueue', <String, Object?>{
    'items': <Map<String, Object?>>[
      for (final QueueEntry q in items) q.toMap(),
    ],
    'index': index,
    'positionMs': positionMs,
    'play': play,
  });

  @override
  Future<void> addToQueue(List<QueueEntry> items, {required bool next}) =>
      _m.invokeMethod<void>('addToQueue', <String, Object?>{
        'items': <Map<String, Object?>>[
          for (final QueueEntry q in items) q.toMap(),
        ],
        'next': next,
      });

  @override
  Future<void> removeFromQueue(int index) => _m.invokeMethod<void>(
    'removeFromQueue',
    <String, Object?>{'index': index},
  );

  @override
  Future<void> moveInQueue(int from, int to) => _m.invokeMethod<void>(
    'moveInQueue',
    <String, Object?>{'from': from, 'to': to},
  );

  @override
  Future<void> play() => _m.invokeMethod<void>('play');

  @override
  Future<void> pause() => _m.invokeMethod<void>('pause');

  @override
  Future<void> next() => _m.invokeMethod<void>('next');

  @override
  Future<void> previous() => _m.invokeMethod<void>('previous');

  @override
  Future<void> seek(int positionMs) => _m.invokeMethod<void>(
    'seek',
    <String, Object?>{'positionMs': positionMs},
  );

  @override
  Future<void> seekToIndex(int index) =>
      _m.invokeMethod<void>('seekToIndex', <String, Object?>{'index': index});

  @override
  Future<void> setShuffle(bool enabled) => _m.invokeMethod<void>(
    'setShuffle',
    <String, Object?>{'enabled': enabled},
  );

  @override
  Future<void> setRepeat(RepeatMode mode) =>
      _m.invokeMethod<void>('setRepeat', <String, Object?>{'mode': mode.index});

  @override
  Future<void> setAudio({
    double? volume,
    bool? muted,
    double? sensitivity,
    bool? equaliserEnabled,
    List<double>? equaliserGains,
  }) => _m.invokeMethod<void>('setAudio', <String, Object?>{
    'volume': ?volume,
    'muted': ?muted,
    'sensitivity': ?sensitivity,
    'eqGains': ?equaliserGains,
    if (equaliserGains != null) 'eqEnabled': equaliserEnabled ?? false,
  });

  @override
  Future<void> wipe() => _m.invokeMethod<void>('wipe');
}
