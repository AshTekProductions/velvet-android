import 'package:flutter/foundation.dart';

import '../core/json_read.dart';

/// Why a track can't be played right now. Shown with the track, never hidden.
enum TrackStatus {
  ok,

  /// Deleted, moved outside an imported folder, or access withdrawn.
  missing,

  /// The file exists but couldn't be read or decoded (corrupt or unsupported).
  unreadable,
}

/// A source the person granted: a whole folder (rescanned) or one file.
enum SourceKind { folder, file }

@immutable
class MusicSource {
  const MusicSource({
    required this.uri,
    required this.kind,
    required this.name,
    required this.addedAt,
    this.scannedAt,
  });

  final String uri;
  final SourceKind kind;
  final String name;
  final DateTime addedAt;
  final DateTime? scannedAt;
}

@immutable
class MusicTrack {
  const MusicTrack({
    required this.id,
    required this.uri,
    required this.sourceUri,
    required this.displayName,
    this.relativePath = '',
    this.size = -1,
    this.modified = 0,
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.genre,
    this.trackNo,
    this.discNo,
    this.year,
    this.durationMs,
    this.mime,
    this.artKey,
    this.status = TrackStatus.ok,
    this.favourite = false,
    this.playCount = 0,
    this.lastPlayedAt,
    this.resumeMs,
    required this.addedAt,
  });

  final int id;
  final String uri;
  final String sourceUri;
  final String displayName;
  final String relativePath;
  final int size;
  final int modified;
  final String? title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? genre;
  final int? trackNo;
  final int? discNo;
  final int? year;
  final int? durationMs;
  final String? mime;
  final String? artKey;
  final TrackStatus status;
  final bool favourite;
  final int playCount;
  final DateTime? lastPlayedAt;

  /// Remembered position for long tracks (see [ResonanceController]).
  final int? resumeMs;
  final DateTime addedAt;

  bool get playable => status == TrackStatus.ok;

  /// Title tag, or the file name without its extension.
  String get name {
    final String? t = title;
    if (t != null && t.isNotEmpty) return t;
    final int dot = displayName.lastIndexOf('.');
    return dot > 0 ? displayName.substring(0, dot) : displayName;
  }

  String get artistName => artist ?? albumArtist ?? 'Unknown artist';
  String get albumName => album ?? 'Unknown album';

  /// Groups albums by album artist when tagged, so compilations stay whole.
  String get albumKey => '${albumArtist ?? artist ?? ''}\u0000${album ?? ''}';

  String get formatLabel {
    final String ext = displayName.contains('.')
        ? displayName.split('.').last.toUpperCase()
        : '';
    return ext.isNotEmpty ? ext : (mime ?? 'Audio');
  }

  MusicTrack copyWith({
    TrackStatus? status,
    bool? favourite,
    int? playCount,
    DateTime? lastPlayedAt,
    int? resumeMs,
    bool clearResume = false,
  }) => MusicTrack(
    id: id,
    uri: uri,
    sourceUri: sourceUri,
    displayName: displayName,
    relativePath: relativePath,
    size: size,
    modified: modified,
    title: title,
    artist: artist,
    album: album,
    albumArtist: albumArtist,
    genre: genre,
    trackNo: trackNo,
    discNo: discNo,
    year: year,
    durationMs: durationMs,
    mime: mime,
    artKey: artKey,
    status: status ?? this.status,
    favourite: favourite ?? this.favourite,
    playCount: playCount ?? this.playCount,
    lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
    resumeMs: clearResume ? null : (resumeMs ?? this.resumeMs),
    addedAt: addedAt,
  );
}

@immutable
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.trackIds,
    required this.updatedAt,
  });

  final int id;
  final String name;
  final List<int> trackIds;
  final DateTime updatedAt;
}

/// One record from the native indexer.
@immutable
class ScannedTrack {
  const ScannedTrack({
    required this.uri,
    required this.status,
    this.folderUri,
    this.relativePath = '',
    this.displayName = '',
    this.size = -1,
    this.modified = 0,
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.genre,
    this.trackNo,
    this.discNo,
    this.year,
    this.durationMs,
    this.mime,
    this.artKey,
  });

  /// `ok`, `unchanged` (still there, not re-read), `unreadable`,
  /// `unsupported` or `denied`.
  final String status;
  final String uri;
  final String? folderUri;
  final String relativePath;
  final String displayName;
  final int size;
  final int modified;
  final String? title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? genre;
  final int? trackNo;
  final int? discNo;
  final int? year;
  final int? durationMs;
  final String? mime;
  final String? artKey;

  static ScannedTrack fromMap(Map<Object?, Object?> m) {
    String? s(String k) {
      final Object? v = m[k];
      return v is String && v.isNotEmpty ? v : null;
    }

    int? i(String k) {
      final Object? v = m[k];
      return v is int ? v : (v is num ? v.toInt() : null);
    }

    return ScannedTrack(
      uri: s('uri') ?? '',
      status: s('status') ?? 'unreadable',
      folderUri: s('folderUri'),
      relativePath: s('relativePath') ?? '',
      displayName: s('displayName') ?? 'Track',
      size: i('size') ?? -1,
      modified: i('modified') ?? 0,
      title: s('title'),
      artist: s('artist'),
      album: s('album'),
      albumArtist: s('albumArtist'),
      genre: s('genre'),
      trackNo: i('trackNo'),
      discNo: i('discNo'),
      year: i('year'),
      durationMs: i('durationMs'),
      mime: s('mime'),
      artKey: s('artKey'),
    );
  }
}

enum RepeatMode { off, one, all }

/// What the playback service reports. Positions are extrapolated by the
/// controller between reports.
@immutable
class PlayerSnapshot {
  const PlayerSnapshot({
    this.connected = false,
    this.playing = false,
    this.playWhenReady = false,
    this.buffering = false,
    this.ended = false,
    this.mediaId,
    this.index = -1,
    this.positionMs = 0,
    this.durationMs,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
    this.count = 0,
    this.volume = 1,
    this.muted = false,
    this.problemId,
    this.problemCode = 0,
    this.problemSeq = 0,
  });

  static const PlayerSnapshot disconnected = PlayerSnapshot();

  final bool connected;
  final bool playing;
  final bool playWhenReady;
  final bool buffering;
  final bool ended;
  final String? mediaId;
  final int index;
  final int positionMs;
  final int? durationMs;
  final bool shuffle;
  final RepeatMode repeat;
  final int count;
  final double volume;

  /// Silent Resonance: the music plays and is analysed, but isn't heard.
  final bool muted;
  final String? problemId;
  final int problemCode;
  final int problemSeq;

  int? get trackId => mediaId == null ? null : int.tryParse(mediaId!);

  static PlayerSnapshot fromMap(Map<Object?, Object?> m) {
    if (m['connected'] != true) return disconnected;
    final int state = (m['playbackState'] as int?) ?? 1;
    return PlayerSnapshot(
      connected: true,
      playing: m['playing'] == true,
      playWhenReady: m['playWhenReady'] == true,
      buffering: state == 2,
      ended: state == 4,
      mediaId: m['mediaId'] as String?,
      index: (m['index'] as int?) ?? -1,
      positionMs: (m['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (m['durationMs'] as num?)?.toInt(),
      shuffle: m['shuffle'] == true,
      repeat: switch (m['repeat']) {
        1 => RepeatMode.one,
        2 => RepeatMode.all,
        _ => RepeatMode.off,
      },
      count: (m['count'] as int?) ?? 0,
      volume: ((m['volume'] as num?)?.toDouble() ?? 1).clamp(0, 1),
      muted: m['muted'] == true,
      problemId: m['problemId'] as String?,
      problemCode: (m['problemCode'] as int?) ?? 0,
      problemSeq: (m['problemSeq'] as int?) ?? 0,
    );
  }
}

/// The analysis of the moment being heard (see docs/RESONANCE.md). Values are
/// 0..1 unless stated. Transient fields describe band-limited detectors, not
/// identified instruments.
@immutable
class VisualFrame {
  const VisualFrame({
    required this.mediaId,
    required this.positionMs,
    this.levelDb = -96,
    this.longTermDb = -96,
    this.crestDb = 0,
    this.dynamicRangeDb = 0,
    this.levelChangeDb = 0,
    this.suddenChange = false,
    this.quiet = true,
    this.bass = 0,
    this.mid = 0,
    this.treble = 0,
    this.spectrum = const <double>[],
    this.waveform = const <double>[],
    this.centroidHz = 0,
    this.flatness = 0,
    this.spectralChange = 0,
    this.percussiveness = 0,
    this.sustained = 0,
    this.vocalRange = 0,
    this.onset = false,
    this.kick = 0,
    this.kickOnset = false,
    this.snare = 0,
    this.snareOnset = false,
    this.cymbal = 0,
    this.cymbalOnset = false,
    this.highActivity = 0,
    this.tempoBpm = 0,
    this.tempoConfidence = 0,
    this.tempoChanged = false,
  });

  final String? mediaId;
  final int positionMs;
  final double levelDb;
  final double longTermDb;
  final double crestDb;
  final double dynamicRangeDb;
  final double levelChangeDb;
  final bool suddenChange;
  final bool quiet;
  final double bass;
  final double mid;
  final double treble;
  final List<double> spectrum;
  final List<double> waveform;
  final double centroidHz;
  final double flatness;
  final double spectralChange;
  final double percussiveness;
  final double sustained;
  final double vocalRange;
  final bool onset;
  final double kick;
  final bool kickOnset;
  final double snare;
  final bool snareOnset;
  final double cymbal;
  final bool cymbalOnset;
  final double highActivity;
  final double tempoBpm;
  final double tempoConfidence;
  final bool tempoChanged;

  static List<double> _list(Object? v) => v is List
      ? <double>[for (final Object? e in v) (e as num?)?.toDouble() ?? 0]
      : const <double>[];

  static VisualFrame fromMap(Map<Object?, Object?> m) {
    double d(String k) => (m[k] as num?)?.toDouble() ?? 0;
    bool b(String k) => m[k] == true;
    return VisualFrame(
      mediaId: m['mediaId'] as String?,
      positionMs: (m['positionMs'] as num?)?.toInt() ?? 0,
      levelDb: d('levelDb'),
      longTermDb: d('longTermDb'),
      crestDb: d('crestDb'),
      dynamicRangeDb: d('dynamicRangeDb'),
      levelChangeDb: d('levelChangeDb'),
      suddenChange: b('suddenChange'),
      quiet: b('quiet'),
      bass: d('bass'),
      mid: d('mid'),
      treble: d('treble'),
      spectrum: _list(m['spectrum']),
      waveform: _list(m['waveform']),
      centroidHz: d('centroidHz'),
      flatness: d('flatness'),
      spectralChange: d('spectralChange'),
      percussiveness: d('percussiveness'),
      sustained: d('sustained'),
      vocalRange: d('vocalRange'),
      onset: b('onset'),
      kick: d('kick'),
      kickOnset: b('kickOnset'),
      snare: d('snare'),
      snareOnset: b('snareOnset'),
      cymbal: d('cymbal'),
      cymbalOnset: b('cymbalOnset'),
      highActivity: d('highActivity'),
      tempoBpm: d('tempoBpm'),
      tempoConfidence: d('tempoConfidence'),
      tempoChanged: b('tempoChanged'),
    );
  }
}

enum VisualiserStyle { halo, spectrum, waveform, bands }

/// Equaliser bands: low shelf, four peaks, high shelf (matches native).
const List<int> equaliserBandsHz = <int>[60, 170, 500, 1400, 4000, 12000];

enum EqualiserPreset {
  flat('Flat', <double>[0, 0, 0, 0, 0, 0]),
  warmth('Velvet warmth', <double>[3, 2, 0, -1, -1, -2]),
  depth('Depth', <double>[6, 3, 0, 0, 0, 0]),
  voice('Voice', <double>[-2, -1, 1, 3, 2, 0]),
  clarity('Clarity', <double>[0, -1, 0, 1, 3, 4]),
  night('Night (quiet listening)', <double>[4, 2, 0, 0, 1, 2]),
  custom('Custom', <double>[0, 0, 0, 0, 0, 0]);

  const EqualiserPreset(this.label, this.gains);
  final String label;
  final List<double> gains;
}

/// Global Resonance preferences (Dart is the source of truth; the service
/// keeps a copy so it can restore before the UI runs).
@immutable
class ResonanceSettings {
  const ResonanceSettings({
    required this.showInNavigation,
    required this.volume,
    required this.muted,
    required this.equaliserEnabled,
    required this.equaliserPreset,
    required this.equaliserGains,
    required this.sensitivity,
    required this.visualiser,
    required this.showAnalysis,
  });

  static const ResonanceSettings defaults = ResonanceSettings(
    showInNavigation: true,
    volume: 1,
    muted: false,
    equaliserEnabled: false,
    equaliserPreset: EqualiserPreset.flat,
    equaliserGains: <double>[0, 0, 0, 0, 0, 0],
    sensitivity: 1,
    visualiser: VisualiserStyle.halo,
    showAnalysis: true,
  );

  static const double maxGainDb = 12;

  final bool showInNavigation;
  final double volume;
  final bool muted;
  final bool equaliserEnabled;
  final EqualiserPreset equaliserPreset;
  final List<double> equaliserGains;

  /// 0.5 (calmer, fewer transients) .. 2.0 (livelier).
  final double sensitivity;
  final VisualiserStyle visualiser;

  /// Show the analysis read-out (tempo, dynamics, transients) on Now Playing.
  final bool showAnalysis;

  ResonanceSettings copyWith({
    bool? showInNavigation,
    double? volume,
    bool? muted,
    bool? equaliserEnabled,
    EqualiserPreset? equaliserPreset,
    List<double>? equaliserGains,
    double? sensitivity,
    VisualiserStyle? visualiser,
    bool? showAnalysis,
  }) => ResonanceSettings(
    showInNavigation: showInNavigation ?? this.showInNavigation,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    equaliserEnabled: equaliserEnabled ?? this.equaliserEnabled,
    equaliserPreset: equaliserPreset ?? this.equaliserPreset,
    equaliserGains: equaliserGains ?? this.equaliserGains,
    sensitivity: sensitivity ?? this.sensitivity,
    visualiser: visualiser ?? this.visualiser,
    showAnalysis: showAnalysis ?? this.showAnalysis,
  );

  JsonMap toJson() => <String, Object?>{
    'showInNavigation': showInNavigation,
    'volume': volume,
    'muted': muted,
    'equaliserEnabled': equaliserEnabled,
    'equaliserPreset': equaliserPreset.name,
    'equaliserGains': equaliserGains,
    'sensitivity': sensitivity,
    'visualiser': visualiser.name,
    'showAnalysis': showAnalysis,
  };

  static ResonanceSettings fromJson(JsonMap m) {
    final Object? gains = m['equaliserGains'];
    final List<double> parsed =
        gains is List && gains.length == equaliserBandsHz.length
        ? <double>[
            for (final Object? g in gains)
              ((g as num?)?.toDouble() ?? 0).clamp(-maxGainDb, maxGainDb),
          ]
        : defaults.equaliserGains;
    double num0(String k, double fallback, double lo, double hi) {
      final Object? v = m[k];
      return v is num ? v.toDouble().clamp(lo, hi) : fallback;
    }

    return ResonanceSettings(
      showInNavigation: m['showInNavigation'] != false,
      volume: num0('volume', 1, 0, 1),
      muted: m['muted'] == true,
      equaliserEnabled: m['equaliserEnabled'] == true,
      equaliserPreset: EqualiserPreset.values.firstWhere(
        (EqualiserPreset p) => p.name == m['equaliserPreset'],
        orElse: () => EqualiserPreset.flat,
      ),
      equaliserGains: parsed,
      sensitivity: num0('sensitivity', 1, 0.5, 2),
      visualiser: VisualiserStyle.values.firstWhere(
        (VisualiserStyle v) => v.name == m['visualiser'],
        orElse: () => VisualiserStyle.halo,
      ),
      showAnalysis: m['showAnalysis'] != false,
    );
  }
}
