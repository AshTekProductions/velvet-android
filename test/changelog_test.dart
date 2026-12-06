import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/app/app_shell.dart';
import 'package:velvet/app/changelog.dart';
import 'package:velvet/app/settings_controller.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/storage/settings_repository.dart';
import 'package:velvet/ui/components/pineapples_button.dart';
import 'package:velvet/ui/screens/whats_new_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'support/fakes.dart';

void main() {
  test('latest changelog entry matches the pubspec version', () {
    final RegExpMatch m = RegExp(
      r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(changelog.first.versionName, m.group(1));
    expect(changelog.first.versionCode, int.parse(m.group(2)!));
    expect(changelog.first.versionName, '1.5.0');
  });

  Future<AppServices> upgradedServices(FakeCoreBridge core) async {
    final AppServices s = buildServices(core: core);
    // An install that finished onboarding under 1.0.0 and has never seen
    // any changelog (the key did not exist in 1.0.0).
    await s.settings.updateApp(
      s.settings.app.copyWith(onboardingComplete: true),
    );
    await s.sessions.attach();
    return s;
  }

  Future<void> pump(WidgetTester tester, AppServices s) async {
    await tester.pumpWidget(
      AppScope(
        services: s,
        child: MaterialApp(
          theme: velvetTheme(highLegibility: false, reduceMotion: true),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows once after an update, then never again', (
    WidgetTester tester,
  ) async {
    final AppServices s = await upgradedServices(FakeCoreBridge());
    await pump(tester, s);
    expect(find.byType(WhatsNewScreen), findsOneWidget);
    expect(find.text('Velvet ${changelog.first.versionName}'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(WhatsNewScreen), findsNothing);
    expect(find.text('Spank Me'), findsOneWidget);

    // Persisted: a fresh controller over the same database agrees.
    expect(
      SettingsRepository(s.database).readChangelogSeen(),
      changelog.first.versionCode,
    );
    final SettingsController reopened = SettingsController(
      repository: SettingsRepository(s.database),
      system: FakeSystemBridge(),
    );
    expect(reopened.shouldShowChangelog(changelog.first.versionCode), isFalse);
  });

  testWidgets('back gesture also dismisses it for good', (
    WidgetTester tester,
  ) async {
    final AppServices s = await upgradedServices(FakeCoreBridge());
    await pump(tester, s);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(WhatsNewScreen), findsNothing);
    expect(
      s.settings.shouldShowChangelog(changelog.first.versionCode),
      isFalse,
    );
  });

  test('never shown on a fresh install or before onboarding', () async {
    final AppServices s = buildServices();
    expect(
      s.settings.shouldShowChangelog(changelog.first.versionCode),
      isFalse,
    );
    // Finishing onboarding marks the current notes as seen.
    s.settings.markChangelogSeen(changelog.first.versionCode);
    await s.settings.updateApp(
      s.settings.app.copyWith(onboardingComplete: true),
    );
    expect(
      s.settings.shouldShowChangelog(changelog.first.versionCode),
      isFalse,
    );
  });

  testWidgets('an active session always takes priority over it', (
    WidgetTester tester,
  ) async {
    final FakeCoreBridge core = FakeCoreBridge()
      ..state = activeState(phoneBattery: 60);
    final AppServices s = await upgradedServices(core);
    await tester.pumpWidget(
      AppScope(
        services: s,
        child: MaterialApp(
          theme: velvetTheme(highLegibility: false, reduceMotion: true),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(s.sessions.session.phase, SessionPhase.active);
    expect(find.byType(WhatsNewScreen), findsNothing);
    expect(find.byType(PineapplesButton), findsOneWidget);
  });
}
