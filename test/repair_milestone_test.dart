import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/ui/components/pineapples_button.dart';
import 'package:velvet/ui/components/status_summary.dart';
import 'package:velvet/ui/screens/stopped_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'support/fakes.dart';

Widget _app(AppServices s, Widget home) => AppScope(
  services: s,
  child: MaterialApp(
    theme: velvetTheme(highLegibility: false, reduceMotion: true),
    home: home,
  ),
);

void main() {
  group('wire formats', () {
    const PatternSpec spec = PatternSpec(
      style: IntensityStyle.medium,
      waveform: Waveform.steady,
      flow: PatternFlow.wave,
      mode: SessionMode.adaptive,
      targetLevel: 0.5,
      variationSeed: 3,
    );

    test('pattern source round-trips and defaults to the pattern', () {
      final PatternSpec music = spec.copyWith(source: PatternSource.music);
      expect(PatternSpec.fromWire(music.toWire()).source, PatternSource.music);
      final Map<String, Object?> old = spec.toWire()..remove('source');
      expect(PatternSpec.fromWire(old).source, PatternSource.pattern);
      expect(music == spec, isFalse);
    });

    test('standalone stop states parse, and unknown values are ignored', () {
      expect(StandaloneStop.fromWire('PENDING'), StandaloneStop.pending);
      expect(
        StandaloneStop.fromWire('ACKNOWLEDGED'),
        StandaloneStop.acknowledged,
      );
      expect(
        StandaloneStop.fromWire('COMMAND_SENT'),
        StandaloneStop.commandSent,
      );
      expect(
        StandaloneStop.fromWire('UNCONFIRMED'),
        StandaloneStop.unconfirmed,
      );
      expect(StandaloneStop.fromWire(null), isNull);
    });
  });

  group('honest stop wording', () {
    test('never claims the device is physically stopped', () {
      for (final StandaloneStop? s in <StandaloneStop?>[
        null,
        ...StandaloneStop.values,
      ]) {
        for (final bool simulated in <bool>[false, true]) {
          final String text = standaloneStopText(s, simulated);
          // Any mention of stopping must be an instruction to check, never a claim.
          final RegExp claim = RegExp(
            r'(?<!check )(?<!check it )(device|it|motors?) (is|has|have|are) (been )?stopped',
          );
          expect(claim.hasMatch(text.toLowerCase()), isFalse, reason: text);
          if (simulated) expect(text, startsWith('Simulated device'));
        }
      }
      expect(
        standaloneStopText(StandaloneStop.commandSent, false),
        contains('did not answer'),
      );
      expect(
        standaloneStopText(StandaloneStop.unconfirmed, false),
        contains('by hand'),
      );
      expect(
        standaloneStopText(StandaloneStop.acknowledged, false),
        contains('check'),
      );
    });
  });

  group('session controller', () {
    test('follow music asks the core for a music-sourced session', () async {
      final FakeCoreBridge core = FakeCoreBridge()..state = idleReadyState();
      final AppServices s = buildServices(core: core);
      await s.sessions.attach();
      await s.sessions.start(followMusic: true);
      expect(core.starts.single.spec.source, PatternSource.music);
      await s.sessions.start();
      expect(core.starts.last.spec.source, PatternSource.pattern);
    });

    test('restrictions are explained before a session is tried', () async {
      final FakeCoreBridge core = FakeCoreBridge()
        ..state = idleReadyState(phoneBattery: 12);
      final AppServices s = buildServices(core: core);
      await s.sessions.attach();
      expect(s.sessions.restriction, contains('12%'));
    });
  });

  group('screens', () {
    testWidgets(
      'after a session, Pineapples is still there and one press sends a stop',
      (WidgetTester tester) async {
        final FakeCoreBridge core = FakeCoreBridge()..state = endedState();
        final AppServices s = buildServices(core: core);
        await s.sessions.attach();
        await tester.pumpWidget(_app(s, const StoppedScreen()));
        await tester.pumpAndSettle();
        expect(find.byType(PineapplesButton), findsOneWidget);
        await tester.tap(find.byType(PineapplesButton));
        expect(
          core.calls.where((String c) => c == 'emergencyStop'),
          hasLength(1),
        );
      },
    );

    testWidgets('the status summary labels a simulated device clearly', (
      WidgetTester tester,
    ) async {
      final FakeCoreBridge core = FakeCoreBridge()
        ..state = CoreState(
          session: SessionSnapshot.idle,
          device: const DeviceState(
            linkState: DeviceLinkState.ready,
            address: 'SIMULATED',
            modelName: 'Simulated device',
            simulated: true,
          ),
          phoneBatteryPercent: 80,
        );
      final AppServices s = buildServices(core: core);
      await s.sessions.attach();
      await tester.pumpWidget(
        _app(s, Scaffold(body: StatusSummary(services: s))),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('nothing physical is connected'),
        findsOneWidget,
      );
      expect(find.textContaining('Voice (Echo): off'), findsOneWidget);
      expect(find.textContaining('Profile:'), findsOneWidget);
    });

    testWidgets(
      'a real device is never described as validated without evidence',
      (WidgetTester tester) async {
        final FakeCoreBridge core = FakeCoreBridge()..state = idleReadyState();
        final AppServices s = buildServices(core: core);
        await s.sessions.attach();
        await tester.pumpWidget(
          _app(s, Scaffold(body: StatusSummary(services: s))),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('not yet physically validated'),
          findsOneWidget,
        );
      },
    );
  });
}
