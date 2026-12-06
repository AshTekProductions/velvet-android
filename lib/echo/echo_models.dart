import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/json_read.dart';

/// One profile's Echo mixer settings. Stored per profile, included in
/// encrypted backups. Nothing here can raise volume by itself: every value
/// changes only when the person changes it.
@immutable
class EchoSettings {
  const EchoSettings({
    this.masterPercent = 50,
    this.muted = false,
    this.maxPercent = 80,
    this.normalise = true,
    this.limiter = true,
    this.fadeInMs = 150,
    this.fadeOutMs = 250,
    this.headphonesOnly = true,
  });

  static const EchoSettings defaults = EchoSettings();

  /// Master voice volume, 0..100, on a loudness (logarithmic) scale.
  final int masterPercent;

  /// Echo's own mute. Independent of music and of Silent Resonance.
  final bool muted;

  /// Ceiling for the combined gain of master × recording × normalisation,
  /// 10..100 on the same scale. Playback can never be louder than this.
  final int maxPercent;

  /// Bring recordings to a similar loudness (non-destructive).
  final bool normalise;

  /// Hold peaks below −1 dBFS so a loud recording can never clip or startle.
  final bool limiter;

  /// Gentle fades. Pineapples never waits for them.
  final int fadeInMs;
  final int fadeOutMs;

  /// Refuse to play through the phone speaker; stop if headphones disconnect.
  final bool headphonesOnly;

  bool get isValid =>
      masterPercent >= 0 &&
      masterPercent <= 100 &&
      maxPercent >= 10 &&
      maxPercent <= 100 &&
      fadeInMs >= 0 &&
      fadeInMs <= 3000 &&
      fadeOutMs >= 0 &&
      fadeOutMs <= 3000;

  EchoSettings copyWith({
    int? masterPercent,
    bool? muted,
    int? maxPercent,
    bool? normalise,
    bool? limiter,
    int? fadeInMs,
    int? fadeOutMs,
    bool? headphonesOnly,
  }) => EchoSettings(
    masterPercent: masterPercent ?? this.masterPercent,
    muted: muted ?? this.muted,
    maxPercent: maxPercent ?? this.maxPercent,
    normalise: normalise ?? this.normalise,
    limiter: limiter ?? this.limiter,
    fadeInMs: fadeInMs ?? this.fadeInMs,
    fadeOutMs: fadeOutMs ?? this.fadeOutMs,
    headphonesOnly: headphonesOnly ?? this.headphonesOnly,
  );

  JsonMap toJson() => <String, Object?>{
    'masterPercent': masterPercent,
    'muted': muted,
    'maxPercent': maxPercent,
    'normalise': normalise,
    'limiter': limiter,
    'fadeInMs': fadeInMs,
    'fadeOutMs': fadeOutMs,
    'headphonesOnly': headphonesOnly,
  };

  /// Missing keys read as defaults, so older or partial data stays valid.
  static EchoSettings fromJson(JsonMap m) {
    const EchoSettings d = EchoSettings.defaults;
    final EchoSettings s = EchoSettings(
      masterPercent: m.readOptionalInt('masterPercent') ?? d.masterPercent,
      muted: m.readOptionalBool('muted') ?? d.muted,
      maxPercent: m.readOptionalInt('maxPercent') ?? d.maxPercent,
      normalise: m.readOptionalBool('normalise') ?? d.normalise,
      limiter: m.readOptionalBool('limiter') ?? d.limiter,
      fadeInMs: m.readOptionalInt('fadeInMs') ?? d.fadeInMs,
      fadeOutMs: m.readOptionalInt('fadeOutMs') ?? d.fadeOutMs,
      headphonesOnly: m.readOptionalBool('headphonesOnly') ?? d.headphonesOnly,
    );
    if (!s.isValid) throw const FormatException('Invalid Echo settings');
    return s;
  }

  @override
  bool operator ==(Object other) =>
      other is EchoSettings &&
      other.masterPercent == masterPercent &&
      other.muted == muted &&
      other.maxPercent == maxPercent &&
      other.normalise == normalise &&
      other.limiter == limiter &&
      other.fadeInMs == fadeInMs &&
      other.fadeOutMs == fadeOutMs &&
      other.headphonesOnly == headphonesOnly;

  @override
  int get hashCode => Object.hash(
    masterPercent,
    muted,
    maxPercent,
    normalise,
    limiter,
    fadeInMs,
    fadeOutMs,
    headphonesOnly,
  );
}

/// A voice recording in one profile's library. The audio is a private copy
/// in app storage ([fileName]); trimming and volume never change it.
@immutable
class EchoRecording {
  const EchoRecording({
    required this.id,
    required this.profileId,
    required this.name,
    required this.fileName,
    required this.durationMs,
    required this.createdAt,
    this.volumePercent = 100,
    this.previewPercent = EchoMixer.initialPreviewPercent,
    this.trimStartMs = 0,
    this.trimEndMs,
    this.peakDb,
    this.rmsDb,
  });

  final int id;
  final int profileId;
  final String name;
  final String fileName;
  final int durationMs;
  final DateTime createdAt;

  /// This recording's own volume, 0..100 on the loudness scale.
  final int volumePercent;

  /// Preview level last chosen for this recording. Starts at 10%.
  final int previewPercent;
  final int trimStartMs;

  /// End of the played part, or null for the end of the file.
  final int? trimEndMs;

  /// Measured on import (dBFS); null if it could not be measured.
  final double? peakDb;
  final double? rmsDb;

  int get playedMs => (trimEndMs ?? durationMs) - trimStartMs;

  EchoRecording copyWith({
    String? name,
    int? volumePercent,
    int? previewPercent,
    int? trimStartMs,
    int? Function()? trimEndMs,
  }) => EchoRecording(
    id: id,
    profileId: profileId,
    name: name ?? this.name,
    fileName: fileName,
    durationMs: durationMs,
    createdAt: createdAt,
    volumePercent: volumePercent ?? this.volumePercent,
    previewPercent: previewPercent ?? this.previewPercent,
    trimStartMs: trimStartMs ?? this.trimStartMs,
    trimEndMs: trimEndMs != null ? trimEndMs() : this.trimEndMs,
    peakDb: peakDb,
    rmsDb: rmsDb,
  );
}

/// Volume arithmetic, shared by playback and the UI so what is shown is
/// exactly what is applied. All gains in dB; 0 dB = the recording as is.
abstract final class EchoMixer {
  /// Previews always start this quietly unless the person chose otherwise.
  static const int initialPreviewPercent = 10;

  /// The loudness scale spans 40 dB: 100% = 0 dB, 50% = −20 dB, 10% = −36 dB.
  static const double rangeDb = 40;

  /// Normalisation aims every recording at this RMS level.
  static const double targetRmsDb = -20;

  /// Normalisation never changes a recording by more than this.
  static const double maxNormaliseDb = 12;

  /// Below this, a percentage is silence.
  static const double silenceDb = -120;

  /// Percent (0..100) to dB on the loudness scale. 0% is silence.
  static double percentToDb(int percent) {
    if (percent <= 0) return silenceDb;
    return rangeDb * (math.min(percent, 100) / 100 - 1);
  }

  /// Normalisation gain for [rmsDb], or 0 when off or unmeasured.
  static double normaliseDb(double? rmsDb, {required bool enabled}) {
    if (!enabled || rmsDb == null || rmsDb <= silenceDb) return 0;
    return (targetRmsDb - rmsDb).clamp(-maxNormaliseDb, maxNormaliseDb);
  }

  /// The gain actually applied to [recording] at [levelPercent] (the
  /// recording's own volume, or its preview level), never above the ceiling.
  static double gainDb(
    EchoSettings settings,
    EchoRecording recording, {
    required int levelPercent,
    bool preview = false,
  }) {
    if (settings.muted && !preview) return silenceDb;
    final double level = percentToDb(levelPercent);
    if (level <= silenceDb) return silenceDb;
    // A preview plays at its own level only, so the first sound is always quiet.
    final double master = preview ? 0 : percentToDb(settings.masterPercent);
    if (master <= silenceDb) return silenceDb;
    final double total =
        master +
        level +
        normaliseDb(recording.rmsDb, enabled: settings.normalise);
    return math.min(total, percentToDb(settings.maxPercent));
  }

  static String describeDb(double db) =>
      db <= silenceDb ? 'silent' : '${db.toStringAsFixed(1)} dB';
}
