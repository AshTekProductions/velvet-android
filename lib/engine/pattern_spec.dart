import 'package:flutter/foundation.dart';

import '../core/json_read.dart';

/// How quickly a session builds. Mirrors the native `IntensityStyle`.
enum IntensityStyle { slowBuild, medium, high }

/// Texture of the output. Mirrors native `Waveform`.
enum Waveform { steady, fluctuating, intense }

/// Shape over a cycle. Mirrors native `PatternFlow`.
enum PatternFlow { rising, falling, wave }

/// Mirrors native `SessionMode`.
enum SessionMode { adaptive, sadistic }

/// Where a session's levels come from. Mirrors native `PatternSource`.
/// [music] follows the music playing in Resonance; until it has been
/// validated on hardware it runs on the simulated device only.
enum PatternSource { pattern, music }

extension IntensityStyleText on IntensityStyle {
  String get label => switch (this) {
    IntensityStyle.slowBuild => 'Slow Build',
    IntensityStyle.medium => 'Medium',
    IntensityStyle.high => 'High',
  };

  /// Used to name archive entries ("Slow Burn #12").
  String get sessionTitle => switch (this) {
    IntensityStyle.slowBuild => 'Slow Burn',
    IntensityStyle.medium => 'Tease & Climb',
    IntensityStyle.high => 'Edge Play',
  };
}

extension WaveformText on Waveform {
  String get label => switch (this) {
    Waveform.steady => 'Small',
    Waveform.fluctuating => 'Medium',
    Waveform.intense => 'High',
  };

  String get detail => switch (this) {
    Waveform.steady => 'Dull',
    Waveform.fluctuating => 'Fluctuating',
    Waveform.intense => 'Intense',
  };
}

extension PatternFlowText on PatternFlow {
  String get label => switch (this) {
    PatternFlow.rising => 'Low → High',
    PatternFlow.falling => 'High → Low',
    PatternFlow.wave => 'Low ↔ Medium ↔ High',
  };
}

extension SessionModeText on SessionMode {
  String get label => switch (this) {
    SessionMode.adaptive => 'Adaptive',
    SessionMode.sadistic => 'Sadistic',
  };

  String get detail => switch (this) {
    SessionMode.adaptive => 'Learns from your ratings, between sessions',
    SessionMode.sadistic => 'Brief surges up to your limit',
  };
}

/// Parameters for the native pattern generator. The output it produces is
/// always clamped by the native safety controller afterwards.
@immutable
class PatternSpec {
  const PatternSpec({
    required this.style,
    required this.waveform,
    required this.flow,
    required this.mode,
    required this.targetLevel,
    required this.variationSeed,
    this.source = PatternSource.pattern,
  }) : assert(targetLevel >= 0 && targetLevel <= 1);

  final IntensityStyle style;
  final Waveform waveform;
  final PatternFlow flow;
  final SessionMode mode;

  /// Requested level 0..1 before the user's cap.
  final double targetLevel;
  final int variationSeed;

  /// Pattern or music. Never changed during a session.
  final PatternSource source;

  PatternSpec copyWith({
    IntensityStyle? style,
    Waveform? waveform,
    PatternFlow? flow,
    SessionMode? mode,
    double? targetLevel,
    int? variationSeed,
    PatternSource? source,
  }) => PatternSpec(
    style: style ?? this.style,
    waveform: waveform ?? this.waveform,
    flow: flow ?? this.flow,
    mode: mode ?? this.mode,
    targetLevel: (targetLevel ?? this.targetLevel).clamp(0.0, 1.0),
    variationSeed: variationSeed ?? this.variationSeed,
    source: source ?? this.source,
  );

  JsonMap toWire() => <String, Object?>{
    'style': enumToWire(style),
    'waveform': enumToWire(waveform),
    'flow': enumToWire(flow),
    'mode': enumToWire(mode),
    'targetLevel': targetLevel,
    'variationSeed': variationSeed,
    'source': enumToWire(source),
  };

  static PatternSpec fromWire(JsonMap map) => PatternSpec(
    style: enumFromWire(
      map.readString('style'),
      IntensityStyle.values,
      'style',
    ),
    waveform: enumFromWire(
      map.readString('waveform'),
      Waveform.values,
      'waveform',
    ),
    flow: enumFromWire(map.readString('flow'), PatternFlow.values, 'flow'),
    mode: enumFromWire(map.readString('mode'), SessionMode.values, 'mode'),
    targetLevel: map.readDouble('targetLevel', min: 0, max: 1),
    variationSeed: map.readInt('variationSeed'),
    // Absent in sessions recorded before 1.5: they were patterns.
    source:
        optionalEnumFromWire(map['source'], PatternSource.values, 'source') ??
        PatternSource.pattern,
  );

  @override
  bool operator ==(Object other) =>
      other is PatternSpec &&
      other.style == style &&
      other.waveform == waveform &&
      other.flow == flow &&
      other.mode == mode &&
      other.targetLevel == targetLevel &&
      other.variationSeed == variationSeed &&
      other.source == source;

  @override
  int get hashCode => Object.hash(
    style,
    waveform,
    flow,
    mode,
    targetLevel,
    variationSeed,
    source,
  );
}

/// How smoothly output moves between levels. Mirrors native `TransitionStyle`.
/// Emergency stops never pass through it.
enum TransitionStyle { instant, gentle, smooth, flowing }

extension TransitionStyleText on TransitionStyle {
  String get label => switch (this) {
    TransitionStyle.instant => 'Instant',
    TransitionStyle.gentle => 'Gentle',
    TransitionStyle.smooth => 'Smooth',
    TransitionStyle.flowing => 'Flowing',
  };

  String get detail => switch (this) {
    TransitionStyle.instant => 'Changes land at once',
    TransitionStyle.gentle => 'Quick, softened changes',
    TransitionStyle.smooth => 'Even, gradual changes',
    TransitionStyle.flowing => 'Slow, rolling changes',
  };
}
