import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/json_read.dart';
import '../echo/echo_models.dart';

/// One profile's Echo data inside a backup: consent, mixer settings and
/// recordings. Audio is included while the whole backup's audio stays within
/// [BackupEcho.maxAudioBytes]; recordings past that are listed without audio
/// and are skipped on restore (the person is told how many).
@immutable
class BackupEcho {
  const BackupEcho({
    required this.consentedAt,
    required this.settings,
    required this.recordings,
  });

  /// Raw audio across every profile in one backup (base64 adds a third).
  static const int maxAudioBytes = 8 * 1024 * 1024;
  static const int maxRecordings = 200;

  final DateTime? consentedAt;
  final EchoSettings settings;
  final List<BackupEchoRecording> recordings;

  int get withoutAudio =>
      recordings.where((BackupEchoRecording r) => r.audio == null).length;

  JsonMap toJson() => <String, Object?>{
    'consentedAt': consentedAt?.millisecondsSinceEpoch,
    'settings': settings.toJson(),
    'recordings': recordings
        .map((BackupEchoRecording r) => r.toJson())
        .toList(),
  };

  static BackupEcho fromJson(JsonMap m) {
    final List<Object?> raw = asJsonList(m['recordings'], 'recordings');
    if (raw.length > maxRecordings) {
      throw const FormatException('Too many recordings');
    }
    int audioBytes = 0;
    final List<BackupEchoRecording> recordings = <BackupEchoRecording>[];
    for (final Object? item in raw) {
      final BackupEchoRecording r = BackupEchoRecording.fromJson(
        asJsonMap(item, 'recording'),
      );
      audioBytes += r.audio?.length ?? 0;
      if (audioBytes > maxAudioBytes) {
        throw const FormatException('Too much audio');
      }
      recordings.add(r);
    }
    final int? consented = m.readOptionalInt('consentedAt', min: 0);
    return BackupEcho(
      consentedAt: consented == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(consented),
      settings: EchoSettings.fromJson(m.readMap('settings')),
      recordings: recordings,
    );
  }
}

@immutable
class BackupEchoRecording {
  const BackupEchoRecording({
    required this.name,
    required this.extension,
    required this.durationMs,
    required this.volumePercent,
    required this.previewPercent,
    required this.trimStartMs,
    this.trimEndMs,
    this.peakDb,
    this.rmsDb,
    this.audio,
  });

  final String name;
  final String extension;
  final int durationMs;
  final int volumePercent;
  final int previewPercent;
  final int trimStartMs;
  final int? trimEndMs;
  final double? peakDb;
  final double? rmsDb;

  /// Null when it did not fit in the backup.
  final Uint8List? audio;

  static final RegExp _ext = RegExp(r'^[a-z0-9]{2,5}$');

  JsonMap toJson() => <String, Object?>{
    'name': name,
    'ext': extension,
    'durationMs': durationMs,
    'volumePercent': volumePercent,
    'previewPercent': previewPercent,
    'trimStartMs': trimStartMs,
    'trimEndMs': trimEndMs,
    'peakDb': peakDb,
    'rmsDb': rmsDb,
    if (audio != null) 'audio': base64Encode(audio!),
  };

  static BackupEchoRecording fromJson(JsonMap m) {
    final String ext = m.readString('ext', maxLength: 5);
    if (!_ext.hasMatch(ext)) throw const FormatException('Bad extension');
    final int duration = m.readInt('durationMs', min: 1, max: 60 * 60 * 1000);
    final int start = m.readInt('trimStartMs', min: 0, max: duration);
    final int? end = m.readOptionalInt(
      'trimEndMs',
      min: start + 1,
      max: duration,
    );
    final String? audio = m.readOptionalString(
      'audio',
      maxLength: BackupEcho.maxAudioBytes * 4 ~/ 3 + 8,
    );
    double? optionalDouble(String key) {
      final Object? v = m[key];
      if (v == null) return null;
      if (v is! num || !v.isFinite || v < -200 || v > 50) {
        throw FormatException('Bad $key');
      }
      return v.toDouble();
    }

    return BackupEchoRecording(
      name: m.readString('name', maxLength: 80),
      extension: ext,
      durationMs: duration,
      volumePercent: m.readInt('volumePercent', min: 0, max: 100),
      previewPercent: m.readInt('previewPercent', min: 0, max: 100),
      trimStartMs: start,
      trimEndMs: end,
      peakDb: optionalDouble('peakDb'),
      rmsDb: optionalDouble('rmsDb'),
      audio: audio == null ? null : base64Decode(audio),
    );
  }
}
