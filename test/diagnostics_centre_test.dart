import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/ui/screens/diagnostics_centre.dart';
import 'package:velvet/ui/screens/diagnostics_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'responsive_layout_test.dart' show Device, devices;
import 'support/fakes.dart';

/// A snapshot shaped like the native one, with a session running on the
/// simulated device and Echo idle.
Map<String, Object?> snapshot() => <String, Object?>{
  'linkState': 'READY',
  'modelName': 'Simulated device',
  'modelCode': 'SIM2',
  'safetyValidated': false,
  'simulated': true,
  'channels': <Object?>[
    <String, Object?>{'label': 'Motor 1', 'kind': 'VIBRATE', 'maxStep': 20},
    <String, Object?>{'label': 'Motor 2', 'kind': 'VIBRATE', 'maxStep': 20},
  ],
  'sessionPhase': 'ACTIVE',
  'musicOnPhysicalDevices': false,
  'stopInProgress': false,
  'runtime': <String, Object?>{
    'source': 'PATTERN',
    'spec': <String, Object?>{
      'style': 'SLOW_BUILD',
      'waveform': 'FLUCTUATING',
      'flow': 'WAVE',
      'mode': 'ADAPTIVE',
      'targetLevel': 0.6,
      'variationSeed': 7,
    },
    'capPercent': 60,
    'channelPercents': <int>[30, 25],
    'pattern': <String, Object?>{
      'buildProgress': 0.25,
      'buildLevel': 0.7,
      'cycleIndex': 3,
      'cyclePhase': 0.4,
      'flowFactor': 0.9,
      'textureFactor': 1.1,
      'surge': false,
      'level': 0.62,
    },
    'music': <String, Object?>{'status': 'idle', 'loaded': false},
    'counts': <String, Object?>{
      'FRAME': <String, Object?>{
        'SENT': 40,
        'WRITTEN': 40,
        'ACKNOWLEDGED': 38,
        'NO_REPLY': 0,
      },
      'STOP': <String, Object?>{'SENT': 4, 'WRITTEN': 4, 'ACKNOWLEDGED': 4},
    },
    'commands': <Object?>[
      <String, Object?>{
        't': 9500,
        'stage': 'WRITTEN',
        'kind': 'FRAME',
        'text': '(simulated) motor 1 → 6',
      },
    ],
    'outputs': <Object?>[
      for (int i = 0; i < 40; i++)
        <String, Object?>{
          't': i * 250,
          'req': <int>[20 + i % 10, 15],
          'out': <int>[20 + i % 9, 15],
        },
    ],
    'stops': <Object?>[
      <String, Object?>{
        't': 9000,
        'text': 'Pineapples pressed (session ACTIVE)',
      },
    ],
    'transitions': <Object?>[
      <String, Object?>{'t': 100, 'text': 'Session started (pattern)'},
    ],
    'errors': <Object?>[],
    'now': 10000,
  },
  'extras': <Object?>[
    <String, Object?>{
      'section': 'echo',
      'playing': false,
      'route': 'wired-headphones',
      'masterDb': -20.0,
      'maxDb': -8.0,
      'appliedGain': 0.0,
    },
  ],
};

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
  test('the exported report has the evidence and no personal data', () {
    final Map<String, Object?> d = snapshot()
      ..['address'] = 'AA:BB:CC:DD:EE:FF';
    final String report = buildDiagnosticsReport(
      d,
      appVersion: '1.5.0',
      effectivePreferences: const <String, Object?>{'Mode': 'adaptive'},
      effectiveLimits: const <String, Object?>{'Intensity cap': '60%'},
      now: DateTime(2026, 12, 6),
    );
    expect(report, contains('pattern.cycleIndex: 3'));
    expect(report, contains('FRAME: SENT=40, WRITTEN=40, ACKNOWLEDGED=38'));
    expect(report, contains('Pineapples pressed'));
    expect(report, contains('music on physical devices: false'));
    expect(report, contains('route: wired-headphones'));
    expect(report, contains('Intensity cap: 60%'));
    expect(report, isNot(contains('AA:BB')));
    expect(
      report,
      isNot(contains('Simulated device')),
      reason: 'model names are left out; the code is enough',
    );
  });

  for (final Device d in devices) {
    testWidgets('${d.name}: the diagnostics centre lays out at text ×2', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = d.size;
      tester.view.devicePixelRatio = d.dpr;
      tester.view.padding = d.padding;
      tester.view.viewPadding = d.padding;
      addTearDown(tester.view.reset);
      final FakeCoreBridge core = FakeCoreBridge()
        ..diagnosticsReply = snapshot();
      final AppServices s = buildServices(core: core);
      await tester.pumpWidget(_app(s, const DiagnosticsScreen(), textScale: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -20000));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the simulated device can be connected from diagnostics', (
    WidgetTester tester,
  ) async {
    final FakeCoreBridge core = FakeCoreBridge()
      ..diagnosticsReply = (snapshot()
        ..['simulated'] = false
        ..['sessionPhase'] = 'IDLE');
    final AppServices s = buildServices(core: core);
    await tester.pumpWidget(_app(s, const DiagnosticsScreen()));
    await tester.pump(const Duration(milliseconds: 100));
    final Finder button = find.byKey(
      const ValueKey<String>('diagnostics-simulated'),
    );
    await tester.scrollUntilVisible(
      button,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    expect(core.calls, contains('connectSimulated'));
    await tester.pumpWidget(const SizedBox());
  });
}
