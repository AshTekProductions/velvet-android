import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/json_read.dart';

/// Non-negotiable rules. The native safety controller enforces these
/// independently; the values here exist only to validate input and to
/// explain the rules in the interface.
abstract final class SafetyPolicy {
  static const int absoluteMaxSessionMinutes = 60;
  static const int lowBatteryPercent = 15;
  static const int minSessionMinutes = 1;
  static const int minIntensityCapPercent = 5;
  static const int minDailyLimitMinutes = 5;
  static const int maxDailyLimitMinutes = 600;

  static bool isPhoneBatteryTooLow(int percent) => percent <= lowBatteryPercent;
}

int? _minNullable(int? a, int? b) {
  if (a == null) return b;
  if (b == null) return a;
  return math.min(a, b);
}

/// Global safety configuration that applies to every profile.
@immutable
class SafetyLimits {
  const SafetyLimits({
    required this.sessionLimitMinutes,
    required this.intensityCapPercent,
    required this.dailyLimitMinutes,
  });

  static const SafetyLimits defaults = SafetyLimits(
    sessionLimitMinutes: 30,
    intensityCapPercent: 60,
    dailyLimitMinutes: null,
  );

  /// 1..60. Never above [SafetyPolicy.absoluteMaxSessionMinutes].
  final int sessionLimitMinutes;

  /// 5..100. Output never exceeds this share of the device's range.
  final int intensityCapPercent;

  /// Optional total per calendar day across all profiles; null = off.
  final int? dailyLimitMinutes;

  bool get isValid =>
      sessionLimitMinutes >= SafetyPolicy.minSessionMinutes &&
      sessionLimitMinutes <= SafetyPolicy.absoluteMaxSessionMinutes &&
      intensityCapPercent >= SafetyPolicy.minIntensityCapPercent &&
      intensityCapPercent <= 100 &&
      (dailyLimitMinutes == null ||
          (dailyLimitMinutes! >= SafetyPolicy.minDailyLimitMinutes &&
              dailyLimitMinutes! <= SafetyPolicy.maxDailyLimitMinutes));

  SafetyLimits copyWith({
    int? sessionLimitMinutes,
    int? intensityCapPercent,
    int? Function()? dailyLimitMinutes,
  }) => SafetyLimits(
    sessionLimitMinutes: sessionLimitMinutes ?? this.sessionLimitMinutes,
    intensityCapPercent: intensityCapPercent ?? this.intensityCapPercent,
    dailyLimitMinutes: dailyLimitMinutes != null
        ? dailyLimitMinutes()
        : this.dailyLimitMinutes,
  );

  /// Apply a profile's boundaries. The result is never less restrictive than this.
  SafetyLimits restrictedBy(ProfileBoundaries boundaries) => SafetyLimits(
    sessionLimitMinutes: math.min(
      sessionLimitMinutes,
      boundaries.sessionLimitMinutes ?? sessionLimitMinutes,
    ),
    intensityCapPercent: math.min(
      intensityCapPercent,
      boundaries.intensityCapPercent ?? intensityCapPercent,
    ),
    dailyLimitMinutes: _minNullable(
      dailyLimitMinutes,
      boundaries.dailyLimitMinutes,
    ),
  );

  /// Combine with limits from an imported backup. Every field keeps whichever
  /// value is more restrictive, so importing can never loosen safety.
  SafetyLimits mergeImported(SafetyLimits imported) => SafetyLimits(
    sessionLimitMinutes: math.min(
      sessionLimitMinutes,
      imported.sessionLimitMinutes,
    ),
    intensityCapPercent: math.min(
      intensityCapPercent,
      imported.intensityCapPercent,
    ),
    dailyLimitMinutes: _minNullable(
      dailyLimitMinutes,
      imported.dailyLimitMinutes,
    ),
  );

  JsonMap toJson() => <String, Object?>{
    'sessionLimitMinutes': sessionLimitMinutes,
    'intensityCapPercent': intensityCapPercent,
    'dailyLimitMinutes': dailyLimitMinutes,
  };

  static SafetyLimits fromJson(JsonMap m) {
    final SafetyLimits limits = SafetyLimits(
      sessionLimitMinutes: m.readInt('sessionLimitMinutes'),
      intensityCapPercent: m.readInt('intensityCapPercent'),
      dailyLimitMinutes: m.readOptionalInt('dailyLimitMinutes'),
    );
    if (!limits.isValid) throw const FormatException('Invalid safety limits');
    return limits;
  }

  @override
  bool operator ==(Object other) =>
      other is SafetyLimits &&
      other.sessionLimitMinutes == sessionLimitMinutes &&
      other.intensityCapPercent == intensityCapPercent &&
      other.dailyLimitMinutes == dailyLimitMinutes;

  @override
  int get hashCode =>
      Object.hash(sessionLimitMinutes, intensityCapPercent, dailyLimitMinutes);
}

/// Optional, stricter boundaries chosen for one profile. A null field means
/// "use the global limit". Values above the global limit have no effect.
@immutable
class ProfileBoundaries {
  const ProfileBoundaries({
    this.sessionLimitMinutes,
    this.intensityCapPercent,
    this.dailyLimitMinutes,
  });

  static const ProfileBoundaries none = ProfileBoundaries();

  final int? sessionLimitMinutes;
  final int? intensityCapPercent;
  final int? dailyLimitMinutes;

  bool get isEmpty =>
      sessionLimitMinutes == null &&
      intensityCapPercent == null &&
      dailyLimitMinutes == null;

  bool get isValid =>
      (sessionLimitMinutes == null ||
          (sessionLimitMinutes! >= SafetyPolicy.minSessionMinutes &&
              sessionLimitMinutes! <=
                  SafetyPolicy.absoluteMaxSessionMinutes)) &&
      (intensityCapPercent == null ||
          (intensityCapPercent! >= SafetyPolicy.minIntensityCapPercent &&
              intensityCapPercent! <= 100)) &&
      (dailyLimitMinutes == null ||
          (dailyLimitMinutes! >= SafetyPolicy.minDailyLimitMinutes &&
              dailyLimitMinutes! <= SafetyPolicy.maxDailyLimitMinutes));

  JsonMap toJson() => <String, Object?>{
    'sessionLimitMinutes': sessionLimitMinutes,
    'intensityCapPercent': intensityCapPercent,
    'dailyLimitMinutes': dailyLimitMinutes,
  };

  static ProfileBoundaries fromJson(JsonMap m) {
    final ProfileBoundaries b = ProfileBoundaries(
      sessionLimitMinutes: m.readOptionalInt('sessionLimitMinutes'),
      intensityCapPercent: m.readOptionalInt('intensityCapPercent'),
      dailyLimitMinutes: m.readOptionalInt('dailyLimitMinutes'),
    );
    if (!b.isValid) throw const FormatException('Invalid profile boundaries');
    return b;
  }

  @override
  bool operator ==(Object other) =>
      other is ProfileBoundaries &&
      other.sessionLimitMinutes == sessionLimitMinutes &&
      other.intensityCapPercent == intensityCapPercent &&
      other.dailyLimitMinutes == dailyLimitMinutes;

  @override
  int get hashCode =>
      Object.hash(sessionLimitMinutes, intensityCapPercent, dailyLimitMinutes);
}

/// Values sent to the native core for one session.
@immutable
class SessionLimitsRequest {
  const SessionLimitsRequest({
    required this.sessionLimit,
    required this.intensityCap,
    required this.dailyRemaining,
    required this.checkInInterval,
    this.channelShares,
  });

  final Duration sessionLimit;

  /// 0..1
  final double intensityCap;
  final Duration? dailyRemaining;
  final Duration? checkInInterval;

  /// Per-motor share (0..1) of [intensityCap], by channel; 0 = off. Null when
  /// the connected device has one motor or no per-motor settings apply.
  final List<double>? channelShares;

  JsonMap toWire() => <String, Object?>{
    'sessionLimitMs': sessionLimit.inMilliseconds,
    'intensityCap': intensityCap,
    'dailyRemainingMs': dailyRemaining?.inMilliseconds,
    'breakReminderIntervalMs': checkInInterval?.inMilliseconds,
    if (channelShares != null) 'channelShares': channelShares,
  };

  /// Build the request from the effective limits and today's cumulative use
  /// across every profile, so switching profiles cannot reset the allowance.
  static SessionLimitsRequest build({
    required SafetyLimits effective,
    required Duration usedToday,
    required Duration? checkInInterval,
    List<double>? channelShares,
  }) {
    final int? daily = effective.dailyLimitMinutes;
    Duration? remaining;
    if (daily != null) {
      final Duration left = Duration(minutes: daily) - usedToday;
      remaining = left.isNegative ? Duration.zero : left;
    }
    return SessionLimitsRequest(
      sessionLimit: Duration(
        minutes: math.min(
          effective.sessionLimitMinutes,
          SafetyPolicy.absoluteMaxSessionMinutes,
        ),
      ),
      intensityCap: effective.intensityCapPercent / 100,
      dailyRemaining: remaining,
      checkInInterval: checkInInterval,
      channelShares: channelShares,
    );
  }
}
