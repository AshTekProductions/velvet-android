import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/app/app_settings.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/ui/components/pineapples_button.dart';
import 'package:velvet/ui/screens/active_session_screen.dart';
import 'package:velvet/ui/screens/home_screen.dart';
import 'package:velvet/ui/screens/settings_screen.dart';
import 'package:velvet/ui/screens/stopped_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'support/fakes.dart';

Widget _wrap(AppServices services, Widget child, {double textScale = 1}) =>
    AppScope(
      services: services,
      child: MaterialApp(
        theme: velvetTheme(highLegibility: false, reduceMotion: true),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: child,
        ),
      ),
    );

Future<(FakeCoreBridge, AppServices)> _services(CoreState state) async {
  final FakeCoreBridge core = FakeCoreBridge()..state = state;
  final AppServices services = buildServices(core: core);
  await services.sessions.attach();
  return (core, services);
}

void main() {
  testWidgets(
    'Pineapples stops on pointer-down with no confirmation and is clearly labelled',
    (WidgetTester tester) async {
      int stops = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: velvetTheme(highLegibility: false, reduceMotion: true),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: PineapplesButton(onStop: () => stops++),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Pineapples'), findsOneWidget);
      expect(find.text('STOP IMMEDIATELY'), findsOneWidget);
      final TestGesture g = await tester.startGesture(
        tester.getCenter(find.byType(PineapplesButton)),
      );
      expect(stops, 1, reason: 'must fire before the finger lifts');
      await g.up();
      expect(stops, 1);
      final Size size = tester.getSize(find.byType(PineapplesButton));
      expect(size.height, greaterThanOrEqualTo(72));
      expect(
        tester.getSemantics(find.byType(PineapplesButton)),
        matchesSemantics(
          label: PineapplesButton.semanticsLabel,
          isButton: true,
          hasTapAction: true,
        ),
      );
    },
  );

  for (final bool minimal in <bool>[false, true]) {
    testWidgets(
      'active session (${minimal ? 'minimal' : 'full'}) always shows safety essentials',
      (WidgetTester tester) async {
        final (FakeCoreBridge core, AppServices services) = await _services(
          activeState(phoneBattery: 22),
        );
        services.profiles.save(
          services.profiles.active.copyWith(minimalSessionView: minimal),
        );
        await tester.pumpWidget(_wrap(services, const ActiveSessionScreen()));
        await tester.pump();

        expect(find.byType(PineapplesButton), findsOneWidget);
        expect(find.text('Session active'), findsOneWidget);
        expect(find.textContaining('remaining'), findsOneWidget);
        expect(find.text('Phone 22%'), findsOneWidget);
        expect(find.text('Velvet'), findsOneWidget, reason: 'active profile');
        expect(
          find.text('Phone battery 22%'),
          findsOneWidget,
          reason: 'low-battery warning',
        );
        if (minimal) {
          expect(find.text('More Like That'), findsNothing);
          expect(find.textContaining('connected'), findsOneWidget);
          expect(find.text('80%'), findsOneWidget, reason: 'device battery');
          expect(
            find.bySemanticsLabel('Show full session view'),
            findsOneWidget,
          );
        } else {
          expect(find.text('More Like That'), findsOneWidget);
          expect(find.text('Never Again'), findsOneWidget);
        }
        await tester.tap(find.byType(PineapplesButton));
        expect(core.calls, contains('emergencyStop'));
        await tester.pumpWidget(const SizedBox());
        await services.dispose();
      },
    );
  }

  testWidgets(
    'minimal view toggle is one tap away and keeps the stop control',
    (WidgetTester tester) async {
      final (_, AppServices services) = await _services(activeState());
      await tester.pumpWidget(_wrap(services, const ActiveSessionScreen()));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Show minimal session view'));
      await tester.pump();
      expect(find.text('More Like That'), findsNothing);
      expect(find.byType(PineapplesButton), findsOneWidget);
      expect(services.profiles.active.minimalSessionView, isTrue);
      await tester.pumpWidget(const SizedBox());
      await services.dispose();
    },
  );

  testWidgets('check-in card offers dismiss and stop options', (
    WidgetTester tester,
  ) async {
    final (FakeCoreBridge core, AppServices services) = await _services(
      activeState(),
    );
    services.settings.updateWellbeing(
      WellbeingSettings.defaults.copyWith(checkInsEnabled: true),
    );
    core.emit(activeState(breakReminderCount: 1));
    await tester.pumpWidget(_wrap(services, const ActiveSessionScreen()));
    await tester.pump();
    expect(
      find.text('Are you feeling comfortable and present?'),
      findsOneWidget,
    );
    expect(find.text("I'm okay"), findsOneWidget);
    await tester.ensureVisible(find.text("I don't feel right"));
    await tester.tap(find.text("I don't feel right"));
    await tester.pump();
    expect(core.calls, contains('stopForWellbeing'));
    await tester.pumpWidget(const SizedBox());
    await services.dispose();
  });

  testWidgets('layouts survive a small phone at 2x text size', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(640, 1136);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final (_, AppServices services) = await _services(activeState());
    for (final Widget screen in <Widget>[
      const ActiveSessionScreen(),
      const HomeScreen(),
      const SettingsScreen(),
    ]) {
      await tester.pumpWidget(_wrap(services, screen, textScale: 2));
      await tester.pump();
      expect(
        tester.takeException(),
        isNull,
        reason: screen.runtimeType.toString(),
      );
    }
    await tester.pumpWidget(const SizedBox());
    await services.dispose();
  });

  testWidgets('home shows device status in text, not colour alone', (
    WidgetTester tester,
  ) async {
    final (_, AppServices services) = await _services(
      CoreState(
        session: SessionSnapshot.idle,
        device: readyDevice,
        phoneBatteryPercent: 90,
      ),
    );
    await tester.pumpWidget(_wrap(services, const HomeScreen()));
    await tester.pump();
    expect(find.text('Lovense Lush · Connected · 80%'), findsOneWidget);
    expect(find.bySemanticsLabel('Begin session'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await services.dispose();
  });

  testWidgets('settings lists every required section', (
    WidgetTester tester,
  ) async {
    final (_, AppServices services) = await _services(CoreState.initial);
    await tester.pumpWidget(_wrap(services, const SettingsScreen()));
    await tester.pump();
    for (final String section in <String>[
      'General',
      'Safety & wellbeing',
      'Backup & restore',
      'Data & application',
      'About',
    ]) {
      await tester.scrollUntilVisible(
        find.text(section),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(section), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
    await services.dispose();
  });

  testWidgets(
    'stopped screen shows aftercare and a manual switch-off warning when unconfirmed',
    (WidgetTester tester) async {
      final (_, AppServices services) = await _services(
        endedState(
          reason: StopReason.phoneBatteryLow,
          confirmation: StopConfirmation.unconfirmed,
        ),
      );
      await tester.pumpWidget(_wrap(services, const StoppedScreen()));
      await tester.pump();
      expect(find.text('Time for a little break 🖤'), findsOneWidget);
      expect(find.textContaining('switch it off manually'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await services.dispose();
    },
  );
}
