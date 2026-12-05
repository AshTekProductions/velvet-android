import 'package:flutter/foundation.dart';

import '../learning/preference_learner.dart';
import '../safety/safety_limits.dart';
import '../storage/profile_repository.dart';
import '../storage/settings_repository.dart';
import 'profile.dart';

/// Result of asking to change the active profile.
enum ProfileSwitchResult {
  switched,

  /// A session was running; it was stopped before the switch. Nothing restarts.
  switchedAfterStoppingSession,
  unchanged,
}

/// Manages the optional local profiles and which one is selected.
///
/// Profiles only ever change by explicit user choice. Nothing here infers who
/// is using the app. A profile can tighten, never loosen, global limits.
class ProfileController extends ChangeNotifier {
  ProfileController({
    required ProfileRepository repository,
    required SettingsRepository settings,
    required Future<bool> Function() stopActiveSessionForSwitch,
    PreferenceLearner learner = const PreferenceLearner(),
  }) : _repository = repository,
       _settings = settings,
       _stopActiveSession = stopActiveSessionForSwitch,
       _learner = learner {
    _load();
  }

  final ProfileRepository _repository;
  final SettingsRepository _settings;
  final PreferenceLearner _learner;

  /// Stops a running session (reason PROFILE_CHANGE). Returns true if one was running.
  final Future<bool> Function() _stopActiveSession;

  List<Profile> _profiles = const <Profile>[];
  late Profile _active;

  List<Profile> get profiles => _profiles;
  Profile get active => _active;

  /// True when the user has created more than the built-in profile.
  bool get hasMultiple => _profiles.length > 1;

  void _load() {
    _profiles = _repository.list();
    if (_profiles.isEmpty) {
      _profiles = <Profile>[_repository.create(name: 'Velvet')];
    }
    final int? activeId = _settings.readActiveProfileId();
    _active = _profiles.firstWhere(
      (Profile p) => p.id == activeId,
      orElse: () => _profiles.first,
    );
  }

  void reload() {
    _load();
    notifyListeners();
  }

  /// Limits for the active profile: global limits tightened by its boundaries.
  SafetyLimits effectiveLimits(SafetyLimits global) =>
      global.restrictedBy(_active.boundaries);

  /// Learned weights for [profileId]. With [motorCount] (the connected
  /// device's motors), feedback about another motor layout counts less.
  LearnedWeights learnedWeightsFor(
    int profileId, {
    DateTime? now,
    int? motorCount,
  }) => _learner.compute(
    _repository.feedbackFor(profileId),
    now ?? DateTime.now(),
    motorCount: motorCount,
  );

  Future<ProfileSwitchResult> select(int profileId) async {
    if (profileId == _active.id) return ProfileSwitchResult.unchanged;
    final Profile target = _profiles.firstWhere(
      (Profile p) => p.id == profileId,
      orElse: () => throw StateError('No such profile'),
    );
    // Stop first so the new profile's preferences are never applied to a running session.
    final bool stopped = await _stopActiveSession();
    _settings.writeActiveProfileId(target.id);
    _active = target;
    notifyListeners();
    return stopped
        ? ProfileSwitchResult.switchedAfterStoppingSession
        : ProfileSwitchResult.switched;
  }

  Profile create({
    required String name,
    ProfileEmblem? emblem,
    ProfileColour colour = ProfileColour.crimson,
  }) {
    final Profile p = _repository.create(
      name: name,
      emblem: emblem,
      colour: colour,
    );
    _refresh();
    return p;
  }

  void save(Profile profile) {
    _repository.update(profile);
    _refresh();
  }

  Profile duplicate(int id, String newName) {
    final Profile p = _repository.duplicate(id, newName);
    _refresh();
    return p;
  }

  void copyPreferences({required int fromId, required int toId}) {
    _repository.copyPreferences(fromId: fromId, toId: toId);
    _refresh();
  }

  /// Deleting the active profile first selects another (stopping any session).
  Future<void> delete(int id) async {
    if (_profiles.length <= 1) throw const LastProfileException();
    if (id == _active.id) {
      final Profile next = _profiles.firstWhere((Profile p) => p.id != id);
      await select(next.id);
    }
    _repository.delete(id);
    _refresh();
  }

  void resetLearning(int profileId) {
    _repository.resetLearning(profileId);
    notifyListeners();
  }

  void _refresh() {
    _profiles = _repository.list();
    _active = _profiles.firstWhere(
      (Profile p) => p.id == _active.id,
      orElse: () => _profiles.first,
    );
    notifyListeners();
  }
}
