import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../engine/core_state.dart';
import '../services/core_bridge.dart';
import '../services/system_bridge.dart';
import '../storage/settings_repository.dart';

/// Why discovery or connection could not proceed, in user terms.
enum DeviceIssue {
  permissionDenied,
  bluetoothOff,
  locationServicesOff,
  scanFailed,
  connectFailed,
  sessionActive,
}

/// Discovery, connection and remembered-device management.
///
/// Scanning is time-boxed natively and stopped as soon as a device is chosen
/// or the screen is left. Connecting never starts a session.
class DeviceController extends ChangeNotifier {
  DeviceController({
    required CoreBridge core,
    required SystemBridge system,
    required DeviceRepository repository,
  }) : _core = core,
       _system = system,
       _repository = repository,
       _remembered = repository.lastUsed();

  final CoreBridge _core;
  final SystemBridge _system;
  final DeviceRepository _repository;

  StreamSubscription<ScanUpdate>? _scanSubscription;
  ScanUpdate _scan = const ScanUpdate(
    status: ScanStatus.idle,
    devices: <DiscoveredDevice>[],
  );
  DeviceIssue? _issue;
  RememberedDevice? _remembered;
  bool _disposed = false;

  ScanUpdate get scan => _scan;
  DeviceIssue? get issue => _issue;
  RememberedDevice? get remembered => _remembered;

  Future<void> startDiscovery() async {
    _issue = null;
    if (!await _system.requestPermissions(PermissionGroup.scan)) {
      return _setIssue(DeviceIssue.permissionDenied);
    }
    if (!await _system.bluetoothEnabled() &&
        !await _system.requestEnableBluetooth()) {
      return _setIssue(DeviceIssue.bluetoothOff);
    }
    if (await _system.locationServicesRequired() &&
        !await _system.locationServicesEnabled()) {
      return _setIssue(DeviceIssue.locationServicesOff);
    }
    _scanSubscription ??= _core.scanUpdates.listen(
      _onScan,
      onError: (Object e) => logDiagnostic('device.scanStream', e),
    );
    final String? error = await _core.startScan();
    if (error != null) _setIssue(_issueFor(error));
  }

  Future<void> stopDiscovery() async {
    await _core.stopScan();
    await _scanSubscription?.cancel();
    _scanSubscription = null;
  }

  /// Connect to a device the user explicitly chose.
  Future<bool> connect(String address, String? name) async {
    _issue = null;
    if (!await _system.requestPermissions(PermissionGroup.connect)) {
      _setIssue(DeviceIssue.permissionDenied);
      return false;
    }
    final String? error = await _core.connect(address, name);
    if (error != null) {
      _setIssue(_issueFor(error));
      return false;
    }
    return true;
  }

  /// Called when native reports a device ready, to remember the association.
  void onDeviceState(DeviceState device) {
    final String? address = device.address;
    if (device.isReady && address != null) {
      final RememberedDevice d = RememberedDevice(
        address: address,
        advertisedName: device.advertisedName,
        modelName: device.modelName,
      );
      if (_remembered?.address != address ||
          _remembered?.modelName != device.modelName) {
        _repository.remember(d);
        _remembered = d;
        notifyListeners();
      }
    }
  }

  /// Optional reconnection to the remembered device. Never starts a session.
  Future<void> reconnectRemembered() async {
    final RememberedDevice? d = _remembered;
    if (d == null) return;
    if (!await _system.hasPermissions(PermissionGroup.connect)) return;
    if (!await _system.bluetoothEnabled()) return;
    await _core.connect(d.address, d.advertisedName);
  }

  Future<bool> disconnect() async {
    final String? error = await _core.disconnect();
    if (error != null) {
      _setIssue(_issueFor(error));
      return false;
    }
    return true;
  }

  Future<void> forget() async {
    final RememberedDevice? d = _remembered;
    if (d == null) return;
    if (!await disconnect()) return;
    _repository.forget(d.address);
    _remembered = null;
    notifyListeners();
  }

  void reload() {
    _remembered = _repository.lastUsed();
    notifyListeners();
  }

  void _onScan(ScanUpdate update) {
    if (_disposed) return;
    _scan = update;
    if (update.error != null) _issue = _issueFor(update.error!);
    notifyListeners();
  }

  void _setIssue(DeviceIssue issue) {
    _issue = issue;
    if (!_disposed) notifyListeners();
  }

  static DeviceIssue _issueFor(String code) => switch (code) {
    'PERMISSION_DENIED' => DeviceIssue.permissionDenied,
    'BLUETOOTH_OFF' => DeviceIssue.bluetoothOff,
    'LOCATION_SERVICES_OFF' => DeviceIssue.locationServicesOff,
    'SESSION_ACTIVE' => DeviceIssue.sessionActive,
    final String c when c.startsWith('SCAN_FAILED') => DeviceIssue.scanFailed,
    _ => DeviceIssue.connectFailed,
  };

  @override
  void dispose() {
    _disposed = true;
    unawaited(_scanSubscription?.cancel());
    super.dispose();
  }
}
