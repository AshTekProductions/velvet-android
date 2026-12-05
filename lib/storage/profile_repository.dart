import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../core/json_read.dart';
import '../engine/pattern_spec.dart';
import '../engine/session_preferences.dart';
import '../learning/preference_learner.dart';
import '../profiles/profile.dart';
import '../safety/safety_limits.dart';
import 'velvet_database.dart';

class ProfileNameTakenException implements Exception {
  const ProfileNameTakenException();
}

class LastProfileException implements Exception {
  const LastProfileException();
}

/// Profiles and their (profile-scoped) learning data.
class ProfileRepository {
  ProfileRepository(this._database);

  final VelvetDatabase _database;
  Database get _db => _database.db;

  static const int maxProfiles = 24;
  static const int maxFeedbackPerProfile = 2000;

  List<Profile> list() => _db
      .select('SELECT * FROM profiles ORDER BY created_at, id;')
      .map(_fromRow)
      .toList(growable: false);

  Profile? byId(int id) {
    final ResultSet rows = _db.select(
      'SELECT * FROM profiles WHERE id = ?;',
      <Object?>[id],
    );
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  Profile create({
    required String name,
    ProfileEmblem? emblem,
    ProfileColour colour = ProfileColour.crimson,
    SessionPreferences preferences = SessionPreferences.defaults,
    ProfileBoundaries boundaries = ProfileBoundaries.none,
    bool minimalSessionView = false,
    DateTime? now,
  }) {
    final String? clean = Profile.normaliseName(name);
    if (clean == null) throw ArgumentError.value(name, 'name');
    if (!boundaries.isValid || !preferences.isValid) {
      throw ArgumentError('Invalid profile settings');
    }
    if (list().length >= maxProfiles) throw StateError('Too many profiles');
    if (_nameExists(clean, exceptId: null)) {
      throw const ProfileNameTakenException();
    }
    final int ts = (now ?? DateTime.now()).millisecondsSinceEpoch;
    _db.execute(
      '''INSERT INTO profiles (name, emblem, colour, preferences_json, boundaries_json,
           minimal_view, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?);''',
      <Object?>[
        clean,
        emblem?.name,
        colour.name,
        jsonEncode(preferences.toJson()),
        jsonEncode(boundaries.toJson()),
        minimalSessionView ? 1 : 0,
        ts,
        ts,
      ],
    );
    return byId(_db.lastInsertRowId)!;
  }

  /// Saves edits to an existing profile (name, look, preferences, boundaries).
  void update(Profile profile, {DateTime? now}) {
    final String? clean = Profile.normaliseName(profile.name);
    if (clean == null) throw ArgumentError.value(profile.name, 'name');
    if (!profile.boundaries.isValid || !profile.preferences.isValid) {
      throw ArgumentError('Invalid profile settings');
    }
    if (_nameExists(clean, exceptId: profile.id)) {
      throw const ProfileNameTakenException();
    }
    _db.execute(
      '''UPDATE profiles SET name = ?, emblem = ?, colour = ?, preferences_json = ?,
           boundaries_json = ?, minimal_view = ?, updated_at = ? WHERE id = ?;''',
      <Object?>[
        clean,
        profile.emblem?.name,
        profile.colour.name,
        jsonEncode(profile.preferences.toJson()),
        jsonEncode(profile.boundaries.toJson()),
        profile.minimalSessionView ? 1 : 0,
        (now ?? DateTime.now()).millisecondsSinceEpoch,
        profile.id,
      ],
    );
  }

  /// Copies settings (never learning data) into a new profile.
  Profile duplicate(int id, String newName) {
    final Profile source = byId(id) ?? (throw StateError('No such profile'));
    return create(
      name: newName,
      emblem: source.emblem,
      colour: source.colour,
      preferences: source.preferences,
      boundaries: source.boundaries,
      minimalSessionView: source.minimalSessionView,
    );
  }

  /// Explicitly copy preferences from one profile into another.
  void copyPreferences({required int fromId, required int toId}) {
    final Profile from = byId(fromId) ?? (throw StateError('No such profile'));
    final Profile to = byId(toId) ?? (throw StateError('No such profile'));
    update(to.copyWith(preferences: from.preferences));
  }

  /// Deletes a profile and its learning data. Archive entries remain, unassigned.
  void delete(int id) {
    if (list().length <= 1) throw const LastProfileException();
    _database.transaction(() {
      _db.execute(
        'DELETE FROM feedback_events WHERE profile_id = ?;',
        <Object?>[id],
      );
      _db.execute(
        'UPDATE sessions SET profile_id = NULL WHERE profile_id = ?;',
        <Object?>[id],
      );
      _db.execute('DELETE FROM profiles WHERE id = ?;', <Object?>[id]);
    });
  }

  // ---- Learning (per profile) --------------------------------------------

  void addFeedback(int profileId, FeedbackEvent e, {String? sessionId}) {
    _db.execute(
      '''INSERT INTO feedback_events (profile_id, session_id, created_at, kind, style,
           waveform, flow, rating, motor_count) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);''',
      <Object?>[
        profileId,
        sessionId,
        e.createdAt.millisecondsSinceEpoch,
        e.kind.name,
        e.style.name,
        e.waveform.name,
        e.flow.name,
        e.rating,
        e.motorCount,
      ],
    );
    // Bounded: keep only the newest events per profile.
    _db.execute(
      '''DELETE FROM feedback_events WHERE profile_id = ? AND id NOT IN (
           SELECT id FROM feedback_events WHERE profile_id = ?
           ORDER BY created_at DESC, id DESC LIMIT ?);''',
      <Object?>[profileId, profileId, maxFeedbackPerProfile],
    );
  }

  List<FeedbackEvent> feedbackFor(int profileId) => _db
      .select(
        'SELECT * FROM feedback_events WHERE profile_id = ? ORDER BY created_at;',
        <Object?>[profileId],
      )
      .map(_feedbackFromRow)
      .toList(growable: false);

  void resetLearning(int profileId) {
    _db.execute('DELETE FROM feedback_events WHERE profile_id = ?;', <Object?>[
      profileId,
    ]);
  }

  void resetAllLearning() {
    _db.execute('DELETE FROM feedback_events;');
  }

  bool _nameExists(String name, {required int? exceptId}) {
    final ResultSet rows = _db.select(
      'SELECT id FROM profiles WHERE lower(name) = lower(?) AND id IS NOT ?;',
      <Object?>[name, exceptId],
    );
    return rows.isNotEmpty;
  }

  Profile _fromRow(Row r) {
    final String? emblem = r['emblem'] as String?;
    return Profile(
      id: r['id'] as int,
      name: r['name'] as String,
      emblem: emblem == null ? null : ProfileEmblem.values.byName(emblem),
      colour: ProfileColour.values.byName(r['colour'] as String),
      preferences: SessionPreferences.fromJson(
        asJsonMap(jsonDecode(r['preferences_json'] as String), 'preferences'),
      ),
      boundaries: ProfileBoundaries.fromJson(
        asJsonMap(jsonDecode(r['boundaries_json'] as String), 'boundaries'),
      ),
      minimalSessionView: (r['minimal_view'] as int) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
    );
  }

  FeedbackEvent _feedbackFromRow(Row r) => FeedbackEvent(
    kind: FeedbackKind.values.byName(r['kind'] as String),
    style: IntensityStyle.values.byName(r['style'] as String),
    waveform: Waveform.values.byName(r['waveform'] as String),
    flow: PatternFlow.values.byName(r['flow'] as String),
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    rating: r['rating'] as int?,
    motorCount: r['motor_count'] as int?,
  );
}
