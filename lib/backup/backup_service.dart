import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../app/app_settings.dart';
import '../core/app_log.dart';
import '../echo/echo_models.dart';
import '../learning/preference_learner.dart';
import '../profiles/profile.dart';
import '../safety/safety_limits.dart';
import '../services/system_bridge.dart';
import '../storage/echo_repository.dart';
import '../storage/profile_repository.dart';
import '../storage/session_repository.dart';
import '../storage/settings_repository.dart';
import '../storage/velvet_database.dart';
import 'backup_echo.dart';
import 'backup_format.dart';

/// What a restore changed, for an honest summary.
class RestoreReport {
  const RestoreReport({
    required this.profilesRestored,
    required this.sessionsRestored,
    required this.safetyLimitsKeptStricter,
    this.echoRecordingsRestored = 0,
    this.echoRecordingsSkipped = 0,
  });

  final int profilesRestored;
  final int sessionsRestored;

  /// True when imported limits were looser and the current, stricter ones were kept.
  final bool safetyLimitsKeptStricter;

  /// Echo recordings added, and ones left out (no audio in the backup, or
  /// already in the profile).
  final int echoRecordingsRestored;
  final int echoRecordingsSkipped;
}

/// Export and import of portable, password-encrypted backups.
///
/// Restoring is all-or-nothing: the file is decrypted and fully validated
/// before one database transaction applies it. Safety limits are only ever
/// tightened, and no device is touched.
class BackupService {
  BackupService({
    required VelvetDatabase database,
    required SettingsRepository settings,
    required ProfileRepository profiles,
    required SessionRepository sessions,
    required SystemBridge system,
    EchoRepository? echo,
    String? Function()? echoDirectory,
  }) : _echo = echo,
       _echoDirectory = echoDirectory ?? _none,
       _database = database,
       _settings = settings,
       _profiles = profiles,
       _sessions = sessions,
       _system = system;

  final VelvetDatabase _database;
  final SettingsRepository _settings;
  final ProfileRepository _profiles;
  final SessionRepository _sessions;
  final SystemBridge _system;
  final EchoRepository? _echo;
  final String? Function() _echoDirectory;

  static String? _none() => null;

  Uint8List buildPlain(
    BackupSelection selection, {
    required DateTime now,
    required String appVersion,
  }) {
    int audioBudget = BackupEcho.maxAudioBytes;
    BackupEcho? echoFor(int profileId) {
      final EchoRepository? repo = _echo;
      if (!selection.echo || repo == null) return null;
      final String? dir = _echoDirectory();
      final List<BackupEchoRecording> recordings = <BackupEchoRecording>[];
      for (final EchoRecording r in repo.recordings(profileId)) {
        Uint8List? audio;
        if (dir != null) {
          final File f = File('$dir${Platform.pathSeparator}${r.fileName}');
          try {
            if (f.existsSync() && f.lengthSync() <= audioBudget) {
              audio = f.readAsBytesSync();
              audioBudget -= audio.length;
            }
          } on FileSystemException catch (e) {
            logDiagnostic('backup.echoRead', e);
          }
        }
        recordings.add(
          BackupEchoRecording(
            name: r.name,
            extension: r.fileName.split('.').last,
            durationMs: r.durationMs,
            volumePercent: r.volumePercent,
            previewPercent: r.previewPercent,
            trimStartMs: r.trimStartMs,
            trimEndMs: r.trimEndMs,
            peakDb: r.peakDb,
            rmsDb: r.rmsDb,
            audio: audio,
          ),
        );
      }
      return BackupEcho(
        consentedAt: repo.consentedAt(profileId),
        settings: repo.settings(profileId),
        recordings: recordings,
      );
    }

    final List<BackupProfile> profiles = _profiles
        .list()
        .where((Profile p) => selection.profileIds.contains(p.id))
        .map(
          (Profile p) => BackupProfile(
            profile: p,
            learning: selection.learning
                ? _profiles.feedbackFor(p.id)
                : const <FeedbackEvent>[],
            echo: echoFor(p.id),
          ),
        )
        .toList();
    return BackupFormat.encode(
      createdAt: now,
      appVersion: appVersion,
      appSettings: selection.settings ? _settings.readApp() : null,
      wellbeing: selection.settings ? _settings.readWellbeing() : null,
      safety: selection.safetyLimits ? _settings.readSafety() : null,
      profiles: profiles,
      sessions: selection.sessionHistory
          ? _sessions.list(limit: BackupFormat.maxSessions)
          : const <SessionEntry>[],
      includeLearning: selection.learning,
    );
  }

  /// Returns false if the user cancelled choosing a location.
  Future<bool> export(
    BackupSelection selection,
    String password, {
    required String appVersion,
    DateTime? now,
  }) async {
    final DateTime time = now ?? DateTime.now();
    final Uint8List plain = buildPlain(
      selection,
      now: time,
      appVersion: appVersion,
    );
    final Uint8List blob = await _system.encryptBackup(plain, password);
    return _system.saveDocument(BackupFormat.fileName(time), blob);
  }

  /// Lets the user choose a file, then decrypts and validates it. Null if cancelled.
  Future<BackupContents?> open(String password) async {
    final Uint8List? blob = await _system.openDocument();
    if (blob == null) return null;
    final Uint8List plain = await _system.decryptBackup(blob, password);
    return BackupFormat.decode(plain);
  }

  /// Applies validated contents in one transaction. Any failure leaves all data unchanged.
  RestoreReport restore(
    BackupContents contents, {
    required bool settings,
    required bool safetyLimits,
    required bool sessionHistory,
    required bool learning,
    required Set<String> profileNames,
    bool echo = false,
  }) {
    // Audio files written before the transaction commits; deleted again if it fails.
    final List<File> written = <File>[];
    int echoRestored = 0;
    int echoSkipped = 0;
    void restoreEcho(int profileId, BackupEcho e) {
      final EchoRepository? repo = _echo;
      if (repo == null) return;
      repo.writeSettings(profileId, e.settings);
      if (e.consentedAt != null && repo.consentedAt(profileId) == null) {
        repo.setConsent(profileId, e.consentedAt);
      }
      final String? dir = _echoDirectory();
      final Set<String> have = <String>{
        for (final EchoRecording r in repo.recordings(profileId))
          '${r.name}0000${r.durationMs}',
      };
      for (final BackupEchoRecording r in e.recordings) {
        final Uint8List? audio = r.audio;
        if (audio == null ||
            dir == null ||
            have.contains('${r.name}0000${r.durationMs}') ||
            repo.count(profileId) >= EchoRepository.maxRecordingsPerProfile) {
          echoSkipped++;
          continue;
        }
        final String name = '${_randomHex(16)}.${r.extension}';
        final File f = File('$dir${Platform.pathSeparator}$name');
        Directory(dir).createSync(recursive: true);
        f.writeAsBytesSync(audio, flush: true);
        written.add(f);
        repo.add(
          profileId: profileId,
          name: r.name,
          fileName: name,
          durationMs: r.durationMs,
          peakDb: r.peakDb,
          rmsDb: r.rmsDb,
          volumePercent: r.volumePercent,
          previewPercent: r.previewPercent,
          trimStartMs: r.trimStartMs,
          trimEndMs: r.trimEndMs,
        );
        echoRestored++;
      }
    }

    try {
      return _restoreInTransaction(
        contents,
        settings: settings,
        safetyLimits: safetyLimits,
        sessionHistory: sessionHistory,
        learning: learning,
        profileNames: profileNames,
        onProfile: echo ? restoreEcho : null,
        echoCounts: () => (echoRestored, echoSkipped),
      );
    } on Object {
      for (final File f in written) {
        try {
          f.deleteSync();
        } on FileSystemException catch (e) {
          logDiagnostic('backup.echoCleanup', e);
        }
      }
      rethrow;
    }
  }

  static String _randomHex(int bytes) {
    final Random r = Random.secure();
    return List<String>.generate(
      bytes,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  RestoreReport _restoreInTransaction(
    BackupContents contents, {
    required bool settings,
    required bool safetyLimits,
    required bool sessionHistory,
    required bool learning,
    required Set<String> profileNames,
    required void Function(int profileId, BackupEcho echo)? onProfile,
    required (int, int) Function() echoCounts,
  }) {
    return _database.transaction(() {
      bool keptStricter = false;
      if (settings) {
        final AppSettings? app = contents.appSettings;
        if (app != null) {
          // Onboarding stays complete on this phone regardless of the backup.
          _settings.writeApp(app.copyWith(onboardingComplete: true));
        }
        final WellbeingSettings? w = contents.wellbeing;
        if (w != null) _settings.writeWellbeing(w);
      }
      if (safetyLimits && contents.safety != null) {
        final SafetyLimits current = _settings.readSafety();
        final SafetyLimits merged = current.mergeImported(contents.safety!);
        keptStricter = merged != contents.safety;
        _settings.writeSafety(merged);
      }

      final Map<int, int> idMap = <int, int>{};
      int profilesRestored = 0;
      final Map<String, Profile> existing = <String, Profile>{
        for (final Profile p in _profiles.list()) p.name.toLowerCase(): p,
      };
      for (final BackupProfile bp in contents.profiles) {
        if (!profileNames.contains(bp.profile.name)) continue;
        final Profile? match = existing[bp.profile.name.toLowerCase()];
        final Profile target;
        if (match != null) {
          _profiles.update(
            match.copyWith(
              emblem: () => bp.profile.emblem,
              colour: bp.profile.colour,
              preferences: bp.profile.preferences,
              boundaries: bp.profile.boundaries,
              minimalSessionView: bp.profile.minimalSessionView,
            ),
          );
          target = match;
        } else {
          target = _profiles.create(
            name: bp.profile.name,
            emblem: bp.profile.emblem,
            colour: bp.profile.colour,
            preferences: bp.profile.preferences,
            boundaries: bp.profile.boundaries,
            minimalSessionView: bp.profile.minimalSessionView,
          );
        }
        idMap[bp.profile.id] = target.id;
        if (onProfile != null && bp.echo != null) {
          onProfile(target.id, bp.echo!);
        }
        if (learning && contents.hasLearning) {
          _profiles.resetLearning(target.id);
          for (final FeedbackEvent e in bp.learning) {
            _profiles.addFeedback(target.id, e);
          }
        }
        profilesRestored++;
      }

      int sessionsRestored = 0;
      if (sessionHistory) {
        for (final SessionEntry s in contents.sessions) {
          final int? mapped = s.profileId == null ? null : idMap[s.profileId];
          _sessions.insert(s.withProfileId(mapped));
          sessionsRestored++;
        }
      }
      return RestoreReport(
        profilesRestored: profilesRestored,
        sessionsRestored: sessionsRestored,
        safetyLimitsKeptStricter: keptStricter,
        echoRecordingsRestored: echoCounts().$1,
        echoRecordingsSkipped: echoCounts().$2,
      );
    });
  }
}
