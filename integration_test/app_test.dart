// On-device integration test. Requires a connected Android phone or emulator:
//   flutter test integration_test -d <device-id>
// It uses the real native core and storage. It never connects to hardware.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:velvet/app/velvet_app.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/safety/safety_limits.dart';
import 'package:velvet/services/core_bridge.dart';
import 'package:velvet/services/system_bridge.dart';
import 'package:velvet/storage/database_key_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('cold start opens storage and never starts a session by itself', (
    WidgetTester tester,
  ) async {
    final MethodChannelCoreBridge core = MethodChannelCoreBridge();
    await tester.pumpWidget(
      VelvetApp(
        core: core,
        system: MethodChannelSystemBridge(),
        keyStore: SecureDatabaseKeyStore(),
      ),
    );
    await tester.pump(const Duration(seconds: 2));

    final CoreState state = await core.currentState();
    expect(state.session.isActive, isFalse);
    expect(
      state.phoneBatteryPercent,
      isNotNull,
      reason: 'battery must be readable for the 15% rule',
    );
    expect(find.textContaining('Velvet'), findsWidgets);
  });

  testWidgets('starting without a ready device is refused natively', (
    WidgetTester tester,
  ) async {
    final MethodChannelCoreBridge core = MethodChannelCoreBridge();
    final CoreState state = await core.currentState();
    if (state.device.isReady) {
      markTestSkipped('A device is connected; this test needs none.');
      return;
    }
    final StartOutcome outcome = await core.startSession(
      name: 'Integration #1',
      spec: const PatternSpec(
        style: IntensityStyle.slowBuild,
        waveform: Waveform.steady,
        flow: PatternFlow.wave,
        mode: SessionMode.adaptive,
        targetLevel: 0.3,
        variationSeed: 1,
      ),
      limits: SessionLimitsRequest.build(
        effective: SafetyLimits.defaults,
        usedToday: Duration.zero,
        checkInInterval: null,
      ),
    );
    expect(outcome, isA<StartRefused>());
    final StartRefusal reason = (outcome as StartRefused).reason;
    expect(
      reason == StartRefusal.deviceNotReady ||
          reason == StartRefusal.phoneBatteryLow,
      isTrue,
    );
    expect((await core.currentState()).session.isActive, isFalse);
  });
}
