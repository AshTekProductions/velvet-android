import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:velvet/app/app_settings.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/engine/session_preferences.dart';
import 'package:velvet/learning/preference_learner.dart';
import 'package:velvet/profiles/profile.dart';
import 'package:velvet/safety/safety_limits.dart';
import 'package:velvet/services/core_bridge.dart';
import 'package:velvet/storage/outbox_ingestor.dart';
import 'package:velvet/storage/profile_repository.dart';
import 'package:velvet/storage/session_repository.dart';
import 'package:velvet/storage/settings_repository.dart';
import 'package:velvet/storage/velvet_database.dart';

import 'support/fakes.dart';

SessionEntry entry(
  String id, {
  DateTime? at,
  int minutes = 10,
  int? profileId = 1,
  String name = 'Slow Burn #1',
}) => SessionEntry(
  id: id,
  name: name,
  profileId: profileId,
  startedAt: at ?? DateTime(2026, 11, 28, 10),
  duration: Duration(minutes: minutes),
  durationApproximate: false,
  stopReason: StopReason.timeLimit,
  stopConfirmation: StopConfirmation.acknowledged,
  peakPercent: 50,
  averagePercent: 30,
  samples: Uint8List.fromList(<int>[10, 50, 30]),
  sampleInterval: const Duration(seconds: 1),
  favourite: false,
);

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('velvet_test'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may hold the file briefly; the OS temp dir is cleaned eventually.
    }
  });

  group('Database', () {
    test('creates the latest schema with a default profile', () {
      final VelvetDatabase db = VelvetDatabase.inMemory();
      expect(db.version, VelvetDatabase.schemaVersion);
      expect(ProfileRepository(db).list().single.name, 'Velvet');
      db.close();
    });

    test('migrates v1 data to v2 without losing sessions or feedback', () {
      final String path = '${tmp.path}/m.db';
      final VelvetDatabase v1 = VelvetDatabase.open(
        path,
        hexKey: null,
        migrations: defaultMigrations.sublist(0, 1),
      );
      v1.db.execute(
        'INSERT INTO sessions (id, name, started_at, duration_ms, stop_reason, stop_confirmation, peak_percent, average_percent, samples, sample_interval_ms) '
        "VALUES ('old', 'Slow Burn #1', 1, 60000, 'timeLimit', 'acknowledged', 10, 5, x'0a', 1000);",
      );
      v1.db.execute(
        "INSERT INTO feedback_events (created_at, kind, style, waveform, flow) VALUES (1, 'liked', 'medium', 'steady', 'wave');",
      );
      v1.close();

      final VelvetDatabase v2 = VelvetDatabase.open(
        path,
        hexKey: null,
        migrations: defaultMigrations.sublist(0, 2),
      );
      expect(v2.version, 2);
      final SessionEntry? old = SessionRepository(v2).byId('old');
      expect(old, isNotNull);
      expect(old!.profileId, 1);
      expect(ProfileRepository(v2).feedbackFor(1), hasLength(1));
      v2.close();
    });

    test('refuses a database from a newer version instead of damaging it', () {
      final String path = '${tmp.path}/n.db';
      VelvetDatabase.open(path, hexKey: null).close();
      final Database raw = sqlite3.open(path)..userVersion = 99;
      raw.close();
      expect(
        () => VelvetDatabase.open(path, hexKey: null),
        throwsA(
          isA<DatabaseUnavailableException>().having(
            (DatabaseUnavailableException e) => e.reason,
            'reason',
            'newer-schema',
          ),
        ),
      );
    });

    test('encrypts the file and rejects the wrong key', () {
      final String path = '${tmp.path}/e.db';
      final String key = 'ab' * 32;
      final VelvetDatabase db = VelvetDatabase.open(path, hexKey: key);
      SettingsRepository(db).writeSafety(SafetyLimits.defaults);
      db.close();

      final List<int> header = File(path).readAsBytesSync().take(16).toList();
      expect(
        String.fromCharCodes(header).startsWith('SQLite format 3'),
        isFalse,
        reason: 'file must not be plaintext',
      );

      expect(
        () => VelvetDatabase.open(path, hexKey: 'cd' * 32),
        throwsA(isA<DatabaseUnavailableException>()),
      );
      final VelvetDatabase reopened = VelvetDatabase.open(path, hexKey: key);
      expect(SettingsRepository(reopened).readSafety(), SafetyLimits.defaults);
      reopened.close();
    });

    test('an interrupted transaction leaves no partial writes', () {
      final VelvetDatabase db = VelvetDatabase.inMemory();
      final SessionRepository sessions = SessionRepository(db);
      expect(
        () => db.transaction(() {
          sessions.insert(entry('a'));
          sessions.insert(entry('b'));
          throw StateError('power cut');
        }),
        throwsStateError,
      );
      expect(sessions.list(), isEmpty);
      db.close();
    });
  });

  group('Repositories', () {
    late VelvetDatabase db;
    late SessionRepository sessions;
    late ProfileRepository profiles;
    late SettingsRepository settings;

    setUp(() {
      db = VelvetDatabase.inMemory();
      sessions = SessionRepository(db);
      profiles = ProfileRepository(db);
      settings = SettingsRepository(db);
    });
    tearDown(() => db.close());

    test('session insert is idempotent and filters work', () {
      sessions.insert(entry('a'));
      sessions.insert(entry('a'));
      sessions.insert(entry('b'));
      sessions.setFeedback('a', rating: 5, liked: true, notes: '  nice  ');
      sessions.setFavourite('b', true);
      expect(sessions.list(), hasLength(2));
      expect(sessions.list(filter: ArchiveFilter.liked).single.id, 'a');
      expect(sessions.list(filter: ArchiveFilter.favourites).single.id, 'b');
      expect(sessions.byId('a')!.notes, 'nice');
    });

    test('rejects invalid ratings', () {
      sessions.insert(entry('a'));
      expect(() => sessions.setFeedback('a', rating: 6), throwsArgumentError);
    });

    test('daily usage sums every profile', () {
      final Profile other = profiles.create(name: 'Moon');
      final DateTime today = DateTime(2026, 11, 28);
      sessions.insert(
        entry(
          'a',
          at: today.add(const Duration(hours: 9)),
          minutes: 20,
          profileId: 1,
        ),
      );
      sessions.insert(
        entry(
          'b',
          at: today.add(const Duration(hours: 10)),
          minutes: 15,
          profileId: other.id,
        ),
      );
      sessions.insert(
        entry('c', at: today.subtract(const Duration(hours: 2)), minutes: 30),
      );
      expect(sessions.usedSince(today), const Duration(minutes: 35));
    });

    test('clearing history keeps settings, profiles and learning', () {
      settings.writeSafety(
        const SafetyLimits(
          sessionLimitMinutes: 20,
          intensityCapPercent: 40,
          dailyLimitMinutes: null,
        ),
      );
      profiles.addFeedback(
        1,
        FeedbackEvent(
          kind: FeedbackKind.liked,
          style: IntensityStyle.medium,
          waveform: Waveform.steady,
          flow: PatternFlow.wave,
          createdAt: DateTime(2026),
        ),
      );
      sessions.insert(entry('a'));
      sessions.clearAll();
      expect(sessions.list(), isEmpty);
      expect(settings.readSafety().sessionLimitMinutes, 20);
      expect(profiles.feedbackFor(1), hasLength(1));
    });

    test('corrupt settings fall back to safe defaults', () {
      db.db.execute(
        "INSERT INTO settings (key, value, updated_at) VALUES ('safety', '{\"sessionLimitMinutes\": 600}', 0);",
      );
      expect(settings.readSafety(), SafetyLimits.defaults);
      db.db.execute(
        "INSERT INTO settings (key, value, updated_at) VALUES ('app', 'not json', 0);",
      );
      expect(settings.readApp(), isA<AppSettings>());
    });
  });

  group('Profiles', () {
    late VelvetDatabase db;
    late ProfileRepository profiles;
    setUp(() {
      db = VelvetDatabase.inMemory();
      profiles = ProfileRepository(db);
    });
    tearDown(() => db.close());

    FeedbackEvent liked() => FeedbackEvent(
      kind: FeedbackKind.liked,
      style: IntensityStyle.high,
      waveform: Waveform.intense,
      flow: PatternFlow.rising,
      createdAt: DateTime(2026),
    );

    test('create, rename, duplicate and delete', () {
      final Profile a = profiles.create(
        name: '  Raven  ',
        emblem: ProfileEmblem.raven,
        colour: ProfileColour.violet,
      );
      expect(a.name, 'Raven');
      profiles.update(a.copyWith(name: 'Night'));
      expect(profiles.byId(a.id)!.name, 'Night');
      final Profile copy = profiles.duplicate(a.id, 'Night copy');
      expect(copy.colour, ProfileColour.violet);
      profiles.delete(copy.id);
      expect(profiles.byId(copy.id), isNull);
    });

    test('names are unique regardless of case', () {
      profiles.create(name: 'Rose');
      expect(
        () => profiles.create(name: 'rose'),
        throwsA(isA<ProfileNameTakenException>()),
      );
    });

    test('the last profile cannot be deleted', () {
      expect(() => profiles.delete(1), throwsA(isA<LastProfileException>()));
    });

    test('preferences are independent per profile', () {
      final Profile b = profiles.create(name: 'B');
      profiles.update(
        b.copyWith(
          preferences: SessionPreferences.defaults.copyWith(
            style: IntensityStyle.high,
          ),
        ),
      );
      expect(
        profiles.byId(1)!.preferences.style,
        SessionPreferences.defaults.style,
      );
      expect(profiles.byId(b.id)!.preferences.style, IntensityStyle.high);
    });

    test('learning is per profile, reset independently, deleted with the profile, not duplicated', () {
      final Profile b = profiles.create(name: 'B');
      profiles.addFeedback(1, liked());
      profiles.addFeedback(b.id, liked());
      profiles.addFeedback(b.id, liked());
      expect(profiles.feedbackFor(1), hasLength(1));
      expect(profiles.feedbackFor(b.id), hasLength(2));
      final Profile copy = profiles.duplicate(b.id, 'C');
      expect(profiles.feedbackFor(copy.id), isEmpty);
      profiles.resetLearning(b.id);
      expect(profiles.feedbackFor(b.id), isEmpty);
      expect(profiles.feedbackFor(1), hasLength(1));
      profiles.addFeedback(b.id, liked());
      profiles.delete(b.id);
      expect(
        db.db.select(
          'SELECT count(*) AS n FROM feedback_events WHERE profile_id = ?',
          <Object?>[b.id],
        ).first['n'],
        0,
      );
    });

    test('deleting a profile keeps its archive entries, unassigned', () {
      final Profile b = profiles.create(name: 'B');
      SessionRepository(db).insert(entry('x', profileId: b.id));
      profiles.delete(b.id);
      expect(SessionRepository(db).byId('x')!.profileId, isNull);
    });

    test('feedback is bounded per profile', () {
      for (int i = 0; i < ProfileRepository.maxFeedbackPerProfile + 20; i++) {
        profiles.addFeedback(1, liked());
      }
      expect(
        profiles.feedbackFor(1),
        hasLength(ProfileRepository.maxFeedbackPerProfile),
      );
    });

    test('invalid boundaries are rejected', () {
      expect(
        () => profiles.create(
          name: 'X',
          boundaries: const ProfileBoundaries(sessionLimitMinutes: 90),
        ),
        throwsArgumentError,
      );
    });
  });

  group('Outbox ingestion', () {
    test('imports valid records, attributes the owner, rejects bad ones and acknowledges all', () async {
      final VelvetDatabase db = VelvetDatabase.inMemory();
      final FakeCoreBridge core = FakeCoreBridge();
      final SessionRepository sessions = SessionRepository(db);
      final SessionOwnership ownership = SessionOwnership(db);
      final Profile b = ProfileRepository(db).create(name: 'B');
      ownership.record('good', b.id);
      core.outbox.addAll(<OutboxRecord>[
        OutboxRecord(
          id: 'good',
          json: outboxJson(id: 'good'),
        ),
        const OutboxRecord(
          id: 'bad',
          json: '{"schema":1,"sessionId":"bad","samples":[999]}',
        ),
        OutboxRecord(
          id: 'mismatch',
          json: outboxJson(id: 'other'),
        ),
      ]);

      final IngestResult result = await OutboxIngestor(
        core: core,
        database: db,
        sessions: sessions,
        ownership: ownership,
      ).ingest();
      expect(result.imported.single.id, 'good');
      expect(result.rejected, 2);
      expect(sessions.byId('good')!.profileId, b.id);
      expect(
        core.acknowledged,
        containsAll(<String>['good', 'bad', 'mismatch']),
      );

      // Re-delivery after a crash between commit and acknowledgement is harmless.
      core.outbox.add(
        OutboxRecord(
          id: 'good',
          json: outboxJson(id: 'good'),
        ),
      );
      await OutboxIngestor(
        core: core,
        database: db,
        sessions: sessions,
        ownership: ownership,
      ).ingest();
      expect(sessions.list(), hasLength(1));
      db.close();
    });

    test('rejects durations beyond the hard limit', () {
      expect(
        OutboxIngestor.parseRecord(outboxJson(durationMs: 5 * 3600000)),
        isNull,
      );
      expect(OutboxIngestor.parseRecord(outboxJson(reason: 'MYSTERY')), isNull);
      expect(
        OutboxIngestor.parseRecord(outboxJson(reason: 'APP_TERMINATED'))!
            .stopReason,
        StopReason.appTerminated,
      );
    });
  });

  test('app settings round-trip', () {
    final VelvetDatabase db = VelvetDatabase.inMemory();
    final SettingsRepository s = SettingsRepository(db);
    s.writeApp(
      AppSettings.defaults.copyWith(
        appLockEnabled: true,
        ambientEffects: AmbientEffects.subtle,
      ),
    );
    expect(s.readApp().appLockEnabled, isTrue);
    expect(s.readApp().ambientEffects, AmbientEffects.subtle);
    db.close();
  });
}
