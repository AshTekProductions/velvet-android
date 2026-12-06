import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/app/app_shell.dart';
import 'package:velvet/app/changelog.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/ui/components/gothic_nav_bar.dart';
import 'package:velvet/storage/session_repository.dart';
import 'package:velvet/ui/components/activity_graph.dart';
import 'package:velvet/ui/components/ornaments.dart';
import 'package:velvet/ui/components/panels.dart';
import 'package:velvet/ui/components/pineapples_button.dart';
import 'package:velvet/ui/screens/about_screen.dart';
import 'package:velvet/ui/screens/active_session_screen.dart';
import 'package:velvet/ui/screens/app_lock_screen.dart';
import 'package:velvet/ui/screens/backup_screen.dart';
import 'package:velvet/ui/screens/connectivity_screen.dart';
import 'package:velvet/ui/screens/data_screen.dart';
import 'package:velvet/ui/screens/data_unavailable_screen.dart';
import 'package:velvet/ui/screens/devices_screen.dart';
import 'package:velvet/ui/screens/display_privacy_screens.dart';
import 'package:velvet/ui/screens/onboarding_screen.dart';
import 'package:velvet/ui/screens/pairing_screen.dart';
import 'package:velvet/ui/screens/preferences_screen.dart';
import 'package:velvet/ui/screens/profiles_screen.dart';
import 'package:velvet/ui/screens/safety_limits_screen.dart';
import 'package:velvet/ui/screens/session_details_screen.dart';
import 'package:velvet/ui/screens/stopped_screen.dart';
import 'package:velvet/ui/screens/updates_screen.dart';
import 'package:velvet/ui/screens/whats_new_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'support/fakes.dart';

/// A device configuration: physical size, density and system insets
/// (status bar, gesture bar, display cutout) in physical pixels.
class Device {
  const Device(
    this.name,
    this.size,
    this.dpr, {
    this.padding = const FakeViewPadding(),
  });
  final String name;
  final Size size;
  final double dpr;
  final FakeViewPadding padding;

  Size get logical => size / dpr;
  bool get landscape => size.width > size.height;
}

const List<Device> devices = <Device>[
  Device(
    'Pixel 5 portrait',
    Size(1080, 2340),
    2.75,
    padding: FakeViewPadding(top: 66, bottom: 66),
  ),
  // Landscape: status bar on top, camera cutout on the left, gesture bar below.
  Device(
    'Pixel 5 landscape (cutout left)',
    Size(2340, 1080),
    2.75,
    padding: FakeViewPadding(top: 66, left: 88, bottom: 40),
  ),
  Device(
    '20:9 phone landscape',
    Size(2400, 1080),
    2.625,
    padding: FakeViewPadding(top: 63, right: 84, bottom: 40),
  ),
  Device(
    'Small phone portrait',
    Size(720, 1280),
    2,
    padding: FakeViewPadding(top: 48, bottom: 48),
  ),
  Device(
    'Small phone landscape',
    Size(1280, 720),
    2,
    padding: FakeViewPadding(top: 48, bottom: 32),
  ),
  Device(
    'Tablet landscape',
    Size(2560, 1600),
    2,
    padding: FakeViewPadding(top: 48, bottom: 48),
  ),
  Device(
    'Tablet portrait',
    Size(1600, 2560),
    2,
    padding: FakeViewPadding(top: 48, bottom: 48),
  ),
];

void _apply(WidgetTester tester, Device d) {
  tester.view.physicalSize = d.size;
  tester.view.devicePixelRatio = d.dpr;
  tester.view.padding = d.padding;
  tester.view.viewPadding = d.padding;
}

Future<AppServices> _services({CoreState? state}) async {
  final FakeCoreBridge core = FakeCoreBridge();
  if (state != null) core.state = state;
  final AppServices s = buildServices(core: core);
  await s.sessions.attach();
  return s;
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

/// The area not covered by system insets.
Rect _safe(Device d) {
  final Size l = d.logical;
  return Rect.fromLTRB(
    d.padding.left / d.dpr,
    d.padding.top / d.dpr,
    l.width - d.padding.right / d.dpr,
    l.height - d.padding.bottom / d.dpr,
  );
}

void _expectInside(Rect r, Rect bounds, String what) {
  const double eps = 0.5;
  expect(r.width, greaterThan(0), reason: '$what has no width');
  expect(r.height, greaterThan(0), reason: '$what has no height');
  expect(
    r.left >= bounds.left - eps &&
        r.top >= bounds.top - eps &&
        r.right <= bounds.right + eps &&
        r.bottom <= bounds.bottom + eps,
    isTrue,
    reason: '$what $r is clipped outside $bounds',
  );
}

void _expectNoOverlap(Rect a, Rect b, String what) {
  final Rect i = a.intersect(b);
  expect(
    i.width <= 0.5 || i.height <= 0.5,
    isTrue,
    reason: '$what overlap by $i',
  );
}

Rect _rect(WidgetTester tester, Finder f) => tester.getRect(f.first);

void main() {
  for (final Device d in devices) {
    group(d.name, () {
      testWidgets('shell: navigation placement and every tab fully visible', (
        WidgetTester tester,
      ) async {
        _apply(tester, d);
        addTearDown(tester.view.reset);
        final AppServices s = await _services(
          state: const CoreState(
            session: SessionSnapshot.idle,
            device: DeviceState.none,
            phoneBatteryPercent: 11,
          ),
        );
        await tester.pumpWidget(_app(s, const AppShell()));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final Rect safe = _safe(d);
        final Rect nav = _rect(tester, find.byType(GothicNavBar));
        _expectInside(nav, safe, 'navigation');
        late Rect body;
        if (d.landscape) {
          expect(
            nav.left,
            lessThan(safe.left + 1),
            reason: 'rail on the leading edge',
          );
          expect(nav.width, lessThanOrEqualTo(GothicNavBar.railWidth + 1));
          body = Rect.fromLTRB(nav.right, safe.top, safe.right, safe.bottom);
        } else {
          expect(nav.height, lessThan(140), reason: 'bar sizes to its content');
          expect(nav.bottom, closeTo(safe.bottom, 1));
          body = Rect.fromLTRB(safe.left, safe.top, safe.right, nav.top);
        }

        // Home: brand, status and sigil all fully visible in the body.
        final Finder brand = find.text('Velvet').hitTestable();
        final Finder sigil = find.text('Spank Me').hitTestable();
        _expectInside(_rect(tester, brand), body, 'Home brand');
        _expectInside(_rect(tester, sigil), body, 'Sigil text');
        _expectInside(
          _rect(tester, find.text('No device connected').hitTestable()),
          body,
          'device status',
        );
        if (d.landscape) {
          // Landscape uses the width: details left, sigil right, no overlap.
          final Rect ring = _rect(
            tester,
            find.byWidgetPredicate(
              (Widget w) => w is Ornament && w.asset == Ornament.sigilRing,
            ),
          );
          _expectInside(ring, body, 'sigil ring');
          expect(ring.center.dx, greaterThan(body.center.dx));
          expect(_rect(tester, brand).center.dx, lessThan(body.center.dx));
          _expectNoOverlap(_rect(tester, brand), ring, 'brand and sigil');
        }

        for (final (String tab, String title) in <(String, String)>[
          ('Archive', 'The Archive'),
          ('Resonance', 'Resonance'),
          ('Preferences', 'Preferences'),
          ('Settings', 'Settings'),
        ]) {
          await tester.tap(
            find.descendant(
              of: find.byType(GothicNavBar),
              matching: find.text(tab),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: tab);
          final Finder heading = find.descendant(
            of: find.byWidgetPredicate(
              (Widget w) => w is ScreenTitle && w.title == title,
            ),
            matching: find.text(title),
          );
          final Rect t = _rect(tester, heading.hitTestable());
          _expectInside(t, body, '$tab title');
          expect(
            t.center.dx,
            closeTo(body.center.dx, 2),
            reason: '$tab title centred in the content area',
          );
          _expectNoOverlap(t, nav, '$tab title and navigation');
        }
      });

      for (final bool minimal in <bool>[false, true]) {
        testWidgets(
          'active session (${minimal ? 'minimal' : 'full'}): Pineapples pinned, large and visible',
          (WidgetTester tester) async {
            _apply(tester, d);
            addTearDown(tester.view.reset);
            final AppServices s = await _services(
              state: activeState(phoneBattery: 22),
            );
            s.profiles.save(
              s.profiles.active.copyWith(minimalSessionView: minimal),
            );
            await tester.pumpWidget(_app(s, const ActiveSessionScreen()));
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull);
            final Finder p = find.byType(PineapplesButton);
            final Rect r = _rect(tester, p.hitTestable());
            _expectInside(r, _safe(d), 'Pineapples');
            expect(r.height, greaterThanOrEqualTo(72));
            expect(
              find.ancestor(of: p, matching: find.byType(Scrollable)),
              findsNothing,
              reason: 'never scrolls out of view',
            );
            // Safety essentials stay visible (not scrolled away) too.
            _expectInside(
              _rect(tester, find.textContaining('Phone 22%').hitTestable()),
              _safe(d),
              'phone battery',
            );
          },
        );
      }

      testWidgets(
        'page screens: no overflow, centred titles clear of the crest',
        (WidgetTester tester) async {
          _apply(tester, d);
          addTearDown(tester.view.reset);
          final AppServices s = await _services();
          final Map<String, Widget> screens = <String, Widget>{
            'About Velvet': const AboutScreen(),
            'Backup': const BackupScreen(),
            'Connectivity': const ConnectivityScreen(),
            'Software updates': const UpdatesScreen(),
            'Devices': const DevicesScreen(),
            'Pairing': const PairingScreen(),
            'Profiles': const ProfilesScreen(),
            'Safety limits': const SafetyLimitsScreen(),
            'Appearance': const AppearanceScreen(),
            'Privacy': const PrivacyScreen(),
            'Data': const DataScreen(),
            "What's new": WhatsNewScreen(
              entry: changelog.first,
              onContinue: () {},
            ),
            'Data unavailable': DataUnavailableScreen(
              reason: 'cannot-decrypt',
              onRetry: () async {},
              onReset: () async {},
              onEmergencyStop: () {},
            ),
          };
          for (final MapEntry<String, Widget> e in screens.entries) {
            await tester.pumpWidget(_app(s, e.value));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: e.key);
            final Finder titles = find.byType(ScreenTitle);
            expect(titles, findsWidgets, reason: e.key);
            final ScreenTitle title = tester.widget<ScreenTitle>(titles.first);
            final Rect t = _rect(
              tester,
              find.descendant(
                of: titles.first,
                matching: find.text(title.title),
              ),
            );
            final Rect frame = _rect(tester, find.byType(GothicFrame));
            _expectInside(t, frame, '${e.key} title');
            expect(
              t.center.dx,
              closeTo(frame.center.dx, 30),
              reason: '${e.key} title centred',
            );
            final Finder crest = find.byWidgetPredicate(
              (Widget w) => w is Ornament && w.asset == Ornament.crest,
            );
            if (crest.evaluate().isNotEmpty) {
              expect(
                t.top,
                greaterThanOrEqualTo(_rect(tester, crest).bottom - 6),
                reason: '${e.key} title clears the crest',
              );
            }
            // Corner ornaments are never clipped by the screen.
            for (final Element corner
                in find
                    .byWidgetPredicate(
                      (Widget w) => w is Ornament && w.asset == Ornament.corner,
                    )
                    .evaluate()) {
              _expectInside(
                tester.getRect(find.byWidget(corner.widget)),
                Offset.zero & d.logical,
                '${e.key} corner',
              );
            }
          }
        },
      );

      testWidgets('stopped screen and onboarding fit', (
        WidgetTester tester,
      ) async {
        _apply(tester, d);
        addTearDown(tester.view.reset);
        final AppServices s = await _services(
          state: endedState(
            reason: StopReason.timeLimit,
            confirmation: StopConfirmation.acknowledged,
          ),
        );
        await tester.pumpWidget(_app(s, const StoppedScreen()));
        await tester.pump();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(_app(s, const OnboardingScreen()));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // The primary action is reachable without scrolling.
        _expectInside(
          _rect(tester, find.text('Continue').hitTestable()),
          _safe(d),
          'onboarding Continue',
        );
        _expectInside(
          _rect(tester, find.text('Velvet').hitTestable()),
          _safe(d),
          'onboarding title',
        );
      });

      testWidgets('app lock keeps Pineapples reachable during a session', (
        WidgetTester tester,
      ) async {
        _apply(tester, d);
        addTearDown(tester.view.reset);
        final AppServices s = await _services(
          state: activeState(phoneBattery: 50),
        );
        await tester.pumpWidget(
          _app(s, const AppLockGate(enabled: true, child: SizedBox())),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        _expectInside(
          _rect(tester, find.byType(PineapplesButton).hitTestable()),
          _safe(d),
          'Pineapples on lock screen',
        );
        _expectInside(
          _rect(tester, find.text('Unlock').hitTestable()),
          _safe(d),
          'Unlock',
        );
      });
    });
  }

  testWidgets('landscape session details: graph and info side by side', (
    WidgetTester tester,
  ) async {
    _apply(tester, devices[1]);
    addTearDown(tester.view.reset);
    final AppServices s = await _services();
    s.sessionRepository.insert(
      SessionEntry(
        id: 'x',
        name: 'Slow Burn #1',
        startedAt: DateTime(2026, 12, 1, 21),
        duration: const Duration(minutes: 10),
        durationApproximate: false,
        stopReason: StopReason.timeLimit,
        stopConfirmation: StopConfirmation.acknowledged,
        peakPercent: 40,
        averagePercent: 25,
        samples: Uint8List.fromList(List<int>.generate(40, (int i) => i)),
        sampleInterval: const Duration(seconds: 15),
        favourite: false,
      ),
    );
    await tester.pumpWidget(
      _app(s, const SessionDetailsScreen(sessionId: 'x')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final Rect graph = _rect(tester, find.byType(ActivityGraph));
    final Rect info = _rect(tester, find.text('Session Info'));
    expect(info.left, greaterThan(graph.right - 1), reason: 'side by side');
    _expectNoOverlap(graph, info, 'graph and info');
    _expectInside(graph, _safe(devices[1]), 'graph');
  });

  testWidgets('landscape preferences: Save scrolls with content, not pinned', (
    WidgetTester tester,
  ) async {
    _apply(tester, devices[1]);
    addTearDown(tester.view.reset);
    final AppServices s = await _services();
    await tester.pumpWidget(_app(s, const PreferencesScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final Finder save = find.text('Save Preferences');
    await tester.scrollUntilVisible(save, 200);
    await tester.pumpAndSettle();
    expect(
      find.ancestor(of: save, matching: find.byType(Scrollable)),
      findsOneWidget,
    );
    // Portrait keeps the approved pinned button.
    _apply(tester, devices[0]);
    await tester.pumpAndSettle();
    expect(
      find.ancestor(of: save, matching: find.byType(Scrollable)),
      findsNothing,
    );
  });

  testWidgets('large text in landscape still keeps Pineapples visible', (
    WidgetTester tester,
  ) async {
    const Device d = Device(
      'Pixel 5 landscape',
      Size(2340, 1080),
      2.75,
      padding: FakeViewPadding(top: 66, bottom: 40),
    );
    _apply(tester, d);
    addTearDown(tester.view.reset);
    final AppServices s = await _services(state: activeState(phoneBattery: 22));
    await tester.pumpWidget(_app(s, const ActiveSessionScreen(), textScale: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    _expectInside(
      _rect(tester, find.byType(PineapplesButton).hitTestable()),
      _safe(d),
      'Pineapples at 2x text',
    );
  });

  testWidgets('rotation never restarts, stops or duplicates a session', (
    WidgetTester tester,
  ) async {
    final FakeCoreBridge core = FakeCoreBridge()
      ..state = activeState(phoneBattery: 60);
    final AppServices s = buildServices(core: core);
    await s.sessions.attach();
    _apply(tester, devices[0]);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(s, const AppShell()));
    await tester.pump(const Duration(milliseconds: 300));
    final String? id = s.sessions.session.sessionId;
    final List<String> before = List<String>.of(core.calls);
    final int profile = s.profiles.active.id;

    for (final Device d in <Device>[
      devices[1],
      devices[0],
      devices[2],
      devices[0],
    ]) {
      _apply(tester, d);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.byType(PineapplesButton).hitTestable(), findsOneWidget);
    }
    expect(
      core.calls,
      before,
      reason: 'no start, stop or reconnect from rotating',
    );
    expect(s.sessions.session.sessionId, id);
    expect(s.sessions.session.phase, SessionPhase.active);
    expect(s.profiles.active.id, profile);
  });

  testWidgets('rotation keeps the selected tab and its scroll position', (
    WidgetTester tester,
  ) async {
    final AppServices s = await _services();
    _apply(tester, devices[0]);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(s, const AppShell()));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(GothicNavBar),
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();
    final Finder settingsScroll = find
        .descendant(
          of: find.byType(IndexedStack),
          matching: find.byType(Scrollable),
        )
        .hitTestable();
    await tester.drag(settingsScroll.first, const Offset(0, -200));
    await tester.pumpAndSettle();
    final ScrollableState scroll = tester.state<ScrollableState>(
      settingsScroll.first,
    );
    final double offset = scroll.position.pixels;
    expect(offset, greaterThan(0));

    _apply(tester, devices[1]);
    await tester.pumpAndSettle();
    expect(find.text('Settings').hitTestable(), findsWidgets);
    final GothicNavBar rail = tester.widget<GothicNavBar>(
      find.byType(GothicNavBar),
    );
    expect(rail.vertical, isTrue);
    expect(
      rail.destinations[rail.selectedIndex].label,
      'Settings',
      reason: 'still on Settings',
    );
    expect(
      tester.state<ScrollableState>(settingsScroll.first).position.pixels,
      closeTo(offset, 1),
      reason: 'same scroll state after rotating',
    );
  });
}
