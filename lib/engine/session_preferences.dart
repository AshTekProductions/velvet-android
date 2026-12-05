import 'package:flutter/foundation.dart';

import '../core/json_read.dart';
import 'pattern_spec.dart';

/// A profile's explicit pattern preferences. Structured and validated; the
/// learner may suggest variations but never overrides these choices.
@immutable
class SessionPreferences {
  const SessionPreferences({
    required this.style,
    required this.waveform,
    required this.flow,
    required this.mode,
    required this.startingIntensityPercent,
  });

  static const SessionPreferences defaults = SessionPreferences(
    style: IntensityStyle.slowBuild,
    waveform: Waveform.fluctuating,
    flow: PatternFlow.wave,
    mode: SessionMode.adaptive,
    startingIntensityPercent: 60,
  );

  final IntensityStyle style;
  final Waveform waveform;
  final PatternFlow flow;
  final SessionMode mode;

  /// Starting target as a share of the user's intensity limit, 10..100.
  final int startingIntensityPercent;

  bool get isValid =>
      startingIntensityPercent >= 10 && startingIntensityPercent <= 100;

  SessionPreferences copyWith({
    IntensityStyle? style,
    Waveform? waveform,
    PatternFlow? flow,
    SessionMode? mode,
    int? startingIntensityPercent,
  }) => SessionPreferences(
    style: style ?? this.style,
    waveform: waveform ?? this.waveform,
    flow: flow ?? this.flow,
    mode: mode ?? this.mode,
    startingIntensityPercent:
        startingIntensityPercent ?? this.startingIntensityPercent,
  );

  JsonMap toJson() => <String, Object?>{
    'style': style.name,
    'waveform': waveform.name,
    'flow': flow.name,
    'mode': mode.name,
    'startingIntensityPercent': startingIntensityPercent,
  };

  static SessionPreferences fromJson(JsonMap m) {
    final SessionPreferences p = SessionPreferences(
      style: m.readEnum('style', IntensityStyle.values),
      waveform: m.readEnum('waveform', Waveform.values),
      flow: m.readEnum('flow', PatternFlow.values),
      mode: m.readEnum('mode', SessionMode.values),
      startingIntensityPercent: m.readInt('startingIntensityPercent'),
    );
    if (!p.isValid) throw const FormatException('Invalid preferences');
    return p;
  }

  @override
  bool operator ==(Object other) =>
      other is SessionPreferences &&
      other.style == style &&
      other.waveform == waveform &&
      other.flow == flow &&
      other.mode == mode &&
      other.startingIntensityPercent == startingIntensityPercent;

  @override
  int get hashCode =>
      Object.hash(style, waveform, flow, mode, startingIntensityPercent);
}
