import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/backup/backup_echo.dart';
import 'package:velvet/backup/backup_format.dart';
import 'package:velvet/backup/backup_service.dart';
import 'package:velvet/echo/echo_bridge.dart';
import 'package:velvet/echo/echo_models.dart';
import 'package:velvet/profiles/profile.dart';
import 'package:velvet/storage/echo_repository.dart';
import 'package:velvet/storage/profile_repository.dart';
import 'package:velvet/storage/velvet_database.dart';
import 'package:velvet/ui/echo/echo_screen.dart';
import 'package:velvet/ui/echo/echo_settings_screen.dart';
import 'package:velvet/ui/echo/echo_widgets.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'responsive_layout_test.dart' show Device, devices;
import 'support/fakes.dart';

Future<(AppServices, FakeEchoBridge)> _services() async {
  final FakeEchoBridge echo = FakeEchoBridge();
  final AppServices s = buildServices(echo: echo);
  await s.echo.attach();
  return (s, echo);
}

Future<EchoRecording> _import(
  AppServices s,
  FakeEchoBridge b,
  String name,
) async {
  b.nextPick = b.recording(name);
  return (await s.echo.importRecording())!;
}

Widget _app(AppServices s, Widget home, {double textScale = 1}) => AppScope(
  services: s,
  child: MaterialApp(
    theme: velvetTheme(highLegibility: false, reduceMotion: true),
    home: MediaQuery.withClampedTextScaling(
      minScaleFactor: textScale,
      maxScaleFactor: textScale,
      child: home,
    ),
  ),
);

void main() {
  group('volume arithmetic (mirrors EchoMix in Kotlin)', () {
    const EchoSettings s = EchoSettings(masterPercent: 50, maxPercent: 80);
    final EchoRecording r = EchoRecording(
      id: 1,
      profileId: 1,
      name: 'a',
      fileName: 'f.m4a',
      durationMs: 1000,
      createdAt: DateTime(2026),
    );

    test('the loudness scale', () {
      expect(EchoMixer.percentToDb(100), 0);
      expect(EchoMixer.percentToDb(50), -20);
      expect(EchoMixer.percentToDb(10), -36);
      expect(EchoMixer.percentToDb(0), EchoMixer.silenceDb);
      // Fine control at low volume: every 1% step is 0.4 dB.
      expect(
        EchoMixer.percentToDb(2) - EchoMixer.percentToDb(1),
        closeTo(0.4, 1e-9),
      );
    });

    test('master + recording, capped at the maximum', () {
      expect(EchoMixer.gainDb(s, r, levelPercent: 100), -20);
      expect(
        EchoMixer.gainDb(s.copyWith(masterPercent: 100), r, levelPercent: 100),
        closeTo(-8, 1e-9),
      );
    });

    test('previews ignore the master and start quietly', () {
      expect(EchoMixer.gainDb(s, r, levelPercent: 10, preview: true), -36);
      expect(
        EchoMixer.gainDb(
          s.copyWith(muted: true),
          r,
          levelPercent: 10,
          preview: true,
        ),
        -36,
      );
      expect(
        EchoMixer.gainDb(s.copyWith(muted: true), r, levelPercent: 100),
        EchoMixer.silenceDb,
      );
    });

    test('normalisation is bounded and off when unmeasured', () {
      expect(EchoMixer.normaliseDb(-40, enabled: true), 12);
      expect(EchoMixer.normaliseDb(-5, enabled: true), -12);
      expect(EchoMixer.normaliseDb(-26, enabled: true), 6);
      expect(EchoMixer.normaliseDb(null, enabled: true), 0);
      expect(EchoMixer.normaliseDb(-26, enabled: false), 0);
    });

    test('settings round-trip and reject invalid values', () {
      const EchoSettings x = EchoSettings(
        masterPercent: 7,
        muted: true,
        headphonesOnly: false,
      );
      expect(EchoSettings.fromJson(x.toJson()), x);
      expect(
        EchoSettings.fromJson(const <String, Object?>{}),
        EchoSettings.defaults,
      );
      expect(
        () => EchoSettings.fromJson(const <String, Object?>{'maxPercent': 300}),
        throwsFormatException,
      );
    });
  });

  group('database v5', () {
    test('v4 to v5 keeps existing data and starts Echo empty and off', () {
      final Directory dir = Directory.systemTemp.createTempSync('velvet_v5_');
      final String path = '${dir.path}${Platform.pathSeparator}v.db';
      final VelvetDatabase v4 = VelvetDatabase.open(
        path,
        hexKey: null,
        migrations: defaultMigrations.sublist(0, 4),
      );
      final int profiles =
          v4.db.select('SELECT count(*) AS n FROM profiles;').first['n'] as int;
      final int id =
          v4.db.select('SELECT id FROM profiles LIMIT 1;').first['id'] as int;
      v4.close();

      final VelvetDatabase v5 = VelvetDatabase.open(path, hexKey: null);
      expect(v5.version, 5);
      expect(
        v5.db.select('SELECT count(*) AS n FROM profiles;').first['n'],
        profiles,
      );
      final EchoRepository repo = EchoRepository(v5);
      expect(repo.consentedAt(id), isNull);
      expect(repo.recordings(id), isEmpty);
      expect(repo.settings(id), EchoSettings.defaults);
      v5.close();
    });

    test('deleting a profile deletes its Echo rows', () {
      final VelvetDatabase db = VelvetDatabase.inMemory();
      final int id = ProfileRepository(db).create(name: 'Two').id;
      final EchoRepository repo = EchoRepository(db);
      repo.setConsent(id, DateTime(2026));
      repo.add(
        profileId: id,
        name: 'x',
        fileName: 'aaaaaaaaaaaa.m4a',
        durationMs: 10,
      );
      db.db.execute('DELETE FROM profiles WHERE id = ?;', <Object?>[id]);
      expect(repo.recordings(id), isEmpty);
      expect(repo.consentedAt(id), isNull);
    });
  });

  group('controller', () {
    test('nothing plays or imports without this profile\'s consent', () async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      expect(s.echo.consented, isFalse);
      b.nextPick = b.recording('x');
      expect(await s.echo.importRecording(), isNull);
      expect(b.calls, isNot(contains('pick')));
    });

    test(
      'previews start at 10% and use the preview level, not the master',
      () async {
        final (AppServices s, FakeEchoBridge b) = await _services();
        s.echo.giveConsent();
        final EchoRecording r = await _import(s, b, 'Hello');
        expect(r.previewPercent, 10);
        await s.echo.preview(r);
        final EchoClipRequest clip = b.played.single.single;
        expect(clip.preview, isTrue);
        // 10% = -36 dB, plus normalisation of a -26 dB recording (+6 dB).
        expect(clip.clipDb, closeTo(-30, 1e-9));
      },
    );

    test('volume is never raised by Echo itself', () async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      s.echo.giveConsent();
      final EchoRecording r = await _import(s, b, 'A');
      final EchoSettings before = s.echo.settings;
      await s.echo.play(r);
      await s.echo.enqueue(r);
      await s.echo.stop();
      expect(s.echo.settings, before);
      expect(s.echo.recordings.single.volumePercent, r.volumePercent);
      expect(b.calls.where((String c) => c.startsWith('setClipDb')), isEmpty);
    });

    test(
      'changing the volume of the playing recording applies to it at once',
      () async {
        final (AppServices s, FakeEchoBridge b) = await _services();
        s.echo.giveConsent();
        final EchoRecording r = await _import(s, b, 'A');
        b.emit(EchoPlayback(playing: true, fileName: r.fileName, name: r.name));
        await pumpEventQueue();
        s.echo.setVolume(r, 40);
        await pumpEventQueue();
        expect(b.calls.last, startsWith('setClipDb'));
        expect(s.echo.recordings.single.volumePercent, 40);
      },
    );

    test(
      'settings are per profile and switching profile stops the voice',
      () async {
        final (AppServices s, FakeEchoBridge b) = await _services();
        s.echo.giveConsent();
        await s.echo.updateSettings(
          s.echo.settings.copyWith(masterPercent: 33),
        );
        final Profile other = s.profiles.create(name: 'Other');
        b.calls.clear();
        await s.profiles.select(other.id);
        await pumpEventQueue();
        expect(b.calls.first, 'stopNow');
        expect(s.echo.consented, isFalse, reason: 'consent is per profile');
        expect(
          s.echo.settings.masterPercent,
          EchoSettings.defaults.masterPercent,
        );
        expect(b.mix, EchoSettings.defaults);
      },
    );

    test('withdrawing consent stops the voice and keeps recordings', () async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      s.echo.giveConsent();
      await _import(s, b, 'A');
      await s.echo.withdrawConsent();
      expect(b.calls, contains('stopNow'));
      expect(s.echo.consented, isFalse);
      expect(s.echo.recordings, hasLength(1));
      expect(await s.echo.play(s.echo.recordings.single), isFalse);
    });

    test('delete removes the row and the private file', () async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      s.echo.giveConsent();
      final EchoRecording r = await _import(s, b, 'A');
      await s.echo.delete(r);
      expect(s.echo.recordings, isEmpty);
      expect(b.files, isEmpty);
    });

    test('trim is non-destructive and bounded', () async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      s.echo.giveConsent();
      final EchoRecording r = await _import(s, b, 'A');
      s.echo.trim(r, startMs: 2000, endMs: 9000);
      EchoRecording t = s.echo.recordings.single;
      expect((t.trimStartMs, t.trimEndMs, t.playedMs), (2000, 9000, 7000));
      expect(t.fileName, r.fileName);
      s.echo.trim(t, startMs: 0, endMs: t.durationMs);
      t = s.echo.recordings.single;
      expect(t.trimEndMs, isNull);
    });

    test('refusals are explained, never silent', () async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      s.echo.giveConsent();
      final EchoRecording r = await _import(s, b, 'A');
      b.refusal = 'no-headphones';
      expect(await s.echo.play(r), isFalse);
      expect(s.echo.notice!.text, contains('headphones'));
      b.nextPickError = const EchoImportException('too-long');
      await s.echo.importRecording();
      expect(s.echo.notice!.text, contains('10 minutes'));
    });

    test('a disconnect while playing is reported', () async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      b.emit(const EchoPlayback(playing: true, name: 'A'));
      await pumpEventQueue();
      b.emit(const EchoPlayback(lastStop: 'headphones-disconnected'));
      await pumpEventQueue();
      expect(s.echo.notice!.text, contains('headphones disconnected'));
    });

    test('Wipe All Data wipes Echo', () async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      await s.wipeAll();
      expect(b.calls, contains('wipe'));
    });

    test('orphaned audio is pruned on start', () async {
      final (_, FakeEchoBridge b) = await _services();
      expect(b.calls, contains('prune'));
    });
  });

  group('backup', () {
    test(
      'settings, consent and recordings round-trip with their audio',
      () async {
        final Directory dir = Directory.systemTemp.createTempSync(
          'velvet_echo_',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        final (AppServices s, FakeEchoBridge b) = await _services();
        b.dir = dir.path;
        await s.echo.attach();
        // Re-attach is a no-op; set the directory the way attach would.
        final AppServices fresh = buildServices(echo: b);
        await fresh.echo.attach();
        fresh.echo.giveConsent();
        await fresh.echo.updateSettings(
          fresh.echo.settings.copyWith(masterPercent: 21),
        );
        final EchoRecording r = await _import(fresh, b, 'Voice note');
        fresh.echo.setVolume(r, 70);
        File('${dir.path}${Platform.pathSeparator}${r.fileName}')
            .writeAsBytesSync(<int>[1, 2, 3, 4]);

        final Uint8List plain = fresh.backup.buildPlain(
          BackupSelection(
            settings: false,
            safetyLimits: false,
            sessionHistory: false,
            learning: false,
            echo: true,
            profileIds: <int>{fresh.profiles.active.id},
          ),
          now: DateTime(2026, 12, 6),
          appVersion: '1.5.0',
        );
        final BackupContents c = BackupFormat.decode(plain);
        final BackupEcho e = c.profiles.single.echo!;
        expect(e.settings.masterPercent, 21);
        expect(e.consentedAt, isNotNull);
        expect(e.recordings.single.audio, <int>[1, 2, 3, 4]);

        // Restore into another phone's data.
        final FakeEchoBridge b2 = FakeEchoBridge()
          ..dir = Directory(dir.path).createTempSync('other').path;
        final AppServices target = buildServices(echo: b2);
        await target.echo.attach();
        final RestoreReport report = target.backup.restore(
          c,
          settings: false,
          safetyLimits: false,
          sessionHistory: false,
          learning: false,
          profileNames: <String>{c.profiles.single.profile.name},
          echo: true,
        );
        target.echo.reload();
        expect(report.echoRecordingsRestored, 1);
        expect(target.echo.consented, isTrue);
        expect(target.echo.settings.masterPercent, 21);
        final EchoRecording restored = target.echo.recordings.single;
        expect(restored.volumePercent, 70);
        expect(
          File('${b2.dir}${Platform.pathSeparator}${restored.fileName}')
              .readAsBytesSync(),
          <int>[1, 2, 3, 4],
        );
        // Restoring the same backup again doesn't duplicate recordings.
        final RestoreReport again = target.backup.restore(
          c,
          settings: false,
          safetyLimits: false,
          sessionHistory: false,
          learning: false,
          profileNames: <String>{c.profiles.single.profile.name},
          echo: true,
        );
        expect(
          (again.echoRecordingsRestored, again.echoRecordingsSkipped),
          (0, 1),
        );
      },
    );

    test(
      'Echo is left out unless selected, and bad Echo data is rejected',
      () async {
        final (AppServices s, FakeEchoBridge b) = await _services();
        s.echo.giveConsent();
        await _import(s, b, 'A');
        final Uint8List plain = s.backup.buildPlain(
          BackupSelection(
            settings: false,
            safetyLimits: false,
            sessionHistory: false,
            learning: false,
            profileIds: <int>{s.profiles.active.id},
          ),
          now: DateTime(2026),
          appVersion: '1.5.0',
        );
        expect(BackupFormat.decode(plain).profiles.single.echo, isNull);

        final Map<String, Object?> json =
            jsonDecode(utf8.decode(plain)) as Map<String, Object?>;
        final List<Object?> profiles =
            (json['sections']! as Map<String, Object?>)['profiles']!
                as List<Object?>;
        (profiles.single! as Map<String, Object?>)['echo'] = <String, Object?>{
          'settings': <String, Object?>{},
          'recordings': <Object?>[
            <String, Object?>{
              'name': 'x',
              'ext': '../db',
              'durationMs': 1,
              'volumePercent': 1,
              'previewPercent': 1,
              'trimStartMs': 0,
            },
          ],
        };
        expect(
          () => BackupFormat.decode(utf8.encode(jsonEncode(json))),
          throwsA(isA<BackupFormatException>()),
        );
      },
    );
  });

  group('screens', () {
    for (final Device d in devices) {
      for (final double scale in <double>[1, 2]) {
        testWidgets('${d.name}, text ×$scale: Echo screens lay out', (
          WidgetTester tester,
        ) async {
          tester.view.physicalSize = d.size;
          tester.view.devicePixelRatio = d.dpr;
          tester.view.padding = d.padding;
          tester.view.viewPadding = d.padding;
          addTearDown(tester.view.reset);
          final (AppServices s, FakeEchoBridge b) = await _services();
          await tester.pumpWidget(
            _app(s, const EchoScreen(), textScale: scale),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'consent');
          s.echo.giveConsent();
          for (int i = 0; i < 4; i++) {
            await _import(
              s,
              b,
              'A rather long recording name that must wrap or ellipsise $i',
            );
          }
          b.emit(
            EchoPlayback(
              playing: true,
              fileName: s.echo.recordings.first.fileName,
              name: 'Playing one',
            ),
          );
          for (final Widget screen in <Widget>[
            const EchoScreen(),
            const EchoSettingsScreen(),
          ]) {
            await tester.pumpWidget(_app(s, screen, textScale: scale));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$screen');
            final Finder scroll = find.byType(Scrollable);
            if (scroll.evaluate().isNotEmpty) {
              await tester.drag(scroll.first, const Offset(0, -3000));
              await tester.pumpAndSettle();
              expect(
                tester.takeException(),
                isNull,
                reason: '$screen scrolled',
              );
            }
          }
        });
      }
    }

    testWidgets('the consent explanation can be read again from settings', (
      WidgetTester tester,
    ) async {
      final (AppServices s, _) = await _services();
      s.echo.giveConsent();
      await tester.pumpWidget(_app(s, const EchoSettingsScreen()));
      await tester.pumpAndSettle();
      final Finder again = find.byKey(
        const ValueKey<String>('echo-read-consent'),
      );
      await tester.scrollUntilVisible(
        again,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(again);
      await tester.pumpAndSettle();
      expect(find.text('About Echo'), findsOneWidget);
      expect(
        find.textContaining('can last after you turn Echo off'),
        findsOneWidget,
      );
      expect(find.text('I understand, turn on Echo'), findsNothing);
    });

    testWidgets(
      'consent explains itself and turns Echo on for this profile only',
      (WidgetTester tester) async {
        final (AppServices s, _) = await _services();
        await tester.pumpWidget(_app(s, const EchoScreen()));
        await tester.pumpAndSettle();
        expect(find.textContaining('Never records'), findsOneWidget);
        expect(find.textContaining('Never plays on its own'), findsOneWidget);
        expect(
          find.textContaining('can last after you turn Echo off'),
          findsOneWidget,
        );
        final Finder agree = find.text('I understand, turn on Echo');
        await tester.ensureVisible(agree);
        await tester.pumpAndSettle();
        await tester.tap(agree);
        await tester.pumpAndSettle();
        expect(s.echo.consented, isTrue);
        expect(find.text('Import recording'), findsOneWidget);
      },
    );

    testWidgets(
      'the session voice picker keeps Pineapples in reach and closes on play',
      (WidgetTester tester) async {
        final FakeCoreBridge core = FakeCoreBridge()..state = activeState();
        final FakeEchoBridge b = FakeEchoBridge();
        final AppServices s = buildServices(core: core, echo: b);
        await s.echo.attach();
        await s.sessions.attach();
        s.echo.giveConsent();
        await _import(s, b, 'Hush');
        await tester.pumpWidget(
          _app(
            s,
            Scaffold(
              body: Builder(
                builder: (BuildContext context) => TextButton(
                  onPressed: () => showEchoPicker(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsLabel('Pineapples. Stop immediately.'),
          findsOneWidget,
          reason: 'the sheet covers the session screen\'s Pineapples',
        );
        // Tapping the row, not just the small play icon, plays the clip.
        await tester.tap(find.text('Hush'));
        await tester.pumpAndSettle();
        expect(b.played, hasLength(1));
        expect(find.text('Hush'), findsNothing, reason: 'the sheet closed');

        // Pineapples in the sheet stops the session and the voice.
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.bySemanticsLabel('Pineapples. Stop immediately.'),
        );
        await tester.pumpAndSettle();
        expect(core.calls, contains('emergencyStop'));
      },
    );

    testWidgets('what is playing is always visible with a stop button', (
      WidgetTester tester,
    ) async {
      final (AppServices s, FakeEchoBridge b) = await _services();
      await tester.pumpWidget(_app(s, const Scaffold(body: EchoNowPlaying())));
      expect(find.text('Stop voice'), findsNothing);
      b.emit(const EchoPlayback(playing: true, name: 'Good night'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Good night'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Stop voice'));
      expect(b.calls.last, 'stop');
    });
  });
}
