import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/storage/session_repository.dart';
import 'package:velvet/ui/components/pineapples_button.dart';
import 'package:velvet/ui/screens/active_session_screen.dart';
import 'package:velvet/ui/screens/preferences_screen.dart';
import 'package:velvet/ui/screens/session_details_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'multi_actuator_test.dart' show edgeDevice;
import 'responsive_layout_test.dart' show Device, devices;
import 'support/fakes.dart';

/// Multi-motor screens on every portrait and landscape configuration that
/// the single-motor layout tests use.

CoreState _activeEdge() => CoreState(
  session: SessionSnapshot(
    phase: SessionPhase.active,
    sessionId: 's-1',
    sessionName: 'Edge #1',
    startedAt: DateTime(2026, 12, 5, 20),
    elapsed: const Duration(minutes: 5),
    effectiveLimit: const Duration(minutes: 30),
    spec: const PatternSpec(
      style: IntensityStyle.medium,
      waveform: Waveform.fluctuating,
      flow: PatternFlow.wave,
      mode: SessionMode.adaptive,
      targetLevel: 0.6,
      variationSeed: 1,
    ),
    currentPercent: 40,
    capPercent: 60,
    breakReminderCount: 0,
    channelPercents: const <int>[40, 25],
  ),
  device: edgeDevice,
  phoneBatteryPercent: 50,
);

SessionEntry _dualEntry(int? profileId) => SessionEntry(
  id: 'dual',
  name: 'Edge #1',
  profileId: profileId,
  startedAt: DateTime(2026, 12, 5, 20),
  duration: const Duration(minutes: 4),
  durationApproximate: false,
  stopReason: StopReason.emergencyStop,
  stopConfirmation: StopConfirmation.acknowledged,
  deviceModel: 'Lovense Edge',
  peakPercent: 60,
  averagePercent: 35,
  samples: Uint8List.fromList(List<int>.generate(240, (int i) => i % 60)),
  sampleInterval: const Duration(seconds: 1),
  favourite: false,
  channels: <ChannelTrace>[
    ChannelTrace(
      label: 'Motor 1',
      peakPercent: 60,
      averagePercent: 32,
      samples: Uint8List.fromList(List<int>.generate(240, (int i) => i % 60)),
    ),
    ChannelTrace(
      label: 'Motor 2',
      peakPercent: 30,
      averagePercent: 15,
      samples: Uint8List.fromList(List<int>.generate(240, (int i) => i % 30)),
    ),
  ],
);

void _apply(WidgetTester tester, Device d) {
  tester.view.physicalSize = d.size;
  tester.view.devicePixelRatio = d.dpr;
  tester.view.padding = d.padding;
  tester.view.viewPadding = d.padding;
}

Rect _safe(Device d) {
  final Size l = d.logical;
  return Rect.fromLTRB(
    d.padding.left / d.dpr,
    d.padding.top / d.dpr,
    l.width - d.padding.right / d.dpr,
    l.height - d.padding.bottom / d.dpr,
  );
}

Future<AppServices> _services(CoreState state) async {
  final FakeCoreBridge core = FakeCoreBridge()..state = state;
  final AppServices s = buildServices(core: core);
  await s.sessions.attach();
  return s;
}

Widget _app(AppServices s, Widget home) => AppScope(
  services: s,
  child: MaterialApp(
    theme: velvetTheme(highLegibility: false, reduceMotion: true),
    home: home,
  ),
);

void main() {
  for (final Device d in devices) {
    group(d.name, () {
      testWidgets(
        'dual-motor active session: per-motor readout and Pineapples',
        (WidgetTester tester) async {
          _apply(tester, d);
          addTearDown(tester.view.reset);
          final AppServices s = await _services(_activeEdge());
          await tester.pumpWidget(_app(s, const ActiveSessionScreen()));
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
          final Rect p = tester.getRect(
            find.byType(PineapplesButton).hitTestable(),
          );
          final Rect safe = _safe(d);
          expect(
            safe.inflate(0.5).contains(p.topLeft) &&
                safe.inflate(0.5).contains(p.bottomRight),
            isTrue,
            reason: 'Pineapples $p inside $safe',
          );
          expect(p.height, greaterThanOrEqualTo(72));
          expect(find.text('Motor 1 40% · Motor 2 25%'), findsOneWidget);
        },
      );

      testWidgets('dual-motor preferences: Motors section fits', (
        WidgetTester tester,
      ) async {
        _apply(tester, d);
        addTearDown(tester.view.reset);
        final AppServices s = await _services(
          const CoreState(
            session: SessionSnapshot.idle,
            device: edgeDevice,
            phoneBatteryPercent: 80,
          ),
        );
        await tester.pumpWidget(_app(s, const PreferencesScreen()));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.textContaining('Motors ·'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Motors ·'), findsOneWidget);
      });

      testWidgets('dual-motor session details: one graph per motor', (
        WidgetTester tester,
      ) async {
        _apply(tester, d);
        addTearDown(tester.view.reset);
        final AppServices s = await _services(
          const CoreState(
            session: SessionSnapshot.idle,
            device: edgeDevice,
            phoneBatteryPercent: 80,
          ),
        );
        s.sessionRepository.insert(_dualEntry(s.profiles.active.id));
        await tester.pumpWidget(
          _app(s, const SessionDetailsScreen(sessionId: 'dual')),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.text('Strongest motor at each moment'), findsOneWidget);
        expect(find.text('Motor 1 · peak 60% · average 32%'), findsOneWidget);
        expect(find.text('Motor 2 · peak 30% · average 15%'), findsOneWidget);
      });
    });
  }
}
