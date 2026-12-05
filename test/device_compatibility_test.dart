import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:velvet/app/app_scope.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/bluetooth/device_catalogue.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/services/core_bridge.dart';
import 'package:velvet/ui/screens/pairing_screen.dart';
import 'package:velvet/ui/screens/supported_devices_screen.dart';
import 'package:velvet/ui/theme/velvet_theme.dart';

import 'support/fakes.dart';

const String _edgeAddress = 'AA:BB:CC:DD:EE:01';

Future<(AppServices, FakeCoreBridge)> _setup() async {
  final FakeCoreBridge core = FakeCoreBridge();
  final AppServices s = buildServices(core: core);
  await s.sessions.attach();
  return (s, core);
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
  await tester.pump(const Duration(milliseconds: 100));
}

/// Pairing with one discovered device, then the native core reporting [state].
Future<void> _pairingWith(
  WidgetTester tester,
  AppServices s,
  FakeCoreBridge core,
  DeviceState state, {
  bool inScanList = true,
}) async {
  await _pump(tester, s, const PairingScreen());
  await tester.pump(const Duration(milliseconds: 100));
  core.emitScan(
    ScanUpdate(
      status: ScanStatus.scanning,
      devices: <DiscoveredDevice>[
        if (inScanList)
          const DiscoveredDevice(
            address: _edgeAddress,
            name: 'LVS-Edge',
            rssi: -55,
          ),
        const DiscoveredDevice(
          address: 'AA:BB:CC:DD:EE:02',
          name: 'LVS-Lush',
          rssi: -70,
        ),
      ],
    ),
  );
  core.emit(
    CoreState(
      session: SessionSnapshot.idle,
      device: state,
      phoneBatteryPercent: 80,
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
}

String _problemText(WidgetTester tester, String address) => tester
    .widget<Text>(find.byKey(ValueKey<String>('device-problem-$address')))
    .data!;

void main() {
  test('catalogue parsing is strict and capabilities default to one motor', () {
    expect(
      () => CatalogueEntry.fromWire(<String, Object?>{
        'name': 'X',
        'status': 'VALIDATED_PROBABLY',
        'vibrationMotors': 1,
        'notes': '',
      }),
      throwsFormatException,
    );
    final CatalogueEntry e = CatalogueEntry.fromWire(<String, Object?>{
      'identifier': 'P',
      'name': 'Lovense Edge',
      'alsoCovers': <Object?>['Edge 2'],
      'status': 'PROTOCOL_IMPLEMENTED',
      'vibrationMotors': 2,
      'minFirmware': null,
      'notes': 'Two motors.',
    });
    expect(e.fullName, 'Lovense Edge (also Edge 2)');
    expect(e.status.controllable, isTrue);
    expect(CompatibilityStatus.underInvestigation.controllable, isFalse);
    expect(
      DeviceCapabilities.fromWire(<String, Object?>{
        'maxIntensityStep': 20,
        'reportsBattery': true,
        'acknowledgesCommands': true,
        'verifiedDeviceSideTimeout': false,
        'safetyValidated': false,
      }).vibrationMotors,
      1,
    );
  });

  testWidgets(
    'supported devices page shows honest statuses from the registry',
    (WidgetTester tester) async {
      final (AppServices s, _) = await _setup();
      await _pump(tester, s, const SupportedDevicesScreen());
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('No model is hardware-validated yet'), findsOneWidget);
      expect(find.text('Hardware validated'), findsNothing);
      expect(
        find.text('Protocol implemented — physical testing outstanding'),
        findsWidgets,
      );
      await tester.scrollUntilVisible(
        find.text('Lovense Edge (also Edge 2)'),
        200,
      );
      expect(find.text('Lovense Edge (also Edge 2)'), findsOneWidget);
      expect(
        find.textContaining('2 vibration motors, driven together'),
        findsWidgets,
      );
      await tester.scrollUntilVisible(find.text('Lovense Glint'), 200);
      expect(find.text('Under investigation'), findsWidgets);
      expect(find.textContaining('Identifier not yet known'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Lovense Solace'), 200);
      expect(find.text('Unsupported'), findsWidgets);
    },
  );

  testWidgets(
    'an unknown model is explained on its own row, not as a general error',
    (WidgetTester tester) async {
      final (AppServices s, FakeCoreBridge core) = await _setup();
      await _pairingWith(
        tester,
        s,
        core,
        const DeviceState(
          linkState: DeviceLinkState.unsupported,
          address: _edgeAddress,
          advertisedName: 'LVS-Edge',
          modelCode: 'QQ',
          error: 'MODEL_UNKNOWN',
        ),
      );
      final String text = _problemText(tester, _edgeAddress);
      expect(text, contains('reports “QQ”'));
      expect(text, contains('No commands were sent'));
      // Nothing attached to the other device, and no general banner.
      expect(
        find.byKey(const ValueKey<String>('device-problem-AA:BB:CC:DD:EE:02')),
        findsNothing,
      );
      expect(find.textContaining("can't be used"), findsNothing);
      // The problem sits directly under the refused device's row.
      final Rect row = tester.getRect(find.text('LVS-Edge'));
      final Rect msg = tester.getRect(
        find.byKey(const ValueKey<String>('device-problem-$_edgeAddress')),
      );
      expect(msg.top, greaterThan(row.top));
      expect(msg.top - row.bottom, lessThan(60));
    },
  );

  testWidgets('a known but unsupported model names itself and its status', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeCoreBridge core) = await _setup();
    await _pairingWith(
      tester,
      s,
      core,
      const DeviceState(
        linkState: DeviceLinkState.unsupported,
        address: _edgeAddress,
        advertisedName: 'LVS-Solace',
        modelCode: 'H',
        modelName: 'Lovense Solace',
        error: 'MODEL_NOT_SUPPORTED',
      ),
    );
    final String text = _problemText(tester, _edgeAddress);
    expect(text, startsWith('Lovense Solace: Unsupported.'));
    expect(text, contains('outside Velvet'));
    expect(text, contains('No commands were sent'));
  });

  testWidgets('old Flexer firmware is explained, not silently refused', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeCoreBridge core) = await _setup();
    await _pairingWith(
      tester,
      s,
      core,
      const DeviceState(
        linkState: DeviceLinkState.unsupported,
        address: _edgeAddress,
        advertisedName: 'LVS-Flexer',
        modelCode: 'EI',
        modelName: 'Lovense Flexer',
        error: 'MODEL_FIRMWARE_UNSUPPORTED',
      ),
    );
    expect(
      _problemText(tester, _edgeAddress),
      'Lovense Flexer needs firmware 3 or later for Velvet. No commands were sent to it.',
    );
  });

  testWidgets('identification failure is honest and device-specific', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeCoreBridge core) = await _setup();
    await _pairingWith(
      tester,
      s,
      core,
      const DeviceState(
        linkState: DeviceLinkState.unsupported,
        address: _edgeAddress,
        advertisedName: 'LVS-Edge',
        error: 'IDENTIFY_FAILED',
      ),
    );
    final String text = _problemText(tester, _edgeAddress);
    expect(text, contains("couldn't confirm which model"));
    expect(text, contains('No commands were sent'));
  });

  testWidgets('if the refused device left the list, the panel still names it', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeCoreBridge core) = await _setup();
    await _pairingWith(
      tester,
      s,
      core,
      const DeviceState(
        linkState: DeviceLinkState.unsupported,
        address: _edgeAddress,
        advertisedName: 'LVS-Edge',
        modelCode: 'QQ',
        error: 'MODEL_UNKNOWN',
      ),
      inScanList: false,
    );
    expect(find.text("LVS-Edge can't be used"), findsOneWidget);
  });

  testWidgets('a connected two-motor Edge is shown as connected', (
    WidgetTester tester,
  ) async {
    final (AppServices s, FakeCoreBridge core) = await _setup();
    await _pairingWith(
      tester,
      s,
      core,
      const DeviceState(
        linkState: DeviceLinkState.ready,
        address: _edgeAddress,
        advertisedName: 'LVS-Edge',
        modelCode: 'P',
        modelName: 'Lovense Edge',
        batteryPercent: 70,
        capabilities: DeviceCapabilities(
          maxIntensityStep: 20,
          reportsBattery: true,
          acknowledgesCommands: true,
          verifiedDeviceSideTimeout: false,
          safetyValidated: false,
          vibrationMotors: 2,
        ),
      ),
    );
    expect(find.text('Lovense Edge is connected'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('device-problem-$_edgeAddress')),
      findsNothing,
    );
  });
}
