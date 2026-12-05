import 'package:flutter/foundation.dart';

import '../core/json_read.dart';

enum AmbientEffects { full, subtle, off }

/// Global (not per-profile) application settings.
@immutable
class AppSettings {
  const AppSettings({
    required this.onboardingComplete,
    required this.appLockEnabled,
    required this.blockScreenshots,
    required this.hideInRecents,
    required this.reduceMotion,
    required this.ambientEffects,
    required this.highLegibility,
    required this.autoReconnect,
  });

  static const AppSettings defaults = AppSettings(
    onboardingComplete: false,
    appLockEnabled: false,
    blockScreenshots: false,
    hideInRecents: true,
    reduceMotion: false,
    ambientEffects: AmbientEffects.full,
    highLegibility: false,
    autoReconnect: false,
  );

  final bool onboardingComplete;
  final bool appLockEnabled;
  final bool blockScreenshots;
  final bool hideInRecents;
  final bool reduceMotion;
  final AmbientEffects ambientEffects;

  /// Replace blackletter headings with plain serif text.
  final bool highLegibility;

  /// Reconnect to the remembered device when Velvet opens. Never starts a session.
  final bool autoReconnect;

  AppSettings copyWith({
    bool? onboardingComplete,
    bool? appLockEnabled,
    bool? blockScreenshots,
    bool? hideInRecents,
    bool? reduceMotion,
    AmbientEffects? ambientEffects,
    bool? highLegibility,
    bool? autoReconnect,
  }) => AppSettings(
    onboardingComplete: onboardingComplete ?? this.onboardingComplete,
    appLockEnabled: appLockEnabled ?? this.appLockEnabled,
    blockScreenshots: blockScreenshots ?? this.blockScreenshots,
    hideInRecents: hideInRecents ?? this.hideInRecents,
    reduceMotion: reduceMotion ?? this.reduceMotion,
    ambientEffects: ambientEffects ?? this.ambientEffects,
    highLegibility: highLegibility ?? this.highLegibility,
    autoReconnect: autoReconnect ?? this.autoReconnect,
  );

  JsonMap toJson() => <String, Object?>{
    'onboardingComplete': onboardingComplete,
    'appLockEnabled': appLockEnabled,
    'blockScreenshots': blockScreenshots,
    'hideInRecents': hideInRecents,
    'reduceMotion': reduceMotion,
    'ambientEffects': ambientEffects.name,
    'highLegibility': highLegibility,
    'autoReconnect': autoReconnect,
  };

  static AppSettings fromJson(JsonMap m) => AppSettings(
    onboardingComplete: m.readBool('onboardingComplete'),
    appLockEnabled: m.readBool('appLockEnabled'),
    blockScreenshots: m.readBool('blockScreenshots'),
    hideInRecents: m.readBool('hideInRecents'),
    reduceMotion: m.readBool('reduceMotion'),
    ambientEffects: m.readEnum('ambientEffects', AmbientEffects.values),
    highLegibility: m.readBool('highLegibility'),
    autoReconnect: m.readBool('autoReconnect'),
  );
}

/// Optional aftercare and check-in behaviour. Global for everyone using Velvet.
@immutable
class WellbeingSettings {
  const WellbeingSettings({
    required this.checkInsEnabled,
    required this.checkInIntervalMinutes,
    required this.offerFeedbackAfterSessions,
    required this.restReminders,
  });

  static const WellbeingSettings defaults = WellbeingSettings(
    checkInsEnabled: false,
    checkInIntervalMinutes: 15,
    offerFeedbackAfterSessions: true,
    restReminders: true,
  );

  static const int minIntervalMinutes = 5;
  static const int maxIntervalMinutes = 60;

  final bool checkInsEnabled;
  final int checkInIntervalMinutes;
  final bool offerFeedbackAfterSessions;

  /// Gentle suggestion to rest after several sessions in a short time.
  final bool restReminders;

  Duration? get checkInInterval =>
      checkInsEnabled ? Duration(minutes: checkInIntervalMinutes) : null;

  WellbeingSettings copyWith({
    bool? checkInsEnabled,
    int? checkInIntervalMinutes,
    bool? offerFeedbackAfterSessions,
    bool? restReminders,
  }) => WellbeingSettings(
    checkInsEnabled: checkInsEnabled ?? this.checkInsEnabled,
    checkInIntervalMinutes:
        checkInIntervalMinutes ?? this.checkInIntervalMinutes,
    offerFeedbackAfterSessions:
        offerFeedbackAfterSessions ?? this.offerFeedbackAfterSessions,
    restReminders: restReminders ?? this.restReminders,
  );

  JsonMap toJson() => <String, Object?>{
    'checkInsEnabled': checkInsEnabled,
    'checkInIntervalMinutes': checkInIntervalMinutes,
    'offerFeedbackAfterSessions': offerFeedbackAfterSessions,
    'restReminders': restReminders,
  };

  static WellbeingSettings fromJson(JsonMap m) => WellbeingSettings(
    checkInsEnabled: m.readBool('checkInsEnabled'),
    checkInIntervalMinutes: m.readInt(
      'checkInIntervalMinutes',
      min: minIntervalMinutes,
      max: maxIntervalMinutes,
    ),
    offerFeedbackAfterSessions: m.readBool('offerFeedbackAfterSessions'),
    restReminders: m.readBool('restReminders'),
  );
}
