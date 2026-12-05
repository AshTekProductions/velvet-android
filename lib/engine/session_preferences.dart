import 'package:flutter/foundation.dart';

import '../core/json_read.dart';
import 'pattern_spec.dart';

/// A person's setting for one motor of one device model.
@immutable
class ChannelSetting {
  const ChannelSetting({required this.enabled, required this.limitPercent});

  static const ChannelSetting full = ChannelSetting(
    enabled: true,
    limitPercent: 100,
  );

  final bool enabled;

  /// Share of the overall intensity limit this motor may use, 10..100.
  final int limitPercent;

  bool get isValid => limitPercent >= 10 && limitPercent <= 100;

  /// The native share: 0 when switched off, else limitPercent / 100.
  double get share => enabled ? limitPercent / 100 : 0;

  ChannelSetting copyWith({bool? enabled, int? limitPercent}) => ChannelSetting(
    enabled: enabled ?? this.enabled,
    limitPercent: limitPercent ?? this.limitPercent,
  );

  JsonMap toJson() => <String, Object?>{
    'enabled': enabled,
    'limitPercent': limitPercent,
  };

  static ChannelSetting fromJson(JsonMap m) {
    final ChannelSetting s = ChannelSetting(
      enabled: m.readBool('enabled'),
      limitPercent: m.readInt('limitPercent'),
    );
    if (!s.isValid) throw const FormatException('Invalid channel setting');
    return s;
  }

  @override
  bool operator ==(Object other) =>
      other is ChannelSetting &&
      other.enabled == enabled &&
      other.limitPercent == limitPercent;

  @override
  int get hashCode => Object.hash(enabled, limitPercent);
}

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
    this.transition = TransitionStyle.smooth,
    this.channelSettings = const <String, List<ChannelSetting>>{},
  });

  static const SessionPreferences defaults = SessionPreferences(
    style: IntensityStyle.slowBuild,
    waveform: Waveform.fluctuating,
    flow: PatternFlow.wave,
    mode: SessionMode.adaptive,
    startingIntensityPercent: 60,
  );

  /// Most motors a model may have settings for.
  static const int maxChannels = 8;

  final IntensityStyle style;
  final Waveform waveform;
  final PatternFlow flow;
  final SessionMode mode;

  /// Starting target as a share of the user's intensity limit, 10..100.
  final int startingIntensityPercent;

  /// How smoothly output changes. Never applies to stops.
  final TransitionStyle transition;

  /// Per-motor settings, by device model identifier (e.g. "P" for Edge).
  /// Missing models or motors mean "on, full share of the overall limit".
  final Map<String, List<ChannelSetting>> channelSettings;

  bool get isValid =>
      startingIntensityPercent >= 10 &&
      startingIntensityPercent <= 100 &&
      channelSettings.length <= 64 &&
      channelSettings.entries.every(
        (MapEntry<String, List<ChannelSetting>> e) =>
            e.key.isNotEmpty &&
            e.key.length <= 16 &&
            e.value.length <= maxChannels &&
            e.value.every((ChannelSetting s) => s.isValid),
      );

  /// Settings for [channelCount] motors of [modelCode], filling gaps with "full".
  List<ChannelSetting> channelsFor(String? modelCode, int channelCount) {
    final List<ChannelSetting> saved =
        (modelCode == null ? null : channelSettings[modelCode]) ??
        const <ChannelSetting>[];
    return List<ChannelSetting>.generate(
      channelCount,
      (int i) => i < saved.length ? saved[i] : ChannelSetting.full,
      growable: false,
    );
  }

  SessionPreferences withChannelSetting(
    String modelCode,
    int channelCount,
    int index,
    ChannelSetting setting,
  ) {
    final List<ChannelSetting> list = channelsFor(
      modelCode,
      channelCount,
    ).toList();
    list[index] = setting;
    return copyWith(
      channelSettings: <String, List<ChannelSetting>>{
        ...channelSettings,
        modelCode: List<ChannelSetting>.unmodifiable(list),
      },
    );
  }

  SessionPreferences copyWith({
    IntensityStyle? style,
    Waveform? waveform,
    PatternFlow? flow,
    SessionMode? mode,
    int? startingIntensityPercent,
    TransitionStyle? transition,
    Map<String, List<ChannelSetting>>? channelSettings,
  }) => SessionPreferences(
    style: style ?? this.style,
    waveform: waveform ?? this.waveform,
    flow: flow ?? this.flow,
    mode: mode ?? this.mode,
    startingIntensityPercent:
        startingIntensityPercent ?? this.startingIntensityPercent,
    transition: transition ?? this.transition,
    channelSettings: channelSettings ?? this.channelSettings,
  );

  JsonMap toJson() => <String, Object?>{
    'style': style.name,
    'waveform': waveform.name,
    'flow': flow.name,
    'mode': mode.name,
    'startingIntensityPercent': startingIntensityPercent,
    'transition': transition.name,
    'channels': <String, Object?>{
      for (final MapEntry<String, List<ChannelSetting>> e
          in channelSettings.entries)
        e.key: e.value.map((ChannelSetting s) => s.toJson()).toList(),
    },
  };

  /// Older saved data and backups have no transition or channel keys; they
  /// read as the defaults, so nothing existing changes meaning.
  static SessionPreferences fromJson(JsonMap m) {
    final JsonMap? channels = m.readOptionalMap('channels');
    final SessionPreferences p = SessionPreferences(
      style: m.readEnum('style', IntensityStyle.values),
      waveform: m.readEnum('waveform', Waveform.values),
      flow: m.readEnum('flow', PatternFlow.values),
      mode: m.readEnum('mode', SessionMode.values),
      startingIntensityPercent: m.readInt('startingIntensityPercent'),
      transition:
          m.readOptionalEnum('transition', TransitionStyle.values) ??
          TransitionStyle.smooth,
      channelSettings: channels == null
          ? const <String, List<ChannelSetting>>{}
          : <String, List<ChannelSetting>>{
              for (final MapEntry<String, Object?> e in channels.entries)
                e.key: List<ChannelSetting>.unmodifiable(
                  asJsonList(e.value, 'channels.${e.key}').map(
                    (Object? s) => ChannelSetting.fromJson(
                      asJsonMap(s, 'channel setting'),
                    ),
                  ),
                ),
            },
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
      other.startingIntensityPercent == startingIntensityPercent &&
      other.transition == transition &&
      mapEquals(_flat(other.channelSettings), _flat(channelSettings));

  static Map<String, String> _flat(Map<String, List<ChannelSetting>> m) =>
      <String, String>{
        for (final MapEntry<String, List<ChannelSetting>> e in m.entries)
          e.key: e.value
              .map((ChannelSetting s) => '${s.enabled}:${s.limitPercent}')
              .join(','),
      };

  @override
  int get hashCode => Object.hash(
    style,
    waveform,
    flow,
    mode,
    startingIntensityPercent,
    transition,
    Object.hashAll(_flat(channelSettings).entries.map((e) => e.toString())),
  );
}
