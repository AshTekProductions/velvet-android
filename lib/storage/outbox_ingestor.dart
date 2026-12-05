import 'dart:convert';
import 'dart:typed_data';

import '../core/app_log.dart';
import '../core/json_read.dart';
import '../engine/core_state.dart';
import '../engine/pattern_spec.dart';
import '../services/core_bridge.dart';
import 'session_repository.dart';
import 'velvet_database.dart';

/// Records which profile started a session, so the archive entry can be
/// attributed even if the session ended while the UI was closed.
class SessionOwnership {
  SessionOwnership(this._database);

  final VelvetDatabase _database;

  void record(String sessionId, int profileId) {
    _database.db.execute(
      'INSERT OR REPLACE INTO settings (key, value, updated_at) VALUES (?, ?, ?);',
      <Object?>[
        'owner:$sessionId',
        jsonEncode(<String, Object?>{'id': profileId}),
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
  }

  int? take(String sessionId) {
    final String key = 'owner:$sessionId';
    final rows = _database.db.select(
      'SELECT value FROM settings WHERE key = ?;',
      <Object?>[key],
    );
    _database.db.execute('DELETE FROM settings WHERE key = ?;', <Object?>[key]);
    if (rows.isEmpty) return null;
    try {
      return asJsonMap(
        jsonDecode(rows.first['value'] as String),
        key,
      ).readInt('id', min: 1);
    } on FormatException {
      return null;
    }
  }
}

class IngestResult {
  const IngestResult({
    required this.imported,
    required this.rejected,
    required this.interrupted,
  });

  final List<SessionEntry> imported;

  /// Records that were unreadable or invalid. They cannot be recovered.
  final int rejected;

  /// True if any imported session ended because the app was terminated.
  final bool interrupted;
}

/// Moves finished-session records from the native outbox into the archive.
class OutboxIngestor {
  OutboxIngestor({
    required CoreBridge core,
    required VelvetDatabase database,
    required SessionRepository sessions,
    required SessionOwnership ownership,
  }) : _core = core,
       _database = database,
       _sessions = sessions,
       _ownership = ownership;

  final CoreBridge _core;
  final VelvetDatabase _database;
  final SessionRepository _sessions;
  final SessionOwnership _ownership;

  Future<IngestResult> ingest() async {
    final (:List<OutboxRecord> records, :int unreadable) = await _core
        .drainOutbox();
    if (records.isEmpty) {
      return IngestResult(
        imported: const <SessionEntry>[],
        rejected: unreadable,
        interrupted: false,
      );
    }
    final List<SessionEntry> imported = <SessionEntry>[];
    int rejected = unreadable;
    _database.transaction(() {
      for (final OutboxRecord record in records) {
        final SessionEntry? entry = parseRecord(record.json);
        if (entry == null || entry.id != record.id) {
          rejected++;
          continue;
        }
        final SessionEntry owned = _withOwner(entry, _ownership.take(entry.id));
        _sessions.insert(owned);
        imported.add(owned);
      }
    });
    // Only after the archive commit: a crash before this just re-imports (idempotent).
    await _core.acknowledgeOutbox(
      records.map((OutboxRecord r) => r.id).toList(growable: false),
    );
    if (rejected > 0) logDiagnostic('outbox.rejected');
    return IngestResult(
      imported: imported,
      rejected: rejected,
      interrupted: imported.any(
        (SessionEntry e) => e.stopReason == StopReason.appTerminated,
      ),
    );
  }

  static SessionEntry _withOwner(SessionEntry e, int? profileId) =>
      SessionEntry(
        id: e.id,
        name: e.name,
        profileId: profileId,
        startedAt: e.startedAt,
        duration: e.duration,
        durationApproximate: e.durationApproximate,
        stopReason: e.stopReason,
        stopConfirmation: e.stopConfirmation,
        spec: e.spec,
        deviceModel: e.deviceModel,
        peakPercent: e.peakPercent,
        averagePercent: e.averagePercent,
        samples: e.samples,
        sampleInterval: e.sampleInterval,
        favourite: false,
      );

  /// Strictly validates one native record. Returns null if anything is wrong.
  static SessionEntry? parseRecord(String json) {
    try {
      final JsonMap m = asJsonMap(jsonDecode(json), 'record');
      if (m.readInt('schema') != 1) return null;
      final String id = m.readString('sessionId', maxLength: 64);
      if (!RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(id)) return null;
      final List<Object?> rawSamples = asJsonList(m['samples'], 'samples');
      if (rawSamples.length > 4000) return null;
      final Uint8List samples = Uint8List(rawSamples.length);
      for (int i = 0; i < rawSamples.length; i++) {
        final Object? v = rawSamples[i];
        if (v is! int || v < 0 || v > 100) return null;
        samples[i] = v;
      }
      final int durationMs = m.readInt(
        'durationMs',
        min: 0,
        max: 3600000 + 60000,
      );
      return SessionEntry(
        id: id,
        name: m.readString('sessionName', maxLength: 64),
        startedAt: DateTime.fromMillisecondsSinceEpoch(
          m.readInt('startedAtWallMs', min: 0),
        ),
        duration: Duration(milliseconds: durationMs),
        durationApproximate: m.readBool('durationApproximate'),
        stopReason: enumFromWire(
          m.readString('stopReason'),
          StopReason.values,
          'stopReason',
        ),
        stopConfirmation: enumFromWire(
          m.readString('stopConfirmation'),
          StopConfirmation.values,
          'stopConfirmation',
        ),
        spec: m['spec'] == null
            ? null
            : PatternSpec.fromWire(m.readMap('spec')),
        deviceModel: m.readOptionalString('deviceModel', maxLength: 128),
        peakPercent: m.readInt('peakPercent', min: 0, max: 100),
        averagePercent: m.readInt('averagePercent', min: 0, max: 100),
        samples: samples,
        sampleInterval: Duration(
          milliseconds: m.readInt('sampleIntervalMs', min: 1, max: 3600000),
        ),
        favourite: false,
      );
    } on FormatException {
      return null;
    }
  }
}
