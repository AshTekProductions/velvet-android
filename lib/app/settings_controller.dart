import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../safety/safety_limits.dart';
import '../services/system_bridge.dart';
import '../storage/settings_repository.dart';
import 'app_settings.dart';

/// Global settings, safety limits and wellbeing options. Persists every change
/// immediately and applies window-privacy flags.
class SettingsController extends ChangeNotifier {
  SettingsController({
    required SettingsRepository repository,
    required SystemBridge system,
  }) : _repository = repository,
       _system = system,
       _app = repository.readApp(),
       _safety = repository.readSafety(),
       _wellbeing = repository.readWellbeing(),
       _changelogSeen = repository.readChangelogSeen() ?? 0,
       _diagnostics = repository.readDiagnosticsEnabled();

  final SettingsRepository _repository;
  final SystemBridge _system;
  AppSettings _app;
  SafetyLimits _safety;
  WellbeingSettings _wellbeing;
  int _changelogSeen;
  bool _diagnostics;

  /// Optional developer diagnostics screen. Off by default; local only.
  bool get diagnosticsEnabled => _diagnostics;

  void setDiagnosticsEnabled(bool enabled) {
    if (enabled == _diagnostics) return;
    _repository.writeDiagnosticsEnabled(enabled);
    _diagnostics = enabled;
    notifyListeners();
  }

  AppSettings get app => _app;
  SafetyLimits get safety => _safety;
  WellbeingSettings get wellbeing => _wellbeing;

  Future<void> applyWindowPrivacy() async {
    try {
      await _system.setSecureWindow(_app.blockScreenshots);
      await _system.setRecentsHidden(_app.hideInRecents);
    } on Exception catch (e) {
      logDiagnostic('settings.windowPrivacy', e);
    }
  }

  Future<void> updateApp(AppSettings next) async {
    final bool privacyChanged =
        next.blockScreenshots != _app.blockScreenshots ||
        next.hideInRecents != _app.hideInRecents;
    _repository.writeApp(next);
    _app = next;
    notifyListeners();
    if (privacyChanged) await applyWindowPrivacy();
  }

  /// True once, after an update, until [markChangelogSeen]. Never during
  /// first-run onboarding (finishing onboarding marks the notes as seen).
  bool shouldShowChangelog(int currentVersionCode) =>
      _app.onboardingComplete && _changelogSeen < currentVersionCode;

  void markChangelogSeen(int versionCode) {
    if (versionCode <= _changelogSeen) return;
    _repository.writeChangelogSeen(versionCode);
    _changelogSeen = versionCode;
    notifyListeners();
  }

  /// Rejects invalid limits; the 60-minute ceiling cannot be exceeded.
  void updateSafety(SafetyLimits next) {
    if (!next.isValid) throw ArgumentError('Invalid safety limits');
    _repository.writeSafety(next);
    _safety = next;
    notifyListeners();
  }

  void updateWellbeing(WellbeingSettings next) {
    _repository.writeWellbeing(next);
    _wellbeing = next;
    notifyListeners();
  }

  /// Re-read from storage (after a restore or wipe).
  void reload() {
    _app = _repository.readApp();
    _safety = _repository.readSafety();
    _wellbeing = _repository.readWellbeing();
    notifyListeners();
  }
}
