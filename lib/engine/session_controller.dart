import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../aftercare/aftercare_messages.dart';
import '../app/settings_controller.dart';
import '../core/app_log.dart';
import '../learning/preference_learner.dart';
import '../profiles/profile.dart';
import '../profiles/profile_controller.dart';
import '../safety/safety_limits.dart';
import '../services/core_bridge.dart';
import '../storage/outbox_ingestor.dart';
import '../storage/profile_repository.dart';
import '../storage/session_repository.dart';
import 'core_state.dart';
import 'session_preferences.dart';
import 'pattern_spec.dart';

/// A wellbeing check-in waiting for a response.
@immutable
class PendingCheckIn {
  const PendingCheckIn({required this.count, required this.message});
  final int count;
  final String message;
}

enum CheckInResponse { okay, takeBreak, uncomfortable }

/// Composes session requests (spec, limits, name) from preferences and
/// reflects native session state to the UI.
///
/// It decides nothing about safety: limits are computed conservatively here
/// but enforced natively, where they cannot be bypassed by the UI.
class SessionController extends ChangeNotifier {
  SessionController({
    required CoreBridge core,
    required SettingsController settings,
    required ProfileController profiles,
    required ProfileRepository profileRepository,
    required SessionRepository sessions,
    required OutboxIngestor ingestor,
    required SessionOwnership ownership,
    PreferenceLearner learner = const PreferenceLearner(),
    math.Random? random,
    DateTime Function()? clock,
  }) : _core = core,
       _settings = settings,
       _profiles = profiles,
       _profileRepository = profileRepository,
       _sessions = sessions,
       _ingestor = ingestor,
       _ownership = ownership,
       _learner = learner,
       _random = random ?? math.Random(),
       _clock = clock ?? DateTime.now {
    _settings.addListener(_onLimitsMaybeChanged);
    _profiles.addListener(_onLimitsMaybeChanged);
  }

  final CoreBridge _core;
  final SettingsController _settings;
  final ProfileController _profiles;
  final ProfileRepository _profileRepository;
  final SessionRepository _sessions;
  final OutboxIngestor _ingestor;
  final SessionOwnership _ownership;
  final PreferenceLearner _learner;
  final math.Random _random;
  final DateTime Function() _clock;

  StreamSubscription<CoreState>? _subscription;
  CoreState _state = CoreState.initial;
  final Stopwatch _sinceSnapshot = Stopwatch();
  int _lastCheckInCount = 0;
  PendingCheckIn? _pendingCheckIn;
  SessionEntry? _lastEnded;
  bool _interruptedNotice = false;
  int _archiveRevision = 0;
  SessionLimitsRequest? _lastSentLimits;
  bool _disposed = false;
  String? _acknowledgedEndedId;
  bool _confirmBeforeNextStart = false;

  /// 0..1 glow for decorative effects, from the real current output level.
  final ValueNotifier<double> energy = ValueNotifier<double>(0.25);

  /// The ended session the Stopped screen should show, until acknowledged.
  String? get endedAwaitingAcknowledgement {
    final SessionSnapshot s = _state.session;
    if (s.isEnded &&
        s.sessionId != null &&
        s.sessionId != _acknowledgedEndedId) {
      return s.sessionId;
    }
    final SessionEntry? last = _lastEnded;
    if (last != null && last.id != _acknowledgedEndedId) return last.id;
    return null;
  }

  void acknowledgeEnded() {
    _acknowledgedEndedId = endedAwaitingAcknowledgement ?? _acknowledgedEndedId;
    notifyListeners();
  }

  /// After a profile change, the next start asks for explicit confirmation.
  bool get confirmBeforeNextStart => _confirmBeforeNextStart;

  void markProfileChanged() {
    _confirmBeforeNextStart = true;
    notifyListeners();
  }

  CoreState get state => _state;
  SessionSnapshot get session => _state.session;
  DeviceState get device => _state.device;
  PendingCheckIn? get pendingCheckIn => _pendingCheckIn;

  /// The most recently finished session, for the Stopped screen.
  SessionEntry? get lastEnded => _lastEnded;

  /// True once after a session was cut short by Android closing Velvet.
  bool get hasInterruptedNotice => _interruptedNotice;

  /// Bumped whenever archive contents change, so lists can refresh.
  int get archiveRevision => _archiveRevision;

  /// Elapsed time interpolated between native snapshots (display only).
  Duration elapsedNow() {
    final SessionSnapshot s = _state.session;
    if (!s.isActive) return s.elapsed;
    final Duration e = s.elapsed + _sinceSnapshot.elapsed;
    return e > s.effectiveLimit ? s.effectiveLimit : e;
  }

  Duration remainingNow() {
    final Duration r = _state.session.effectiveLimit - elapsedNow();
    return r.isNegative ? Duration.zero : r;
  }

  Future<void> attach() async {
    _subscription ??= _core.states.listen(
      _onState,
      onError: (Object e) => logDiagnostic('session.stateStream', e),
    );
    _onState(await _core.currentState());
    _interruptedNotice = await _core.consumeInterruptedFlag();
    await _ingest();
  }

  void _onState(CoreState next) {
    if (_disposed) return;
    final SessionSnapshot previous = _state.session;
    _state = next;
    _sinceSnapshot
      ..reset()
      ..start();
    final SessionSnapshot s = next.session;
    if (s.isActive && !previous.isActive) {
      // Baseline for mid-session limit changes (also after the UI is recreated).
      _lastSentLimits ??= buildLimits();
    }
    if (!s.isActive) _lastSentLimits = null;
    if (s.isActive && s.breakReminderCount > _lastCheckInCount) {
      _lastCheckInCount = s.breakReminderCount;
      if (_settings.wellbeing.checkInsEnabled) {
        _pendingCheckIn = PendingCheckIn(
          count: s.breakReminderCount,
          message: CheckInMessages.forCount(s.breakReminderCount),
        );
      }
    }
    if (!s.isActive) _pendingCheckIn = null;
    final double glow = s.isActive
        ? 0.25 + 0.75 * s.currentPercent / 100
        : 0.25;
    if ((glow - energy.value).abs() >= 0.05) energy.value = glow;
    final bool justEnded =
        s.isEnded &&
        (previous.isActive ||
            previous.phase == SessionPhase.stopping ||
            previous.sessionId != s.sessionId);
    notifyListeners();
    if (justEnded) unawaited(_ingest());
  }

  Future<void> _ingest() async {
    try {
      final IngestResult result = await _ingestor.ingest();
      if (_disposed) return;
      if (result.interrupted) _interruptedNotice = true;
      if (result.imported.isNotEmpty) {
        final String? current = _state.session.sessionId;
        _lastEnded =
            result.imported
                .where((SessionEntry e) => e.id == current)
                .firstOrNull ??
            result.imported.last;
        _archiveRevision++;
        notifyListeners();
      }
    } on Exception catch (e) {
      logDiagnostic('session.ingest', e);
    }
  }

  /// Re-reads archive state after it was edited elsewhere.
  void notifyArchiveChanged() {
    _archiveRevision++;
    notifyListeners();
  }

  void dismissInterruptedNotice() {
    _interruptedNotice = false;
    notifyListeners();
  }

  DateTime _startOfToday() {
    final DateTime now = _clock();
    return DateTime(now.year, now.month, now.day);
  }

  /// Today's use across every profile. Profile changes cannot reset it.
  Duration usedToday() => _sessions.usedSince(_startOfToday());

  /// Why a session can't start right now, in plain words, or null if nothing
  /// on this side prevents it. The native safety controller decides for itself;
  /// this only explains it in advance.
  String? get restriction {
    final int? battery = _state.phoneBatteryPercent;
    if (battery != null && SafetyPolicy.isPhoneBatteryTooLow(battery)) {
      return 'Phone battery is at $battery%. Sessions need more than '
          '${SafetyPolicy.lowBatteryPercent}%: charge your phone first.';
    }
    if (_state.session.standaloneStop == StandaloneStop.pending) {
      return 'A stop is still being sent to your device.';
    }
    final Duration? remaining = buildLimits().dailyRemaining;
    if (remaining != null && remaining < const Duration(minutes: 1)) {
      return "Today's session limit is used up. It resets at midnight.";
    }
    return null;
  }

  /// True when the person might appreciate a gentle suggestion to rest first.
  bool shouldSuggestRest() =>
      _settings.wellbeing.restReminders &&
      _sessions.countSince(_clock().subtract(const Duration(hours: 2))) >= 3;

  SessionLimitsRequest buildLimits() => SessionLimitsRequest.build(
    effective: _profiles.effectiveLimits(_settings.safety),
    usedToday: usedToday(),
    checkInInterval: _settings.wellbeing.checkInInterval,
    channelShares: channelSharesFor(_profiles.active, _state.device),
  );

  /// Motors of the connected, identified device (1 for single-motor), or null
  /// with no device. Used so learning knows which motor layout feedback is about.
  int? get connectedMotorCount {
    final DeviceCapabilities? caps = _state.device.capabilities;
    if (caps == null) return null;
    return caps.channels.isEmpty ? 1 : caps.channels.length;
  }

  /// The active profile's per-motor shares for the connected device, or null
  /// for single-motor devices. Learned preferences never touch these: they are
  /// explicit user limits, enforced natively below the overall cap.
  static List<double>? channelSharesFor(Profile profile, DeviceState device) {
    final int count = device.capabilities?.channels.length ?? 0;
    if (count < 2) return null;
    return profile.preferences
        .channelsFor(device.modelCode, count)
        .map((ChannelSetting s) => s.share)
        .toList(growable: false);
  }

  PatternSpec buildSpec(Profile profile, {PatternSpec? replay}) {
    final int seed = _random.nextInt(1 << 30);
    if (replay != null) return replay.copyWith(variationSeed: seed);
    final double start = profile.preferences.startingIntensityPercent / 100;
    final double target = profile.preferences.mode == SessionMode.adaptive
        ? _learner.adaptiveTarget(
            start,
            profile.preferences.style,
            _profiles.learnedWeightsFor(
              profile.id,
              now: _clock(),
              motorCount: connectedMotorCount,
            ),
          )
        : start;
    return PatternSpec(
      style: profile.preferences.style,
      waveform: profile.preferences.waveform,
      flow: profile.preferences.flow,
      mode: profile.preferences.mode,
      targetLevel: target,
      variationSeed: seed,
    );
  }

  /// Start a session only on an explicit user action. Never called automatically.
  ///
  /// [followMusic] drives output from Resonance's analysis instead of the
  /// pattern. The native core allows it only on the simulated device until it
  /// has been validated physically (SafetyController.MUSIC_ON_PHYSICAL_DEVICES).
  Future<StartOutcome> start({
    PatternSpec? replay,
    bool followMusic = false,
  }) async {
    final Profile profile = _profiles.active;
    PatternSpec spec = buildSpec(profile, replay: replay);
    if (followMusic) spec = spec.copyWith(source: PatternSource.music);
    final String title = spec.style.sessionTitle;
    final String name = '$title #${_sessions.countWithTitle(title) + 1}';
    final SessionLimitsRequest limits = buildLimits();
    final StartOutcome outcome = await _core.startSession(
      name: name,
      spec: spec,
      limits: limits,
      transition: profile.preferences.transition,
    );
    if (outcome is StartAccepted) {
      _confirmBeforeNextStart = false;
      _ownership.record(outcome.sessionId, profile.id);
      _lastSentLimits = limits;
      _lastCheckInCount = 0;
      _pendingCheckIn = null;
      _lastEnded = null;
    }
    return outcome;
  }

  /// Pineapples. No confirmation, no delay, no feedback recorded.
  void emergencyStop() {
    unawaited(_core.emergencyStop());
  }

  Future<void> adjustTarget(double delta) async {
    final PatternSpec? spec = session.spec;
    if (!session.isActive || spec == null) return;
    await _core.updateSpec(
      spec.copyWith(targetLevel: spec.targetLevel + delta),
    );
  }

  /// Explicit positive feedback for what is happening now.
  void moreLikeThis() => _recordLive(FeedbackKind.moreLikeThis);

  /// Explicit negative feedback; switches away immediately.
  Future<void> neverAgain() async {
    final PatternSpec? spec = session.spec;
    if (!session.isActive || spec == null) return;
    _recordLive(FeedbackKind.neverAgain);
    final PatternSpec next = _learner.alternative(
      spec,
      _profiles.learnedWeightsFor(
        _profiles.active.id,
        now: _clock(),
        motorCount: connectedMotorCount,
      ),
      _random,
    );
    await _core.updateSpec(next);
  }

  /// Try a different texture. Not feedback.
  Future<void> surpriseMe() async {
    final PatternSpec? spec = session.spec;
    if (!session.isActive || spec == null) return;
    await _core.updateSpec(
      _learner.alternative(
        spec,
        _profiles.learnedWeightsFor(
          _profiles.active.id,
          now: _clock(),
          motorCount: connectedMotorCount,
        ),
        _random,
      ),
    );
  }

  void _recordLive(FeedbackKind kind) {
    final PatternSpec? spec = session.spec;
    if (!session.isActive || spec == null) return;
    _profileRepository.addFeedback(
      _profiles.active.id,
      FeedbackEvent(
        kind: kind,
        style: spec.style,
        waveform: spec.waveform,
        flow: spec.flow,
        createdAt: _clock(),
        motorCount: connectedMotorCount,
      ),
      // Not linked: the running session is not in the archive yet.
    );
  }

  /// Optional rating after a session. Explicit feedback only.
  void saveFeedback(
    SessionEntry entry, {
    int? rating,
    bool? liked,
    String? notes,
  }) {
    _sessions.setFeedback(entry.id, rating: rating, liked: liked, notes: notes);
    final PatternSpec? spec = entry.spec;
    final int? profileId = entry.profileId;
    if (spec != null && profileId != null) {
      final DateTime now = _clock();
      if (rating != null) {
        _profileRepository.addFeedback(
          profileId,
          FeedbackEvent(
            kind: FeedbackKind.rating,
            style: spec.style,
            waveform: spec.waveform,
            flow: spec.flow,
            createdAt: now,
            rating: rating,
            motorCount: entry.motorCount,
          ),
          sessionId: entry.id,
        );
      }
      if (liked != null) {
        _profileRepository.addFeedback(
          profileId,
          FeedbackEvent(
            kind: liked ? FeedbackKind.liked : FeedbackKind.disliked,
            style: spec.style,
            waveform: spec.waveform,
            flow: spec.flow,
            createdAt: now,
            motorCount: entry.motorCount,
          ),
          sessionId: entry.id,
        );
      }
    }
    notifyArchiveChanged();
  }

  /// "More like this" from the archive.
  void moreLikeArchived(SessionEntry entry) {
    final PatternSpec? spec = entry.spec;
    if (spec == null) return;
    _profileRepository.addFeedback(
      _profiles.active.id,
      FeedbackEvent(
        kind: FeedbackKind.moreLikeThis,
        style: spec.style,
        waveform: spec.waveform,
        flow: spec.flow,
        createdAt: _clock(),
        motorCount: entry.motorCount,
      ),
      sessionId: entry.id,
    );
  }

  /// Respond to a check-in. Never recorded as preference feedback.
  Future<void> respondToCheckIn(CheckInResponse response) async {
    _pendingCheckIn = null;
    notifyListeners();
    if (response == CheckInResponse.okay) return;
    await _core.stopForWellbeing();
  }

  /// Used by profile switching: stop with PROFILE_CHANGE if a session runs.
  Future<bool> stopForProfileChange() async {
    if (!session.isActive) return false;
    await _core.stopForProfileChange();
    return true;
  }

  void _onLimitsMaybeChanged() {
    if (!session.isActive) return;
    final SessionLimitsRequest next = buildLimits();
    final SessionLimitsRequest? last = _lastSentLimits;
    if (last != null &&
        last.sessionLimit == next.sessionLimit &&
        last.intensityCap == next.intensityCap &&
        last.checkInInterval == next.checkInInterval &&
        listEquals(last.channelShares, next.channelShares)) {
      return;
    }
    _lastSentLimits = next;
    // Native merges this: the duration can only shorten mid-session.
    unawaited(_core.updateLimits(next));
  }

  @override
  void dispose() {
    _disposed = true;
    _settings.removeListener(_onLimitsMaybeChanged);
    _profiles.removeListener(_onLimitsMaybeChanged);
    energy.dispose();
    unawaited(_subscription?.cancel());
    _subscription = null;
    super.dispose();
  }
}
