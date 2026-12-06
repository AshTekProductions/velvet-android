import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:velvet/app/app_services.dart';
import 'package:velvet/bluetooth/device_catalogue.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/safety/safety_limits.dart';
import 'package:velvet/services/core_bridge.dart';
import 'package:velvet/services/system_bridge.dart';
import 'package:velvet/storage/database_key_store.dart';
import 'package:velvet/storage/velvet_database.dart';
import 'package:velvet/updates/update_bridge.dart';

export 'fake_echo.dart';
import 'fake_echo.dart';
import 'fake_resonance.dart';

export 'fake_resonance.dart';

/// Test-only stand-in for the native core. It records requests and lets
/// tests push states; it never pretends a real device exists.
class FakeCoreBridge implements CoreBridge {
  final StreamController<CoreState> _states =
      StreamController<CoreState>.broadcast();
  final StreamController<ScanUpdate> _scan =
      StreamController<ScanUpdate>.broadcast();

  CoreState state = CoreState.initial;
  final List<String> calls = <String>[];
  final List<({String name, PatternSpec spec, SessionLimitsRequest limits})>
  starts = <({String name, PatternSpec spec, SessionLimitsRequest limits})>[];
  final List<PatternSpec> specUpdates = <PatternSpec>[];
  final List<SessionLimitsRequest> limitUpdates = <SessionLimitsRequest>[];
  final List<OutboxRecord> outbox = <OutboxRecord>[];
  final List<String> acknowledged = <String>[];
  StartOutcome nextStart = const StartAccepted('s-1');
  TransitionStyle? lastTransition;
  Map<String, Object?> diagnosticsReply = <String, Object?>{
    'linkState': 'DISCONNECTED',
    'sessionPhase': 'IDLE',
    'updateInProgress': false,
    'manualSwitchOffPending': false,
    'lowBatteryCutoffPercent': 15,
    'absoluteMaxSessionMs': 3600000,
  };
  int diagnosticsCalls = 0;
  String? connectionReportReply;
  StopConfirmation? releaseResult;
  bool interrupted = false;

  void emit(CoreState next) {
    state = next;
    _states.add(next);
  }

  @override
  Stream<CoreState> get states => _states.stream;

  @override
  Stream<ScanUpdate> get scanUpdates => _scan.stream;

  /// When set, [currentState] throws it (simulates a channel failure).
  Object? currentStateError;

  @override
  Future<CoreState> currentState() async {
    final Object? error = currentStateError;
    if (error != null) throw error;
    return state;
  }

  @override
  Future<StartOutcome> startSession({
    required String name,
    required PatternSpec spec,
    required SessionLimitsRequest limits,
    TransitionStyle transition = TransitionStyle.smooth,
  }) async {
    calls.add('start');
    lastTransition = transition;
    starts.add((name: name, spec: spec, limits: limits));
    return nextStart;
  }

  @override
  Future<void> updateSpec(PatternSpec spec) async => specUpdates.add(spec);

  @override
  Future<void> updateLimits(SessionLimitsRequest limits) async =>
      limitUpdates.add(limits);

  @override
  Future<void> emergencyStop() async => calls.add('emergencyStop');

  @override
  Future<void> stopForProfileChange() async =>
      calls.add('stopForProfileChange');

  @override
  Future<void> stopForWellbeing() async => calls.add('stopForWellbeing');

  void emitScan(ScanUpdate update) => _scan.add(update);

  @override
  Future<String?> startScan() async {
    calls.add('startScan');
    return null;
  }

  @override
  Future<void> stopScan() async => calls.add('stopScan');

  @override
  Future<String?> connect(String address, String? name) async {
    calls.add('connect');
    return null;
  }

  @override
  Future<String?> connectSimulated() async {
    calls.add('connectSimulated');
    return null;
  }

  @override
  Future<String?> disconnect() async {
    calls.add('disconnect');
    return null;
  }

  @override
  Future<({List<OutboxRecord> records, int unreadable})> drainOutbox() async =>
      (records: List<OutboxRecord>.of(outbox), unreadable: 0);

  @override
  Future<void> acknowledgeOutbox(List<String> ids) async {
    acknowledged.addAll(ids);
    outbox.removeWhere((OutboxRecord r) => ids.contains(r.id));
  }

  List<CatalogueEntry> catalogue = sampleCatalogue;

  @override
  Future<List<CatalogueEntry>> deviceCatalogue() async => catalogue;

  @override
  Future<String?> connectionReport() async => connectionReportReply;

  @override
  Future<Map<String, Object?>> diagnostics() async {
    diagnosticsCalls++;
    return diagnosticsReply;
  }

  @override
  Future<bool> consumeInterruptedFlag() async {
    final bool v = interrupted;
    interrupted = false;
    return v;
  }

  @override
  Future<StopConfirmation?> releaseForWipe() async {
    calls.add('releaseForWipe');
    return releaseResult;
  }

  @override
  Future<StopConfirmation?> releaseForUninstall() async {
    calls.add('releaseForUninstall');
    return releaseResult;
  }

  Future<void> close() async {
    await _states.close();
    await _scan.close();
  }
}

class FakeSystemBridge implements SystemBridge {
  FakeSystemBridge({this.dataDirectory = '.'});

  final String dataDirectory;
  bool permissionsGranted = true;
  bool bluetoothOn = true;
  Uint8List? savedDocument;
  Uint8List? documentToOpen;
  final List<String> calls = <String>[];

  @override
  Future<bool> hasPermissions(PermissionGroup group) async =>
      permissionsGranted;

  @override
  Future<bool> requestPermissions(PermissionGroup group) async =>
      permissionsGranted;

  @override
  Future<bool> bluetoothEnabled() async => bluetoothOn;

  @override
  Future<bool> requestEnableBluetooth() async => bluetoothOn;

  @override
  Future<bool> locationServicesRequired() async => false;

  @override
  Future<bool> locationServicesEnabled() async => true;

  @override
  Future<void> openLocationSettings() async {}

  @override
  Future<void> openAppSettings() async {}

  @override
  Future<void> setSecureWindow(bool enabled) async =>
      calls.add('secure:$enabled');

  @override
  Future<void> setRecentsHidden(bool enabled) async =>
      calls.add('recents:$enabled');

  @override
  Future<bool> saveDocument(String fileName, Uint8List bytes) async {
    savedDocument = bytes;
    return true;
  }

  @override
  Future<Uint8List?> openDocument() async => documentToOpen;

  /// Test-only reversible envelope ("password:" + base64). Real encryption is
  /// native (JCA AES-GCM) and covered by the Kotlin BackupCryptoTest.
  @override
  Future<Uint8List> encryptBackup(Uint8List plain, String password) async =>
      utf8.encode('$password:${base64.encode(plain)}');

  @override
  Future<Uint8List> decryptBackup(Uint8List blob, String password) async {
    final String text = utf8.decode(blob);
    if (!text.startsWith('$password:')) {
      throw const BackupCryptoException(
        BackupCryptoFailure.wrongPasswordOrCorrupt,
      );
    }
    return base64.decode(text.substring(password.length + 1));
  }

  @override
  Future<void> openUninstall() async => calls.add('openUninstall');

  @override
  Future<AppInfo> appInfo() async => AppInfo(
    versionName: '1.0.0',
    versionCode: 1,
    sdkInt: 34,
    dataDirectory: dataDirectory,
  );
}

class FakeKeyStore implements DatabaseKeyStore {
  String? key;
  bool deleted = false;

  @override
  Future<String> createKey() async => key = 'ab' * 32;

  @override
  Future<void> deleteKey() async {
    key = null;
    deleted = true;
  }

  @override
  Future<String?> readKey() async => key;
}

/// Builds services over an in-memory database.
AppServices buildServices({
  FakeCoreBridge? core,
  FakeSystemBridge? system,
  VelvetDatabase? database,
  FakeUpdateBridge? updates,
  FakeResonanceBridge? resonance,
  FakeEchoBridge? echo,
}) => AppServices.compose(
  echoBridge: echo ?? FakeEchoBridge(),
  updateBridge: updates ?? FakeUpdateBridge(),
  resonanceBridge: resonance ?? FakeResonanceBridge(),
  core: core ?? FakeCoreBridge(),
  system: system ?? FakeSystemBridge(),
  database: database ?? VelvetDatabase.inMemory(),
  keyStore: FakeKeyStore(),
  databasePath: ':memory:',
  appInfo: const AppInfo(
    versionName: '1.0.0',
    versionCode: 1,
    sdkInt: 34,
    dataDirectory: '.',
  ),
);

const DeviceState readyDevice = DeviceState(
  linkState: DeviceLinkState.ready,
  address: '00:11:22:33:44:55',
  modelName: 'Lovense Lush',
  batteryPercent: 80,
  capabilities: DeviceCapabilities(
    maxIntensityStep: 20,
    reportsBattery: true,
    acknowledgesCommands: true,
    verifiedDeviceSideTimeout: false,
    safetyValidated: false,
  ),
);

CoreState activeState({
  String id = 's-1',
  int breakReminderCount = 0,
  int phoneBattery = 80,
  Duration elapsed = const Duration(minutes: 5),
}) => CoreState(
  session: SessionSnapshot(
    phase: SessionPhase.active,
    sessionId: id,
    sessionName: 'Slow Burn #1',
    startedAt: DateTime(2026, 11, 28, 12),
    elapsed: elapsed,
    effectiveLimit: const Duration(minutes: 30),
    spec: const PatternSpec(
      style: IntensityStyle.slowBuild,
      waveform: Waveform.fluctuating,
      flow: PatternFlow.wave,
      mode: SessionMode.adaptive,
      targetLevel: 0.6,
      variationSeed: 1,
    ),
    currentPercent: 32,
    capPercent: 60,
    breakReminderCount: breakReminderCount,
  ),
  device: readyDevice,
  phoneBatteryPercent: phoneBattery,
);

CoreState endedState({
  String id = 's-1',
  StopReason reason = StopReason.emergencyStop,
  StopConfirmation confirmation = StopConfirmation.acknowledged,
}) => CoreState(
  session: SessionSnapshot(
    phase: confirmation == StopConfirmation.unconfirmed
        ? SessionPhase.stopUnconfirmed
        : SessionPhase.stopped,
    sessionId: id,
    sessionName: 'Slow Burn #1',
    elapsed: const Duration(minutes: 5),
    effectiveLimit: const Duration(minutes: 30),
    currentPercent: 0,
    capPercent: 60,
    breakReminderCount: 0,
    stopReason: reason,
    stopConfirmation: confirmation,
  ),
  device: readyDevice,
  phoneBatteryPercent: 80,
);

/// A native-format outbox record.
String outboxJson({
  String id = 's-1',
  String reason = 'EMERGENCY_STOP',
  int durationMs = 300000,
  int startedAt = 1764331200000,
  List<int> samples = const <int>[10, 20, 30],
}) => jsonEncode(<String, Object?>{
  'schema': 1,
  'sessionId': id,
  'sessionName': 'Slow Burn #1',
  'startedAtWallMs': startedAt,
  'durationMs': durationMs,
  'durationApproximate': false,
  'stopReason': reason,
  'stopConfirmation': 'ACKNOWLEDGED',
  'spec': const PatternSpec(
    style: IntensityStyle.slowBuild,
    waveform: Waveform.fluctuating,
    flow: PatternFlow.wave,
    mode: SessionMode.adaptive,
    targetLevel: 0.6,
    variationSeed: 1,
  ).toWire(),
  'deviceModel': 'Lovense Lush',
  'peakPercent': 30,
  'averagePercent': 20,
  'samples': samples,
  'sampleIntervalMs': 1000,
});

/// Test stand-in for the native updater. Records every call and its arguments
/// so tests can prove nothing personal is ever passed to the updater.
class FakeUpdateBridge implements UpdateBridge {
  final StreamController<UpdateStatus> _statuses =
      StreamController<UpdateStatus>.broadcast();
  final List<(String, Map<String, Object?>)> calls =
      <(String, Map<String, Object?>)>[];

  UpdateStatus current = UpdateStatus.initial;
  String? nextRefusal;

  void emit(UpdateStatus next) {
    current = next;
    _statuses.add(next);
  }

  @override
  Stream<UpdateStatus> get statuses => _statuses.stream;

  @override
  Future<UpdateStatus> status() async => current;

  @override
  Future<void> setConnectivity({required bool enabled}) async {
    calls.add(('setConnectivity', <String, Object?>{'enabled': enabled}));
    current = statusWith(current, online: enabled);
  }

  @override
  Future<String?> check() async {
    calls.add(('check', const <String, Object?>{}));
    return nextRefusal;
  }

  @override
  Future<String?> download({required bool deviceOffConfirmed}) async {
    calls.add((
      'download',
      <String, Object?>{'deviceOffConfirmed': deviceOffConfirmed},
    ));
    return nextRefusal;
  }

  @override
  Future<String?> install() async {
    calls.add(('install', const <String, Object?>{}));
    return nextRefusal;
  }

  @override
  Future<void> cancel() async {
    calls.add(('cancel', const <String, Object?>{}));
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    calls.add(('openInstallPermissionSettings', const <String, Object?>{}));
  }
}

UpdateStatus statusWith(
  UpdateStatus s, {
  bool? online,
  bool? configured,
  UpdatePhase? phase,
  ReleaseInfo? latest,
  bool? latestCompatible,
  int? downloadedBytes,
  String? errorCode,
  bool? sessionBusy,
  bool? stopUnconfirmed,
  bool? canRequestInstalls,
}) => UpdateStatus(
  online: online ?? s.online,
  configured: configured ?? s.configured,
  phase: phase ?? s.phase,
  installedVersionName: s.installedVersionName.isEmpty
      ? '1.1.1'
      : s.installedVersionName,
  installedVersionCode: s.installedVersionCode == 0
      ? 3
      : s.installedVersionCode,
  latest: latest ?? s.latest,
  latestCompatible: latestCompatible ?? s.latestCompatible,
  downloadedBytes: downloadedBytes ?? s.downloadedBytes,
  lastCheck: s.lastCheck,
  errorCode: errorCode ?? s.errorCode,
  sessionBusy: sessionBusy ?? s.sessionBusy,
  stopUnconfirmed: stopUnconfirmed ?? s.stopUnconfirmed,
  canRequestInstalls: canRequestInstalls ?? s.canRequestInstalls,
);

const ReleaseInfo sampleRelease = ReleaseInfo(
  versionName: '1.2.0',
  versionCode: 4,
  minSdk: 30,
  sizeBytes: 61530000,
  notes: 'Fixes and improvements.',
  publishedAt: '2026-12-05',
);

/// A representative slice of the native registry for UI tests.
const List<CatalogueEntry> sampleCatalogue = <CatalogueEntry>[
  CatalogueEntry(
    identifier: 'P',
    name: 'Lovense Edge',
    alsoCovers: <String>['Edge 2'],
    status: CompatibilityStatus.protocolImplemented,
    vibrationMotors: 2,
    minFirmware: null,
    notes: 'Two independently addressed vibration motors (Vibrate1, Vibrate2); which motor sits where has not been physically verified. Edge 2 is believed to report the same identifier; not yet verified.',
    channels: <CatalogueChannel>[
      CatalogueChannel(label: 'Motor 1', address: 'Vibrate1'),
      CatalogueChannel(label: 'Motor 2', address: 'Vibrate2'),
    ],
  ),
  CatalogueEntry(
    identifier: 'S',
    name: 'Lovense Lush',
    alsoCovers: <String>['Lush 2', 'Lush 3', 'Lush 4'],
    status: CompatibilityStatus.protocolImplemented,
    vibrationMotors: 1,
    minFirmware: null,
    notes: 'One vibration motor.',
  ),
  CatalogueEntry(
    identifier: 'EI',
    name: 'Lovense Flexer',
    alsoCovers: <String>[],
    status: CompatibilityStatus.protocolImplemented,
    vibrationMotors: 2,
    minFirmware: 3,
    notes:
        'Two vibration motors, driven together. Requires firmware 3 or later.',
  ),
  CatalogueEntry(
    identifier: null,
    name: 'Lovense Glint',
    alsoCovers: <String>[],
    status: CompatibilityStatus.underInvestigation,
    vibrationMotors: 0,
    minFirmware: null,
    notes: 'No published identifier or protocol record was found.',
  ),
  CatalogueEntry(
    identifier: 'H',
    name: 'Lovense Solace',
    alsoCovers: <String>[],
    status: CompatibilityStatus.unsupported,
    vibrationMotors: 0,
    minFirmware: null,
    notes: "Motorised stroking hardware is outside Velvet's safety scope.",
  ),
];

/// No session; a real (not simulated) device is ready.
CoreState idleReadyState({int phoneBattery = 80}) => CoreState(
  session: SessionSnapshot.idle,
  device: readyDevice,
  phoneBatteryPercent: phoneBattery,
);
