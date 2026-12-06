import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../profiles/profile_controller.dart';
import '../storage/echo_repository.dart';
import 'echo_bridge.dart';
import 'echo_models.dart';

/// A message for the person (shown once).
class EchoNotice {
  const EchoNotice(this.seq, this.text);
  final int seq;
  final String text;
}

/// Echo: a profile's own voice recordings, played only when the person asks.
///
/// - Off for every profile until that profile's own informed consent, which
///   can be withdrawn at any time.
/// - Nothing here is started by a session, by music or by a timer: every clip
///   plays because the person pressed play, and what is playing is always
///   shown with a stop button.
/// - Volume never rises by itself. Previews start at 10%.
/// - Pineapples stops it natively at once (see EchoEngine); switching profile,
///   withdrawing consent and Wipe All Data stop it too.
/// - Independent of Resonance: separate player, volume and mute.
class EchoController extends ChangeNotifier {
  EchoController({
    required EchoBridge bridge,
    required EchoRepository repository,
    required ProfileController profiles,
    DateTime Function()? clock,
  }) : _bridge = bridge,
       _repo = repository,
       _profiles = profiles,
       _clock = clock ?? DateTime.now;

  final EchoBridge _bridge;
  final EchoRepository _repo;
  final ProfileController _profiles;
  final DateTime Function() _clock;

  int? _profileId;
  int _profileCount = 0;
  DateTime? _consentedAt;
  EchoSettings _settings = EchoSettings.defaults;
  List<EchoRecording> _recordings = const <EchoRecording>[];
  EchoPlayback _playback = EchoPlayback.idle;
  EchoNotice? _notice;
  int _noticeSeq = 0;
  bool _attached = false;
  bool _importing = false;
  String? _directory;
  StreamSubscription<EchoPlayback>? _sub;

  bool get consented => _consentedAt != null;
  DateTime? get consentedAt => _consentedAt;
  EchoSettings get settings => _settings;
  List<EchoRecording> get recordings => _recordings;
  EchoPlayback get playback => _playback;
  bool get importing => _importing;

  /// Where the private audio copies live (null until attached).
  String? get directory => _directory;
  EchoNotice? get notice => _notice;

  /// Name of the recording playing now, or null.
  String? get playingName => _playback.playing ? _playback.name : null;

  Future<void> attach() async {
    if (_attached) return;
    _attached = true;
    _profileCount = _profiles.profiles.length;
    _load(_profiles.active.id);
    _profiles.addListener(_onProfiles);
    _sub = _bridge.states.listen(
      _onPlayback,
      onError: (Object e) => logDiagnostic('echo.state', e),
    );
    try {
      _directory = await _bridge.directory();
      await _bridge.setMix(_settings);
      // Audio left behind by a deleted profile or an interrupted import.
      await _bridge.prune(_repo.allFileNames());
    } on Object catch (e) {
      logDiagnostic('echo.attach', e);
    }
  }

  /// Re-reads this profile's Echo data (after a backup is restored).
  void reload() {
    final int? id = _profileId;
    if (id == null) return;
    _load(id);
    unawaited(_guard('echo.mix', () => _bridge.setMix(_settings)));
    notifyListeners();
  }

  void _load(int profileId) {
    _profileId = profileId;
    _consentedAt = _repo.consentedAt(profileId);
    _settings = _repo.settings(profileId);
    _recordings = _repo.recordings(profileId);
  }

  void _onProfiles() {
    final int id = _profiles.active.id;
    final int count = _profiles.profiles.length;
    if (id != _profileId) {
      // A different person's profile: their voice settings, never the last one's.
      unawaited(_guard('echo.profileSwitch', _bridge.stopNow));
      _load(id);
      unawaited(_guard('echo.mix', () => _bridge.setMix(_settings)));
      notifyListeners();
    }
    if (count < _profileCount) {
      unawaited(
        _guard('echo.prune', () => _bridge.prune(_repo.allFileNames())),
      );
    }
    _profileCount = count;
  }

  void _onPlayback(EchoPlayback p) {
    final EchoPlayback before = _playback;
    _playback = p;
    if (before.playing && !p.playing) {
      switch (p.lastStop) {
        case 'headphones-disconnected':
          _say('Voice stopped: headphones disconnected.');
        case 'call':
          _say('Voice stopped for a call.');
        case 'error':
          _say('That recording couldn\'t be played.');
        case 'no-headphones':
          _say('Voice stopped: no headphones connected.');
      }
    }
    notifyListeners();
  }

  // ---- Consent ----

  void giveConsent() {
    final int? id = _profileId;
    if (id == null) return;
    _consentedAt = _clock();
    _repo.setConsent(id, _consentedAt);
    notifyListeners();
  }

  /// Turns Echo off for this profile and stops any voice. Recordings are
  /// kept unless the person deletes them.
  Future<void> withdrawConsent() async {
    final int? id = _profileId;
    if (id == null) return;
    await _guard('echo.withdraw', _bridge.stopNow);
    _consentedAt = null;
    _repo.setConsent(id, null);
    notifyListeners();
  }

  // ---- Library ----

  /// Lets the person choose an audio file and adds it to this profile.
  Future<EchoRecording?> importRecording() async {
    final int? id = _profileId;
    if (id == null || !consented || _importing) return null;
    if (_repo.count(id) >= EchoRepository.maxRecordingsPerProfile) {
      _say('This profile already has the most recordings Echo keeps.');
      return null;
    }
    _importing = true;
    notifyListeners();
    try {
      final ImportedRecording? r = await _bridge.pick();
      if (r == null) return null;
      final EchoRecording added = _repo.add(
        profileId: id,
        name: r.name,
        fileName: r.fileName,
        durationMs: r.durationMs,
        peakDb: r.peakDb,
        rmsDb: r.rmsDb,
        now: _clock(),
      );
      _recordings = _repo.recordings(id);
      return added;
    } on EchoImportException catch (e) {
      _say(e.message);
      return null;
    } on Object catch (e) {
      logDiagnostic('echo.import', e);
      _say('That file couldn\'t be imported.');
      return null;
    } finally {
      _importing = false;
      notifyListeners();
    }
  }

  void rename(EchoRecording r, String name) {
    final String clean = name.trim();
    if (clean.isEmpty || clean.length > 80) return;
    _save(r.copyWith(name: clean));
  }

  /// This recording's own volume. Applied smoothly if it is playing now.
  void setVolume(EchoRecording r, int percent) {
    final EchoRecording next = _save(
      r.copyWith(volumePercent: percent.clamp(0, 100)),
    );
    if (_playback.playing &&
        !_playback.preview &&
        _playback.fileName == r.fileName) {
      unawaited(
        _guard(
          'echo.setClipDb',
          () => _bridge.setClipDb(r.fileName, _clipDb(next, preview: false)),
        ),
      );
    }
  }

  void setPreviewLevel(EchoRecording r, int percent) {
    final EchoRecording next = _save(
      r.copyWith(previewPercent: percent.clamp(0, 100)),
    );
    if (_playback.playing &&
        _playback.preview &&
        _playback.fileName == r.fileName) {
      unawaited(
        _guard(
          'echo.setClipDb',
          () => _bridge.setClipDb(r.fileName, _clipDb(next, preview: true)),
        ),
      );
    }
  }

  /// Non-destructive: only which part plays changes; the file never does.
  void trim(EchoRecording r, {required int startMs, int? endMs}) {
    final int start = startMs.clamp(0, r.durationMs - 100);
    int? end = endMs?.clamp(start + 100, r.durationMs);
    if (end == r.durationMs) end = null;
    _save(r.copyWith(trimStartMs: start, trimEndMs: () => end));
  }

  Future<void> delete(EchoRecording r) async {
    if (_playback.fileName == r.fileName || _playback.queued.contains(r.name)) {
      await _guard('echo.deleteStop', _bridge.stopNow);
    }
    _repo.delete(r.id);
    await _guard('echo.deleteFile', () => _bridge.delete(r.fileName));
    final int? id = _profileId;
    if (id != null) _recordings = _repo.recordings(id);
    notifyListeners();
  }

  EchoRecording _save(EchoRecording r) {
    _repo.update(r);
    _recordings = <EchoRecording>[
      for (final EchoRecording x in _recordings) x.id == r.id ? r : x,
    ];
    notifyListeners();
    return r;
  }

  // ---- Playback (always because the person pressed something) ----

  double _clipDb(EchoRecording r, {required bool preview}) {
    final double level = EchoMixer.percentToDb(
      preview ? r.previewPercent : r.volumePercent,
    );
    if (level <= EchoMixer.silenceDb) return EchoMixer.silenceDb;
    return level + EchoMixer.normaliseDb(r.rmsDb, enabled: _settings.normalise);
  }

  /// The gain the person will hear, for display.
  double gainDbFor(EchoRecording r, {bool preview = false}) => EchoMixer.gainDb(
    _settings,
    r,
    levelPercent: preview ? r.previewPercent : r.volumePercent,
    preview: preview,
  );

  Future<bool> preview(EchoRecording r) => _play(<EchoClipRequest>[
    EchoClipRequest(
      recording: r,
      clipDb: _clipDb(r, preview: true),
      preview: true,
    ),
  ], enqueue: false);

  Future<bool> play(EchoRecording r) => _play(<EchoClipRequest>[
    EchoClipRequest(recording: r, clipDb: _clipDb(r, preview: false)),
  ], enqueue: false);

  /// Adds to the queue after what is playing (or plays now if nothing is).
  Future<bool> enqueue(EchoRecording r) => _play(<EchoClipRequest>[
    EchoClipRequest(recording: r, clipDb: _clipDb(r, preview: false)),
  ], enqueue: true);

  Future<bool> _play(
    List<EchoClipRequest> clips, {
    required bool enqueue,
  }) async {
    if (!consented) return false;
    try {
      final String? refusal = await _bridge.play(clips, enqueue: enqueue);
      if (refusal == null) return true;
      _say(switch (refusal) {
        'no-headphones' => 'Connect headphones first. Echo is set to play through headphones only.',
        'call' => 'Echo doesn\'t play during a call.',
        'missing' => 'That recording\'s audio is missing.',
        'queue-full' => 'The voice queue is full.',
        _ => 'Echo couldn\'t play that.',
      });
    } on Object catch (e) {
      logDiagnostic('echo.play', e);
      _say('Echo couldn\'t play that.');
    }
    return false;
  }

  Future<void> stop() => _guard('echo.stop', _bridge.stop);

  Future<void> stopNow() => _guard('echo.stopNow', _bridge.stopNow);

  // ---- Settings ----

  Future<void> updateSettings(EchoSettings s) async {
    final int? id = _profileId;
    if (id == null || !s.isValid || s == _settings) return;
    _settings = s;
    _repo.writeSettings(id, s);
    notifyListeners();
    await _guard('echo.mix', () => _bridge.setMix(s));
  }

  Future<void> wipe() => _guard('echo.wipe', _bridge.wipe);

  // ---- Helpers ----

  void _say(String text) {
    _notice = EchoNotice(++_noticeSeq, text);
    notifyListeners();
  }

  Future<void> _guard(String where, Future<void> Function() action) async {
    try {
      await action();
    } on Object catch (e) {
      logDiagnostic(where, e);
    }
  }

  @override
  void dispose() {
    _profiles.removeListener(_onProfiles);
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
