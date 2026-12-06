import 'package:flutter/services.dart';

import 'echo_models.dart';

/// A recording copied in by the native importer.
class ImportedRecording {
  const ImportedRecording({
    required this.fileName,
    required this.name,
    required this.durationMs,
    this.peakDb,
    this.rmsDb,
  });

  final String fileName;
  final String name;
  final int durationMs;
  final double? peakDb;
  final double? rmsDb;
}

/// Why an import did not produce a recording.
class EchoImportException implements Exception {
  const EchoImportException(this.code);
  final String code;

  String get message => switch (code) {
    'too-large' => 'That file is larger than 25 MB.',
    'too-long' => 'Recordings can be up to 10 minutes long.',
    'unsupported' => 'That file can\'t be used.',
    _ => 'Android couldn\'t read that audio file.',
  };
}

/// What the native player is doing.
class EchoPlayback {
  const EchoPlayback({
    this.playing = false,
    this.fileName,
    this.name,
    this.preview = false,
    this.positionMs,
    this.durationMs,
    this.queued = const <String>[],
    this.route = 'speaker',
    this.headphones = false,
    this.lastStop,
    this.error,
  });

  static const EchoPlayback idle = EchoPlayback();

  final bool playing;
  final String? fileName;
  final String? name;
  final bool preview;
  final int? positionMs;
  final int? durationMs;
  final List<String> queued;
  final String route;
  final bool headphones;
  final String? lastStop;
  final String? error;

  static EchoPlayback fromMap(Map<Object?, Object?> m) => EchoPlayback(
    playing: m['playing'] == true,
    fileName: m['fileName'] as String?,
    name: m['name'] as String?,
    preview: m['preview'] == true,
    positionMs: (m['positionMs'] as num?)?.toInt(),
    durationMs: (m['durationMs'] as num?)?.toInt(),
    queued: <String>[
      for (final Object? q
          in (m['queued'] as List<Object?>?) ?? const <Object?>[])
        if (q is String) q,
    ],
    route: (m['route'] as String?) ?? 'speaker',
    headphones: m['headphones'] == true,
    lastStop: m['lastStop'] as String?,
    error: m['error'] as String?,
  );
}

/// One clip handed to the native queue, with its gain already worked out.
class EchoClipRequest {
  const EchoClipRequest({
    required this.recording,
    required this.clipDb,
    this.preview = false,
  });

  final EchoRecording recording;

  /// Recording level + normalisation (dB). Master and ceiling apply natively.
  final double clipDb;
  final bool preview;

  Map<String, Object?> toMap() => <String, Object?>{
    'fileName': recording.fileName,
    'name': recording.name,
    'clipDb': clipDb,
    'startMs': recording.trimStartMs,
    'endMs': recording.trimEndMs,
    'preview': preview,
  };
}

/// Echo's native side: import, private storage and the voice player.
abstract interface class EchoBridge {
  Stream<EchoPlayback> get states;
  Future<String> directory();

  /// Opens the system picker. Null if cancelled; throws [EchoImportException].
  Future<ImportedRecording?> pick();
  Future<void> delete(String fileName);
  Future<void> prune(Set<String> keep);
  Future<void> setMix(EchoSettings settings);

  /// Null if playing (or queued), otherwise why it refused.
  Future<String?> play(List<EchoClipRequest> clips, {bool enqueue = false});
  Future<void> setClipDb(String fileName, double clipDb);

  /// Gentle stop (fade-out); clears the queue.
  Future<void> stop();

  /// Immediate stop, no fade. Pineapples does this natively without Dart.
  Future<void> stopNow();
  Future<void> wipe();
}

class MethodChannelEchoBridge implements EchoBridge {
  static const MethodChannel _m = MethodChannel('velvet/echo');
  static const EventChannel _state = EventChannel('velvet/echo/state');

  late final Stream<EchoPlayback> _states = _state.receiveBroadcastStream().map(
    (Object? e) => EchoPlayback.fromMap(e! as Map<Object?, Object?>),
  );

  @override
  Stream<EchoPlayback> get states => _states;

  @override
  Future<String> directory() async =>
      (await _m.invokeMethod<String>('directory')) ?? '';

  @override
  Future<ImportedRecording?> pick() async {
    final Map<Object?, Object?>? m = await _m
        .invokeMethod<Map<Object?, Object?>>('pick');
    if (m == null) return null;
    if (m['error'] case final String code) throw EchoImportException(code);
    return ImportedRecording(
      fileName: m['fileName']! as String,
      name: m['name']! as String,
      durationMs: (m['durationMs']! as num).toInt(),
      peakDb: (m['peakDb'] as num?)?.toDouble(),
      rmsDb: (m['rmsDb'] as num?)?.toDouble(),
    );
  }

  @override
  Future<void> delete(String fileName) =>
      _m.invokeMethod<void>('delete', <String, Object?>{'fileName': fileName});

  @override
  Future<void> prune(Set<String> keep) =>
      _m.invokeMethod<void>('prune', <String, Object?>{'keep': keep.toList()});

  @override
  Future<void> setMix(EchoSettings s) =>
      _m.invokeMethod<void>('setMix', <String, Object?>{
        'masterDb': EchoMixer.percentToDb(s.masterPercent),
        'maxDb': EchoMixer.percentToDb(s.maxPercent),
        'muted': s.muted,
        'limiter': s.limiter,
        'fadeInMs': s.fadeInMs,
        'fadeOutMs': s.fadeOutMs,
        'headphonesOnly': s.headphonesOnly,
      });

  @override
  Future<String?> play(List<EchoClipRequest> clips, {bool enqueue = false}) =>
      _m.invokeMethod<String>('play', <String, Object?>{
        'clips': <Map<String, Object?>>[
          for (final EchoClipRequest c in clips) c.toMap(),
        ],
        'enqueue': enqueue,
      });

  @override
  Future<void> setClipDb(String fileName, double clipDb) =>
      _m.invokeMethod<void>('setClipDb', <String, Object?>{
        'fileName': fileName,
        'clipDb': clipDb,
      });

  @override
  Future<void> stop() => _m.invokeMethod<void>('stop');

  @override
  Future<void> stopNow() => _m.invokeMethod<void>('stopNow');

  @override
  Future<void> wipe() => _m.invokeMethod<void>('wipe');
}
