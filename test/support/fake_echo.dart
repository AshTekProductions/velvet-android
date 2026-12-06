import 'dart:async';

import 'package:velvet/echo/echo_bridge.dart';
import 'package:velvet/echo/echo_models.dart';

/// In-memory Echo native side. Records every call; plays nothing.
class FakeEchoBridge implements EchoBridge {
  final StreamController<EchoPlayback> _states =
      StreamController<EchoPlayback>.broadcast();
  final List<String> calls = <String>[];
  final List<List<EchoClipRequest>> played = <List<EchoClipRequest>>[];
  final Set<String> files = <String>{};
  EchoSettings? mix;
  String? refusal;
  ImportedRecording? nextPick;
  EchoImportException? nextPickError;
  Set<String>? lastPruneKeep;
  int _n = 0;

  void emit(EchoPlayback p) => _states.add(p);

  ImportedRecording recording(String name, {double? rmsDb = -26}) {
    final String file = 'f${(_n++).toString().padLeft(15, '0')}.m4a';
    return ImportedRecording(
      fileName: file,
      name: name,
      durationMs: 12000,
      peakDb: -3,
      rmsDb: rmsDb,
    );
  }

  @override
  Stream<EchoPlayback> get states => _states.stream;

  String dir = '/echo';

  @override
  Future<String> directory() async => dir;

  @override
  Future<ImportedRecording?> pick() async {
    calls.add('pick');
    if (nextPickError case final EchoImportException e) {
      nextPickError = null;
      throw e;
    }
    final ImportedRecording? r = nextPick;
    nextPick = null;
    if (r != null) files.add(r.fileName);
    return r;
  }

  @override
  Future<void> delete(String fileName) async {
    calls.add('delete:$fileName');
    files.remove(fileName);
  }

  @override
  Future<void> prune(Set<String> keep) async {
    calls.add('prune');
    lastPruneKeep = keep;
    files.removeWhere((String f) => !keep.contains(f));
  }

  @override
  Future<void> setMix(EchoSettings settings) async {
    calls.add('setMix');
    mix = settings;
  }

  @override
  Future<String?> play(
    List<EchoClipRequest> clips, {
    bool enqueue = false,
  }) async {
    calls.add(enqueue ? 'enqueue' : 'play');
    if (refusal != null) return refusal;
    played.add(clips);
    return null;
  }

  @override
  Future<void> setClipDb(String fileName, double clipDb) async =>
      calls.add('setClipDb:${clipDb.toStringAsFixed(1)}');

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> stopNow() async => calls.add('stopNow');

  @override
  Future<void> wipe() async {
    calls.add('wipe');
    files.clear();
  }
}
