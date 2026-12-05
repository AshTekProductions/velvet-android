import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/ui/screens/connectivity_screen.dart';
import 'package:velvet/ui/screens/session_launcher.dart';
import 'package:velvet/ui/screens/updates_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';
import 'package:velvet/updates/update_bridge.dart';

import 'support/fakes.dart';

Future<(AppServices, FakeUpdateBridge, FakeCoreBridge)> _setup({
  UpdateStatus? status,
  CoreState? core,
}) async {
  final FakeUpdateBridge updates = FakeUpdateBridge();
  if (status != null) updates.current = status;
  final FakeCoreBridge coreBridge = FakeCoreBridge();
  if (core != null) coreBridge.state = core;
  final AppServices s = buildServices(core: coreBridge, updates: updates);
  await s.sessions.attach();
  await s.updates.attach();
  return (s, updates, coreBridge);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.scrollUntilVisible(find.text(text), 150);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

Future<void> _pump(WidgetTester tester, AppServices s, Widget screen) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      services: s,
      child: MaterialApp(
        theme: velvetTheme(highLegibility: false, reduceMotion: true),
        home: screen,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

UpdateStatus _configured({
  bool online = false,
  UpdatePhase phase = UpdatePhase.idle,
  ReleaseInfo? latest,
  bool compatible = true,
  bool sessionBusy = false,
  bool stopUnconfirmed = false,
  bool canInstall = true,
}) => statusWith(
  UpdateStatus.initial,
  online: online,
  configured: true,
  phase: phase,
  latest: latest,
  latestCompatible: compatible,
  sessionBusy: sessionBusy,
  stopUnconfirmed: stopUnconfirmed,
  canRequestInstalls: canInstall,
);

void main() {
  test('offline by default, including for existing installations', () async {
    expect(UpdateStatus.initial.online, isFalse);
    final (AppServices s, FakeUpdateBridge bridge, _) = await _setup();
    expect(s.updates.status.online, isFalse);
    expect(
      bridge.calls.where((c) => c.$1 == 'setConnectivity'),
      isEmpty,
      reason: 'Velvet never enables connectivity on its own',
    );
  });

  test('status parsing is strict', () {
    expect(
      () => UpdateStatus.fromWire(<String, Object?>{'phase': 'HACKED'}),
      throwsFormatException,
    );
    final UpdateStatus parsed = UpdateStatus.fromWire(<String, Object?>{
      'online': false,
      'configured': true,
      'phase': 'AVAILABLE',
      'installedVersionName': '1.1.1',
      'installedVersionCode': 3,
      'latest': <String, Object?>{
        'versionName': '1.2.0',
        'versionCode': 4,
        'minSdk': 30,
        'size': 1000,
        'notes': 'n',
        'publishedAt': '2026-12-05',
      },
      'latestCompatible': true,
      'downloadedBytes': 0,
      'lastCheckWallMs': 1764900000000,
      'errorCode': null,
      'sessionBusy': false,
      'stopUnconfirmed': false,
      'canRequestInstalls': true,
    });
    expect(parsed.phase, UpdatePhase.available);
    expect(parsed.latest!.versionCode, 4);
  });

  testWidgets(
    'enabling internet needs explicit consent with the exact wording',
    (WidgetTester tester) async {
      final (AppServices s, FakeUpdateBridge bridge, _) = await _setup(
        status: _configured(),
      );
      await _pump(tester, s, const ConnectivityScreen());
      expect(find.text('Offline'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text(connectivityConsentText), findsOneWidget);
      expect(find.text('Enable update access'), findsOneWidget);
      await tester.tap(find.text('Stay offline'));
      await tester.pumpAndSettle();
      expect(bridge.calls, isEmpty, reason: 'declining changes nothing');

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable update access'));
      await tester.pumpAndSettle();
      expect(bridge.calls.single.$1, 'setConnectivity');
      expect(bridge.calls.single.$2, <String, Object?>{'enabled': true});
      expect(find.text('Online for updates'), findsOneWidget);
    },
  );

  testWidgets(
    'the internet-permission limitation and GitHub visibility are disclosed',
    (WidgetTester tester) async {
      final (AppServices s, _, _) = await _setup(status: _configured());
      await _pump(tester, s, const ConnectivityScreen());
      await tester.scrollUntilVisible(find.text('What GitHub can see'), 200);
      expect(find.textContaining('IP address'), findsOneWidget);
      expect(find.textContaining("isn't anonymous"), findsOneWidget);
      expect(
        find.textContaining("doesn't let an app switch that permission off"),
        findsOneWidget,
      );
    },
  );

  testWidgets('checking while offline asks for consent first', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeUpdateBridge bridge, _) = await _setup(
      status: _configured(),
    );
    await _pump(tester, s, const UpdatesScreen());
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.text(connectivityConsentText), findsOneWidget);
    await tester.tap(find.text('Stay offline'));
    await tester.pumpAndSettle();
    expect(bridge.calls.where((c) => c.$1 == 'check'), isEmpty);
  });

  testWidgets('an unconfigured repository is reported honestly', (
    WidgetTester tester,
  ) async {
    final (AppServices s, _, _) = await _setup();
    await _pump(tester, s, const UpdatesScreen());
    expect(find.text('Updates are not set up'), findsOneWidget);
    expect(find.text('Check for updates'), findsNothing);
  });

  testWidgets('available update shows notes, size and compatibility', (
    WidgetTester tester,
  ) async {
    final (AppServices s, _, _) = await _setup(
      status: _configured(
        online: true,
        phase: UpdatePhase.available,
        latest: sampleRelease,
      ),
    );
    await _pump(tester, s, const UpdatesScreen());
    expect(find.text('Velvet 1.2.0'), findsOneWidget);
    expect(find.text('58.7 MB'), findsOneWidget);
    expect(find.textContaining('Android 11 or newer'), findsOneWidget);
    expect(find.text('Fixes and improvements.'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Return to offline mode'), 150);
    expect(find.text('Download update'), findsOneWidget);
    expect(find.text('Return to offline mode'), findsOneWidget);
  });

  testWidgets('downloads are disabled during an active session', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeUpdateBridge bridge, _) = await _setup(
      status: _configured(
        online: true,
        phase: UpdatePhase.available,
        latest: sampleRelease,
        sessionBusy: true,
      ),
    );
    await _pump(tester, s, const UpdatesScreen());
    expect(find.text('Session in progress'), findsOneWidget);
    await _tapText(tester, 'Download update');
    expect(bridge.calls.where((c) => c.$1 == 'download'), isEmpty);
  });

  testWidgets('an unconfirmed stop requires confirming the device is off', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeUpdateBridge bridge, _) = await _setup(
      status: _configured(
        online: true,
        phase: UpdatePhase.available,
        latest: sampleRelease,
        stopUnconfirmed: true,
      ),
    );
    await _pump(tester, s, const UpdatesScreen());
    await _tapText(tester, 'Download update');
    expect(find.text('Is your device switched off?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Cancel'),
      ),
    );
    await tester.pumpAndSettle();
    expect(bridge.calls.where((c) => c.$1 == 'download'), isEmpty);

    await _tapText(tester, 'Download update');
    await tester.tap(find.text("I've switched it off"));
    await tester.pumpAndSettle();
    expect(bridge.calls.last.$1, 'download');
    expect(bridge.calls.last.$2, <String, Object?>{'deviceOffConfirmed': true});
  });

  testWidgets('return to offline mode is always one tap away', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeUpdateBridge bridge, _) = await _setup(
      status: _configured(
        online: true,
        phase: UpdatePhase.available,
        latest: sampleRelease,
      ),
    );
    await _pump(tester, s, const UpdatesScreen());
    await tester.scrollUntilVisible(find.text('Return to offline mode'), 200);
    await tester.tap(find.text('Return to offline mode'));
    await tester.pumpAndSettle();
    expect(bridge.calls.last.$1, 'setConnectivity');
    expect(bridge.calls.last.$2, <String, Object?>{'enabled': false});
  });

  testWidgets('install permission is requested through Android settings', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeUpdateBridge bridge, _) = await _setup(
      status: _configured(
        phase: UpdatePhase.ready,
        latest: sampleRelease,
        canInstall: false,
      ),
    );
    await _pump(tester, s, const UpdatesScreen());
    expect(find.text('Install update'), findsNothing);
    await _tapText(tester, 'Allow installing updates');
    expect(bridge.calls.last.$1, 'openInstallPermissionSettings');
  });

  testWidgets('returning from Android settings refreshes the status', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeUpdateBridge bridge, _) = await _setup(
      status: _configured(
        phase: UpdatePhase.ready,
        latest: sampleRelease,
        canInstall: false,
      ),
    );
    await _pump(tester, s, const UpdatesScreen());
    expect(find.text('Install update'), findsNothing);
    // The person allows installs in Android's settings, then comes back.
    bridge.current = statusWith(bridge.current, canRequestInstalls: true);
    for (final AppLifecycleState state in <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Install update'), 150);
    expect(find.text('Install update'), findsOneWidget);
  });

  testWidgets('no session can start while an update is in progress', (
    WidgetTester tester,
  ) async {
    final (AppServices s, _, FakeCoreBridge core) = await _setup(
      status: _configured(phase: UpdatePhase.ready, latest: sampleRelease),
      core: const CoreState(
        session: SessionSnapshot.idle,
        device: readyDevice,
        phoneBatteryPercent: 80,
      ),
    );
    await s.sessions.attach();
    await _pump(
      tester,
      s,
      Builder(
        builder: (BuildContext context) => Scaffold(
          body: TextButton(
            onPressed: () => beginSession(context),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(core.starts, isEmpty);
    expect(
      find.text(refusalText(StartRefusal.updateInProgress)),
      findsOneWidget,
    );
  });

  test('updater calls never carry personal data', () async {
    final (AppServices s, FakeUpdateBridge bridge, _) = await _setup(
      status: _configured(),
    );
    s.profiles.create(name: 'Raven');
    await s.updates.enableConnectivity();
    await s.updates.check();
    await s.updates.download(deviceOffConfirmed: false);
    await s.updates.install();
    await s.updates.cancel();
    await s.updates.goOffline();
    const Set<String> allowedKeys = <String>{'enabled', 'deviceOffConfirmed'};
    for (final (String _, Map<String, Object?> args) in bridge.calls) {
      expect(allowedKeys.containsAll(args.keys), isTrue);
      expect(args.values.every((Object? v) => v is bool), isTrue);
    }
  });

  test('the updater cannot reach personal data or devices', () {
    final List<File> files = Directory('lib/updates')
        .listSync()
        .whereType<File>()
        .toList();
    expect(files, isNotEmpty);
    for (final File f in files) {
      final String src = f.readAsStringSync();
      for (final String banned in <String>[
        '/storage/',
        '/profiles/',
        '/learning/',
        '/bluetooth/',
        '/engine/',
        '/backup/',
        'core_bridge',
        'app_services',
      ]) {
        expect(
          src.contains(banned),
          isFalse,
          reason: '${f.path} imports $banned',
        );
      }
    }
  });

  test(
    'no Dart code opens network connections; only the native updater can',
    () {
      final Iterable<File> dart = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) => f.path.endsWith('.dart'));
      for (final File f in dart) {
        final String src = f.readAsStringSync();
        for (final String banned in <String>[
          'HttpClient',
          'package:http/',
          'Socket.connect',
          'WebSocket',
          'RawSocket',
        ]) {
          expect(
            src.contains(banned),
            isFalse,
            reason: '${f.path} uses $banned',
          );
        }
      }
      final String pubspec = File('pubspec.yaml').readAsStringSync();
      for (final String dep in <String>[
        '  http:',
        '  dio:',
        'firebase',
        'sentry',
        'analytics',
      ]) {
        expect(pubspec.contains(dep), isFalse, reason: 'pubspec has $dep');
      }
    },
  );
}
