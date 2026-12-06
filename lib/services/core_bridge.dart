import 'dart:async';

import 'package:flutter/services.dart';

import '../bluetooth/device_catalogue.dart';
import '../core/json_read.dart';
import '../engine/core_state.dart';
import '../engine/pattern_spec.dart';
import '../safety/safety_limits.dart';

sealed class StartOutcome {
  const StartOutcome();
}

class StartAccepted extends StartOutcome {
  const StartAccepted(this.sessionId);
  final String sessionId;
}

class StartRefused extends StartOutcome {
  const StartRefused(this.reason);
  final StartRefusal reason;
}

/// A device advertising a known protocol. Not yet verified as supported.
class DiscoveredDevice {
  const DiscoveredDevice({
    required this.address,
    required this.name,
    required this.rssi,
  });

  final String address;
  final String? name;
  final int rssi;
}

enum ScanStatus { idle, scanning, failed }

class ScanUpdate {
  const ScanUpdate({required this.status, required this.devices, this.error});

  final ScanStatus status;
  final List<DiscoveredDevice> devices;
  final String? error;
}

/// Pending archive record handed over by the native core.
class OutboxRecord {
  const OutboxRecord({required this.id, required this.json});
  final String id;
  final String json;
}

/// Contract with the native session core. Session control, safety and
/// Bluetooth live natively; this is only a messenger.
abstract interface class CoreBridge {
  Stream<CoreState> get states;
  Stream<ScanUpdate> get scanUpdates;
  Future<CoreState> currentState();
  Future<StartOutcome> startSession({
    required String name,
    required PatternSpec spec,
    required SessionLimitsRequest limits,
    TransitionStyle transition = TransitionStyle.smooth,
  });
  Future<void> updateSpec(PatternSpec spec);
  Future<void> updateLimits(SessionLimitsRequest limits);

  /// Pineapples. Fire-and-forget; native handles it before any other work.
  Future<void> emergencyStop();
  Future<void> stopForProfileChange();
  Future<void> stopForWellbeing();
  Future<String?> startScan();
  Future<void> stopScan();
  Future<String?> connect(String address, String? name);

  /// Connects the developer simulation (never transmits anything).
  Future<String?> connectSimulated();
  Future<String?> disconnect();
  Future<({List<OutboxRecord> records, int unreadable})> drainOutbox();
  Future<void> acknowledgeOutbox(List<String> ids);
  Future<bool> consumeInterruptedFlag();

  /// Every Lovense model Velvet knows about, with its compatibility status.
  Future<List<CatalogueEntry>> deviceCatalogue();

  /// Developer diagnostics snapshot (local only, read on request).
  Future<Map<String, Object?>> diagnostics();

  /// Plain-text report of the latest connection attempt, or null if none.
  /// Kept in memory on this phone only; no address or serial number.
  Future<String?> connectionReport();

  /// Stops, releases the device and deletes native files. Returns the stop confirmation if a session was running.
  Future<StopConfirmation?> releaseForWipe();
  Future<StopConfirmation?> releaseForUninstall();
}

class MethodChannelCoreBridge implements CoreBridge {
  MethodChannelCoreBridge();

  static const MethodChannel _method = MethodChannel('app.velvet/core');
  static const EventChannel _state = EventChannel('app.velvet/state');
  static const EventChannel _scan = EventChannel('app.velvet/scan');

  late final Stream<CoreState> _states = _state.receiveBroadcastStream().map(
    CoreState.fromWire,
  );

  late final Stream<ScanUpdate> _scanUpdates = _scan
      .receiveBroadcastStream()
      .map(_parseScan);

  @override
  Stream<CoreState> get states => _states;

  @override
  Stream<ScanUpdate> get scanUpdates => _scanUpdates;

  @override
  Future<CoreState> currentState() async =>
      CoreState.fromWire(await _method.invokeMethod<Object?>('getState'));

  @override
  Future<StartOutcome> startSession({
    required String name,
    required PatternSpec spec,
    required SessionLimitsRequest limits,
    TransitionStyle transition = TransitionStyle.smooth,
  }) async {
    final JsonMap reply = asJsonMap(
      await _method.invokeMethod<Object?>('startSession', <String, Object?>{
        'name': name,
        'spec': spec.toWire(),
        'limits': limits.toWire(),
        'transition': enumToWire(transition),
      }),
      'startSession',
    );
    if (reply.readString('result') == 'STARTED') {
      return StartAccepted(reply.readString('sessionId'));
    }
    return StartRefused(
      enumFromWire(reply.readString('reason'), StartRefusal.values, 'reason'),
    );
  }

  @override
  Future<void> updateSpec(PatternSpec spec) => _method.invokeMethod<void>(
    'updateSpec',
    <String, Object?>{'spec': spec.toWire()},
  );

  @override
  Future<void> updateLimits(SessionLimitsRequest limits) =>
      _method.invokeMethod<void>('updateLimits', <String, Object?>{
        'limits': limits.toWire(),
      });

  @override
  Future<void> emergencyStop() {
    final int? touch = StopTiming.touchUptimeMs;
    StopTiming.touchUptimeMs = null;
    return _method.invokeMethod<void>('emergencyStop', <String, Object?>{
      'touchUptimeMs': touch,
    });
  }

  @override
  Future<void> stopForProfileChange() => _method.invokeMethod<void>(
    'stopForReason',
    <String, Object?>{'reason': 'PROFILE_CHANGE'},
  );

  @override
  Future<void> stopForWellbeing() => _method.invokeMethod<void>(
    'stopForReason',
    <String, Object?>{'reason': 'WELLBEING_STOP'},
  );

  @override
  Future<String?> startScan() => _method.invokeMethod<String>('startScan');

  @override
  Future<void> stopScan() => _method.invokeMethod<void>('stopScan');

  @override
  Future<String?> connect(String address, String? name) =>
      _method.invokeMethod<String>('connect', <String, Object?>{
        'address': address,
        'name': name,
      });

  @override
  Future<String?> connectSimulated() =>
      _method.invokeMethod<String>('connectSimulated');

  @override
  Future<String?> disconnect() => _method.invokeMethod<String>('disconnect');

  @override
  Future<({List<OutboxRecord> records, int unreadable})> drainOutbox() async {
    final JsonMap reply = asJsonMap(
      await _method.invokeMethod<Object?>('drainOutbox'),
      'drainOutbox',
    );
    final List<OutboxRecord> records = asJsonList(reply['records'], 'records')
        .map((Object? raw) {
          final JsonMap m = asJsonMap(raw, 'record');
          return OutboxRecord(
            id: m.readString('id', maxLength: 64),
            json: m.readString('json', maxLength: 256 * 1024),
          );
        })
        .toList(growable: false);
    return (records: records, unreadable: reply.readInt('unreadable', min: 0));
  }

  @override
  Future<void> acknowledgeOutbox(List<String> ids) =>
      _method.invokeMethod<void>('ackOutbox', <String, Object?>{'ids': ids});

  @override
  Future<bool> consumeInterruptedFlag() async =>
      await _method.invokeMethod<bool>('consumeInterrupted') ?? false;

  @override
  Future<List<CatalogueEntry>> deviceCatalogue() async => asJsonList(
    await _method.invokeMethod<Object?>('deviceCatalogue'),
    'deviceCatalogue',
  ).map(CatalogueEntry.fromWire).toList();

  @override
  Future<Map<String, Object?>> diagnostics() async => asJsonMap(
    await _method.invokeMethod<Object?>('diagnostics'),
    'diagnostics',
  );

  @override
  Future<String?> connectionReport() =>
      _method.invokeMethod<String>('connectionReport');

  @override
  Future<StopConfirmation?> releaseForWipe() async => optionalEnumFromWire(
    await _method.invokeMethod<String>('releaseForWipe'),
    StopConfirmation.values,
    'confirmation',
  );

  @override
  Future<StopConfirmation?> releaseForUninstall() async => optionalEnumFromWire(
    await _method.invokeMethod<String>('releaseForUninstall'),
    StopConfirmation.values,
    'confirmation',
  );

  static ScanUpdate _parseScan(Object? raw) {
    final JsonMap m = asJsonMap(raw, 'scan');
    return ScanUpdate(
      status: enumFromWire(m.readString('status'), ScanStatus.values, 'status'),
      error: m.readOptionalString('error', maxLength: 64),
      devices: asJsonList(m['devices'], 'devices')
          .map((Object? d) {
            final JsonMap dm = asJsonMap(d, 'device');
            return DiscoveredDevice(
              address: dm.readString('address', maxLength: 32),
              name: dm.readOptionalString('name', maxLength: 128),
              rssi: dm.readInt('rssi'),
            );
          })
          .toList(growable: false),
    );
  }
}

/// When Pineapples was touched, on Android's uptime clock (the clock touch
/// events are stamped with), for the stop-timing diagnostics. Taken once.
abstract final class StopTiming {
  static int? touchUptimeMs;
}
