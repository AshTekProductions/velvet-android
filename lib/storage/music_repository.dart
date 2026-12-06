import 'package:sqlite3/sqlite3.dart';

import '../resonance/resonance_models.dart';
import 'velvet_database.dart';

/// Resonance's library in the encrypted database: sources, tracks (tags and
/// content:// URIs only, never audio), favourites, play history and playlists.
class MusicRepository {
  MusicRepository(this._database);

  final VelvetDatabase _database;
  Database get _db => _database.db;

  // ---- Sources ----

  List<MusicSource> sources() => <MusicSource>[
    for (final Row r in _db.select(
      'SELECT * FROM music_sources ORDER BY kind, name COLLATE NOCASE;',
    ))
      MusicSource(
        uri: r['uri'] as String,
        kind: r['kind'] == 'folder' ? SourceKind.folder : SourceKind.file,
        name: r['name'] as String,
        addedAt: DateTime.fromMillisecondsSinceEpoch(r['added_at'] as int),
        scannedAt: r['scanned_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(r['scanned_at'] as int),
      ),
  ];

  void addSource(String uri, SourceKind kind, String name, {DateTime? now}) {
    _db.execute(
      '''INSERT INTO music_sources (uri, kind, name, added_at) VALUES (?, ?, ?, ?)
         ON CONFLICT(uri) DO UPDATE SET name = excluded.name;''',
      <Object?>[uri, kind.name, name, _ms(now)],
    );
  }

  /// Removes a source and all of its tracks (and their playlist entries).
  void removeSource(String uri) =>
      _db.execute('DELETE FROM music_sources WHERE uri = ?;', <Object?>[uri]);

  void markScanned(String uri, {DateTime? now}) => _db.execute(
    'UPDATE music_sources SET scanned_at = ? WHERE uri = ?;',
    <Object?>[_ms(now), uri],
  );

  // ---- Tracks ----

  List<MusicTrack> tracks() => <MusicTrack>[
    for (final Row r in _db.select('SELECT * FROM music_tracks;')) _track(r),
  ];

  MusicTrack? track(int id) {
    final ResultSet rows = _db.select(
      'SELECT * FROM music_tracks WHERE id = ?;',
      <Object?>[id],
    );
    return rows.isEmpty ? null : _track(rows.first);
  }

  /// Size and modification time of every track in [sourceUri], so a rescan
  /// can skip files that haven't changed.
  Map<String, (int, int)> knownFiles(String sourceUri) => <String, (int, int)>{
    for (final Row r in _db.select(
      'SELECT uri, size, modified FROM music_tracks WHERE source_uri = ?;',
      <Object?>[sourceUri],
    ))
      r['uri'] as String: (r['size'] as int, r['modified'] as int),
  };

  /// Applies indexer results for [sourceUri] atomically. A new file that
  /// matches a missing track by name and size is treated as that track having
  /// moved, so its favourite, history and playlist places are kept.
  /// Returns the number of tracks added or changed.
  int applyScan(String sourceUri, List<ScannedTrack> results, {DateTime? now}) {
    if (results.isEmpty) return 0;
    final int at = _ms(now);
    return _database.transaction(() {
      int changed = 0;
      for (final ScannedTrack t in results) {
        if (t.uri.isEmpty) continue;
        switch (t.status) {
          case 'unchanged':
            _db.execute(
              "UPDATE music_tracks SET status = 'ok' WHERE uri = ? AND status = 'missing';",
              <Object?>[t.uri],
            );
          case 'ok' || 'unreadable':
            final String status = t.status == 'ok' ? 'ok' : 'unreadable';
            final ResultSet existing = _db.select(
              'SELECT id FROM music_tracks WHERE uri = ?;',
              <Object?>[t.uri],
            );
            int? id = existing.isEmpty ? null : existing.first['id'] as int;
            if (id == null && t.size > 0) {
              final ResultSet moved = _db.select(
                "SELECT id FROM music_tracks WHERE status = 'missing' AND display_name = ? AND size = ? LIMIT 1;",
                <Object?>[t.displayName, t.size],
              );
              if (moved.isNotEmpty) id = moved.first['id'] as int;
            }
            final List<Object?> values = <Object?>[
              t.uri,
              sourceUri,
              t.relativePath,
              t.displayName,
              t.size,
              t.modified,
              t.title,
              t.artist,
              t.album,
              t.albumArtist,
              t.genre,
              t.trackNo,
              t.discNo,
              t.year,
              t.durationMs,
              t.mime,
              t.artKey,
              status,
            ];
            if (id == null) {
              _db.execute(
                '''INSERT INTO music_tracks (uri, source_uri, relative_path, display_name, size,
                     modified, title, artist, album, album_artist, genre, track_no, disc_no,
                     year, duration_ms, mime, art_key, status, added_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);''',
                <Object?>[...values, at],
              );
            } else {
              _db.execute(
                '''UPDATE music_tracks SET uri = ?, source_uri = ?, relative_path = ?,
                     display_name = ?, size = ?, modified = ?, title = ?, artist = ?, album = ?,
                     album_artist = ?, genre = ?, track_no = ?, disc_no = ?, year = ?,
                     duration_ms = ?, mime = ?, art_key = ?, status = ? WHERE id = ?;''',
                <Object?>[...values, id],
              );
            }
            changed++;
          default:
            break; // unsupported or denied: nothing to store
        }
      }
      return changed;
    });
  }

  /// After a complete (not cancelled) scan: tracks of [sourceUri] that were
  /// not seen are marked missing (kept, so playlists and favourites survive
  /// if the file comes back).
  int markUnseenMissing(String sourceUri, Set<String> seen) {
    return _database.transaction(() {
      int n = 0;
      for (final Row r in _db.select(
        "SELECT id, uri FROM music_tracks WHERE source_uri = ? AND status != 'missing';",
        <Object?>[sourceUri],
      )) {
        if (!seen.contains(r['uri'])) {
          _db.execute(
            "UPDATE music_tracks SET status = 'missing' WHERE id = ?;",
            <Object?>[r['id']],
          );
          n++;
        }
      }
      return n;
    });
  }

  void setStatus(int id, TrackStatus status) => _db.execute(
    'UPDATE music_tracks SET status = ? WHERE id = ?;',
    <Object?>[status.name, id],
  );

  /// Availability check results: unavailable → missing; available again → ok
  /// (only for tracks marked missing, never for unreadable ones).
  void applyAvailability(Map<String, bool> available) {
    _database.transaction(() {
      for (final MapEntry<String, bool> e in available.entries) {
        if (e.value) {
          _db.execute(
            "UPDATE music_tracks SET status = 'ok' WHERE uri = ? AND status = 'missing';",
            <Object?>[e.key],
          );
        } else {
          _db.execute(
            "UPDATE music_tracks SET status = 'missing' WHERE uri = ?;",
            <Object?>[e.key],
          );
        }
      }
    });
  }

  void setFavourite(int id, bool favourite) => _db.execute(
    'UPDATE music_tracks SET favourite = ? WHERE id = ?;',
    <Object?>[favourite ? 1 : 0, id],
  );

  void markPlayed(int id, {DateTime? now}) => _db.execute(
    'UPDATE music_tracks SET play_count = play_count + 1, last_played_at = ? WHERE id = ?;',
    <Object?>[_ms(now), id],
  );

  void setResume(int id, int? positionMs) => _db.execute(
    'UPDATE music_tracks SET resume_ms = ? WHERE id = ?;',
    <Object?>[positionMs, id],
  );

  void removeTrack(int id) =>
      _db.execute('DELETE FROM music_tracks WHERE id = ?;', <Object?>[id]);

  Set<String> artKeys() => <String>{
    for (final Row r in _db.select(
      'SELECT DISTINCT art_key FROM music_tracks WHERE art_key IS NOT NULL;',
    ))
      r['art_key'] as String,
  };

  // ---- Playlists ----

  List<Playlist> playlists() {
    final Map<int, List<int>> items = <int, List<int>>{};
    for (final Row r in _db.select(
      'SELECT playlist_id, track_id FROM music_playlist_items ORDER BY playlist_id, position;',
    )) {
      (items[r['playlist_id'] as int] ??= <int>[]).add(r['track_id'] as int);
    }
    return <Playlist>[
      for (final Row r in _db.select(
        'SELECT * FROM music_playlists ORDER BY name COLLATE NOCASE;',
      ))
        Playlist(
          id: r['id'] as int,
          name: r['name'] as String,
          trackIds: items[r['id'] as int] ?? const <int>[],
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            r['updated_at'] as int,
          ),
        ),
    ];
  }

  /// Throws [ArgumentError] if the name is empty or already used.
  int createPlaylist(String name, {DateTime? now}) {
    final String n = _validName(name);
    if (_nameTaken(n, null)) {
      throw ArgumentError('A playlist named "$n" exists');
    }
    final int at = _ms(now);
    _db.execute(
      'INSERT INTO music_playlists (name, created_at, updated_at) VALUES (?, ?, ?);',
      <Object?>[n, at, at],
    );
    return _db.lastInsertRowId;
  }

  void renamePlaylist(int id, String name, {DateTime? now}) {
    final String n = _validName(name);
    if (_nameTaken(n, id)) {
      throw ArgumentError('A playlist named "$n" exists');
    }
    _db.execute(
      'UPDATE music_playlists SET name = ?, updated_at = ? WHERE id = ?;',
      <Object?>[n, _ms(now), id],
    );
  }

  void deletePlaylist(int id) =>
      _db.execute('DELETE FROM music_playlists WHERE id = ?;', <Object?>[id]);

  /// Replaces the playlist's contents (order matters; duplicates allowed).
  void setPlaylistTracks(int id, List<int> trackIds, {DateTime? now}) {
    _database.transaction(() {
      _db.execute(
        'DELETE FROM music_playlist_items WHERE playlist_id = ?;',
        <Object?>[id],
      );
      for (int i = 0; i < trackIds.length; i++) {
        _db.execute(
          'INSERT INTO music_playlist_items (playlist_id, position, track_id) VALUES (?, ?, ?);',
          <Object?>[id, i, trackIds[i]],
        );
      }
      _db.execute(
        'UPDATE music_playlists SET updated_at = ? WHERE id = ?;',
        <Object?>[_ms(now), id],
      );
    });
  }

  void addToPlaylist(int id, List<int> trackIds, {DateTime? now}) {
    final List<int> current = playlists()
        .firstWhere(
          (Playlist p) => p.id == id,
          orElse: () => throw ArgumentError('No playlist $id'),
        )
        .trackIds;
    setPlaylistTracks(id, <int>[...current, ...trackIds], now: now);
  }

  // ---- Everything ----

  /// Deletes the whole library: sources, tracks, playlists.
  void clearAll() {
    _database.transaction(() {
      _db.execute('DELETE FROM music_playlist_items;');
      _db.execute('DELETE FROM music_playlists;');
      _db.execute('DELETE FROM music_tracks;');
      _db.execute('DELETE FROM music_sources;');
    });
  }

  ({int tracks, int playlists, int sources}) counts() {
    int c(String table) =>
        _db.select('SELECT count(*) AS n FROM $table;').first['n'] as int;
    return (
      tracks: c('music_tracks'),
      playlists: c('music_playlists'),
      sources: c('music_sources'),
    );
  }

  bool _nameTaken(String name, int? except) => _db.select(
    'SELECT id FROM music_playlists WHERE name = ? COLLATE NOCASE AND id IS NOT ?;',
    <Object?>[name, except],
  ).isNotEmpty;

  static String _validName(String name) {
    final String n = name.trim();
    if (n.isEmpty || n.length > 80) {
      throw ArgumentError('Invalid playlist name');
    }
    return n;
  }

  static int _ms(DateTime? now) =>
      (now ?? DateTime.now()).millisecondsSinceEpoch;

  static MusicTrack _track(Row r) => MusicTrack(
    id: r['id'] as int,
    uri: r['uri'] as String,
    sourceUri: r['source_uri'] as String,
    relativePath: r['relative_path'] as String,
    displayName: r['display_name'] as String,
    size: r['size'] as int,
    modified: r['modified'] as int,
    title: r['title'] as String?,
    artist: r['artist'] as String?,
    album: r['album'] as String?,
    albumArtist: r['album_artist'] as String?,
    genre: r['genre'] as String?,
    trackNo: r['track_no'] as int?,
    discNo: r['disc_no'] as int?,
    year: r['year'] as int?,
    durationMs: r['duration_ms'] as int?,
    mime: r['mime'] as String?,
    artKey: r['art_key'] as String?,
    status: switch (r['status']) {
      'missing' => TrackStatus.missing,
      'unreadable' => TrackStatus.unreadable,
      _ => TrackStatus.ok,
    },
    favourite: r['favourite'] == 1,
    playCount: r['play_count'] as int,
    lastPlayedAt: r['last_played_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(r['last_played_at'] as int),
    resumeMs: r['resume_ms'] as int?,
    addedAt: DateTime.fromMillisecondsSinceEpoch(r['added_at'] as int),
  );
}
