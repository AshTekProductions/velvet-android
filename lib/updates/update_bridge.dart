import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/json_read.dart';

/// Mirrors native `UpdatePhase`.
enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  ready,
  installing,
  failed,
}

/// A verified release (its manifest signature has already been checked natively).
@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.versionName,
    required this.versionCode,
    required this.minSdk,
    required this.sizeBytes,
    required this.notes,
    required this.publishedAt,
  });

  final String versionName;
  final int versionCode;
  final int minSdk;
  final int sizeBytes;
  final String notes;
  final String publishedAt;

  static ReleaseInfo fromWire(JsonMap m) => ReleaseInfo(
    versionName: m.readString('versionName', maxLength: 32),
    versionCode: m.readInt('versionCode', min: 1),
    minSdk: m.readInt('minSdk', min: 1),
    sizeBytes: m.readInt('size', min: 1),
    notes: m.readString('notes', maxLength: 4000),
    publishedAt: m.readOptionalString('publishedAt', maxLength: 32) ?? '',
  );
}

/// Updater state reported by the native updater. Contains no personal data.
@immutable
class UpdateStatus {
  const UpdateStatus({
    required this.online,
    required this.configured,
    required this.phase,
    required this.installedVersionName,
    required this.installedVersionCode,
    required this.latest,
    required this.latestCompatible,
    required this.downloadedBytes,
    required this.lastCheck,
    required this.errorCode,
    required this.sessionBusy,
    required this.stopUnconfirmed,
    required this.canRequestInstalls,
  });

  /// Before the first native report: offline, nothing known.
  static const UpdateStatus initial = UpdateStatus(
    online: false,
    configured: false,
    phase: UpdatePhase.idle,
    installedVersionName: '',
    installedVersionCode: 0,
    latest: null,
    latestCompatible: false,
    downloadedBytes: 0,
    lastCheck: null,
    errorCode: null,
    sessionBusy: false,
    stopUnconfirmed: false,
    canRequestInstalls: false,
  );

  final bool online;
  final bool configured;
  final UpdatePhase phase;
  final String installedVersionName;
  final int installedVersionCode;
  final ReleaseInfo? latest;
  final bool latestCompatible;
  final int downloadedBytes;
  final DateTime? lastCheck;
  final String? errorCode;
  final bool sessionBusy;
  final bool stopUnconfirmed;
  final bool canRequestInstalls;

  /// Download, verification, a ready file or installation: sessions are blocked.
  bool get updateInProgress =>
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.verifying ||
      phase == UpdatePhase.ready ||
      phase == UpdatePhase.installing;

  double? get progress {
    final ReleaseInfo? r = latest;
    if (r == null || phase != UpdatePhase.downloading) return null;
    return (downloadedBytes / r.sizeBytes).clamp(0.0, 1.0);
  }

  static UpdateStatus fromWire(Object? raw) {
    final JsonMap m = asJsonMap(raw, 'update');
    final JsonMap? latest = m.readOptionalMap('latest');
    final int? lastCheck = m.readOptionalInt('lastCheckWallMs', min: 0);
    return UpdateStatus(
      online: m.readBool('online'),
      configured: m.readBool('configured'),
      phase: _phase(m.readString('phase', maxLength: 32)),
      installedVersionName: m.readString('installedVersionName', maxLength: 64),
      installedVersionCode: m.readInt('installedVersionCode', min: 0),
      latest: latest == null ? null : ReleaseInfo.fromWire(latest),
      latestCompatible: m.readBool('latestCompatible'),
      downloadedBytes: m.readInt('downloadedBytes', min: 0),
      lastCheck: lastCheck == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastCheck),
      errorCode: m.readOptionalString('errorCode', maxLength: 64),
      sessionBusy: m.readBool('sessionBusy'),
      stopUnconfirmed: m.readBool('stopUnconfirmed'),
      canRequestInstalls: m.readBool('canRequestInstalls'),
    );
  }

  static UpdatePhase _phase(String wire) => switch (wire) {
    'IDLE' => UpdatePhase.idle,
    'CHECKING' => UpdatePhase.checking,
    'UP_TO_DATE' => UpdatePhase.upToDate,
    'AVAILABLE' => UpdatePhase.available,
    'DOWNLOADING' => UpdatePhase.downloading,
    'VERIFYING' => UpdatePhase.verifying,
    'READY' => UpdatePhase.ready,
    'INSTALLING' => UpdatePhase.installing,
    'FAILED' => UpdatePhase.failed,
    _ => throw FormatException('Unknown update phase: $wire'),
  };
}

/// The updater's only channel to native code. Every method is a command with,
/// at most, a boolean argument: nothing personal can be passed through it.
abstract interface class UpdateBridge {
  Stream<UpdateStatus> get statuses;
  Future<UpdateStatus> status();
  Future<void> setConnectivity({required bool enabled});

  /// Each returns null when started, or a refusal code.
  Future<String?> check();
  Future<String?> download({required bool deviceOffConfirmed});
  Future<String?> install();
  Future<void> cancel();
  Future<void> openInstallPermissionSettings();
}

class MethodChannelUpdateBridge implements UpdateBridge {
  static const MethodChannel _channel = MethodChannel('app.velvet/update');
  static const EventChannel _events = EventChannel('app.velvet/update/state');

  @override
  Stream<UpdateStatus> get statuses =>
      _events.receiveBroadcastStream().map(UpdateStatus.fromWire);

  @override
  Future<UpdateStatus> status() async =>
      UpdateStatus.fromWire(await _channel.invokeMethod<Object?>('status'));

  @override
  Future<void> setConnectivity({required bool enabled}) =>
      _channel.invokeMethod<void>('setConnectivity', <String, Object?>{
        'enabled': enabled,
      });

  @override
  Future<String?> check() => _channel.invokeMethod<String>('check');

  @override
  Future<String?> download({required bool deviceOffConfirmed}) =>
      _channel.invokeMethod<String>('download', <String, Object?>{
        'deviceOffConfirmed': deviceOffConfirmed,
      });

  @override
  Future<String?> install() => _channel.invokeMethod<String>('install');

  @override
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');

  @override
  Future<void> openInstallPermissionSettings() =>
      _channel.invokeMethod<void>('openInstallPermissionSettings');
}
