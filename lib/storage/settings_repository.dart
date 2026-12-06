import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../app/app_settings.dart';
import '../core/app_log.dart';
import '../core/json_read.dart';
import '../resonance/resonance_models.dart';
import '../safety/safety_limits.dart';
import 'velvet_database.dart';

/// Validated key/value settings. Unreadable values fall back to defaults
/// (reported in diagnostics) rather than crashing; safety limits fall back to
/// the conservative defaults, never to looser values.
class SettingsRepository {
  SettingsRepository(this._database);

  final VelvetDatabase _database;
  Database get _db => _database.db;

  static const String _appKey = 'app';
  static const String _resonanceKey = 'resonance';
  static const String _safetyKey = 'safety';
  static const String _wellbeingKey = 'wellbeing';
  static const String _activeProfileKey = 'activeProfile';
  static const String _changelogSeenKey = 'changelogSeen';
  static const String _diagnosticsKey = 'developerDiagnostics';

  AppSettings readApp() =>
      _read(_appKey, AppSettings.fromJson) ?? AppSettings.defaults;

  void writeApp(AppSettings s) => _write(_appKey, s.toJson());

  SafetyLimits readSafety() =>
      _read(_safetyKey, SafetyLimits.fromJson) ?? SafetyLimits.defaults;

  void writeSafety(SafetyLimits s) {
    if (!s.isValid) throw ArgumentError('Invalid safety limits');
    _write(_safetyKey, s.toJson());
  }

  WellbeingSettings readWellbeing() =>
      _read(_wellbeingKey, WellbeingSettings.fromJson) ??
      WellbeingSettings.defaults;

  void writeWellbeing(WellbeingSettings s) => _write(_wellbeingKey, s.toJson());

  /// The highest app versionCode whose "What's new" notes were shown on this
  /// phone. Per install only; deliberately not part of backups.
  int? readChangelogSeen() =>
      _read(_changelogSeenKey, (JsonMap m) => m.readInt('versionCode', min: 0));

  void writeChangelogSeen(int versionCode) =>
      _write(_changelogSeenKey, <String, Object?>{'versionCode': versionCode});

  /// Developer diagnostics switch. Off unless the person turned it on.
  bool readDiagnosticsEnabled() =>
      _read(_diagnosticsKey, (JsonMap m) => m.readBool('enabled')) ?? false;

  void writeDiagnosticsEnabled(bool enabled) =>
      _write(_diagnosticsKey, <String, Object?>{'enabled': enabled});

  /// Resonance (music) preferences. Global, per install; not in backups.
  ResonanceSettings readResonance() =>
      _read(_resonanceKey, ResonanceSettings.fromJson) ??
      ResonanceSettings.defaults;

  void writeResonance(ResonanceSettings s) => _write(_resonanceKey, s.toJson());

  int? readActiveProfileId() =>
      _read(_activeProfileKey, (JsonMap m) => m.readInt('id', min: 1));

  void writeActiveProfileId(int id) =>
      _write(_activeProfileKey, <String, Object?>{'id': id});

  T? _read<T>(String key, T Function(JsonMap) parse) {
    final ResultSet rows = _db.select(
      'SELECT value FROM settings WHERE key = ?;',
      <Object?>[key],
    );
    if (rows.isEmpty) return null;
    try {
      return parse(asJsonMap(jsonDecode(rows.first['value'] as String), key));
    } on FormatException catch (e) {
      logDiagnostic('settings.read.invalid', e);
      return null;
    }
  }

  void _write(String key, JsonMap value) {
    _db.execute(
      '''INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;''',
      <Object?>[key, jsonEncode(value), DateTime.now().millisecondsSinceEpoch],
    );
  }
}

/// Remembered device associations.
class DeviceRepository {
  DeviceRepository(this._database);

  final VelvetDatabase _database;
  Database get _db => _database.db;

  RememberedDevice? lastUsed() {
    final ResultSet rows = _db.select(
      'SELECT * FROM devices ORDER BY last_connected_at DESC LIMIT 1;',
    );
    if (rows.isEmpty) return null;
    final Row r = rows.first;
    return RememberedDevice(
      address: r['address'] as String,
      advertisedName: r['advertised_name'] as String?,
      modelName: r['model_name'] as String?,
    );
  }

  void remember(RememberedDevice d) {
    _db.execute(
      '''INSERT INTO devices (address, advertised_name, model_name, protocol, last_connected_at)
         VALUES (?, ?, ?, 'lovense', ?)
         ON CONFLICT(address) DO UPDATE SET advertised_name = excluded.advertised_name,
           model_name = excluded.model_name, last_connected_at = excluded.last_connected_at;''',
      <Object?>[
        d.address,
        d.advertisedName,
        d.modelName,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
  }

  void forget(String address) {
    _db.execute('DELETE FROM devices WHERE address = ?;', <Object?>[address]);
  }

  void forgetAll() => _db.execute('DELETE FROM devices;');
}

class RememberedDevice {
  const RememberedDevice({
    required this.address,
    this.advertisedName,
    this.modelName,
  });

  final String address;
  final String? advertisedName;
  final String? modelName;

  String get displayName => modelName ?? advertisedName ?? 'Device';
}
