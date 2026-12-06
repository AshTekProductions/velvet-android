import 'dart:async';
import 'dart:io';

import '../backup/backup_service.dart';
import '../bluetooth/device_controller.dart';
import '../core/app_log.dart';
import '../echo/echo_bridge.dart';
import '../echo/echo_controller.dart';
import '../engine/core_state.dart';
import '../engine/session_controller.dart';
import '../profiles/profile_controller.dart';
import '../resonance/resonance_bridge.dart';
import '../resonance/resonance_controller.dart';
import '../services/core_bridge.dart';
import '../services/system_bridge.dart';
import '../updates/update_bridge.dart';
import '../updates/update_controller.dart';
import '../storage/database_key_store.dart';
import '../storage/echo_repository.dart';
import '../storage/music_repository.dart';
import '../storage/outbox_ingestor.dart';
import '../storage/profile_repository.dart';
import '../storage/session_repository.dart';
import '../storage/settings_repository.dart';
import '../storage/velvet_database.dart';
import 'settings_controller.dart';

/// Composition root. Owns every long-lived object and disposes them together.
class AppServices {
  AppServices._({
    required this.core,
    required this.system,
    required this.database,
    required this.keyStore,
    required this.databasePath,
    required this.appInfo,
    required this.settings,
    required this.profiles,
    required this.sessions,
    required this.devices,
    required this.sessionRepository,
    required this.profileRepository,
    required this.backup,
    required this.updates,
    required this.resonance,
    required this.echo,
  });

  final CoreBridge core;
  final SystemBridge system;
  final VelvetDatabase database;
  final DatabaseKeyStore keyStore;
  final String databasePath;
  final AppInfo appInfo;
  final SettingsController settings;
  final ProfileController profiles;
  final SessionController sessions;
  final DeviceController devices;
  final SessionRepository sessionRepository;
  final ProfileRepository profileRepository;
  final BackupService backup;

  /// Connectivity and software updates. Built from its own bridge only.
  final UpdateController updates;

  /// Resonance music. Independent of sessions and devices: nothing in it can
  /// start, resume or stop a device session.
  final ResonanceController resonance;

  /// Echo voice recordings. Per profile, consent-gated, played only when the
  /// person asks; Pineapples stops it natively.
  final EchoController echo;

  StreamSubscription<CoreState>? _deviceSync;

  static const String databaseFileName = 'velvet.db';

  /// Opens storage and wires services. Throws [DatabaseUnavailableException]
  /// if existing data cannot be decrypted; nothing is deleted in that case.
  static Future<AppServices> create({
    required CoreBridge core,
    required SystemBridge system,
    required DatabaseKeyStore keyStore,
    UpdateBridge? updateBridge,
    ResonanceBridge? resonanceBridge,
    EchoBridge? echoBridge,
  }) async {
    final AppInfo info = await system.appInfo();
    final String path =
        '${info.dataDirectory}${Platform.pathSeparator}$databaseFileName';
    String? key = await keyStore.readKey();
    if (key == null) {
      if (File(path).existsSync()) {
        throw const DatabaseUnavailableException('key-missing');
      }
      key = await keyStore.createKey();
    }
    final VelvetDatabase database = VelvetDatabase.open(path, hexKey: key);
    return compose(
      core: core,
      system: system,
      database: database,
      keyStore: keyStore,
      databasePath: path,
      appInfo: info,
      updateBridge: updateBridge,
      resonanceBridge: resonanceBridge,
      echoBridge: echoBridge,
    );
  }

  /// Wires services around an already-open database (also used by tests).
  static AppServices compose({
    required CoreBridge core,
    required SystemBridge system,
    required VelvetDatabase database,
    required DatabaseKeyStore keyStore,
    required String databasePath,
    required AppInfo appInfo,
    UpdateBridge? updateBridge,
    ResonanceBridge? resonanceBridge,
    EchoBridge? echoBridge,
  }) {
    final SettingsRepository settingsRepo = SettingsRepository(database);
    final SessionRepository sessionRepo = SessionRepository(database);
    final ProfileRepository profileRepo = ProfileRepository(database);
    final SessionOwnership ownership = SessionOwnership(database);
    final SettingsController settings = SettingsController(
      repository: settingsRepo,
      system: system,
    );
    late final SessionController sessions;
    late final EchoController echo;
    final EchoRepository echoRepo = EchoRepository(database);
    final ProfileController profiles = ProfileController(
      repository: profileRepo,
      settings: settingsRepo,
      stopActiveSessionForSwitch: () {
        sessions.markProfileChanged();
        return sessions.stopForProfileChange();
      },
    );
    sessions = SessionController(
      core: core,
      settings: settings,
      profiles: profiles,
      profileRepository: profileRepo,
      sessions: sessionRepo,
      ownership: ownership,
      ingestor: OutboxIngestor(
        core: core,
        database: database,
        sessions: sessionRepo,
        ownership: ownership,
      ),
    );
    final AppServices services = AppServices._(
      core: core,
      system: system,
      database: database,
      keyStore: keyStore,
      databasePath: databasePath,
      appInfo: appInfo,
      settings: settings,
      profiles: profiles,
      sessions: sessions,
      devices: DeviceController(
        core: core,
        system: system,
        repository: DeviceRepository(database),
      ),
      sessionRepository: sessionRepo,
      profileRepository: profileRepo,
      updates: UpdateController(
        bridge: updateBridge ?? MethodChannelUpdateBridge(),
      ),
      backup: BackupService(
        database: database,
        settings: settingsRepo,
        profiles: profileRepo,
        sessions: sessionRepo,
        system: system,
        echo: echoRepo,
        echoDirectory: () => echo.directory,
      ),
      resonance: ResonanceController(
        bridge: resonanceBridge ?? MethodChannelResonanceBridge(),
        repository: MusicRepository(database),
        settings: settingsRepo,
      ),
      echo: echo = EchoController(
        bridge: echoBridge ?? MethodChannelEchoBridge(),
        repository: echoRepo,
        profiles: profiles,
      ),
    );
    return services;
  }

  Future<void> start() async {
    await settings.applyWindowPrivacy();
    _deviceSync = core.states.listen(
      (CoreState s) => devices.onDeviceState(s.device),
      onError: (Object e) => logDiagnostic('services.deviceSync', e),
    );
    await sessions.attach();
    await updates.attach();
    if (settings.app.autoReconnect && !sessions.device.isReady) {
      await devices.reconnectRemembered();
    }
    // Last, and never awaited ahead of device work: music is optional and a
    // slow or failing player must not delay anything above.
    unawaited(
      echo.attach().catchError((Object e) => logDiagnostic('services.echo', e)),
    );
    unawaited(
      resonance.attach().catchError(
        (Object e) => logDiagnostic('services.resonance', e),
      ),
    );
  }

  /// Wipe All Data. Stops any session, releases the device, deletes the
  /// database, its key and native files. Returns the stop confirmation
  /// (null if nothing was running). Services are unusable afterwards.
  Future<StopConfirmation?> wipeAll() async {
    final StopConfirmation? confirmation = await core.releaseForWipe();
    // Music: stop playback, release folder/file grants, delete artwork and the
    // resume file. The music tables go with the database below.
    await resonance.wipe();
    // Echo: stop any voice and delete every private recording.
    await echo.wipe();
    await dispose();
    for (final String suffix in <String>['', '-wal', '-shm', '-journal']) {
      final File f = File('$databasePath$suffix');
      if (f.existsSync()) f.deleteSync();
    }
    await keyStore.deleteKey();
    return confirmation;
  }

  /// Delete local data when existing data cannot be opened (user-confirmed).
  static Future<void> resetUnreadableData({
    required SystemBridge system,
    required CoreBridge core,
    required DatabaseKeyStore keyStore,
    ResonanceBridge? resonanceBridge,
    EchoBridge? echoBridge,
  }) async {
    await core.releaseForWipe();
    try {
      await (echoBridge ?? MethodChannelEchoBridge()).wipe();
    } on Object catch (e) {
      logDiagnostic('services.resetEcho', e);
    }
    try {
      await (resonanceBridge ?? MethodChannelResonanceBridge()).wipe();
    } on Object catch (e) {
      logDiagnostic('services.resetResonance', e);
    }
    final AppInfo info = await system.appInfo();
    final String path =
        '${info.dataDirectory}${Platform.pathSeparator}$databaseFileName';
    for (final String suffix in <String>['', '-wal', '-shm', '-journal']) {
      final File f = File('$path$suffix');
      if (f.existsSync()) f.deleteSync();
    }
    await keyStore.deleteKey();
  }

  Future<void> dispose() async {
    await _deviceSync?.cancel();
    _deviceSync = null;
    await devices.stopDiscovery();
    sessions.dispose();
    updates.dispose();
    resonance.dispose();
    echo.dispose();
    devices.dispose();
    profiles.dispose();
    settings.dispose();
    database.close();
  }
}
