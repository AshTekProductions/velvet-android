import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/resonance/resonance_bridge.dart';
import 'package:velvet/resonance/resonance_controller.dart';
import 'package:velvet/resonance/resonance_models.dart';
import 'package:velvet/storage/music_repository.dart';
import 'package:velvet/storage/session_repository.dart';
import 'package:velvet/storage/settings_repository.dart';
import 'package:velvet/storage/velvet_database.dart';

import 'support/fakes.dart';

const String folder =
    'content://com.android.externalstorage.documents/tree/primary%3AMusic';

String _doc(String name) => '$folder/document/primary%3AMusic%2F$name';

ScannedTrack _t(
  String name, {
  String status = 'ok',
  int size = 1000,
  int modified = 1,
  String? title,
  String? artist,
  String? album,
  int? trackNo,
  int durationMs = 180000,
  String? artKey,
  String? uri,
}) => ScannedTrack(
  uri: uri ?? _doc(name),
  status: status,
  folderUri: folder,
  relativePath: name,
  displayName: name,
  size: size,
  modified: modified,
  title: title,
  artist: artist,
  album: album,
  trackNo: trackNo,
  durationMs: durationMs,
  artKey: artKey,
);

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('database v3 to v4 (1.3.x to 1.4.0)', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('velvet_v4_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('existing data survives and the music tables start empty', () {
      final String path = '${tmp.path}/u.db';
      final VelvetDatabase v3 = VelvetDatabase.open(
        path,
        hexKey: null,
        migrations: defaultMigrations.sublist(0, 3),
      );
      v3.db.execute(
        'INSERT INTO sessions (id, name, profile_id, started_at, duration_ms, stop_reason, '
        'stop_confirmation, device_model, peak_percent, average_percent, samples, '
        'sample_interval_ms, favourite) VALUES '
        "('kept', 'Edge #4', 1, 1, 60000, 'emergencyStop', 'acknowledged', "
        "'Lovense Edge', 40, 20, x'0a14', 1000, 1);",
      );
      v3.db.execute(
        "INSERT INTO settings (key, value, updated_at) VALUES ('app', '{\"x\":1}', 1);",
      );
      final int profilesBefore =
          v3.db.select('SELECT count(*) AS n FROM profiles;').first['n'] as int;
      v3.close();

      final VelvetDatabase v4 = VelvetDatabase.open(
        path,
        hexKey: null,
        migrations: defaultMigrations.sublist(0, 4),
      );
      expect(v4.version, 4);
      expect(SessionRepository(v4).byId('kept')!.name, 'Edge #4');
      expect(
        v4.db.select('SELECT count(*) AS n FROM profiles;').first['n'],
        profilesBefore,
      );
      expect(
        v4.db.select("SELECT value FROM settings WHERE key = 'app';"),
        hasLength(1),
      );
      final MusicRepository music = MusicRepository(v4);
      expect(music.counts(), (tracks: 0, playlists: 0, sources: 0));
      // Resonance settings default when nothing was stored.
      expect(
        SettingsRepository(v4).readResonance(),
        ResonanceSettings.defaults,
      );
      v4.close();
    });
  });

  group('music repository', () {
    late VelvetDatabase db;
    late MusicRepository repo;
    setUp(() {
      db = VelvetDatabase.inMemory();
      repo = MusicRepository(db);
      repo.addSource(folder, SourceKind.folder, 'Music');
    });
    tearDown(() => db.close());

    test('indexes tags and skips unsupported or denied results', () {
      final int changed = repo.applyScan(folder, <ScannedTrack>[
        _t('a.flac', title: 'Alpha', artist: 'X', album: 'One', trackNo: 1),
        _t('b.mp3'),
        _t('c.txt', status: 'unsupported'),
        _t('d.ogg', status: 'denied'),
        _t('e.wav', status: 'unreadable'),
      ]);
      expect(changed, 3);
      final List<MusicTrack> all = repo.tracks();
      expect(all, hasLength(3));
      final MusicTrack a = all.firstWhere(
        (MusicTrack t) => t.displayName == 'a.flac',
      );
      expect(a.name, 'Alpha');
      expect(a.album, 'One');
      expect(a.playable, isTrue);
      expect(
        all.firstWhere((MusicTrack t) => t.displayName == 'e.wav').status,
        TrackStatus.unreadable,
      );
      expect(repo.knownFiles(folder)[_doc('b.mp3')], (1000, 1));
    });

    test('deleted files are kept as missing and come back when found', () {
      repo.applyScan(folder, <ScannedTrack>[_t('a.mp3'), _t('b.mp3')]);
      expect(repo.markUnseenMissing(folder, <String>{_doc('a.mp3')}), 1);
      final MusicTrack b = repo.tracks().firstWhere(
        (MusicTrack t) => t.displayName == 'b.mp3',
      );
      expect(b.status, TrackStatus.missing);
      repo.applyScan(folder, <ScannedTrack>[_t('b.mp3', status: 'unchanged')]);
      expect(repo.track(b.id)!.status, TrackStatus.ok);
    });

    test('a moved file keeps its favourite, history and playlist places', () {
      repo.applyScan(folder, <ScannedTrack>[_t('song.mp3', size: 4242)]);
      final int id = repo.tracks().single.id;
      repo.setFavourite(id, true);
      repo.markPlayed(id);
      final int pl = repo.createPlaylist('Night');
      repo.setPlaylistTracks(pl, <int>[id]);
      repo.markUnseenMissing(folder, <String>{});

      final String movedUri =
          '$folder/document/primary%3AMusic%2FNew%2Fsong.mp3';
      repo.applyScan(folder, <ScannedTrack>[
        _t('song.mp3', size: 4242, uri: movedUri),
      ]);
      final MusicTrack t = repo.tracks().single;
      expect(t.id, id);
      expect(t.uri, movedUri);
      expect(t.status, TrackStatus.ok);
      expect(t.favourite, isTrue);
      expect(t.playCount, 1);
      expect(repo.playlists().single.trackIds, <int>[id]);
    });

    test('availability changes never revive unreadable files', () {
      repo.applyScan(folder, <ScannedTrack>[
        _t('a.mp3'),
        _t('bad.mp3', status: 'unreadable'),
      ]);
      repo.applyAvailability(<String, bool>{_doc('a.mp3'): false});
      expect(repo.tracks().first.status, TrackStatus.missing);
      repo.applyAvailability(<String, bool>{
        _doc('a.mp3'): true,
        _doc('bad.mp3'): true,
      });
      final Map<String, TrackStatus> s = <String, TrackStatus>{
        for (final MusicTrack t in repo.tracks()) t.displayName: t.status,
      };
      expect(s['a.mp3'], TrackStatus.ok);
      expect(s['bad.mp3'], TrackStatus.unreadable);
    });

    test('playlists keep order and duplicates; names are unique', () {
      repo.applyScan(folder, <ScannedTrack>[_t('a.mp3'), _t('b.mp3')]);
      final List<int> ids = <int>[
        for (final MusicTrack t in repo.tracks()) t.id,
      ];
      final int pl = repo.createPlaylist('  Late  ');
      repo.setPlaylistTracks(pl, <int>[ids[1], ids[0], ids[1]]);
      expect(repo.playlists().single.name, 'Late');
      expect(repo.playlists().single.trackIds, <int>[ids[1], ids[0], ids[1]]);
      expect(() => repo.createPlaylist('late'), throwsArgumentError);
      expect(() => repo.createPlaylist('   '), throwsArgumentError);
      repo.addToPlaylist(pl, <int>[ids[0]]);
      expect(repo.playlists().single.trackIds, hasLength(4));
    });

    test('removing a source removes its tracks and their playlist entries', () {
      repo.addSource(_doc('single.mp3'), SourceKind.file, 'single.mp3');
      repo.applyScan(folder, <ScannedTrack>[_t('a.mp3')]);
      repo.applyScan(_doc('single.mp3'), <ScannedTrack>[_t('single.mp3')]);
      final int pl = repo.createPlaylist('Mix');
      repo.setPlaylistTracks(pl, <int>[
        for (final MusicTrack t in repo.tracks()) t.id,
      ]);
      repo.removeSource(folder);
      expect(repo.tracks().single.displayName, 'single.mp3');
      expect(repo.playlists().single.trackIds, hasLength(1));
      repo.clearAll();
      expect(repo.counts(), (tracks: 0, playlists: 0, sources: 0));
    });
  });

  group('resonance controller', () {
    late VelvetDatabase db;
    late FakeResonanceBridge bridge;
    late ResonanceController c;
    late DateTime now;

    setUp(() async {
      db = VelvetDatabase.inMemory();
      bridge = FakeResonanceBridge();
      now = DateTime(2026, 12, 6, 21);
      c = ResonanceController(
        bridge: bridge,
        repository: MusicRepository(db),
        settings: SettingsRepository(db),
        clock: () => now,
      );
      bridge.nextPickedFolder = (uri: folder, name: 'Music');
      bridge.folders[folder] = <ScannedTrack>[
        _t('01.flac', title: 'Ash', album: 'Vespers', trackNo: 1),
        _t('02.flac', title: 'Bone', album: 'Vespers', trackNo: 2),
        _t('03.opus', title: 'Crypt', album: 'Vespers', trackNo: 3),
        _t('broken.mp3', status: 'unreadable'),
      ];
      await c.attach();
    });
    tearDown(() async {
      c.dispose();
      db.close();
      await bridge.close();
    });

    test('attaching connects and pushes audio settings', () {
      expect(c.connected, isTrue);
      expect(bridge.audioCalls, isNotEmpty);
      expect(bridge.audioCalls.last['muted'], isFalse);
    });

    test('importing a folder indexes it and reports the result', () async {
      await c.importFolder();
      expect(c.tracks, hasLength(4));
      expect(c.sources.single.kind, SourceKind.folder);
      expect(c.notice!.text, contains('Indexed 3 tracks'));
      expect(c.notice!.text, contains('1 couldn\'t be read'));
      // Rescan passes what is known so unchanged files aren't reopened.
      await c.rescan(folder);
      expect(bridge.lastKnown, hasLength(4));
    });

    test('a folder rescan marks deleted files missing, not removed', () async {
      await c.importFolder();
      bridge.folders[folder]!.removeAt(1);
      await c.rescan(folder);
      final MusicTrack bone = c.tracks.firstWhere(
        (MusicTrack t) => t.name == 'Bone',
      );
      expect(bone.status, TrackStatus.missing);
      expect(c.notice!.text, contains('1 no longer found'));
    });

    test('picked files: unsupported grants are released', () async {
      bridge.nextPickedFiles = <ScannedTrack>[
        _t('x.m4a', uri: 'content://media/x'),
        _t('y.mid', uri: 'content://media/y', status: 'unsupported'),
      ];
      await c.importFiles();
      expect(c.tracks.single.displayName, 'x.m4a');
      expect(bridge.calls, contains('release:content://media/y'));
      expect(bridge.grantSet, isNot(contains('content://media/y')));
      expect(c.notice!.text, 'Added 1 track. 1 isn\'t a supported format.');
    });

    test(
      'playing skips unavailable tracks and starts at the chosen one',
      () async {
        await c.importFolder();
        final List<MusicTrack> album = c
            .albums()
            .firstWhere((AlbumGroup a) => a.name == 'Vespers')
            .tracks;
        expect(album.map((MusicTrack t) => t.name), <String>[
          'Ash',
          'Bone',
          'Crypt',
        ]);
        await c.playTracks(c.query(sort: TrackSort.title), start: 1);
        // "broken.mp3" sorts last by title and is unreadable: left out.
        expect(bridge.queue.map((QueueEntry q) => q.title), <String>[
          'Ash',
          'Bone',
          'Crypt',
        ]);
        expect(bridge.index, 1);
        expect(c.current!.name, 'Bone');
        expect(c.queue, hasLength(3));
        expect(
          c.tracks.firstWhere((MusicTrack t) => t.name == 'Bone').playCount,
          1,
        );
      },
    );

    test('Silent Resonance mutes without pausing or moving playback', () async {
      await c.importFolder();
      await c.playTracks(c.query());
      await c.seek(42000);
      final List<String> before = List<String>.of(bridge.calls);
      await c.setSilent(true);
      expect(bridge.muted, isTrue);
      expect(bridge.playing, isTrue);
      expect(bridge.positionMs, 42000);
      expect(c.player.muted, isTrue);
      // Muting sent no transport command at all.
      expect(bridge.calls.sublist(before.length), isEmpty);
      await c.setSilent(false);
      expect(bridge.playing, isTrue);
      expect(bridge.positionMs, 42000);
      // And it is remembered.
      expect(SettingsRepository(db).readResonance().muted, isFalse);
      await c.setSilent(true);
      expect(SettingsRepository(db).readResonance().muted, isTrue);
    });

    test(
      'a file that vanished during playback is marked and skipped',
      () async {
        await c.importFolder();
        await c.playTracks(c.query(sort: TrackSort.title));
        bridge.fail(2005);
        expect(c.current!.status, TrackStatus.missing);
        expect(c.notice!.text, contains('no longer available'));
        bridge.fail(4001);
        expect(c.current!.status, TrackStatus.unreadable);
      },
    );

    test('long tracks remember where they were left', () async {
      bridge.folders[folder] = <ScannedTrack>[
        _t('talk.m4a', title: 'Talk', durationMs: 40 * 60 * 1000),
        _t('song.mp3', title: 'Song'),
      ];
      await c.importFolder();
      final List<MusicTrack> list = c
          .query(sort: TrackSort.title)
          .reversed
          .toList();
      expect(list.first.name, 'Talk');
      await c.playTracks(list);
      bridge.positionMs = 10 * 60 * 1000;
      bridge.emit();
      await bridge.next();
      final MusicTrack talk = c.tracks.firstWhere(
        (MusicTrack t) => t.name == 'Talk',
      );
      expect(talk.resumeMs, 10 * 60 * 1000);
      await c.playTracks(<MusicTrack>[talk]);
      expect(bridge.positionMs, 10 * 60 * 1000);
    });

    test('queue editing goes to the player', () async {
      await c.importFolder();
      await c.playTracks(c.query(sort: TrackSort.title));
      final MusicTrack ash = c.tracks.firstWhere(
        (MusicTrack t) => t.name == 'Ash',
      );
      await c.playNext(<MusicTrack>[ash]);
      expect(bridge.queue.map((QueueEntry q) => q.title).take(2), <String>[
        'Ash',
        'Ash',
      ]);
      await c.moveInQueue(3, 0);
      await c.removeFromQueue(0);
      expect(c.queue, hasLength(3));
      await c.cycleRepeat();
      expect(bridge.repeat, RepeatMode.all);
      await c.cycleRepeat();
      expect(bridge.repeat, RepeatMode.one);
      await c.clearQueue();
      expect(c.hasQueue, isFalse);
    });

    test('playlists through the controller', () async {
      await c.importFolder();
      final List<int> ids = <int>[for (final MusicTrack t in c.query()) t.id];
      expect(c.createPlaylist('Vigil', trackIds: ids.take(2).toList()), isNull);
      expect(c.createPlaylist('vigil'), isNotNull);
      final Playlist p = c.playlists.single;
      expect(c.tracksOf(p), hasLength(2));
      expect(c.renamePlaylist(p, 'Matins'), isNull);
      c.deletePlaylist(c.playlists.single);
      expect(c.playlists, isEmpty);
    });

    test('equaliser presets and band gains are clamped and sent', () async {
      await c.applyPreset(EqualiserPreset.warmth);
      expect(bridge.audioCalls.last['eqEnabled'], isTrue);
      await c.setBandGain(0, 40);
      expect(c.settings.equaliserGains.first, ResonanceSettings.maxGainDb);
      expect(c.settings.equaliserPreset, EqualiserPreset.custom);
    });

    test('hiding Resonance pauses music', () async {
      await c.importFolder();
      await c.playTracks(c.query());
      await c.updateSettings(c.settings.copyWith(showInNavigation: false));
      expect(bridge.playing, isFalse);
    });

    test('removing the library releases access and keeps no tracks', () async {
      await c.importFolder();
      await c.removeLibrary();
      expect(bridge.wiped, isTrue);
      expect(c.tracks, isEmpty);
      expect(c.sources, isEmpty);
    });
  });

  group('music and device sessions are independent', () {
    test('playing music never starts or resumes a device session', () async {
      final FakeCoreBridge core = FakeCoreBridge();
      final FakeResonanceBridge bridge = FakeResonanceBridge();
      bridge.nextPickedFolder = (uri: folder, name: 'Music');
      bridge.folders[folder] = <ScannedTrack>[_t('a.mp3'), _t('b.mp3')];
      final AppServices services = buildServices(core: core, resonance: bridge);
      await services.start();
      await _settle();
      final int callsBefore = core.calls.length;
      final ResonanceController r = services.resonance;
      await r.importFolder();
      await r.playTracks(r.query());
      await r.setSilent(true);
      await r.next();
      await r.togglePlay();
      await r.togglePlay();
      expect(core.starts, isEmpty);
      expect(core.calls.sublist(callsBefore), isEmpty);
      await services.dispose();
    });

    test(
      'Wipe All Data also wipes music access, artwork and resume state',
      () async {
        final FakeResonanceBridge bridge = FakeResonanceBridge();
        final AppServices services = buildServices(resonance: bridge);
        await services.start();
        await _settle();
        await services.wipeAll();
        expect(bridge.wiped, isTrue);
      },
    );

    test(
      'a player that fails to start does not block device start-up',
      () async {
        final FakeResonanceBridge bridge = FakeResonanceBridge(
          connectSucceeds: false,
        );
        final AppServices services = buildServices(resonance: bridge);
        await services.start();
        await _settle();
        expect(services.resonance.connected, isFalse);
        expect(services.resonance.notice!.text, contains('couldn\'t start'));
        await services.dispose();
      },
    );
  });
}
