import 'dart:typed_data';

import '../app/app_settings.dart';
import '../learning/preference_learner.dart';
import '../profiles/profile.dart';
import '../safety/safety_limits.dart';
import '../services/system_bridge.dart';
import '../storage/profile_repository.dart';
import '../storage/session_repository.dart';
import '../storage/settings_repository.dart';
import '../storage/velvet_database.dart';
import 'backup_format.dart';

/// What a restore changed, for an honest summary.
class RestoreReport {
  const RestoreReport({
    required this.profilesRestored,
    required this.sessionsRestored,
    required this.safetyLimitsKeptStricter,
  });

  final int profilesRestored;
  final int sessionsRestored;

  /// True when imported limits were looser and the current, stricter ones were kept.
  final bool safetyLimitsKeptStricter;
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
  }) : _database = database,
       _settings = settings,
       _profiles = profiles,
       _sessions = sessions,
       _system = system;

  final VelvetDatabase _database;
  final SettingsRepository _settings;
  final ProfileRepository _profiles;
  final SessionRepository _sessions;
  final SystemBridge _system;

  Uint8List buildPlain(
    BackupSelection selection, {
    required DateTime now,
    required String appVersion,
  }) {
    final List<BackupProfile> profiles = _profiles
        .list()
        .where((Profile p) => selection.profileIds.contains(p.id))
        .map(
          (Profile p) => BackupProfile(
            profile: p,
            learning: selection.learning
                ? _profiles.feedbackFor(p.id)
                : const <FeedbackEvent>[],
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
          _sessions.insert(
            SessionEntry(
              id: s.id,
              name: s.name,
              profileId: mapped,
              startedAt: s.startedAt,
              duration: s.duration,
              durationApproximate: s.durationApproximate,
              stopReason: s.stopReason,
              stopConfirmation: s.stopConfirmation,
              spec: s.spec,
              deviceModel: s.deviceModel,
              peakPercent: s.peakPercent,
              averagePercent: s.averagePercent,
              samples: s.samples,
              sampleInterval: s.sampleInterval,
              rating: s.rating,
              liked: s.liked,
              notes: s.notes,
              favourite: s.favourite,
            ),
          );
          sessionsRestored++;
        }
      }
      return RestoreReport(
        profilesRestored: profilesRestored,
        sessionsRestored: sessionsRestored,
        safetyLimitsKeptStricter: keptStricter,
      );
    });
  }
}
