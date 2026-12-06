import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/app/app_shell.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/resonance/resonance_controller.dart';
import 'package:velvet/resonance/resonance_models.dart';
import 'package:velvet/ui/components/gothic_nav_bar.dart';
import 'package:velvet/ui/components/pineapples_button.dart';
import 'package:velvet/ui/resonance/audio_settings_screen.dart';
import 'package:velvet/ui/resonance/music_library_screen.dart';
import 'package:velvet/ui/resonance/now_playing_screen.dart';
import 'package:velvet/ui/resonance/playlists_screen.dart';
import 'package:velvet/ui/resonance/resonance_screen.dart';
import 'package:velvet/ui/resonance/resonance_widgets.dart';
import 'package:velvet/ui/screens/active_session_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'responsive_layout_test.dart' show Device, devices;
import 'support/fakes.dart';

const String _folder =
    'content://com.android.externalstorage.documents/tree/primary%3AMusic';

ScannedTrack _t(int i, {String status = 'ok'}) => ScannedTrack(
  uri: '$_folder/document/primary%3AMusic%2F$i.flac',
  status: status,
  folderUri: _folder,
  relativePath: 'Album $i/$i.flac',
  displayName: '$i.flac',
  size: 1000 + i,
  modified: 1,
  // Long tags on purpose: layouts must cope with them.
  title: i == 0
      ? 'An exceptionally long gothic track title that has to wrap or ellipsise politely'
      : 'Track $i',
  artist: 'Artist ${i % 3}',
  album: 'Album ${i % 4}',
  trackNo: i,
  durationMs: 200000 + i * 1000,
);

void _apply(WidgetTester tester, Device d) {
  tester.view.physicalSize = d.size;
  tester.view.devicePixelRatio = d.dpr;
  tester.view.padding = d.padding;
  tester.view.viewPadding = d.padding;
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

Future<(AppServices, FakeResonanceBridge, FakeCoreBridge)> _services({
  CoreState? state,
  int tracks = 24,
  bool play = true,
}) async {
  final FakeCoreBridge core = FakeCoreBridge();
  if (state != null) core.state = state;
  final FakeResonanceBridge bridge = FakeResonanceBridge();
  bridge.nextPickedFolder = (uri: _folder, name: 'Music');
  bridge.folders[_folder] = <ScannedTrack>[
    for (int i = 0; i < tracks; i++) _t(i),
    if (tracks > 0) _t(99, status: 'unreadable'),
  ];
  final AppServices s = buildServices(core: core, resonance: bridge);
  await s.sessions.attach();
  final ResonanceController r = s.resonance;
  await r.attach();
  if (tracks > 0) {
    await r.importFolder();
    final List<MusicTrack> all = r.query();
    r.createPlaylist(
      'Vespers',
      trackIds: <int>[for (final MusicTrack t in all.take(5)) t.id],
    );
    if (play) await r.playTracks(all);
  }
  return (s, bridge, core);
}

void main() {
  _followMusicGateTests();
  final List<(String, Widget Function(AppServices))> screens =
      <(String, Widget Function(AppServices))>[
        ('Resonance', (_) => const ResonanceScreen()),
        ('Library', (_) => const MusicLibraryScreen()),
        (
          'Albums',
          (_) => const MusicLibraryScreen(initial: LibraryView.albums),
        ),
        ('Now Playing', (_) => const NowPlayingScreen()),
        ('Audio settings', (_) => const AudioSettingsScreen()),
        ('Playlists', (_) => const PlaylistsScreen()),
        (
          'Playlist detail',
          (AppServices s) =>
              PlaylistDetailScreen(playlistId: s.resonance.playlists.first.id),
        ),
      ];

  for (final Device d in devices) {
    for (final double scale in <double>[1, 2]) {
      testWidgets('${d.name}, text ×$scale: every Resonance screen lays out', (
        WidgetTester tester,
      ) async {
        _apply(tester, d);
        addTearDown(tester.view.reset);
        final (AppServices s, _, _) = await _services();
        for (final (String name, Widget Function(AppServices) build)
            in screens) {
          await tester.pumpWidget(_app(s, build(s), textScale: scale));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: name);
          // Scroll to the end: nothing further down may overflow either.
          final Finder scroll = find.byType(Scrollable);
          if (scroll.evaluate().isNotEmpty) {
            await tester.drag(scroll.first, const Offset(0, -3000));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$name scrolled');
          }
        }
      });
    }
  }

  testWidgets('empty library explains itself and offers both pickers', (
    WidgetTester tester,
  ) async {
    final (AppServices s, _, _) = await _services(tracks: 0);
    await tester.pumpWidget(_app(s, const ResonanceScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Bring your own music'), findsOneWidget);
    expect(find.text('Add a music folder'), findsOneWidget);
    expect(find.text('Add individual tracks'), findsOneWidget);
    expect(find.textContaining('microphone is never used'), findsOneWidget);
  });

  testWidgets('Resonance is a tab by default and can be hidden', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeResonanceBridge bridge, _) = await _services();
    await tester.pumpWidget(_app(s, const AppShell()));
    await tester.pumpAndSettle();
    GothicNavBar nav() =>
        tester.widget<GothicNavBar>(find.byType(GothicNavBar));
    expect(nav().destinations.map((NavDestination d) => d.label), <String>[
      'Home',
      'Archive',
      'Resonance',
      'Preferences',
      'Settings',
    ]);
    // Music is queued, so the mini-player shows on other tabs.
    expect(find.byType(MiniPlayer), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(GothicNavBar),
        matching: find.text('Resonance'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byType(MiniPlayer),
      findsOneWidget,
      reason: 'the tab is the library; the mini-player opens Now Playing',
    );
    expect(find.text('Search songs, artists, albums'), findsOneWidget);

    await s.resonance.updateSettings(
      s.resonance.settings.copyWith(showInNavigation: false),
    );
    await tester.pumpAndSettle();
    expect(nav().destinations, hasLength(4));
    expect(nav().selectedIndex, 0, reason: 'back to Home');
    expect(find.byType(MiniPlayer), findsNothing);
    expect(bridge.playing, isFalse, reason: 'hiding Resonance pauses music');
  });

  testWidgets('mini-player opens Now Playing; Silent Resonance keeps playing', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeResonanceBridge bridge, _) = await _services();
    await tester.pumpWidget(_app(s, const AppShell()));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Silent Resonance'),
      120,
      scrollable: find
          .descendant(
            of: find.byType(NowPlayingScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Silent Resonance'));
    await tester.pumpAndSettle();
    expect(bridge.muted, isTrue);
    expect(bridge.playing, isTrue);
    expect(find.textContaining('without sound'), findsOneWidget);
  });

  for (final Device d in devices.take(3)) {
    testWidgets(
      '${d.name}: during a session the music strip never displaces Pineapples',
      (WidgetTester tester) async {
        _apply(tester, d);
        addTearDown(tester.view.reset);
        final (AppServices s, FakeResonanceBridge bridge, FakeCoreBridge core) =
            await _services(state: activeState(phoneBattery: 40));
        await tester.pumpWidget(_app(s, const ActiveSessionScreen()));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        final Finder p = find.byType(PineapplesButton);
        expect(
          find.ancestor(of: p, matching: find.byType(Scrollable)),
          findsNothing,
        );
        final Finder strip = find.byType(MiniPlayer);
        expect(strip, findsOneWidget);
        expect(
          find.ancestor(of: strip, matching: find.byType(Scrollable)),
          findsWidgets,
          reason: 'inside the scrollable details, not pinned',
        );
        final Rect pr = tester.getRect(p.hitTestable());
        expect(pr.height, greaterThanOrEqualTo(72));

        // Music controls touch only music.
        final int before = core.calls.length;
        await tester.ensureVisible(strip);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(
          find.descendant(
            of: strip,
            matching: find.bySemanticsLabel('Pause music'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(bridge.playing, isFalse);
        expect(core.calls.sublist(before), isEmpty);

        // Pineapples still works with music queued.
        await tester.tap(p);
        await tester.pump(const Duration(milliseconds: 300));
        expect(core.calls, contains('emergencyStop'));
      },
    );
  }
}

void _followMusicGateTests() {
  DeviceState device({required bool simulated, required bool validated}) =>
      DeviceState(
        linkState: DeviceLinkState.ready,
        modelName: 'Lovense Edge',
        simulated: simulated,
        capabilities: DeviceCapabilities(
          maxIntensityStep: 20,
          reportsBattery: true,
          acknowledgesCommands: true,
          verifiedDeviceSideTimeout: false,
          safetyValidated: validated,
        ),
      );

  Future<void> show(WidgetTester tester, DeviceState d) async {
    _apply(tester, devices.first);
    addTearDown(tester.view.reset);
    final (AppServices s, _, _) = await _services(
      state: CoreState(
        session: SessionSnapshot.idle,
        device: d,
        phoneBatteryPercent: 80,
      ),
    );
    await tester.pumpWidget(_app(s, const NowPlayingScreen()));
    await tester.pump();
  }

  final Finder button = find.byKey(
    const ValueKey<String>('now-playing-follow-music'),
  );

  testWidgets(
    'Follow Music stays locked for a device not physically validated',
    (WidgetTester tester) async {
      await show(tester, device(simulated: false, validated: false));
      expect(find.textContaining('locked for Lovense Edge'), findsOneWidget);
      expect(button, findsNothing);
    },
  );

  testWidgets(
    'Follow Music is offered with the simulated device, labelled as such',
    (WidgetTester tester) async {
      await show(tester, device(simulated: true, validated: false));
      expect(find.textContaining('Nothing physical moves'), findsOneWidget);
      expect(button, findsOneWidget);
      expect(find.text('Follow music (simulated)'), findsOneWidget);
    },
  );

  testWidgets(
    'Follow Music unlocks only once the model is physically validated',
    (WidgetTester tester) async {
      await show(tester, device(simulated: false, validated: true));
      expect(find.textContaining('ready with Lovense Edge'), findsOneWidget);
      expect(button, findsOneWidget);
    },
  );
}
