import 'package:sqlite3/sqlite3.dart';

/// Raised when the database exists but cannot be opened (wrong or lost key,
/// or a damaged file). Velvet never deletes data in response; the user decides.
class DatabaseUnavailableException implements Exception {
  const DatabaseUnavailableException(this.reason);

  final String reason;

  @override
  String toString() => 'DatabaseUnavailableException($reason)';
}

typedef Migration = void Function(Database db);

/// Encrypted, versioned SQLite database (SQLite3MultipleCiphers).
///
/// Schema changes are append-only [migrations]; each runs in its own
/// transaction together with the `user_version` bump, so an interrupted
/// upgrade leaves the previous version intact.
class VelvetDatabase {
  VelvetDatabase._(this.db);

  final Database db;

  static const int schemaVersion = 5;

  /// Opens (creating if needed) the database at [path], keyed with [hexKey]
  /// (64 hex chars). Pass null only in tests that use plain SQLite.
  static VelvetDatabase open(
    String path, {
    required String? hexKey,
    List<Migration> migrations = defaultMigrations,
  }) {
    final Database db = sqlite3.open(path);
    try {
      if (hexKey != null) {
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hexKey)) {
          throw const DatabaseUnavailableException('invalid-key-format');
        }
        db.execute("PRAGMA hexkey = '$hexKey';");
      }
      // Fails here if the key is wrong or the file is not a database.
      db.select('SELECT count(*) FROM sqlite_master;');
    } on SqliteException {
      db.close();
      throw const DatabaseUnavailableException('cannot-decrypt');
    } on DatabaseUnavailableException {
      db.close();
      rethrow;
    }
    db.execute('PRAGMA foreign_keys = ON;');
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA synchronous = NORMAL;');
    final VelvetDatabase velvet = VelvetDatabase._(db);
    velvet._migrate(migrations);
    return velvet;
  }

  /// For tests: an in-memory database.
  static VelvetDatabase inMemory({
    List<Migration> migrations = defaultMigrations,
  }) {
    final VelvetDatabase velvet = VelvetDatabase._(sqlite3.openInMemory());
    velvet.db.execute('PRAGMA foreign_keys = ON;');
    velvet._migrate(migrations);
    return velvet;
  }

  int get version => db.userVersion;

  void _migrate(List<Migration> migrations) {
    final int current = db.userVersion;
    if (current > migrations.length) {
      // Written by a newer Velvet. Refuse rather than risk damaging it.
      throw const DatabaseUnavailableException('newer-schema');
    }
    for (int v = current; v < migrations.length; v++) {
      transaction(() {
        migrations[v](db);
        db.userVersion = v + 1;
      });
    }
  }

  /// Runs [body] atomically. Any exception rolls back every change made in it.
  T transaction<T>(T Function() body) {
    db.execute('BEGIN IMMEDIATE;');
    try {
      final T result = body();
      db.execute('COMMIT;');
      return result;
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  void close() => db.close();
}

/// v1: settings, sessions, feedback, devices.
void _migrationV1(Database db) {
  db.execute('''
    CREATE TABLE settings (
      key TEXT PRIMARY KEY NOT NULL,
      value TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    ) STRICT;
  ''');
  db.execute('''
    CREATE TABLE sessions (
      id TEXT PRIMARY KEY NOT NULL,
      name TEXT NOT NULL,
      started_at INTEGER NOT NULL,
      duration_ms INTEGER NOT NULL,
      duration_approximate INTEGER NOT NULL DEFAULT 0,
      stop_reason TEXT NOT NULL,
      stop_confirmation TEXT NOT NULL,
      spec_json TEXT,
      device_model TEXT,
      peak_percent INTEGER NOT NULL,
      average_percent INTEGER NOT NULL,
      samples BLOB NOT NULL,
      sample_interval_ms INTEGER NOT NULL,
      rating INTEGER CHECK (rating BETWEEN 1 AND 5),
      liked INTEGER CHECK (liked IN (-1, 1)),
      notes TEXT,
      favourite INTEGER NOT NULL DEFAULT 0
    ) STRICT;
  ''');
  db.execute('CREATE INDEX idx_sessions_started ON sessions(started_at);');
  db.execute('''
    CREATE TABLE feedback_events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      session_id TEXT REFERENCES sessions(id) ON DELETE SET NULL,
      created_at INTEGER NOT NULL,
      kind TEXT NOT NULL,
      style TEXT NOT NULL,
      waveform TEXT NOT NULL,
      flow TEXT NOT NULL,
      rating INTEGER
    ) STRICT;
  ''');
  db.execute('''
    CREATE TABLE devices (
      address TEXT PRIMARY KEY NOT NULL,
      advertised_name TEXT,
      model_name TEXT,
      protocol TEXT NOT NULL,
      last_connected_at INTEGER NOT NULL
    ) STRICT;
  ''');
}

/// v2: optional personal profiles. Existing sessions and feedback are
/// assigned to a default profile so nothing is lost.
void _migrationV2(Database db) {
  db.execute('''
    CREATE TABLE profiles (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      emblem TEXT,
      colour TEXT NOT NULL,
      preferences_json TEXT NOT NULL,
      boundaries_json TEXT NOT NULL,
      minimal_view INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    ) STRICT;
  ''');
  final int now = DateTime.now().millisecondsSinceEpoch;
  db.execute(
    '''INSERT INTO profiles (id, name, emblem, colour, preferences_json,
         boundaries_json, minimal_view, created_at, updated_at)
       VALUES (1, 'Velvet', 'moon', 'crimson', ?, '{}', 0, ?, ?);''',
    <Object?>[_defaultPreferencesJson, now, now],
  );
  db.execute(
    'ALTER TABLE sessions ADD COLUMN profile_id INTEGER REFERENCES profiles(id) ON DELETE SET NULL;',
  );
  db.execute(
    'ALTER TABLE feedback_events ADD COLUMN profile_id INTEGER REFERENCES profiles(id) ON DELETE CASCADE;',
  );
  db.execute('UPDATE sessions SET profile_id = 1;');
  db.execute('UPDATE feedback_events SET profile_id = 1;');
  db.execute(
    'CREATE INDEX idx_feedback_profile ON feedback_events(profile_id, created_at);',
  );
  db.execute('CREATE INDEX idx_sessions_profile ON sessions(profile_id);');
}

/// v3 (Velvet 1.3): multi-motor history. Both columns are nullable and
/// additive, so every existing row keeps its meaning: sessions without
/// channel traces are single-motor (or pre-1.3) recordings, and feedback
/// without a motor count counts fully for every device.
void _migrationV3(Database db) {
  db.execute('ALTER TABLE sessions ADD COLUMN channels_json TEXT;');
  db.execute(
    'ALTER TABLE feedback_events ADD COLUMN motor_count INTEGER '
    'CHECK (motor_count IS NULL OR motor_count BETWEEN 1 AND 8);',
  );
}

/// v4 (Velvet 1.4): Resonance music library. New tables only; nothing existing
/// changes. Audio files are never stored: only their content:// URIs, tags and
/// an artwork cache key. Deleting a source removes its tracks, and with them
/// their playlist entries.
void _migrationV4(Database db) {
  db.execute('''
    CREATE TABLE music_sources (
      uri TEXT PRIMARY KEY NOT NULL,
      kind TEXT NOT NULL CHECK (kind IN ('folder', 'file')),
      name TEXT NOT NULL,
      added_at INTEGER NOT NULL,
      scanned_at INTEGER
    ) STRICT;
  ''');
  db.execute('''
    CREATE TABLE music_tracks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      uri TEXT NOT NULL UNIQUE,
      source_uri TEXT NOT NULL REFERENCES music_sources(uri) ON DELETE CASCADE,
      relative_path TEXT NOT NULL DEFAULT '',
      display_name TEXT NOT NULL,
      size INTEGER NOT NULL DEFAULT -1,
      modified INTEGER NOT NULL DEFAULT 0,
      title TEXT,
      artist TEXT,
      album TEXT,
      album_artist TEXT,
      genre TEXT,
      track_no INTEGER,
      disc_no INTEGER,
      year INTEGER,
      duration_ms INTEGER,
      mime TEXT,
      art_key TEXT,
      status TEXT NOT NULL DEFAULT 'ok' CHECK (status IN ('ok', 'missing', 'unreadable')),
      favourite INTEGER NOT NULL DEFAULT 0,
      play_count INTEGER NOT NULL DEFAULT 0,
      last_played_at INTEGER,
      resume_ms INTEGER,
      added_at INTEGER NOT NULL
    ) STRICT;
  ''');
  db.execute(
    'CREATE INDEX idx_music_tracks_source ON music_tracks(source_uri);',
  );
  db.execute(
    'CREATE INDEX idx_music_tracks_played ON music_tracks(last_played_at);',
  );
  db.execute('''
    CREATE TABLE music_playlists (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    ) STRICT;
  ''');
  db.execute('''
    CREATE TABLE music_playlist_items (
      playlist_id INTEGER NOT NULL REFERENCES music_playlists(id) ON DELETE CASCADE,
      position INTEGER NOT NULL,
      track_id INTEGER NOT NULL REFERENCES music_tracks(id) ON DELETE CASCADE,
      PRIMARY KEY (playlist_id, position)
    ) STRICT;
  ''');
}

/// v5 (Velvet 1.5): Echo voice cues. New tables only; nothing existing
/// changes. Each profile has its own consent, settings and recordings, and
/// deleting a profile deletes them. The audio itself is a private copy in
/// app storage, named by [echo_recordings.file_name]; the database never
/// holds audio. Echo is off for every profile until its own consent.
void _migrationV5(Database db) {
  db.execute('''
    CREATE TABLE echo_profiles (
      profile_id INTEGER PRIMARY KEY REFERENCES profiles(id) ON DELETE CASCADE,
      consented_at INTEGER,
      settings_json TEXT NOT NULL DEFAULT '{}'
    ) STRICT;
  ''');
  db.execute('''
    CREATE TABLE echo_recordings (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      profile_id INTEGER NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      file_name TEXT NOT NULL UNIQUE,
      duration_ms INTEGER NOT NULL CHECK (duration_ms > 0),
      volume_percent INTEGER NOT NULL DEFAULT 100 CHECK (volume_percent BETWEEN 0 AND 100),
      preview_percent INTEGER NOT NULL DEFAULT 10 CHECK (preview_percent BETWEEN 0 AND 100),
      trim_start_ms INTEGER NOT NULL DEFAULT 0 CHECK (trim_start_ms >= 0),
      trim_end_ms INTEGER CHECK (trim_end_ms IS NULL OR trim_end_ms > trim_start_ms),
      peak_db REAL,
      rms_db REAL,
      created_at INTEGER NOT NULL
    ) STRICT;
  ''');
  db.execute(
    'CREATE INDEX idx_echo_recordings_profile ON echo_recordings(profile_id, name);',
  );
}

const String _defaultPreferencesJson =
    '{"style":"slowBuild","waveform":"fluctuating","flow":"wave",'
    '"mode":"adaptive","startingIntensityPercent":60}';

const List<Migration> defaultMigrations = <Migration>[
  _migrationV1,
  _migrationV2,
  _migrationV3,
  _migrationV4,
  _migrationV5,
];
