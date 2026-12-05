import 'dart:async';
import 'dart:io';

import '../backup/backup_service.dart';
import '../bluetooth/device_controller.dart';
import '../core/app_log.dart';
import '../engine/core_state.dart';
import '../engine/session_controller.dart';
import '../profiles/profile_controller.dart';
import '../services/core_bridge.dart';
import '../services/system_bridge.dart';
import '../updates/update_bridge.dart';
import '../updates/update_controller.dart';
import '../storage/database_key_store.dart';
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

  StreamSubscription<CoreState>? _deviceSync;

  static const String databaseFileName = 'velvet.db';

  /// Opens storage and wires services. Throws [DatabaseUnavailableException]
  /// if existing data cannot be decrypted; nothing is deleted in that case.
  static Future<AppServices> create({
    required CoreBridge core,
    required SystemBridge system,
    required DatabaseKeyStore keyStore,
    UpdateBridge? updateBridge,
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
  }

  /// Wipe All Data. Stops any session, releases the device, deletes the
  /// database, its key and native files. Returns the stop confirmation
  /// (null if nothing was running). Services are unusable afterwards.
  Future<StopConfirmation?> wipeAll() async {
    final StopConfirmation? confirmation = await core.releaseForWipe();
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
  }) async {
    await core.releaseForWipe();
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
    devices.dispose();
    profiles.dispose();
    settings.dispose();
    database.close();
  }
}
