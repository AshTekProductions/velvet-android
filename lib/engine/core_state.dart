import 'package:flutter/foundation.dart';

import '../core/json_read.dart';
import 'pattern_spec.dart';

/// Mirrors native `SessionPhase`.
enum SessionPhase { idle, active, stopping, stopped, stopUnconfirmed, faulted }

/// Mirrors native `StopReason`. Never treated as preference feedback.
enum StopReason {
  emergencyStop,
  notificationStop,
  profileChange,
  wellbeingStop,
  timeLimit,
  dailyLimit,
  phoneBatteryLow,
  connectionLost,
  deviceError,
  serviceUnavailable,
  appTerminated,
  dataWipe,
  uninstall,
}

/// What Velvet actually knows after asking the device to stop.
enum StopConfirmation { acknowledged, commandSent, unconfirmed }

/// Mirrors native `DeviceLinkState`.
enum DeviceLinkState {
  disconnected,
  connecting,
  identifying,
  ready,
  unsupported,
}

/// Mirrors native `StartRefusal`.
enum StartRefusal {
  alreadyActive,
  deviceNotReady,
  phoneBatteryLow,
  phoneBatteryUnknown,
  dailyLimitReached,
  invalidLimits,
  stopInProgress,
  updateInProgress,

  /// Per-motor settings switch off every motor of the connected device.
  noOutputEnabled,

  /// "Follow music" runs on the simulated device, or on a model whose stop has
  /// been physically validated.
  musicNeedsSimulatedDevice,
}

/// One independently controlled output of the connected device, as verified
/// natively. Labels are neutral ("Motor 1"); [placement] is only set once it
/// has been confirmed on the physical device.
@immutable
class ActuatorChannelInfo {
  const ActuatorChannelInfo({
    required this.label,
    required this.maxStep,
    this.placement,
  });

  final String label;
  final int maxStep;
  final String? placement;

  static ActuatorChannelInfo fromWire(Object? raw) {
    final JsonMap m = asJsonMap(raw, 'channel');
    return ActuatorChannelInfo(
      label: m.readString('label', maxLength: 32),
      maxStep: m.readOptionalInt('maxStep', min: 1, max: 1000) ?? 20,
      placement: m.readOptionalString('placement', maxLength: 32),
    );
  }
}

/// Verified capabilities of the connected device. Unsupported features are absent.
@immutable
class DeviceCapabilities {
  const DeviceCapabilities({
    required this.maxIntensityStep,
    required this.reportsBattery,
    required this.acknowledgesCommands,
    required this.verifiedDeviceSideTimeout,
    required this.safetyValidated,
    this.vibrationMotors = 1,
    this.channels = const <ActuatorChannelInfo>[],
  });

  final int maxIntensityStep;
  final bool reportsBattery;
  final bool acknowledgesCommands;
  final bool verifiedDeviceSideTimeout;
  final bool safetyValidated;

  /// Vibration motors Velvet drives.
  final int vibrationMotors;

  /// Independently controlled channels, in native frame order.
  final List<ActuatorChannelInfo> channels;

  static DeviceCapabilities fromWire(JsonMap m) => DeviceCapabilities(
    maxIntensityStep: m.readInt('maxIntensityStep', min: 1, max: 1000),
    reportsBattery: m.readBool('reportsBattery'),
    acknowledgesCommands: m.readBool('acknowledgesCommands'),
    verifiedDeviceSideTimeout: m.readBool('verifiedDeviceSideTimeout'),
    safetyValidated: m.readBool('safetyValidated'),
    vibrationMotors: m.readOptionalInt('vibrationMotors', min: 1, max: 8) ?? 1,
    channels: m['channels'] == null
        ? const <ActuatorChannelInfo>[]
        : asJsonList(
            m['channels'],
            'channels',
          ).map(ActuatorChannelInfo.fromWire).toList(growable: false),
  );
}

@immutable
class DeviceState {
  const DeviceState({
    required this.linkState,
    this.address,
    this.advertisedName,
    this.modelCode,
    this.modelName,
    this.batteryPercent,
    this.capabilities,
    this.error,
    this.simulated = false,
  });

  static const DeviceState none = DeviceState(
    linkState: DeviceLinkState.disconnected,
  );

  final DeviceLinkState linkState;
  final String? address;
  final String? advertisedName;
  final String? modelCode;
  final String? modelName;
  final int? batteryPercent;
  final DeviceCapabilities? capabilities;
  final String? error;

  /// The developer simulation: nothing is ever transmitted to hardware.
  final bool simulated;

  bool get isReady =>
      linkState == DeviceLinkState.ready && capabilities != null;

  /// "Follow music" may run: on the simulated device, or on a model whose stop
  /// has been checked on real hardware. Mirrors native
  /// `SafetyController.musicAllowed`, which enforces it.
  bool get followMusicAvailable =>
      isReady && (simulated || capabilities!.safetyValidated);

  /// Name to show the user: identified model, else advertised name.
  String get displayName => modelName ?? advertisedName ?? 'Device';

  static DeviceState fromWire(JsonMap m) => DeviceState(
    linkState: enumFromWire(
      m.readString('linkState'),
      DeviceLinkState.values,
      'linkState',
    ),
    address: m.readOptionalString('address', maxLength: 32),
    advertisedName: m.readOptionalString('advertisedName', maxLength: 128),
    modelCode: m.readOptionalString('modelCode', maxLength: 16),
    modelName: m.readOptionalString('modelName', maxLength: 128),
    batteryPercent: m.readOptionalInt('batteryPercent', min: 0, max: 100),
    capabilities: m['capabilities'] == null
        ? null
        : DeviceCapabilities.fromWire(m.readMap('capabilities')),
    error: m.readOptionalString('error', maxLength: 64),
    simulated: m.readOptionalBool('simulated') ?? false,
  );
}

/// Snapshot of the native session runtime.
@immutable
class SessionSnapshot {
  const SessionSnapshot({
    required this.phase,
    required this.elapsed,
    required this.effectiveLimit,
    required this.currentPercent,
    required this.capPercent,
    required this.breakReminderCount,
    this.sessionId,
    this.sessionName,
    this.startedAt,
    this.spec,
    this.stopReason,
    this.stopConfirmation,
    this.channelPercents = const <int>[],
    this.standaloneStop,
  });

  static const SessionSnapshot idle = SessionSnapshot(
    phase: SessionPhase.idle,
    elapsed: Duration.zero,
    effectiveLimit: Duration.zero,
    currentPercent: 0,
    capPercent: 0,
    breakReminderCount: 0,
  );

  final SessionPhase phase;
  final String? sessionId;
  final String? sessionName;
  final DateTime? startedAt;

  /// Elapsed at the moment the snapshot was taken (monotonic, from native).
  final Duration elapsed;
  final Duration effectiveLimit;
  final PatternSpec? spec;
  final int currentPercent;
  final int capPercent;
  final StopReason? stopReason;
  final StopConfirmation? stopConfirmation;
  final int breakReminderCount;

  /// Current output per channel, 0..100. Empty when idle or from older cores.
  final List<int> channelPercents;

  /// Pineapples pressed with no session running: the device was still told
  /// to stop. Null if never; [StandaloneStop.pending] while it is being sent.
  final StandaloneStop? standaloneStop;

  bool get isActive => phase == SessionPhase.active;

  bool get isEnded =>
      phase == SessionPhase.stopped ||
      phase == SessionPhase.stopUnconfirmed ||
      phase == SessionPhase.faulted;

  static SessionSnapshot fromWire(JsonMap m) {
    final int? startedMs = m.readOptionalInt('startedAtWallMs', min: 0);
    return SessionSnapshot(
      phase: enumFromWire(m.readString('phase'), SessionPhase.values, 'phase'),
      sessionId: m.readOptionalString('sessionId', maxLength: 64),
      sessionName: m.readOptionalString('sessionName', maxLength: 64),
      startedAt: startedMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(startedMs),
      elapsed: Duration(milliseconds: m.readInt('elapsedMs', min: 0)),
      effectiveLimit: Duration(
        milliseconds: m.readInt('effectiveLimitMs', min: 0),
      ),
      spec: m['spec'] == null ? null : PatternSpec.fromWire(m.readMap('spec')),
      currentPercent: m.readInt('currentPercent', min: 0, max: 100),
      capPercent: m.readInt('capPercent', min: 0, max: 100),
      stopReason: optionalEnumFromWire(
        m['stopReason'],
        StopReason.values,
        'stopReason',
      ),
      stopConfirmation: optionalEnumFromWire(
        m['stopConfirmation'],
        StopConfirmation.values,
        'stopConfirmation',
      ),
      breakReminderCount: m.readInt('breakReminderCount', min: 0),
      channelPercents: m['channelPercents'] == null
          ? const <int>[]
          : asJsonList(m['channelPercents'], 'channelPercents')
                .map((Object? v) {
                  if (v is! int || v < 0 || v > 100) {
                    throw const FormatException('Bad channel percent');
                  }
                  return v;
                })
                .toList(growable: false),
      standaloneStop: StandaloneStop.fromWire(
        m.readOptionalString('standaloneStop', maxLength: 16),
      ),
    );
  }
}

/// Combined state pushed from the native core.
@immutable
class CoreState {
  const CoreState({
    required this.session,
    required this.device,
    required this.phoneBatteryPercent,
  });

  static const CoreState initial = CoreState(
    session: SessionSnapshot.idle,
    device: DeviceState.none,
    phoneBatteryPercent: null,
  );

  final SessionSnapshot session;
  final DeviceState device;
  final int? phoneBatteryPercent;

  static CoreState fromWire(Object? raw) {
    final JsonMap m = asJsonMap(raw, 'state');
    return CoreState(
      session: SessionSnapshot.fromWire(m.readMap('session')),
      device: DeviceState.fromWire(m.readMap('device')),
      phoneBatteryPercent: m.readOptionalInt('phoneBattery', min: 0, max: 100),
    );
  }
}

/// Result of Pineapples pressed with no session running.
enum StandaloneStop {
  pending,
  acknowledged,
  commandSent,
  unconfirmed;

  static StandaloneStop? fromWire(String? value) => switch (value) {
    null => null,
    'PENDING' => StandaloneStop.pending,
    'ACKNOWLEDGED' => StandaloneStop.acknowledged,
    'COMMAND_SENT' => StandaloneStop.commandSent,
    'UNCONFIRMED' => StandaloneStop.unconfirmed,
    _ => throw const FormatException('Unknown standalone stop'),
  };
}
