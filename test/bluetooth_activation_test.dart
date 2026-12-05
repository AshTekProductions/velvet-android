import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/bluetooth/device_controller.dart';
import 'package:velvet/services/core_bridge.dart';
import 'package:velvet/services/system_bridge.dart';
import 'package:velvet/storage/settings_repository.dart';
import 'package:velvet/storage/velvet_database.dart';

import 'support/fakes.dart';

/// A system bridge whose Bluetooth prompt stays open until the test answers it,
/// like the real Android dialog.
class _PromptSystem extends FakeSystemBridge {
  _PromptSystem({required this.on});

  bool on;
  bool permissionsAnswer = true;
  Object? permissionError;
  int permissionRequests = 0;
  int enableRequests = 0;
  Completer<bool>? _prompt;

  bool get promptOpen => _prompt != null && !_prompt!.isCompleted;

  void answerPrompt(bool turnedOn) {
    on = turnedOn;
    _prompt!.complete(turnedOn);
  }

  @override
  Future<bool> requestPermissions(PermissionGroup group) async {
    permissionRequests++;
    final Object? error = permissionError;
    if (error != null) throw error;
    return permissionsAnswer;
  }

  @override
  Future<bool> bluetoothEnabled() async => on;

  @override
  Future<bool> requestEnableBluetooth() {
    enableRequests++;
    _prompt = Completer<bool>();
    return _prompt!.future;
  }
}

void main() {
  late FakeCoreBridge core;
  late _PromptSystem system;
  late DeviceController devices;
  late VelvetDatabase db;

  void build({required bool bluetoothOn}) {
    core = FakeCoreBridge();
    system = _PromptSystem(on: bluetoothOn);
    db = VelvetDatabase.inMemory();
    devices = DeviceController(
      core: core,
      system: system,
      repository: DeviceRepository(db),
    );
  }

  tearDown(() {
    devices.dispose();
    db.close();
  });

  int scans() => core.calls.where((String c) => c == 'startScan').length;

  test('Bluetooth already on: no prompt, one scan', () async {
    build(bluetoothOn: true);
    await devices.startDiscovery();
    expect(system.enableRequests, 0);
    expect(scans(), 1);
    expect(devices.issue, isNull);
  });

  test(
    'Bluetooth off and allowed: scanning starts only after it is on',
    () async {
      build(bluetoothOn: false);
      final Future<void> discovery = devices.startDiscovery();
      await pumpEventQueue();
      expect(system.promptOpen, isTrue);
      expect(scans(), 0, reason: 'no scan while the prompt is open');
      system.answerPrompt(true);
      await discovery;
      expect(scans(), 1);
      expect(devices.issue, isNull);
    },
  );

  test(
    'Bluetooth activation declined: no scan, a clear issue, no retry',
    () async {
      build(bluetoothOn: false);
      final Future<void> discovery = devices.startDiscovery();
      await pumpEventQueue();
      system.answerPrompt(false);
      await discovery;
      expect(scans(), 0);
      expect(devices.issue, DeviceIssue.bluetoothOff);
      await pumpEventQueue();
      expect(system.enableRequests, 1, reason: 'never re-prompts by itself');
    },
  );

  test('Bluetooth permissions denied: no prompt and no scan', () async {
    build(bluetoothOn: false);
    system.permissionsAnswer = false;
    await devices.startDiscovery();
    expect(system.enableRequests, 0);
    expect(scans(), 0);
    expect(devices.issue, DeviceIssue.permissionDenied);
  });

  test('repeated taps during the prompt ask once and scan once', () async {
    build(bluetoothOn: false);
    final Future<void> a = devices.startDiscovery();
    final Future<void> b = devices.startDiscovery();
    await pumpEventQueue();
    final Future<void> c = devices.startDiscovery();
    await pumpEventQueue();
    expect(system.permissionRequests, 1);
    expect(system.enableRequests, 1);
    system.answerPrompt(true);
    await Future.wait(<Future<void>>[a, b, c]);
    expect(scans(), 1, reason: 'never more than one scan');
  });

  test(
    'leaving the screen during the prompt never starts a scan later',
    () async {
      build(bluetoothOn: false);
      final Future<void> discovery = devices.startDiscovery();
      await pumpEventQueue();
      await devices.stopDiscovery();
      system.answerPrompt(true);
      await discovery;
      expect(scans(), 0);
    },
  );

  test(
    'reopening during an old prompt waits for it, then scans once',
    () async {
      build(bluetoothOn: false);
      final Future<void> first = devices.startDiscovery();
      await pumpEventQueue();
      await devices.stopDiscovery();
      final Future<void> second = devices.startDiscovery();
      await pumpEventQueue();
      expect(
        system.enableRequests,
        1,
        reason: 'no second prompt while one is open',
      );
      system.answerPrompt(true);
      await Future.wait(<Future<void>>[first, second]);
      expect(scans(), 1);
      expect(system.enableRequests, 1);
    },
  );

  test(
    'a failing platform call is reported, not thrown, and can be retried',
    () async {
      build(bluetoothOn: true);
      system.permissionError = PlatformException(code: 'BUSY');
      await devices.startDiscovery();
      expect(devices.issue, DeviceIssue.scanFailed);
      expect(scans(), 0);
      system.permissionError = null;
      await devices.startDiscovery();
      expect(devices.issue, isNull);
      expect(scans(), 1);
    },
  );

  test(
    'Bluetooth switched off during a scan is shown as Bluetooth off',
    () async {
      build(bluetoothOn: true);
      await devices.startDiscovery();
      core.emitScan(
        const ScanUpdate(
          status: ScanStatus.idle,
          devices: <DiscoveredDevice>[],
          error: 'BLUETOOTH_OFF',
        ),
      );
      await pumpEventQueue();
      expect(devices.issue, DeviceIssue.bluetoothOff);
      expect(devices.scan.status, ScanStatus.idle);
    },
  );

  test('app restarted with Bluetooth off: reconnect never prompts', () async {
    build(bluetoothOn: false);
    await devices.reconnectRemembered();
    expect(system.enableRequests, 0);
    expect(core.calls.where((String c) => c.startsWith('connect')), isEmpty);
  });
}
