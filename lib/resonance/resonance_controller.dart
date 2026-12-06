import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../storage/music_repository.dart';
import '../storage/settings_repository.dart';
import 'resonance_bridge.dart';
import 'resonance_models.dart';

enum TrackSort {
  title('Title'),
  artist('Artist'),
  album('Album'),
  added('Recently added'),
  played('Recently played'),
  plays('Most played'),
  duration('Length');

  const TrackSort(this.label);
  final String label;
}

enum TrackFilter { all, favourites, unavailable }

/// One album: tracks sharing album and album artist, in disc/track order.
class AlbumGroup {
  AlbumGroup(this.key, this.name, this.artist, this.tracks);
  final String key;
  final String name;
  final String artist;
  final List<MusicTrack> tracks;
  String? get artKey => tracks
      .map((MusicTrack t) => t.artKey)
      .firstWhere((String? k) => k != null, orElse: () => null);
  int? get year => tracks
      .map((MusicTrack t) => t.year)
      .firstWhere((int? y) => y != null, orElse: () => null);
}

/// A message for the person (shown once, e.g. as a snackbar).
class ResonanceNotice {
  const ResonanceNotice(this.seq, this.text);
  final int seq;
  final String text;
}

/// Resonance: the music library, the player and their settings.
///
/// Entirely separate from sessions and devices. Nothing here can start,
/// resume or stop a device session, and no session code calls into it except
/// to show the compact controls. Music and device control are managed
/// independently by design (docs/RESONANCE.md).
class ResonanceController extends ChangeNotifier {
  ResonanceController({
    required ResonanceBridge bridge,
    required MusicRepository repository,
    required SettingsRepository settings,
    DateTime Function()? clock,
  }) : _bridge = bridge,
       _repo = repository,
       _settingsRepo = settings,
       _clock = clock ?? DateTime.now;

  final ResonanceBridge _bridge;
  final MusicRepository _repo;
  final SettingsRepository _settingsRepo;
  final DateTime Function() _clock;

  /// Tracks at least this long get their position remembered between plays.
  static const int longTrackMs = 15 * 60 * 1000;

  /// Android allows an app about 512 lasting file grants; folders use one each.
  static const int grantBudget = 480;

  ResonanceSettings _settings = ResonanceSettings.defaults;
  List<MusicTrack> _tracks = const <MusicTrack>[];
  Map<int, MusicTrack> _byId = const <int, MusicTrack>{};
  List<MusicSource> _sources = const <MusicSource>[];
  List<Playlist> _playlists = const <Playlist>[];
  PlayerSnapshot _player = PlayerSnapshot.disconnected;
  DateTime _playerAt = DateTime.fromMillisecondsSinceEpoch(0);
  List<int> _queue = const <int>[];
  List<int> _order = const <int>[];
  String _artDir = '';
  bool _attached = false;
  bool _connecting = false;
  String? _scanning;
  int _scanned = 0;
  ResonanceNotice? _notice;
  int _noticeSeq = 0;
  int _lastProblemSeq = 0;
  bool _availabilityChecked = false;
  int _libraryVersion = 0;

  // Per-transition bookkeeping for history and remembered positions.
  int? _currentId;
  int _lastPositionMs = 0;
  bool _countedCurrent = false;

  StreamSubscription<Map<Object?, Object?>>? _stateSub;
  StreamSubscription<ScanBatch>? _scanSub;
  final Set<String> _seenInScan = <String>{};

  ResonanceSettings get settings => _settings;
  bool get enabled => _settings.showInNavigation;
  List<MusicTrack> get tracks => _tracks;
  List<MusicSource> get sources => _sources;
  List<Playlist> get playlists => _playlists;
  PlayerSnapshot get player => _player;
  bool get connected => _player.connected;
  bool get hasQueue => _queue.isNotEmpty;
  List<int> get queue => _queue;

  /// Queue positions in the order they will play.
  List<int> get playbackOrder => _order.length == _queue.length
      ? _order
      : List<int>.generate(_queue.length, (int i) => i);
  String? get scanningFolder => _scanning;
  int get scannedCount => _scanned;
  ResonanceNotice? get notice => _notice;

  /// Increases whenever tracks, sources or playlists change (for caching).
  int get libraryVersion => _libraryVersion;

  MusicTrack? trackById(int? id) => id == null ? null : _byId[id];
  MusicTrack? get current => trackById(_player.trackId);

  /// The playing position, extrapolated between service reports.
  int get positionMs {
    int p = _player.positionMs;
    if (_player.playing) {
      p += _clock().difference(_playerAt).inMilliseconds;
    }
    final int? d = _player.durationMs ?? current?.durationMs;
    return d != null && d > 0 ? p.clamp(0, d) : p.clamp(0, 1 << 31);
  }

  int? get durationMs => _player.durationMs ?? current?.durationMs;

  String? artPath(String? artKey, {bool small = false}) =>
      artKey == null || _artDir.isEmpty
      ? null
      : '$_artDir${Platform.pathSeparator}$artKey${small ? '_s' : ''}.jpg';

  Stream<VisualFrame> get visualFrames => _bridge.visualFrames;

  // ---- Lifecycle ----

  Future<void> attach() async {
    if (_attached) return;
    _attached = true;
    _settings = _settingsRepo.readResonance();
    _reload();
    if (enabled) await _connect();
  }

  Future<void> _connect() async {
    if (_connecting || connected) return;
    _connecting = true;
    try {
      _stateSub ??= _bridge.rawStates.listen(
        _onState,
        onError: (Object e) => logDiagnostic('resonance.state', e),
      );
      _scanSub ??= _bridge.scanBatches.listen(
        _onScanBatch,
        onError: (Object e) => logDiagnostic('resonance.scan', e),
      );
      _artDir = await _bridge.artDirectory();
      final bool ok = await _bridge.connect();
      if (!ok) {
        _say('Resonance couldn\'t start its player.');
        return;
      }
      await _pushAudioSettings();
      await _checkGrants();
    } on Object catch (e) {
      logDiagnostic('resonance.connect', e);
    } finally {
      _connecting = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    unawaited(_stateSub?.cancel());
    unawaited(_scanSub?.cancel());
    super.dispose();
  }

  void _reload() {
    _tracks = _repo.tracks();
    _byId = <int, MusicTrack>{for (final MusicTrack t in _tracks) t.id: t};
    _sources = _repo.sources();
    _playlists = _repo.playlists();
    _libraryVersion++;
  }

  void _say(String text) {
    _notice = ResonanceNotice(++_noticeSeq, text);
    notifyListeners();
  }

  // ---- Player state ----

  void _onState(Map<Object?, Object?> raw) {
    final PlayerSnapshot next = PlayerSnapshot.fromMap(raw);
    final Object? q = raw['queue'];
    if (q is List) {
      _queue = <int>[for (final Object? id in q) int.tryParse('$id') ?? -1];
      final Object? o = raw['order'];
      _order = o is List ? o.cast<int>() : const <int>[];
    }
    _trackTransition(next);
    if (next.problemSeq != 0 && next.problemSeq != _lastProblemSeq) {
      _lastProblemSeq = next.problemSeq;
      _onProblem(next);
    }
    _player = next;
    _playerAt = _clock();
    notifyListeners();
  }

  void _trackTransition(PlayerSnapshot next) {
    final int? id = next.trackId;
    if (id != _currentId) {
      final MusicTrack? previous = trackById(_currentId);
      if (previous != null) _rememberPosition(previous, _lastPositionMs);
      _currentId = id;
      _countedCurrent = false;
    }
    if (id != null) {
      _lastPositionMs = next.positionMs;
      if (!_countedCurrent && next.playing) {
        _countedCurrent = true;
        _repo.markPlayed(id, now: _clock());
        _replaceTrack(id, (MusicTrack t) {
          return t.copyWith(playCount: t.playCount + 1, lastPlayedAt: _clock());
        });
      }
    }
  }

  void _rememberPosition(MusicTrack t, int positionMs) {
    final int d = t.durationMs ?? 0;
    if (d < longTrackMs) return;
    final int? keep = positionMs > 30000 && positionMs < d - 30000
        ? positionMs
        : null;
    if (keep == t.resumeMs) return;
    _repo.setResume(t.id, keep);
    _replaceTrack(
      t.id,
      (MusicTrack x) => x.copyWith(resumeMs: keep, clearResume: keep == null),
    );
  }

  void _onProblem(PlayerSnapshot s) {
    final int? id = int.tryParse(s.problemId ?? '');
    final MusicTrack? t = trackById(id);
    if (t == null) return;
    // androidx.media3 PlaybackException codes: 2005/2006 file not found or no
    // permission; 3xxx parsing; 4xxx decoding.
    final TrackStatus status = s.problemCode == 2005 || s.problemCode == 2006
        ? TrackStatus.missing
        : TrackStatus.unreadable;
    _repo.setStatus(t.id, status);
    _replaceTrack(t.id, (MusicTrack x) => x.copyWith(status: status));
    _say(
      status == TrackStatus.missing
          ? '“${t.name}” is no longer available, so it was skipped. It may have been moved or deleted.'
          : '“${t.name}” couldn\'t be played. The file may be damaged or in an unsupported format.',
    );
  }

  void _replaceTrack(int id, MusicTrack Function(MusicTrack) change) {
    final MusicTrack? t = _byId[id];
    if (t == null) return;
    final MusicTrack updated = change(t);
    _byId = Map<int, MusicTrack>.of(_byId)..[id] = updated;
    _tracks = <MusicTrack>[
      for (final MusicTrack x in _tracks) x.id == id ? updated : x,
    ];
    _libraryVersion++;
  }

  // ---- Settings ----

  Future<void> updateSettings(ResonanceSettings next) async {
    final ResonanceSettings before = _settings;
    _settings = next;
    _settingsRepo.writeResonance(next);
    notifyListeners();
    if (before.showInNavigation && !next.showInNavigation && connected) {
      await _bridge.pause();
    }
    if (!before.showInNavigation && next.showInNavigation) await _connect();
    if (before.volume != next.volume ||
        before.muted != next.muted ||
        before.sensitivity != next.sensitivity ||
        before.equaliserEnabled != next.equaliserEnabled ||
        !listEquals(before.equaliserGains, next.equaliserGains)) {
      await _pushAudioSettings();
    }
  }

  Future<void> _pushAudioSettings() async {
    if (!connected) return;
    await _bridge.setAudio(
      volume: _settings.volume,
      muted: _settings.muted,
      sensitivity: _settings.sensitivity,
      equaliserEnabled: _settings.equaliserEnabled,
      equaliserGains: _settings.equaliserGains,
    );
  }

  /// Silent Resonance: keeps playing and analysing, but inaudibly. Never
  /// touches the phone's media volume.
  Future<void> setSilent(bool silent) =>
      updateSettings(_settings.copyWith(muted: silent));

  Future<void> setVolume(double v) =>
      updateSettings(_settings.copyWith(volume: v.clamp(0, 1)));

  Future<void> applyPreset(EqualiserPreset p) => updateSettings(
    _settings.copyWith(
      equaliserPreset: p,
      equaliserEnabled: true,
      equaliserGains: p == EqualiserPreset.custom
          ? _settings.equaliserGains
          : p.gains,
    ),
  );

  Future<void> setBandGain(int band, double db) {
    final List<double> gains = List<double>.of(_settings.equaliserGains);
    gains[band] = db.clamp(
      -ResonanceSettings.maxGainDb,
      ResonanceSettings.maxGainDb,
    );
    return updateSettings(
      _settings.copyWith(
        equaliserGains: gains,
        equaliserPreset: EqualiserPreset.custom,
        equaliserEnabled: true,
      ),
    );
  }

  // ---- Library ----

  /// Adds a folder chosen in the system picker and indexes it.
  Future<void> importFolder() async {
    if (!await _ensureConnected()) return;
    final List<String> grants = await _bridge.grants();
    if (grants.length >= grantBudget) {
      _say(
        'Android limits how many items Velvet can keep access to. Remove some single tracks, or import their folder instead.',
      );
      return;
    }
    final ({String uri, String name})? folder = await _bridge.pickFolder();
    if (folder == null) return;
    _repo.addSource(folder.uri, SourceKind.folder, folder.name, now: _clock());
    _reload();
    notifyListeners();
    await rescan(folder.uri);
  }

  /// Adds individually chosen files.
  Future<void> importFiles() async {
    if (!await _ensureConnected()) return;
    final List<String> grants = await _bridge.grants();
    if (grants.length >= grantBudget) {
      _say(
        'Android limits how many items Velvet can keep access to. Import a folder instead of single tracks.',
      );
      return;
    }
    final List<ScannedTrack> picked = await _bridge.pickFiles();
    if (picked.isEmpty) return;
    int added = 0;
    int unreadable = 0;
    int unsupported = 0;
    for (final ScannedTrack t in picked) {
      if (t.status == 'ok' || t.status == 'unreadable') {
        // Unreadable files are listed (marked) so the person sees what happened.
        _repo.addSource(t.uri, SourceKind.file, t.displayName, now: _clock());
        _repo.applyScan(t.uri, <ScannedTrack>[t], now: _clock());
        if (t.status == 'ok') {
          added++;
        } else {
          unreadable++;
        }
      } else {
        unsupported++;
        await _bridge.release(t.uri);
      }
    }
    _reload();
    _say(
      <String>[
        'Added $added ${added == 1 ? 'track' : 'tracks'}.',
        if (unreadable > 0)
          '$unreadable couldn\'t be read and ${unreadable == 1 ? 'is' : 'are'} marked in the library.',
        if (unsupported > 0)
          '$unsupported ${unsupported == 1 ? 'isn\'t a supported format' : 'aren\'t supported formats'}.',
      ].join(' '),
    );
  }

  /// Re-indexes a folder. Unchanged files aren't reopened; files that
  /// disappeared are kept but marked missing.
  Future<void> rescan(String folderUri) async {
    if (_scanning != null || !await _ensureConnected()) return;
    final MusicSource? source = _sources
        .where((MusicSource s) => s.uri == folderUri)
        .firstOrNull;
    if (source == null || source.kind != SourceKind.folder) return;
    _scanning = source.name;
    _scanned = 0;
    _seenInScan.clear();
    notifyListeners();
    try {
      final ScanResult r = await _bridge.scanFolder(
        folderUri,
        _repo.knownFiles(folderUri),
      );
      if (!r.cancelled) {
        final int missing = _repo.markUnseenMissing(folderUri, _seenInScan);
        _repo.markScanned(folderUri, now: _clock());
        _reload();
        _say(
          'Indexed ${r.found} ${r.found == 1 ? 'track' : 'tracks'} in “${source.name}”.'
          '${r.unreadable > 0 ? ' ${r.unreadable} couldn\'t be read.' : ''}'
          '${missing > 0 ? ' $missing no longer found.' : ''}',
        );
      } else {
        _reload();
      }
      unawaited(_bridge.pruneArtwork(_repo.artKeys()));
    } on Object catch (e) {
      logDiagnostic('resonance.scan', e);
      _say(
        '“${source.name}” couldn\'t be read. Velvet may no longer have access to it.',
      );
    } finally {
      _scanning = null;
      notifyListeners();
    }
  }

  Future<void> rescanAll() async {
    for (final MusicSource s in List<MusicSource>.of(_sources)) {
      if (s.kind == SourceKind.folder) await rescan(s.uri);
    }
    await refreshAvailability(force: true);
  }

  Future<void> cancelScan() => _bridge.cancelScan();

  void _onScanBatch(ScanBatch batch) {
    for (final ScannedTrack t in batch.tracks) {
      _seenInScan.add(t.uri);
    }
    _repo.applyScan(batch.folderUri, batch.tracks, now: _clock());
    _scanned = batch.scanned;
    _reload();
    notifyListeners();
  }

  /// Removes a folder or file from the library and gives up Velvet's access.
  Future<void> removeSource(String uri) async {
    _repo.removeSource(uri);
    await _bridge.release(uri);
    _reload();
    notifyListeners();
    unawaited(_bridge.pruneArtwork(_repo.artKeys()));
  }

  /// Checks whether tracks can still be opened (once per launch unless forced).
  Future<void> refreshAvailability({bool force = false}) async {
    if ((_availabilityChecked && !force) || !connected) return;
    _availabilityChecked = true;
    final List<String> uris = <String>[
      for (final MusicTrack t in _tracks)
        if (t.status != TrackStatus.unreadable) t.uri,
    ];
    if (uris.isEmpty) return;
    try {
      _repo.applyAvailability(await _bridge.available(uris));
      _reload();
      notifyListeners();
    } on Object catch (e) {
      logDiagnostic('resonance.available', e);
    }
  }

  /// A folder whose access was withdrawn (e.g. by clearing Files' data) makes
  /// all of its tracks unavailable.
  Future<void> _checkGrants() async {
    if (_sources.isEmpty) return;
    final Set<String> grants = (await _bridge.grants()).toSet();
    final Map<String, bool> lost = <String, bool>{};
    for (final MusicSource s in _sources) {
      if (grants.contains(s.uri)) continue;
      for (final MusicTrack t in _tracks) {
        if (t.sourceUri == s.uri && t.status == TrackStatus.ok) {
          lost[t.uri] = false;
        }
      }
    }
    if (lost.isEmpty) return;
    _repo.applyAvailability(lost);
    _reload();
    notifyListeners();
  }

  Future<void> toggleFavourite(MusicTrack t) async {
    _repo.setFavourite(t.id, !t.favourite);
    _replaceTrack(t.id, (MusicTrack x) => x.copyWith(favourite: !t.favourite));
    notifyListeners();
  }

  /// Deletes the whole library and Velvet's access to it. Music files are not
  /// touched.
  Future<void> removeLibrary() async {
    await _bridge.wipe();
    _repo.clearAll();
    _reload();
    _queue = const <int>[];
    _order = const <int>[];
    notifyListeners();
  }

  // ---- Queries ----

  List<MusicTrack> query({
    String search = '',
    TrackSort sort = TrackSort.title,
    TrackFilter filter = TrackFilter.all,
    String? albumKey,
    String? artist,
    String? sourceUri,
  }) {
    final String q = search.trim().toLowerCase();
    final Iterable<MusicTrack> matched = _tracks.where((MusicTrack t) {
      if (filter == TrackFilter.favourites && !t.favourite) return false;
      if (filter == TrackFilter.unavailable && t.playable) return false;
      if (albumKey != null && t.albumKey != albumKey) return false;
      if (artist != null && t.artistName != artist) return false;
      if (sourceUri != null && t.sourceUri != sourceUri) return false;
      if (q.isEmpty) return true;
      return t.name.toLowerCase().contains(q) ||
          (t.artist?.toLowerCase().contains(q) ?? false) ||
          (t.albumArtist?.toLowerCase().contains(q) ?? false) ||
          (t.album?.toLowerCase().contains(q) ?? false) ||
          (t.genre?.toLowerCase().contains(q) ?? false) ||
          t.displayName.toLowerCase().contains(q);
    });
    final List<MusicTrack> list = matched.toList();
    int byName(MusicTrack a, MusicTrack b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());
    int albumOrder(MusicTrack a, MusicTrack b) {
      final int c = (a.discNo ?? 1).compareTo(b.discNo ?? 1);
      if (c != 0) return c;
      final int t = (a.trackNo ?? 9999).compareTo(b.trackNo ?? 9999);
      return t != 0 ? t : byName(a, b);
    }

    list.sort(switch (sort) {
      TrackSort.title => byName,
      TrackSort.artist => (MusicTrack a, MusicTrack b) {
        final int c = a.artistName.toLowerCase().compareTo(
          b.artistName.toLowerCase(),
        );
        if (c != 0) return c;
        final int al = a.albumName.toLowerCase().compareTo(
          b.albumName.toLowerCase(),
        );
        return al != 0 ? al : albumOrder(a, b);
      },
      TrackSort.album => (MusicTrack a, MusicTrack b) {
        final int c = a.albumName.toLowerCase().compareTo(
          b.albumName.toLowerCase(),
        );
        return c != 0 ? c : albumOrder(a, b);
      },
      TrackSort.added => (MusicTrack a, MusicTrack b) {
        final int c = b.addedAt.compareTo(a.addedAt);
        return c != 0 ? c : byName(a, b);
      },
      TrackSort.played => (MusicTrack a, MusicTrack b) {
        final int c = (b.lastPlayedAt?.millisecondsSinceEpoch ?? 0).compareTo(
          a.lastPlayedAt?.millisecondsSinceEpoch ?? 0,
        );
        return c != 0 ? c : byName(a, b);
      },
      TrackSort.plays => (MusicTrack a, MusicTrack b) {
        final int c = b.playCount.compareTo(a.playCount);
        return c != 0 ? c : byName(a, b);
      },
      TrackSort.duration => (MusicTrack a, MusicTrack b) {
        final int c = (a.durationMs ?? 0).compareTo(b.durationMs ?? 0);
        return c != 0 ? c : byName(a, b);
      },
    });
    if (albumKey != null) list.sort(albumOrder);
    return list;
  }

  List<AlbumGroup> albums({String search = ''}) {
    final Map<String, List<MusicTrack>> groups = <String, List<MusicTrack>>{};
    for (final MusicTrack t in query(search: search, sort: TrackSort.album)) {
      (groups[t.albumKey] ??= <MusicTrack>[]).add(t);
    }
    final List<AlbumGroup> list = <AlbumGroup>[
      for (final MapEntry<String, List<MusicTrack>> e in groups.entries)
        AlbumGroup(
          e.key,
          e.value.first.albumName,
          e.value.first.albumArtist ?? e.value.first.artistName,
          e.value,
        ),
    ];
    list.sort(
      (AlbumGroup a, AlbumGroup b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return list;
  }

  List<(String, int)> artists({String search = ''}) {
    final Map<String, int> counts = <String, int>{};
    for (final MusicTrack t in query(search: search)) {
      counts[t.artistName] = (counts[t.artistName] ?? 0) + 1;
    }
    final List<(String, int)> list = <(String, int)>[
      for (final MapEntry<String, int> e in counts.entries) (e.key, e.value),
    ];
    list.sort(
      ((String, int) a, (String, int) b) =>
          a.$1.toLowerCase().compareTo(b.$1.toLowerCase()),
    );
    return list;
  }

  List<MusicTrack> recentlyPlayed({int limit = 30}) =>
      query(sort: TrackSort.played)
          .where((MusicTrack t) => t.lastPlayedAt != null)
          .take(limit)
          .toList();

  List<MusicTrack> tracksOf(Playlist p) => <MusicTrack>[
    for (final int id in p.trackIds)
      if (_byId[id] != null) _byId[id]!,
  ];

  // ---- Playlists ----

  /// Returns null on success, or a message for the person.
  String? createPlaylist(String name, {List<int> trackIds = const <int>[]}) {
    try {
      final int id = _repo.createPlaylist(name, now: _clock());
      if (trackIds.isNotEmpty) {
        _repo.setPlaylistTracks(id, trackIds, now: _clock());
      }
      _reload();
      notifyListeners();
      return null;
    } on ArgumentError catch (e) {
      return '${e.message}';
    }
  }

  String? renamePlaylist(Playlist p, String name) {
    try {
      _repo.renamePlaylist(p.id, name, now: _clock());
      _reload();
      notifyListeners();
      return null;
    } on ArgumentError catch (e) {
      return '${e.message}';
    }
  }

  void deletePlaylist(Playlist p) {
    _repo.deletePlaylist(p.id);
    _reload();
    notifyListeners();
  }

  void setPlaylistTracks(Playlist p, List<int> ids) {
    _repo.setPlaylistTracks(p.id, ids, now: _clock());
    _reload();
    notifyListeners();
  }

  void addToPlaylist(Playlist p, List<int> ids) {
    _repo.addToPlaylist(p.id, ids, now: _clock());
    _reload();
    _say(
      'Added ${ids.length == 1 ? 'track' : '${ids.length} tracks'} to “${p.name}”.',
    );
  }

  // ---- Playback ----

  Future<bool> _ensureConnected() async {
    if (connected) return true;
    await _connect();
    return connected;
  }

  QueueEntry _entry(MusicTrack t) => QueueEntry(
    id: t.id,
    uri: t.uri,
    title: t.name,
    artist: t.artist ?? t.albumArtist,
    album: t.album,
    artPath: artPath(t.artKey),
    durationMs: t.durationMs,
  );

  /// Plays [list] from [start]. Unavailable tracks are left out. A long track
  /// started on its own resumes where it was left.
  Future<void> playTracks(
    List<MusicTrack> list, {
    int start = 0,
    bool shuffle = false,
  }) async {
    if (!await _ensureConnected()) return;
    final List<MusicTrack> playable = <MusicTrack>[];
    int index = 0;
    for (int i = 0; i < list.length; i++) {
      if (!list[i].playable) continue;
      if (i == start) index = playable.length;
      playable.add(list[i]);
    }
    if (playable.isEmpty) {
      _say('None of these tracks is available to play.');
      return;
    }
    if (start < list.length && !list[start].playable) {
      _say(
        '“${list[start].name}” isn\'t available, so the next track will play.',
      );
    }
    final MusicTrack first = playable[index.clamp(0, playable.length - 1)];
    await _bridge.setShuffle(shuffle);
    await _bridge.setQueue(
      <QueueEntry>[for (final MusicTrack t in playable) _entry(t)],
      index: shuffle ? 0 : index,
      positionMs: shuffle ? 0 : (first.resumeMs ?? 0),
    );
  }

  Future<void> shuffleAll() => playTracks(_tracks, shuffle: true);

  Future<void> togglePlay() async {
    if (!connected) return;
    if (_player.playing || (_player.playWhenReady && _player.buffering)) {
      await _bridge.pause();
    } else {
      await _bridge.play();
    }
  }

  Future<void> pause() async {
    if (connected && _player.playWhenReady) await _bridge.pause();
  }

  Future<void> next() => _bridge.next();
  Future<void> previous() => _bridge.previous();

  Future<void> seek(int positionMs) async {
    _player = PlayerSnapshot(
      connected: _player.connected,
      playing: _player.playing,
      playWhenReady: _player.playWhenReady,
      mediaId: _player.mediaId,
      index: _player.index,
      positionMs: positionMs,
      durationMs: _player.durationMs,
      shuffle: _player.shuffle,
      repeat: _player.repeat,
      count: _player.count,
      volume: _player.volume,
      muted: _player.muted,
      problemSeq: _player.problemSeq,
    );
    _playerAt = _clock();
    notifyListeners();
    await _bridge.seek(positionMs);
  }

  Future<void> setShuffle(bool on) => _bridge.setShuffle(on);

  Future<void> cycleRepeat() => _bridge.setRepeat(switch (_player.repeat) {
    RepeatMode.off => RepeatMode.all,
    RepeatMode.all => RepeatMode.one,
    RepeatMode.one => RepeatMode.off,
  });

  Future<void> playNext(List<MusicTrack> list) => _enqueue(list, next: true);
  Future<void> addToQueue(List<MusicTrack> list) => _enqueue(list, next: false);

  Future<void> _enqueue(List<MusicTrack> list, {required bool next}) async {
    if (!await _ensureConnected()) return;
    final List<QueueEntry> entries = <QueueEntry>[
      for (final MusicTrack t in list)
        if (t.playable) _entry(t),
    ];
    if (entries.isEmpty) return;
    if (_queue.isEmpty) {
      await _bridge.setQueue(entries, play: false);
    } else {
      await _bridge.addToQueue(entries, next: next);
    }
    _say(next ? 'Playing next.' : 'Added to the queue.');
  }

  Future<void> jumpTo(int queueIndex) => _bridge.seekToIndex(queueIndex);
  Future<void> removeFromQueue(int queueIndex) =>
      _bridge.removeFromQueue(queueIndex);
  Future<void> moveInQueue(int from, int to) => _bridge.moveInQueue(from, to);
  Future<void> clearQueue() => _bridge.setQueue(const <QueueEntry>[]);

  /// Wipe All Data: stop, forget, release access. The database is deleted by
  /// the caller.
  Future<void> wipe() async {
    try {
      await _bridge.wipe();
    } on Object catch (e) {
      logDiagnostic('resonance.wipe', e);
    }
  }
}
