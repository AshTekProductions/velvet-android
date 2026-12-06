import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/backup/backup_format.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/engine/session_preferences.dart';
import 'package:velvet/learning/preference_learner.dart';
import 'package:velvet/profiles/profile.dart';
import 'package:velvet/safety/safety_limits.dart';
import 'package:velvet/storage/outbox_ingestor.dart';
import 'package:velvet/storage/profile_repository.dart';
import 'package:velvet/storage/session_repository.dart';
import 'package:velvet/storage/velvet_database.dart';

import 'multi_actuator_test.dart' show edgeDevice;
import 'support/fakes.dart';

const PatternSpec _spec = PatternSpec(
  style: IntensityStyle.medium,
  waveform: Waveform.fluctuating,
  flow: PatternFlow.wave,
  mode: SessionMode.adaptive,
  targetLevel: 0.6,
  variationSeed: 7,
);

ChannelTrace _trace(String label, List<int> samples) => ChannelTrace(
  label: label,
  peakPercent: samples.reduce((int a, int b) => a > b ? a : b),
  averagePercent: 30,
  samples: Uint8List.fromList(samples),
);

SessionEntry _dualEntry(String id, {int? profileId = 1}) => SessionEntry(
  id: id,
  name: 'Edge #1',
  profileId: profileId,
  startedAt: DateTime(2026, 12, 5, 20),
  duration: const Duration(minutes: 3),
  durationApproximate: false,
  stopReason: StopReason.emergencyStop,
  stopConfirmation: StopConfirmation.acknowledged,
  spec: _spec,
  deviceModel: 'Lovense Edge',
  peakPercent: 60,
  averagePercent: 35,
  samples: Uint8List.fromList(<int>[10, 60, 40]),
  sampleInterval: const Duration(seconds: 1),
  favourite: false,
  channels: <ChannelTrace>[
    _trace('Motor 1', <int>[10, 60, 20]),
    _trace('Motor 2', <int>[5, 30, 40]),
  ],
);

FeedbackEvent _event(FeedbackKind kind, {int? motors, Waveform? wave}) =>
    FeedbackEvent(
      kind: kind,
      style: IntensityStyle.medium,
      waveform: wave ?? Waveform.steady,
      flow: PatternFlow.wave,
      createdAt: DateTime(2026, 12, 5),
      motorCount: motors,
    );

void main() {
  group('database v2 to v3 (1.2.x to 1.3.0)', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('velvet_v3_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test(
      '1.2.x profiles, sessions, feedback and settings survive unchanged',
      () {
        final String path = '${tmp.path}/u.db';
        final VelvetDatabase v2 = VelvetDatabase.open(
          path,
          hexKey: null,
          migrations: defaultMigrations.sublist(0, 2),
        );
        // Exactly what 1.2.0 writes: preferences without transition or
        // channels, a session without channels_json, feedback without a
        // motor count, and an ordinary setting.
        v2.db.execute(
          "UPDATE profiles SET preferences_json = '{\"style\":\"medium\",\"waveform\":\"intense\","
          "\"flow\":\"rising\",\"mode\":\"sadistic\",\"startingIntensityPercent\":45}' WHERE id = 1;",
        );
        v2.db.execute(
          'INSERT INTO sessions (id, name, profile_id, started_at, duration_ms, stop_reason, '
          'stop_confirmation, device_model, peak_percent, average_percent, samples, '
          'sample_interval_ms, rating, liked, notes, favourite) VALUES '
          "('old', 'Slow Burn #1', 1, 1, 60000, 'timeLimit', 'acknowledged', "
          "'Lovense Edge', 40, 20, x'0a14', 1000, 4, 1, 'kept', 1);",
        );
        v2.db.execute(
          'INSERT INTO feedback_events (profile_id, session_id, created_at, kind, style, '
          "waveform, flow, rating) VALUES (1, 'old', 1, 'rating', 'medium', 'steady', 'wave', 4);",
        );
        v2.db.execute(
          "INSERT INTO settings (key, value, updated_at) VALUES ('safety', '{\"x\":1}', 1);",
        );
        v2.close();

        final VelvetDatabase v3 = VelvetDatabase.open(path, hexKey: null);
        expect(v3.version, VelvetDatabase.schemaVersion);
        final SessionEntry old = SessionRepository(v3).byId('old')!;
        expect(old.name, 'Slow Burn #1');
        expect(old.samples, <int>[10, 20]);
        expect(old.rating, 4);
        expect(old.liked, isTrue);
        expect(old.notes, 'kept');
        expect(old.favourite, isTrue);
        expect(old.channels, isEmpty);
        // 1.2.x drove every motor at one level: one independent layout.
        expect(old.motorCount, 1);

        final ProfileRepository profiles = ProfileRepository(v3);
        final List<FeedbackEvent> feedback = profiles.feedbackFor(1);
        expect(feedback, hasLength(1));
        expect(feedback.single.rating, 4);
        expect(feedback.single.motorCount, isNull);

        final Profile p = profiles.list().single;
        expect(p.preferences.style, IntensityStyle.medium);
        expect(p.preferences.mode, SessionMode.sadistic);
        expect(p.preferences.startingIntensityPercent, 45);
        expect(p.preferences.transition, TransitionStyle.smooth);
        expect(p.preferences.channelSettings, isEmpty);

        expect(
          v3.db.select("SELECT value FROM settings WHERE key = 'safety';"),
          hasLength(1),
        );
        v3.close();
      },
    );

    test('a motor count outside 1..8 is refused by the database', () {
      final VelvetDatabase db = VelvetDatabase.inMemory();
      expect(
        () => db.db.execute(
          'INSERT INTO feedback_events (profile_id, created_at, kind, style, waveform, flow, motor_count) '
          "VALUES (1, 1, 'liked', 'medium', 'steady', 'wave', 9);",
        ),
        throwsA(anything),
      );
      db.close();
    });
  });

  group('archive', () {
    test('per-motor traces round-trip through the database', () {
      final VelvetDatabase db = VelvetDatabase.inMemory();
      final SessionRepository repo = SessionRepository(db);
      repo.insert(_dualEntry('dual'));
      final SessionEntry back = repo.byId('dual')!;
      expect(back.channels, hasLength(2));
      expect(back.channels[0].label, 'Motor 1');
      expect(back.channels[0].samples, <int>[10, 60, 20]);
      expect(back.channels[1].samples, <int>[5, 30, 40]);
      expect(back.channels[1].peakPercent, 40);
      expect(back.motorCount, 2);
      db.close();
    });

    test('a damaged stored trace still shows the session', () {
      final VelvetDatabase db = VelvetDatabase.inMemory();
      final SessionRepository repo = SessionRepository(db);
      repo.insert(_dualEntry('dual'));
      db.db.execute(
        "UPDATE sessions SET channels_json = '{oops' WHERE id = 'dual';",
      );
      final SessionEntry back = repo.byId('dual')!;
      expect(back.channels, isEmpty);
      expect(back.samples, <int>[10, 60, 40]);
      db.close();
    });
  });

  group('native outbox records', () {
    Map<String, Object?> record({Object? channels}) => <String, Object?>{
      'schema': 1,
      'sessionId': 'abc-1',
      'sessionName': 'Edge #1',
      'startedAtWallMs': 1,
      'durationMs': 3000,
      'durationApproximate': false,
      'stopReason': 'EMERGENCY_STOP',
      'stopConfirmation': 'ACKNOWLEDGED',
      'spec': null,
      'deviceModel': 'Lovense Edge',
      'peakPercent': 60,
      'averagePercent': 35,
      'samples': <int>[10, 60, 40],
      'sampleIntervalMs': 1000,
      'channels': ?channels,
    };

    Map<String, Object?> channel(String label, List<int> samples) =>
        <String, Object?>{
          'label': label,
          'peakPercent': 60,
          'averagePercent': 30,
          'samples': samples,
        };

    test('a dual-motor record keeps each motor', () {
      final SessionEntry? e = OutboxIngestor.parseRecord(
        jsonEncode(
          record(
            channels: <Object?>[
              channel('Motor 1', <int>[10, 60, 20]),
              channel('Motor 2', <int>[5, 30, 40]),
            ],
          ),
        ),
      );
      expect(e, isNotNull);
      expect(e!.channels.map((ChannelTrace c) => c.label), <String>[
        'Motor 1',
        'Motor 2',
      ]);
    });

    test('a single-motor (or 1.2.x) record is read exactly as before', () {
      final SessionEntry? e = OutboxIngestor.parseRecord(jsonEncode(record()));
      expect(e, isNotNull);
      expect(e!.channels, isEmpty);
      expect(e.samples, <int>[10, 60, 40]);
    });

    test('traces that do not line up, or bad values, are rejected', () {
      for (final Object? bad in <Object?>[
        <Object?>[
          channel('Motor 1', <int>[10, 60]),
          channel('Motor 2', <int>[5, 30, 40]),
        ],
        <Object?>[
          channel('Motor 1', <int>[10, 60, 101]),
          channel('Motor 2', <int>[5, 30, 40]),
        ],
        <Object?>[
          channel('Motor 1', <int>[10, 60, 20]),
        ],
        'not a list',
      ]) {
        expect(
          OutboxIngestor.parseRecord(jsonEncode(record(channels: bad))),
          isNull,
          reason: '$bad',
        );
      }
    });
  });

  group('backups', () {
    test('per-motor traces and feedback motor counts round-trip', () {
      final Profile profile = Profile(
        id: 1,
        name: 'Velvet',
        emblem: null,
        colour: ProfileColour.crimson,
        preferences: SessionPreferences.defaults,
        boundaries: ProfileBoundaries.none,
        minimalSessionView: false,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final Uint8List bytes = BackupFormat.encode(
        createdAt: DateTime(2026, 12, 5),
        appVersion: '1.3.0',
        profiles: <BackupProfile>[
          BackupProfile(
            profile: profile,
            learning: <FeedbackEvent>[
              _event(FeedbackKind.liked, motors: 2),
              _event(FeedbackKind.disliked),
            ],
          ),
        ],
        sessions: <SessionEntry>[_dualEntry('dual')],
        includeLearning: true,
      );
      final BackupContents back = BackupFormat.decode(bytes);
      expect(back.sessions.single.channels, hasLength(2));
      expect(back.sessions.single.channels[1].samples, <int>[5, 30, 40]);
      final List<FeedbackEvent> events = back.profiles.single.learning;
      expect(events[0].motorCount, 2);
      expect(events[1].motorCount, isNull);
    });

    test('a backup written by 1.2.x restores without per-motor data', () {
      final JsonMapLike session = <String, Object?>{
        'id': 'old',
        'name': 'Slow Burn #1',
        'profileId': null,
        'startedAt': 1,
        'durationMs': 60000,
        'durationApproximate': false,
        'stopReason': 'timeLimit',
        'stopConfirmation': 'acknowledged',
        'spec': null,
        'deviceModel': null,
        'peakPercent': 10,
        'averagePercent': 5,
        'samples': <int>[10],
        'sampleIntervalMs': 1000,
        'rating': null,
        'liked': null,
        'notes': null,
        'favourite': false,
      };
      final BackupContents back = BackupFormat.decode(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'format': 'velvet-backup',
            'version': 1,
            'createdAt': 1,
            'appVersion': '1.2.0',
            'includesLearning': false,
            'sections': <String, Object?>{
              'sessions': <Object?>[session],
            },
          }),
        ),
      );
      expect(back.sessions.single.channels, isEmpty);
      expect(back.sessions.single.samples, <int>[10]);
    });
  });

  group('learning and motor layout', () {
    const PreferenceLearner learner = PreferenceLearner();
    final DateTime now = DateTime(2026, 12, 5);

    test('feedback about another motor layout counts at half weight', () {
      final List<FeedbackEvent> events = <FeedbackEvent>[
        _event(FeedbackKind.liked, motors: 1),
      ];
      final LearnedWeights same = learner.compute(events, now, motorCount: 1);
      final LearnedWeights other = learner.compute(events, now, motorCount: 2);
      expect(same.waveform(Waveform.steady), closeTo(1.0, 1e-9));
      expect(
        other.waveform(Waveform.steady),
        closeTo(PreferenceLearner.otherLayoutWeight, 1e-9),
      );
    });

    test('feedback from before 1.3, or with no device, counts fully', () {
      final LearnedWeights legacy = learner.compute(
        <FeedbackEvent>[_event(FeedbackKind.liked)],
        now,
        motorCount: 2,
      );
      final LearnedWeights noDevice = learner.compute(<FeedbackEvent>[
        _event(FeedbackKind.liked, motors: 2),
      ], now);
      expect(legacy.waveform(Waveform.steady), closeTo(1.0, 1e-9));
      expect(noDevice.waveform(Waveform.steady), closeTo(1.0, 1e-9));
    });

    test('"Never again" stays a boundary on every motor layout', () {
      final LearnedWeights w = learner.compute(
        <FeedbackEvent>[
          _event(FeedbackKind.neverAgain, motors: 1, wave: Waveform.intense),
        ],
        now,
        motorCount: 2,
      );
      expect(learner.isDisliked(w, Waveform.intense, PatternFlow.wave), isTrue);
    });

    test(
      'archive feedback and the connected device carry the motor count',
      () async {
        final FakeCoreBridge core = FakeCoreBridge()
          ..state = const CoreState(
            session: SessionSnapshot.idle,
            device: edgeDevice,
            phoneBatteryPercent: 80,
          );
        final AppServices s = buildServices(core: core);
        await s.sessions.attach();
        expect(s.sessions.connectedMotorCount, 2);

        final SessionEntry dual = _dualEntry(
          'dual',
          profileId: s.profiles.active.id,
        );
        s.sessionRepository.insert(dual);
        s.sessions.saveFeedback(dual, liked: true);
        s.sessions.moreLikeArchived(dual);
        final List<FeedbackEvent> events = s.profileRepository.feedbackFor(
          s.profiles.active.id,
        );
        expect(events, hasLength(2));
        expect(events.every((FeedbackEvent e) => e.motorCount == 2), isTrue);
      },
    );

    test('learning never changes per-motor settings', () {
      final SessionPreferences prefs = SessionPreferences.defaults
          .withChannelSetting(
            'P',
            2,
            1,
            const ChannelSetting(enabled: false, limitPercent: 40),
          );
      final PatternSpec next = learner.alternative(
        _spec,
        learner.compute(
          <FeedbackEvent>[_event(FeedbackKind.liked, motors: 2)],
          now,
          motorCount: 2,
        ),
        math.Random(42),
      );
      // The learner only ever returns a pattern request; preferences are untouched.
      expect(next.style, _spec.style);
      expect(prefs.channelsFor('P', 2)[1].enabled, isFalse);
    });
  });
}

typedef JsonMapLike = Map<String, Object?>;
