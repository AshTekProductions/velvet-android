import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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

  // Discovery is single-flight: one permission / Bluetooth / scan sequence at a
  // time. Stopping discovery (leaving the screen) makes any sequence still
  // waiting on a system prompt finish without starting a scan.
  Future<void>? _discovery;
  int _discoveryRun = 0;
  int _discoveryLatest = 0;

  ScanUpdate get scan => _scan;
  DeviceIssue? get issue => _issue;
  RememberedDevice? get remembered => _remembered;

  /// Ask for what discovery needs, one step at a time, then scan.
  ///
  /// Repeated calls while a sequence is running (a second tap, a rebuild) join
  /// it, so the system prompts are shown at most once per interaction.
  Future<void> startDiscovery() {
    final Future<void>? running = _discovery;
    if (running != null && _discoveryRun == _discoveryLatest) return running;
    final int run = ++_discoveryLatest;
    _discoveryRun = run;
    final Future<void> next = (running ?? Future<void>.value()).then(
      (_) => _discover(run),
    );
    _discovery = next;
    unawaited(
      next.whenComplete(() {
        if (identical(_discovery, next)) _discovery = null;
      }),
    );
    return next;
  }

  bool _current(int run) => !_disposed && run == _discoveryLatest;

  Future<void> _discover(int run) async {
    _issue = null;
    try {
      if (!await _system.requestPermissions(PermissionGroup.scan)) {
        if (_current(run)) _setIssue(DeviceIssue.permissionDenied);
        return;
      }
      if (!_current(run)) return;
      // Native answers true only once Android reports Bluetooth fully on.
      if (!await _system.bluetoothEnabled() &&
          !await _system.requestEnableBluetooth()) {
        if (_current(run)) _setIssue(DeviceIssue.bluetoothOff);
        return;
      }
      if (!_current(run)) return;
      if (await _system.locationServicesRequired() &&
          !await _system.locationServicesEnabled()) {
        if (_current(run)) _setIssue(DeviceIssue.locationServicesOff);
        return;
      }
      if (!_current(run)) return;
      _scanSubscription ??= _core.scanUpdates.listen(
        _onScan,
        onError: (Object e) => logDiagnostic('device.scanStream', e),
      );
      final String? error = await _core.startScan();
      if (error != null && _current(run)) _setIssue(_issueFor(error));
    } on PlatformException catch (e) {
      // A platform call failed (for example a prompt already open). Report it
      // as a failed scan the person can retry; nothing was started.
      logDiagnostic('device.discovery', e);
      if (_current(run)) _setIssue(DeviceIssue.scanFailed);
    }
  }

  Future<void> stopDiscovery() async {
    _discoveryLatest++;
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
