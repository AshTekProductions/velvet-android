import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/app/app_settings.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/session_controller.dart';
import 'package:velvet/profiles/profile.dart';
import 'package:velvet/profiles/profile_controller.dart';
import 'package:velvet/safety/safety_limits.dart';
import 'package:velvet/services/core_bridge.dart';
import 'package:velvet/storage/session_repository.dart';

import 'support/fakes.dart';

void main() {
  late FakeCoreBridge core;
  late AppServices services;
  late SessionController sessions;

  setUp(() async {
    core = FakeCoreBridge()
      ..state = CoreState(
        session: SessionSnapshot.idle,
        device: readyDevice,
        phoneBatteryPercent: 80,
      );
    services = buildServices(core: core);
    sessions = services.sessions;
    await sessions.attach();
  });

  tearDown(() async {
    await services.dispose();
    await core.close();
  });

  Future<void> pump() => Future<void>.delayed(Duration.zero);

  test('attaching never starts a session (no automatic resumption)', () async {
    expect(core.calls, isNot(contains('start')));
    core.emit(
      CoreState(
        session: SessionSnapshot.idle,
        device: readyDevice,
        phoneBatteryPercent: 100,
      ),
    );
    await pump();
    expect(core.calls, isNot(contains('start')));
  });

  test('start sends effective limits: global tightened by profile', () async {
    services.settings.updateSafety(
      const SafetyLimits(
        sessionLimitMinutes: 45,
        intensityCapPercent: 80,
        dailyLimitMinutes: null,
      ),
    );
    final Profile p = services.profiles.create(name: 'Calm');
    services.profiles.save(
      p.copyWith(
        boundaries: const ProfileBoundaries(
          sessionLimitMinutes: 20,
          intensityCapPercent: 50,
        ),
      ),
    );
    await services.profiles.select(p.id);
    await sessions.start();
    final SessionLimitsRequest limits = core.starts.single.limits;
    expect(limits.sessionLimit, const Duration(minutes: 20));
    expect(limits.intensityCap, 0.5);
  });

  test('a profile can never exceed the 60-minute hard limit', () async {
    services.settings.updateSafety(
      const SafetyLimits(
        sessionLimitMinutes: 60,
        intensityCapPercent: 100,
        dailyLimitMinutes: null,
      ),
    );
    await sessions.start();
    expect(
      core.starts.single.limits.sessionLimit,
      lessThanOrEqualTo(const Duration(minutes: 60)),
    );
  });

  test('daily allowance is cumulative across profiles', () async {
    services.settings.updateSafety(
      const SafetyLimits(
        sessionLimitMinutes: 30,
        intensityCapPercent: 60,
        dailyLimitMinutes: 60,
      ),
    );
    final DateTime now = DateTime.now();
    final Profile other = services.profiles.create(name: 'Other');
    services.sessionRepository.insert(_entry('a', now, 25, 1));
    services.sessionRepository.insert(_entry('b', now, 20, other.id));
    await services.profiles.select(other.id);
    await sessions.start();
    expect(
      core.starts.single.limits.dailyRemaining,
      const Duration(minutes: 15),
    );
  });

  test('changing profile during a session stops it first and requires explicit confirmation to start again', () async {
    core.emit(activeState());
    await pump();
    final Profile other = services.profiles.create(name: 'Other');
    final ProfileSwitchResult result = await services.profiles.select(other.id);
    expect(result, ProfileSwitchResult.switchedAfterStoppingSession);
    expect(core.calls, contains('stopForProfileChange'));
    expect(core.calls, isNot(contains('start')));
    expect(sessions.confirmBeforeNextStart, isTrue);
    core.emit(endedState(reason: StopReason.profileChange));
    await pump();
    expect(core.calls.where((String c) => c == 'start'), isEmpty);
  });

  test('profile change records no preference feedback', () async {
    core.emit(activeState());
    await pump();
    await services.profiles.select(services.profiles.create(name: 'X').id);
    expect(services.profileRepository.feedbackFor(1), isEmpty);
  });

  test(
    'emergency stop is immediate, repeatable and records no feedback',
    () async {
      core.emit(activeState());
      await pump();
      for (int i = 0; i < 10; i++) {
        sessions.emergencyStop();
      }
      await pump();
      expect(
        core.calls.where((String c) => c == 'emergencyStop'),
        hasLength(10),
      );
      expect(services.profileRepository.feedbackFor(1), isEmpty);
    },
  );

  test('"Never again" records feedback for the active profile and switches pattern', () async {
    core.emit(activeState());
    await pump();
    await sessions.neverAgain();
    expect(
      services.profileRepository.feedbackFor(1).single.kind.name,
      'neverAgain',
    );
    expect(
      core.specUpdates.single.waveform !=
              activeState().session.spec!.waveform ||
          core.specUpdates.single.flow != activeState().session.spec!.flow,
      isTrue,
    );
  });

  test(
    'check-ins appear only when enabled; "uncomfortable" stops via wellbeing',
    () async {
      core.emit(activeState(breakReminderCount: 1));
      await pump();
      expect(sessions.pendingCheckIn, isNull, reason: 'disabled by default');

      services.settings.updateWellbeing(
        WellbeingSettings.defaults.copyWith(checkInsEnabled: true),
      );
      core.emit(activeState(breakReminderCount: 2));
      await pump();
      expect(sessions.pendingCheckIn, isNotNull);
      await sessions.respondToCheckIn(CheckInResponse.okay);
      expect(core.calls, isNot(contains('stopForWellbeing')));

      core.emit(activeState(breakReminderCount: 3));
      await pump();
      await sessions.respondToCheckIn(CheckInResponse.uncomfortable);
      expect(core.calls, contains('stopForWellbeing'));
      expect(
        services.profileRepository.feedbackFor(1),
        isEmpty,
        reason: 'check-ins are never feedback',
      );
    },
  );

  test('preference edits never restart or reset the native timer; limits only resent when changed', () async {
    core.emit(activeState(elapsed: const Duration(minutes: 12)));
    await pump();
    services.profiles.save(
      services.profiles.active.copyWith(minimalSessionView: true),
    );
    expect(core.limitUpdates, isEmpty);
    expect(core.calls, isNot(contains('start')));
    services.settings.updateSafety(
      services.settings.safety.copyWith(sessionLimitMinutes: 10),
    );
    expect(core.limitUpdates.single.sessionLimit, const Duration(minutes: 10));
    expect(
      sessions.elapsedNow(),
      greaterThanOrEqualTo(const Duration(minutes: 10)),
    );
  });

  test(
    'ended session is ingested into the archive and shown until acknowledged',
    () async {
      core.emit(activeState());
      await pump();
      core.outbox.add(OutboxRecord(id: 's-1', json: outboxJson()));
      core.emit(endedState(reason: StopReason.timeLimit));
      await pump();
      await pump();
      expect(services.sessionRepository.byId('s-1'), isNotNull);
      expect(sessions.endedAwaitingAcknowledgement, 's-1');
      sessions.acknowledgeEnded();
      expect(sessions.endedAwaitingAcknowledgement, isNull);
    },
  );

  test('rest suggestion after several recent sessions (if enabled)', () {
    final DateTime now = DateTime.now();
    for (int i = 0; i < 3; i++) {
      services.sessionRepository.insert(
        _entry('r$i', now.subtract(Duration(minutes: 10 * i)), 5, 1),
      );
    }
    expect(sessions.shouldSuggestRest(), isTrue);
    services.settings.updateWellbeing(
      WellbeingSettings.defaults.copyWith(restReminders: false),
    );
    expect(sessions.shouldSuggestRest(), isFalse);
  });

  test('session names count per style', () async {
    await sessions.start();
    expect(core.starts.single.name, 'Slow Burn #1');
  });

  test('built spec keeps explicit preferences; target stays within 0..1', () {
    final Profile p = services.profiles.active;
    final spec = sessions.buildSpec(p);
    expect(spec.style, p.preferences.style);
    expect(spec.waveform, p.preferences.waveform);
    expect(spec.flow, p.preferences.flow);
    expect(spec.targetLevel, inInclusiveRange(0.0, 1.0));
  });
}

SessionEntry _entry(String id, DateTime at, int minutes, int profileId) =>
    SessionEntry(
      id: id,
      name: 'Slow Burn #9',
      profileId: profileId,
      startedAt: at,
      duration: Duration(minutes: minutes),
      durationApproximate: false,
      stopReason: StopReason.timeLimit,
      stopConfirmation: StopConfirmation.acknowledged,
      peakPercent: 0,
      averagePercent: 0,
      samples: Uint8List(0),
      sampleInterval: const Duration(seconds: 1),
      favourite: false,
    );
