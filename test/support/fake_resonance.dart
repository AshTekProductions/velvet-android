import 'dart:async';

import 'package:velvet/resonance/resonance_bridge.dart';
import 'package:velvet/resonance/resonance_models.dart';

/// Test-only stand-in for Resonance's native side: a tiny in-memory player
/// and a scripted folder indexer. It never touches files or audio.
class FakeResonanceBridge implements ResonanceBridge {
  FakeResonanceBridge({this.connectSucceeds = true});

  bool connectSucceeds;

  final StreamController<Map<Object?, Object?>> _states =
      StreamController<Map<Object?, Object?>>.broadcast(sync: true);
  final StreamController<ScanBatch> _scans =
      StreamController<ScanBatch>.broadcast(sync: true);
  final StreamController<VisualFrame> visual =
      StreamController<VisualFrame>.broadcast();

  // Scripted picker and indexer results.
  List<ScannedTrack> nextPickedFiles = <ScannedTrack>[];
  ({String uri, String name})? nextPickedFolder;
  final Map<String, List<ScannedTrack>> folders =
      <String, List<ScannedTrack>>{};
  final Map<String, bool> availability = <String, bool>{};

  // Recorded state.
  final List<String> calls = <String>[];
  final Set<String> grantSet = <String>{};
  final List<Map<String, Object?>> audioCalls = <Map<String, Object?>>[];
  Map<String, (int, int)>? lastKnown;
  bool wiped = false;

  // The fake player.
  bool connected = false;
  List<QueueEntry> queue = <QueueEntry>[];
  int index = -1;
  bool playing = false;
  int positionMs = 0;
  bool shuffle = false;
  RepeatMode repeat = RepeatMode.off;
  double volume = 1;
  bool muted = false;
  String? problemId;
  int problemCode = 0;
  int problemSeq = 0;

  /// Pushes the current state, optionally with the queue (as the service
  /// does after a queue change).
  void emit({bool withQueue = false}) {
    if (!connected) return;
    _states.add(<Object?, Object?>{
      'connected': true,
      'playbackState': queue.isEmpty ? 1 : 3,
      'playing': playing,
      'playWhenReady': playing,
      'mediaId': index >= 0 && index < queue.length
          ? '${queue[index].id}'
          : null,
      'index': index,
      'positionMs': positionMs,
      'durationMs': index >= 0 && index < queue.length
          ? queue[index].durationMs
          : null,
      'shuffle': shuffle,
      'repeat': repeat.index,
      'count': queue.length,
      'volume': volume,
      'muted': muted,
      'problemId': problemId,
      'problemCode': problemCode,
      'problemSeq': problemSeq,
      if (withQueue)
        'queue': <String>[for (final QueueEntry q in queue) '${q.id}'],
      if (withQueue) 'order': List<int>.generate(queue.length, (int i) => i),
    });
  }

  /// Simulates the service reporting that the current item failed.
  void fail(int code) {
    problemId = '${queue[index].id}';
    problemCode = code;
    problemSeq++;
    emit();
  }

  @override
  Future<bool> connect() async {
    calls.add('connect');
    connected = connectSucceeds;
    if (connected) emit(withQueue: true);
    return connected;
  }

  @override
  Stream<Map<Object?, Object?>> get rawStates => _states.stream;

  @override
  Stream<ScanBatch> get scanBatches => _scans.stream;

  @override
  Stream<VisualFrame> get visualFrames => visual.stream;

  @override
  Future<List<ScannedTrack>> pickFiles() async {
    calls.add('pickFiles');
    for (final ScannedTrack t in nextPickedFiles) {
      grantSet.add(t.uri);
    }
    return nextPickedFiles;
  }

  @override
  Future<({String uri, String name})?> pickFolder() async {
    calls.add('pickFolder');
    final ({String uri, String name})? f = nextPickedFolder;
    if (f != null) grantSet.add(f.uri);
    return f;
  }

  @override
  Future<ScanResult> scanFolder(
    String folderUri,
    Map<String, (int, int)> known,
  ) async {
    calls.add('scan:$folderUri');
    lastKnown = known;
    final List<ScannedTrack> all = folders[folderUri] ?? <ScannedTrack>[];
    final List<ScannedTrack> out = <ScannedTrack>[
      for (final ScannedTrack t in all)
        known[t.uri] == (t.size, t.modified)
            ? ScannedTrack(
                uri: t.uri,
                status: 'unchanged',
                folderUri: folderUri,
                displayName: t.displayName,
                size: t.size,
                modified: t.modified,
              )
            : t,
    ];
    if (out.isNotEmpty) _scans.add(ScanBatch(folderUri, out, out.length));
    return ScanResult(
      found: all.where((ScannedTrack t) => t.status != 'unreadable').length,
      unreadable: all
          .where((ScannedTrack t) => t.status == 'unreadable')
          .length,
      cancelled: false,
    );
  }

  @override
  Future<void> cancelScan() async => calls.add('cancelScan');

  @override
  Future<Map<String, bool>> available(List<String> uris) async =>
      <String, bool>{for (final String u in uris) u: availability[u] ?? true};

  @override
  Future<List<String>> grants() async => grantSet.toList();

  @override
  Future<void> release(String uri) async {
    calls.add('release:$uri');
    grantSet.remove(uri);
  }

  @override
  Future<void> pruneArtwork(Set<String> keep) async => calls.add('prune');

  @override
  Future<String> artDirectory() async => '/art';

  @override
  Future<void> setQueue(
    List<QueueEntry> items, {
    int index = 0,
    int positionMs = 0,
    bool play = true,
  }) async {
    calls.add('setQueue');
    queue = List<QueueEntry>.of(items);
    this.index = items.isEmpty ? -1 : index;
    this.positionMs = positionMs;
    playing = play && items.isNotEmpty;
    emit(withQueue: true);
  }

  @override
  Future<void> addToQueue(List<QueueEntry> items, {required bool next}) async {
    calls.add(next ? 'playNext' : 'addToQueue');
    final int at = next && index >= 0 ? index + 1 : queue.length;
    queue.insertAll(at, items);
    if (index < 0) index = 0;
    emit(withQueue: true);
  }

  @override
  Future<void> removeFromQueue(int i) async {
    calls.add('remove:$i');
    queue.removeAt(i);
    if (i < index) index--;
    if (index >= queue.length) index = queue.length - 1;
    emit(withQueue: true);
  }

  @override
  Future<void> moveInQueue(int from, int to) async {
    calls.add('move:$from:$to');
    final QueueEntry e = queue.removeAt(from);
    queue.insert(to, e);
    if (index == from) {
      index = to;
    } else if (from < index && to >= index) {
      index--;
    } else if (from > index && to <= index) {
      index++;
    }
    emit(withQueue: true);
  }

  @override
  Future<void> play() async {
    calls.add('play');
    playing = queue.isNotEmpty;
    emit();
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    playing = false;
    emit();
  }

  @override
  Future<void> next() async {
    calls.add('next');
    if (index < queue.length - 1) {
      index++;
      positionMs = 0;
    }
    emit();
  }

  @override
  Future<void> previous() async {
    calls.add('previous');
    if (index > 0) index--;
    positionMs = 0;
    emit();
  }

  @override
  Future<void> seek(int positionMs) async {
    calls.add('seek:$positionMs');
    this.positionMs = positionMs;
    emit();
  }

  @override
  Future<void> seekToIndex(int i) async {
    calls.add('seekToIndex:$i');
    index = i;
    positionMs = 0;
    emit();
  }

  @override
  Future<void> setShuffle(bool enabled) async {
    shuffle = enabled;
    emit(withQueue: true);
  }

  @override
  Future<void> setRepeat(RepeatMode mode) async {
    repeat = mode;
    emit();
  }

  @override
  Future<void> setAudio({
    double? volume,
    bool? muted,
    double? sensitivity,
    bool? equaliserEnabled,
    List<double>? equaliserGains,
  }) async {
    audioCalls.add(<String, Object?>{
      'volume': volume,
      'muted': muted,
      'sensitivity': sensitivity,
      'eqEnabled': equaliserEnabled,
      'eqGains': equaliserGains,
    });
    if (volume != null) this.volume = volume;
    if (muted != null) this.muted = muted;
    // Muting never pauses or moves playback (Silent Resonance).
    emit();
  }

  @override
  Future<void> wipe() async {
    calls.add('wipe');
    wiped = true;
    queue = <QueueEntry>[];
    index = -1;
    playing = false;
    grantSet.clear();
    emit(withQueue: true);
  }

  Future<void> close() async {
    await _states.close();
    await _scans.close();
    await visual.close();
  }
}
