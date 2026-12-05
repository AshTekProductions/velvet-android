import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/app/app_settings.dart';
import 'package:velvet/backup/backup_format.dart';
import 'package:velvet/backup/backup_service.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/engine/session_preferences.dart';
import 'package:velvet/learning/preference_learner.dart';
import 'package:velvet/profiles/profile.dart';
import 'package:velvet/safety/safety_limits.dart';
import 'package:velvet/services/system_bridge.dart';
import 'package:velvet/storage/session_repository.dart';

import 'support/fakes.dart';

SessionEntry _entry(String id, int profileId) => SessionEntry(
  id: id,
  name: 'Edge Play #1',
  profileId: profileId,
  startedAt: DateTime(2026, 11, 1),
  duration: const Duration(minutes: 12),
  durationApproximate: false,
  stopReason: StopReason.emergencyStop,
  stopConfirmation: StopConfirmation.commandSent,
  peakPercent: 60,
  averagePercent: 40,
  samples: Uint8List.fromList(<int>[1, 2, 3]),
  sampleInterval: const Duration(seconds: 3),
  rating: 4,
  liked: true,
  notes: 'private',
  favourite: true,
);

FeedbackEvent _event() => FeedbackEvent(
  kind: FeedbackKind.neverAgain,
  style: IntensityStyle.high,
  waveform: Waveform.intense,
  flow: PatternFlow.rising,
  createdAt: DateTime(2026, 10, 1),
);

void main() {
  late AppServices source;
  late Profile raven;

  setUp(() {
    source = buildServices();
    raven = source.profileRepository.create(
      name: 'Raven',
      emblem: ProfileEmblem.raven,
      colour: ProfileColour.violet,
      preferences: SessionPreferences.defaults.copyWith(
        style: IntensityStyle.high,
      ),
      boundaries: const ProfileBoundaries(intensityCapPercent: 30),
      minimalSessionView: true,
    );
    source.profileRepository.addFeedback(raven.id, _event());
    source.sessionRepository.insert(_entry('s-1', raven.id));
    source.settings.updateSafety(
      const SafetyLimits(
        sessionLimitMinutes: 45,
        intensityCapPercent: 80,
        dailyLimitMinutes: null,
      ),
    );
    source.settings.updateWellbeing(
      WellbeingSettings.defaults.copyWith(checkInsEnabled: true),
    );
  });

  BackupSelection all(AppServices s) => BackupSelection(
    settings: true,
    safetyLimits: true,
    sessionHistory: true,
    learning: true,
    profileIds: s.profileRepository.list().map((Profile p) => p.id).toSet(),
  );

  test(
    'round-trips profiles, learning, history and settings to another install',
    () {
      final Uint8List plain = source.backup.buildPlain(
        all(source),
        now: DateTime(2026, 11, 28),
        appVersion: '1.0.0',
      );
      final BackupContents contents = BackupFormat.decode(plain);

      final AppServices target = buildServices();
      final RestoreReport report = target.backup.restore(
        contents,
        settings: true,
        safetyLimits: true,
        sessionHistory: true,
        learning: true,
        profileNames: <String>{'Raven', 'Velvet'},
      );
      expect(report.profilesRestored, 2);
      expect(report.sessionsRestored, 1);
      final Profile restored = target.profileRepository.list().firstWhere(
        (Profile p) => p.name == 'Raven',
      );
      expect(restored.preferences.style, IntensityStyle.high);
      expect(restored.boundaries.intensityCapPercent, 30);
      expect(restored.minimalSessionView, isTrue);
      expect(target.profileRepository.feedbackFor(restored.id), hasLength(1));
      final SessionEntry s = target.sessionRepository.byId('s-1')!;
      expect(
        s.profileId,
        restored.id,
        reason: 'session re-linked to the new profile id',
      );
      expect(s.notes, 'private');
      expect(
        target.settingsRepositoryForTest.readWellbeing().checkInsEnabled,
        isTrue,
      );
    },
  );

  test('selected profiles only', () {
    final Uint8List plain = source.backup.buildPlain(
      BackupSelection(
        settings: false,
        safetyLimits: false,
        sessionHistory: false,
        learning: false,
        profileIds: <int>{raven.id},
      ),
      now: DateTime(2026),
      appVersion: '1.0.0',
    );
    final BackupContents c = BackupFormat.decode(plain);
    expect(c.profiles.map((BackupProfile p) => p.profile.name), <String>[
      'Raven',
    ]);
    expect(c.profiles.single.learning, isEmpty);
    expect(c.sessions, isEmpty);
    expect(c.safety, isNull);
  });

  test('restore never loosens global safety limits', () {
    final Uint8List plain = source.backup.buildPlain(
      all(source),
      now: DateTime(2026),
      appVersion: '1.0.0',
    );
    final AppServices target = buildServices();
    target.settings.updateSafety(
      const SafetyLimits(
        sessionLimitMinutes: 20,
        intensityCapPercent: 50,
        dailyLimitMinutes: 60,
      ),
    );
    final RestoreReport r = target.backup.restore(
      BackupFormat.decode(plain),
      settings: false,
      safetyLimits: true,
      sessionHistory: false,
      learning: false,
      profileNames: const <String>{},
    );
    expect(r.safetyLimitsKeptStricter, isTrue);
    expect(
      target.settingsRepositoryForTest.readSafety(),
      const SafetyLimits(
        sessionLimitMinutes: 20,
        intensityCapPercent: 50,
        dailyLimitMinutes: 60,
      ),
    );
  });

  test('restore never touches the device', () {
    final FakeCoreBridge core = FakeCoreBridge();
    final AppServices target = buildServices(core: core);
    target.backup.restore(
      BackupFormat.decode(
        source.backup.buildPlain(
          all(source),
          now: DateTime(2026),
          appVersion: '1',
        ),
      ),
      settings: true,
      safetyLimits: true,
      sessionHistory: true,
      learning: true,
      profileNames: <String>{'Raven'},
    );
    expect(core.calls, isEmpty);
  });

  test('a failing restore changes nothing (transactional)', () {
    final AppServices target = buildServices();
    // Fill the target to the profile limit so creating "Raven" fails midway.
    for (int i = target.profileRepository.list().length; i < 24; i++) {
      target.profileRepository.create(name: 'P$i');
    }
    target.sessionRepository.insert(_entry('keep', 1));
    final BackupContents c = BackupFormat.decode(
      source.backup.buildPlain(
        all(source),
        now: DateTime(2026),
        appVersion: '1',
      ),
    );
    expect(
      () => target.backup.restore(
        c,
        settings: true,
        safetyLimits: true,
        sessionHistory: true,
        learning: true,
        profileNames: <String>{'Raven'},
      ),
      throwsStateError,
    );
    expect(
      target.sessionRepository.list().map((SessionEntry e) => e.id),
      <String>['keep'],
    );
    expect(
      target.profileRepository.list().any((Profile p) => p.name == 'Raven'),
      isFalse,
    );
  });

  group('rejects corrupt or malicious backups', () {
    Uint8List bytes(Object json) =>
        Uint8List.fromList(utf8.encode(jsonEncode(json)));

    test('wrong format id or version', () {
      expect(
        () => BackupFormat.decode(bytes(<String, Object?>{'format': 'x'})),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => BackupFormat.decode(
          bytes(<String, Object?>{
            'format': 'velvet-backup',
            'version': 2,
            'createdAt': 0,
            'includesLearning': false,
            'sections': <String, Object?>{},
          }),
        ),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('garbage and truncated input', () {
      expect(
        () => BackupFormat.decode(Uint8List.fromList(<int>[0xff, 0xfe, 0x00])),
        throwsA(isA<BackupFormatException>()),
      );
      final Uint8List good = source.backup.buildPlain(
        all(source),
        now: DateTime(2026),
        appVersion: '1',
      );
      expect(
        () => BackupFormat.decode(
          Uint8List.sublistView(good, 0, good.length ~/ 2),
        ),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('out-of-range values inside an otherwise valid file', () {
      final Map<String, Object?> json = jsonDecode(
        utf8.decode(
          source.backup.buildPlain(
            all(source),
            now: DateTime(2026),
            appVersion: '1',
          ),
        ),
      ) as Map<String, Object?>;
      (json['sections']! as Map<String, Object?>)['safety'] = <String, Object?>{
        'sessionLimitMinutes': 600,
        'intensityCapPercent': 100,
        'dailyLimitMinutes': null,
      };
      expect(
        () => BackupFormat.decode(bytes(json)),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('oversized input', () {
      expect(
        () => BackupFormat.decode(Uint8List(BackupFormat.maxPlainBytes + 1)),
        throwsA(isA<BackupFormatException>()),
      );
    });
  });

  test(
    'export writes an encrypted envelope; import with wrong password fails',
    () async {
      final FakeSystemBridge system = FakeSystemBridge();
      final AppServices s = buildServices(system: system);
      expect(
        await s.backup.export(all(s), 'correct horse', appVersion: '1'),
        isTrue,
      );
      system.documentToOpen = system.savedDocument;
      expect(
        () => s.backup.open('wrong password'),
        throwsA(isA<BackupCryptoException>()),
      );
      expect(await s.backup.open('correct horse'), isA<BackupContents>());
      expect(
        BackupFormat.fileName(DateTime(2026, 1, 5)),
        'Velvet_Backup_2026-01-05.velvet',
      );
    },
  );
}

extension on AppServices {
  // Read-only access for assertions.
  SettingsRepositoryView get settingsRepositoryForTest =>
      SettingsRepositoryView(this);
}

class SettingsRepositoryView {
  SettingsRepositoryView(this._s);
  final AppServices _s;
  SafetyLimits readSafety() {
    _s.settings.reload();
    return _s.settings.safety;
  }

  WellbeingSettings readWellbeing() {
    _s.settings.reload();
    return _s.settings.wellbeing;
  }
}
