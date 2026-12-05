import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import '../core/json_read.dart';
import '../engine/core_state.dart';
import '../engine/pattern_spec.dart';
import 'velvet_database.dart';

/// A completed session as stored in the private archive.
@immutable
class SessionEntry {
  const SessionEntry({
    required this.id,
    required this.name,
    required this.startedAt,
    required this.duration,
    required this.durationApproximate,
    required this.stopReason,
    required this.stopConfirmation,
    required this.peakPercent,
    required this.averagePercent,
    required this.samples,
    required this.sampleInterval,
    required this.favourite,
    this.profileId,
    this.spec,
    this.deviceModel,
    this.rating,
    this.liked,
    this.notes,
    this.channels = const <ChannelTrace>[],
  });

  final String id;
  final String name;
  final int? profileId;
  final DateTime startedAt;
  final Duration duration;
  final bool durationApproximate;
  final StopReason stopReason;
  final StopConfirmation stopConfirmation;
  final PatternSpec? spec;
  final String? deviceModel;
  final int peakPercent;
  final int averagePercent;

  /// Recorded commanded output 0..100, one value per [sampleInterval].
  final Uint8List samples;
  final Duration sampleInterval;
  final int? rating;

  /// true = liked, false = disliked, null = no opinion given.
  final bool? liked;
  final String? notes;
  final bool favourite;

  /// Per-motor recordings for multi-motor devices, on the same time base as
  /// [samples] (which then holds the strongest motor). Empty for single-motor
  /// devices and for sessions recorded before Velvet 1.3.
  final List<ChannelTrace> channels;

  /// Motors the session drove, if known: the channel count for multi-motor
  /// recordings, 1 for any other session with a recorded device.
  int? get motorCount =>
      channels.isNotEmpty ? channels.length : (deviceModel == null ? null : 1);

  /// The same entry attributed to [newProfileId].
  SessionEntry withProfileId(int? newProfileId) => SessionEntry(
    id: id,
    name: name,
    profileId: newProfileId,
    startedAt: startedAt,
    duration: duration,
    durationApproximate: durationApproximate,
    stopReason: stopReason,
    stopConfirmation: stopConfirmation,
    spec: spec,
    deviceModel: deviceModel,
    peakPercent: peakPercent,
    averagePercent: averagePercent,
    samples: samples,
    sampleInterval: sampleInterval,
    rating: rating,
    liked: liked,
    notes: notes,
    favourite: favourite,
    channels: channels,
  );
}

/// What one motor of a multi-motor device was commanded to do. Recorded data only.
@immutable
class ChannelTrace {
  const ChannelTrace({
    required this.label,
    required this.peakPercent,
    required this.averagePercent,
    required this.samples,
  });

  /// Most motors a recording may hold (native MAX_ACTUATOR_CHANNELS).
  static const int maxChannels = 8;

  final String label;
  final int peakPercent;
  final int averagePercent;

  /// 0..100, one value per [SessionEntry.sampleInterval].
  final Uint8List samples;

  JsonMap toJson() => <String, Object?>{
    'label': label,
    'peakPercent': peakPercent,
    'averagePercent': averagePercent,
    'samples': samples.toList(),
  };

  static ChannelTrace fromJson(JsonMap m) => ChannelTrace(
    label: m.readString('label', maxLength: 32),
    peakPercent: m.readInt('peakPercent', min: 0, max: 100),
    averagePercent: m.readInt('averagePercent', min: 0, max: 100),
    samples: readPercentSamples(m['samples'], 'channel samples'),
  );

  /// Strictly reads an optional list of traces. Every trace must cover
  /// exactly [sampleCount] points, so they line up with the overall graph.
  static List<ChannelTrace> listFromJson(Object? raw, int sampleCount) {
    if (raw == null) return const <ChannelTrace>[];
    final List<Object?> list = asJsonList(raw, 'channels');
    if (list.length < 2 || list.length > maxChannels) {
      throw const FormatException('Bad channel count');
    }
    final List<ChannelTrace> traces = list
        .map((Object? c) => fromJson(asJsonMap(c, 'channel')))
        .toList(growable: false);
    if (traces.any((ChannelTrace t) => t.samples.length != sampleCount)) {
      throw const FormatException('Channel samples do not line up');
    }
    return List<ChannelTrace>.unmodifiable(traces);
  }
}

/// Reads 0..100 integer samples (at most 4000), throwing on anything else.
Uint8List readPercentSamples(Object? raw, String what) {
  final List<Object?> list = asJsonList(raw, what);
  if (list.length > 4000) throw FormatException('Too many $what');
  final Uint8List out = Uint8List(list.length);
  for (int i = 0; i < list.length; i++) {
    final Object? v = list[i];
    if (v is! int || v < 0 || v > 100) throw FormatException('Bad $what');
    out[i] = v;
  }
  return out;
}

enum ArchiveFilter { all, liked, disliked, favourites }

class SessionRepository {
  SessionRepository(this._database);

  final VelvetDatabase _database;
  Database get _db => _database.db;

  static const int maxNotesLength = 1000;

  /// Insert a finished session. Idempotent on [SessionEntry.id].
  void insert(SessionEntry e) {
    _db.execute(
      '''INSERT OR IGNORE INTO sessions (id, name, profile_id, started_at, duration_ms,
           duration_approximate, stop_reason, stop_confirmation, spec_json, device_model,
           peak_percent, average_percent, samples, sample_interval_ms, rating, liked,
           notes, favourite, channels_json)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);''',
      <Object?>[
        e.id,
        e.name,
        e.profileId,
        e.startedAt.millisecondsSinceEpoch,
        e.duration.inMilliseconds,
        e.durationApproximate ? 1 : 0,
        e.stopReason.name,
        e.stopConfirmation.name,
        e.spec == null ? null : jsonEncode(e.spec!.toWire()),
        e.deviceModel,
        e.peakPercent,
        e.averagePercent,
        e.samples,
        e.sampleInterval.inMilliseconds,
        e.rating,
        e.liked == null ? null : (e.liked! ? 1 : -1),
        e.notes,
        e.favourite ? 1 : 0,
        e.channels.isEmpty
            ? null
            : jsonEncode(
                e.channels.map((ChannelTrace c) => c.toJson()).toList(),
              ),
      ],
    );
  }

  List<SessionEntry> list({
    ArchiveFilter filter = ArchiveFilter.all,
    int? profileId,
    int limit = 200,
    int offset = 0,
  }) {
    final List<String> where = <String>[];
    final List<Object?> args = <Object?>[];
    switch (filter) {
      case ArchiveFilter.all:
        break;
      case ArchiveFilter.liked:
        where.add('(liked = 1 OR rating >= 4)');
      case ArchiveFilter.disliked:
        where.add('(liked = -1 OR rating <= 2)');
      case ArchiveFilter.favourites:
        where.add('favourite = 1');
    }
    if (profileId != null) {
      where.add('profile_id = ?');
      args.add(profileId);
    }
    final String clause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final ResultSet rows = _db.select(
      'SELECT * FROM sessions $clause ORDER BY started_at DESC LIMIT ? OFFSET ?;',
      <Object?>[...args, limit, offset],
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  SessionEntry? byId(String id) {
    final ResultSet rows = _db.select(
      'SELECT * FROM sessions WHERE id = ?;',
      <Object?>[id],
    );
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  /// Number of sessions so far whose name begins with [title], for "Slow Burn #12".
  int countWithTitle(String title) {
    final ResultSet rows = _db.select(
      "SELECT count(*) AS n FROM sessions WHERE name LIKE ? ESCAPE '\\';",
      <Object?>['${title.replaceAll('%', r'\%').replaceAll('_', r'\_')} #%'],
    );
    return rows.first['n'] as int;
  }

  /// Total session time that started on or after [since], across every
  /// profile. Used for the optional daily limit.
  Duration usedSince(DateTime since) {
    final ResultSet rows = _db.select(
      'SELECT COALESCE(SUM(duration_ms), 0) AS total FROM sessions WHERE started_at >= ?;',
      <Object?>[since.millisecondsSinceEpoch],
    );
    return Duration(milliseconds: rows.first['total'] as int);
  }

  /// Sessions started on or after [since], across all profiles.
  int countSince(DateTime since) {
    final ResultSet rows = _db.select(
      'SELECT count(*) AS n FROM sessions WHERE started_at >= ?;',
      <Object?>[since.millisecondsSinceEpoch],
    );
    return rows.first['n'] as int;
  }

  void setFeedback(String id, {int? rating, bool? liked, String? notes}) {
    if (rating != null && (rating < 1 || rating > 5)) {
      throw ArgumentError.value(rating, 'rating');
    }
    final String? trimmed = notes?.trim();
    _db.execute(
      'UPDATE sessions SET rating = ?, liked = ?, notes = ? WHERE id = ?;',
      <Object?>[
        rating,
        liked == null ? null : (liked ? 1 : -1),
        (trimmed == null || trimmed.isEmpty)
            ? null
            : trimmed.substring(0, trimmed.length.clamp(0, maxNotesLength)),
        id,
      ],
    );
  }

  void setFavourite(String id, bool favourite) {
    _db.execute('UPDATE sessions SET favourite = ? WHERE id = ?;', <Object?>[
      favourite ? 1 : 0,
      id,
    ]);
  }

  /// Deletes one entry. Feedback it produced stays in learning (its link is
  /// cleared); learning is reset separately.
  void delete(String id) {
    _db.execute('DELETE FROM sessions WHERE id = ?;', <Object?>[id]);
  }

  /// Clears the archive only. Settings, profiles and learning are untouched.
  void clearAll() {
    _db.execute('DELETE FROM sessions;');
  }

  /// Traces were validated before they were stored. If one is somehow
  /// damaged, the entry is still shown with its overall graph rather than
  /// making the archive unreadable.
  static List<ChannelTrace> _channelsFromColumn(String? json, int sampleCount) {
    if (json == null) return const <ChannelTrace>[];
    try {
      return ChannelTrace.listFromJson(jsonDecode(json), sampleCount);
    } on FormatException {
      return const <ChannelTrace>[];
    }
  }

  SessionEntry _fromRow(Row r) {
    final String? specJson = r['spec_json'] as String?;
    final int? liked = r['liked'] as int?;
    final String? channelsJson = r['channels_json'] as String?;
    final Uint8List samples = r['samples'] as Uint8List;
    return SessionEntry(
      id: r['id'] as String,
      name: r['name'] as String,
      profileId: r['profile_id'] as int?,
      startedAt: DateTime.fromMillisecondsSinceEpoch(r['started_at'] as int),
      duration: Duration(milliseconds: r['duration_ms'] as int),
      durationApproximate: (r['duration_approximate'] as int) == 1,
      stopReason: StopReason.values.byName(r['stop_reason'] as String),
      stopConfirmation: StopConfirmation.values.byName(
        r['stop_confirmation'] as String,
      ),
      spec: specJson == null
          ? null
          : PatternSpec.fromWire(asJsonMap(jsonDecode(specJson), 'spec')),
      deviceModel: r['device_model'] as String?,
      peakPercent: r['peak_percent'] as int,
      averagePercent: r['average_percent'] as int,
      samples: samples,
      sampleInterval: Duration(milliseconds: r['sample_interval_ms'] as int),
      rating: r['rating'] as int?,
      liked: liked == null ? null : liked == 1,
      notes: r['notes'] as String?,
      favourite: (r['favourite'] as int) == 1,
      channels: _channelsFromColumn(channelsJson, samples.length),
    );
  }
}
