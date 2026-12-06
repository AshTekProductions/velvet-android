import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../core/app_log.dart';
import '../core/json_read.dart';
import '../echo/echo_models.dart';
import 'velvet_database.dart';

/// Echo's per-profile consent, settings and recording library in the
/// encrypted database. Audio itself is a private file named by [EchoRecording.fileName].
class EchoRepository {
  EchoRepository(this._database);

  final VelvetDatabase _database;
  Database get _db => _database.db;

  static const int maxRecordingsPerProfile = 200;

  // ---- Consent and settings ----

  DateTime? consentedAt(int profileId) {
    final ResultSet r = _db.select(
      'SELECT consented_at FROM echo_profiles WHERE profile_id = ?;',
      <Object?>[profileId],
    );
    final Object? v = r.isEmpty ? null : r.first['consented_at'];
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v as int);
  }

  void setConsent(int profileId, DateTime? at) => _db.execute(
    '''INSERT INTO echo_profiles (profile_id, consented_at) VALUES (?, ?)
       ON CONFLICT(profile_id) DO UPDATE SET consented_at = excluded.consented_at;''',
    <Object?>[profileId, at?.millisecondsSinceEpoch],
  );

  /// Settings for [profileId]; defaults if none were saved or they are unreadable.
  EchoSettings settings(int profileId) {
    final ResultSet r = _db.select(
      'SELECT settings_json FROM echo_profiles WHERE profile_id = ?;',
      <Object?>[profileId],
    );
    if (r.isEmpty) return EchoSettings.defaults;
    try {
      return EchoSettings.fromJson(
        jsonDecode(r.first['settings_json'] as String) as JsonMap,
      );
    } on Object catch (e) {
      logDiagnostic('echo.settings', e);
      return EchoSettings.defaults;
    }
  }

  void writeSettings(int profileId, EchoSettings s) => _db.execute(
    '''INSERT INTO echo_profiles (profile_id, settings_json) VALUES (?, ?)
       ON CONFLICT(profile_id) DO UPDATE SET settings_json = excluded.settings_json;''',
    <Object?>[profileId, jsonEncode(s.toJson())],
  );

  // ---- Recordings ----

  List<EchoRecording> recordings(int profileId) => <EchoRecording>[
    for (final Row r in _db.select(
      'SELECT * FROM echo_recordings WHERE profile_id = ? ORDER BY name COLLATE NOCASE, id;',
      <Object?>[profileId],
    ))
      _recording(r),
  ];

  /// Every file name any profile refers to (to prune orphaned audio).
  Set<String> allFileNames() => <String>{
    for (final Row r in _db.select('SELECT file_name FROM echo_recordings;'))
      r['file_name'] as String,
  };

  List<String> fileNamesFor(int profileId) => <String>[
    for (final Row r in _db.select(
      'SELECT file_name FROM echo_recordings WHERE profile_id = ?;',
      <Object?>[profileId],
    ))
      r['file_name'] as String,
  ];

  int count(int profileId) =>
      _db.select(
            'SELECT COUNT(*) AS n FROM echo_recordings WHERE profile_id = ?;',
            <Object?>[profileId],
          ).first['n']
          as int;

  EchoRecording add({
    required int profileId,
    required String name,
    required String fileName,
    required int durationMs,
    double? peakDb,
    double? rmsDb,
    int volumePercent = 100,
    int previewPercent = EchoMixer.initialPreviewPercent,
    int trimStartMs = 0,
    int? trimEndMs,
    DateTime? now,
  }) {
    _db.execute(
      '''INSERT INTO echo_recordings (profile_id, name, file_name, duration_ms,
           volume_percent, preview_percent, trim_start_ms, trim_end_ms,
           peak_db, rms_db, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);''',
      <Object?>[
        profileId,
        name,
        fileName,
        durationMs,
        volumePercent,
        previewPercent,
        trimStartMs,
        trimEndMs,
        peakDb,
        rmsDb,
        (now ?? DateTime.now()).millisecondsSinceEpoch,
      ],
    );
    return _recording(
      _db.select('SELECT * FROM echo_recordings WHERE id = ?;', <Object?>[
        _db.lastInsertRowId,
      ]).first,
    );
  }

  void update(EchoRecording r) => _db.execute(
    '''UPDATE echo_recordings SET name = ?, volume_percent = ?, preview_percent = ?,
         trim_start_ms = ?, trim_end_ms = ? WHERE id = ?;''',
    <Object?>[
      r.name,
      r.volumePercent,
      r.previewPercent,
      r.trimStartMs,
      r.trimEndMs,
      r.id,
    ],
  );

  void delete(int id) =>
      _db.execute('DELETE FROM echo_recordings WHERE id = ?;', <Object?>[id]);

  EchoRecording _recording(Row r) => EchoRecording(
    id: r['id'] as int,
    profileId: r['profile_id'] as int,
    name: r['name'] as String,
    fileName: r['file_name'] as String,
    durationMs: r['duration_ms'] as int,
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    volumePercent: r['volume_percent'] as int,
    previewPercent: r['preview_percent'] as int,
    trimStartMs: r['trim_start_ms'] as int,
    trimEndMs: r['trim_end_ms'] as int?,
    peakDb: (r['peak_db'] as num?)?.toDouble(),
    rmsDb: (r['rms_db'] as num?)?.toDouble(),
  );
}
