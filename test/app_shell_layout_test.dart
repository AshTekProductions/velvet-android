import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/app/app_shell.dart';
import 'package:velvet/app/velvet_app.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/ui/components/gothic_nav_bar.dart';
import 'package:velvet/ui/components/panels.dart';
import 'package:velvet/ui/components/pineapples_button.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'support/fakes.dart';

/// Regression tests for the v1.0.0 bug where the navigation bar took the
/// whole screen height (its Column was max-sized inside Scaffold's loose
/// bottomNavigationBar constraints), leaving every tab body zero-height.
/// `find.text` still finds widgets in a zero-height body, so these tests
/// check real geometry rather than mere presence.
void main() {
  // Pixel 5: 1080 x 2340 px at 2.75 dpr, with typical system insets.
  const Size pixel5 = Size(1080, 2340);
  const double dpr = 2.75;

  Future<AppServices> pumpShell(
    WidgetTester tester, {
    double textScale = 1,
  }) async {
    tester.view.physicalSize = pixel5;
    tester.view.devicePixelRatio = dpr;
    tester.view.padding = const FakeViewPadding(top: 66, bottom: 66);
    tester.view.viewPadding = const FakeViewPadding(top: 66, bottom: 66);
    addTearDown(tester.view.reset);

    // 11% phone battery: below the start cutoff, but navigation and
    // every screen must still render normally.
    final FakeCoreBridge core = FakeCoreBridge()
      ..state = const CoreState(
        session: SessionSnapshot.idle,
        device: DeviceState.none,
        phoneBatteryPercent: 11,
      );
    final AppServices services = buildServices(core: core);
    await services.sessions.attach();
    await tester.pumpWidget(
      AppScope(
        services: services,
        child: MaterialApp(
          theme: velvetTheme(highLegibility: false, reduceMotion: true),
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: const AppShell(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return services;
  }

  void expectVisibleAboveNav(WidgetTester tester, Finder f) {
    final Rect nav = tester.getRect(find.byType(GothicNavBar));
    final Rect r = tester.getRect(f.first);
    expect(r.height, greaterThan(0), reason: '$f has zero height');
    expect(r.top, greaterThanOrEqualTo(0));
    expect(
      r.bottom,
      lessThanOrEqualTo(nav.top),
      reason: '$f must sit above the navigation bar',
    );
  }

  for (final double scale in <double>[1, 2]) {
    testWidgets(
      'nav bar stays at the bottom and every tab body is visible (text ${scale}x, 11% battery)',
      (WidgetTester tester) async {
        await pumpShell(tester, textScale: scale);
        final Size screen = tester.view.physicalSize / dpr;

        final Rect nav = tester.getRect(find.byType(GothicNavBar));
        expect(
          nav.height,
          lessThan(160),
          reason: 'nav bar must size to its content, not the screen',
        );
        expect(
          nav.bottom,
          closeTo(screen.height - 24, 1),
          reason: 'nav bar must sit on the bottom inset',
        );
        expect(tester.takeException(), isNull);

        final Map<String, Finder> tabs = <String, Finder>{
          'Home': find.text('Velvet'),
          'Archive': find.text('The Archive'),
          'Preferences': find.textContaining(
            'Shape your sessions to your taste.',
          ),
          'Settings': find.text('Connected devices'),
        };
        for (final MapEntry<String, Finder> tab in tabs.entries) {
          await tester.tap(
            find.descendant(
              of: find.byType(GothicNavBar),
              matching: find.text(tab.key),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: tab.key);
          expectVisibleAboveNav(
            tester,
            find
                .descendant(of: find.byType(IndexedStack), matching: tab.value)
                .hitTestable(),
          );
        }

        // Page titles are centred, like the approved mockup (v1.0.0 drew
        // them hugging the left edge).
        for (final (String tab, String title) in <(String, String)>[
          ('Archive', 'The Archive'),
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
          final Finder heading = find.descendant(
            of: find.byWidgetPredicate(
              (Widget w) => w is ScreenTitle && w.title == title,
            ),
            matching: find.text(title),
          );
          expect(
            tester.getCenter(heading.hitTestable()).dx,
            closeTo(screen.width / 2, 1),
            reason: '$tab title must be centred',
          );
        }
      },
    );
  }

  testWidgets(
    'a non-database startup failure shows recovery, not an endless spinner',
    (WidgetTester tester) async {
      final FakeCoreBridge core = FakeCoreBridge()
        ..currentStateError = PlatformException(code: 'channel-error');
      final FakeSystemBridge system = FakeSystemBridge();
      await tester.pumpWidget(
        VelvetApp(
          core: core,
          system: system,
          keyStore: FakeKeyStore(),
          servicesOverride: buildServices(core: core, system: system),
        ),
      );
      // The ambient background animates forever, so pump fixed frames.
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Data unavailable'), findsOneWidget);
      expect(find.textContaining("couldn't finish starting"), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      // Not a data problem: deletion must not be offered.
      expect(find.text('Reset Velvet data'), findsNothing);
      expect(find.byType(PineapplesButton), findsOneWidget);
    },
  );

  testWidgets('home shows the begin sigil at 11% battery', (
    WidgetTester tester,
  ) async {
    await pumpShell(tester);
    expectVisibleAboveNav(tester, find.text('Spank Me').hitTestable());
    expectVisibleAboveNav(tester, find.text('CONNECT DEVICE').hitTestable());
  });
}
