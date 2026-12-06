import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app/app_settings.dart';
import '../core/json_read.dart';
import '../engine/core_state.dart';
import '../engine/pattern_spec.dart';
import '../learning/preference_learner.dart';
import '../profiles/profile.dart';
import '../safety/safety_limits.dart';
import '../storage/session_repository.dart';
import 'backup_echo.dart';

/// Which parts of Velvet's data a backup contains.
@immutable
class BackupSelection {
  const BackupSelection({
    required this.settings,
    required this.safetyLimits,
    required this.sessionHistory,
    required this.learning,
    required this.profileIds,
    this.echo = false,
  });

  final bool settings;
  final bool safetyLimits;
  final bool sessionHistory;
  final bool learning;

  /// Profiles (with their preferences, boundaries and view options) to include.
  final Set<int> profileIds;

  /// Echo consent, settings and recordings of the selected profiles.
  final bool echo;

  bool get isEmpty =>
      !settings &&
      !safetyLimits &&
      !sessionHistory &&
      !learning &&
      profileIds.isEmpty;
}

@immutable
class BackupProfile {
  const BackupProfile({
    required this.profile,
    required this.learning,
    this.echo,
  });
  final Profile profile;

  /// Null unless Echo data was selected (or the backup has none).
  final BackupEcho? echo;

  /// Empty unless learning data was selected.
  final List<FeedbackEvent> learning;
}

/// Fully validated backup contents. Nothing is applied until this exists.
@immutable
class BackupContents {
  const BackupContents({
    required this.createdAt,
    this.appSettings,
    this.wellbeing,
    this.safety,
    this.profiles = const <BackupProfile>[],
    this.sessions = const <SessionEntry>[],
    this.hasLearning = false,
  });

  final DateTime createdAt;
  final AppSettings? appSettings;
  final WellbeingSettings? wellbeing;
  final SafetyLimits? safety;
  final List<BackupProfile> profiles;
  final List<SessionEntry> sessions;
  final bool hasLearning;
}

class BackupFormatException implements Exception {
  const BackupFormatException(this.message);
  final String message;

  @override
  String toString() => 'BackupFormatException: $message';
}

/// Plaintext JSON layout inside the encrypted envelope (see docs/BACKUP_FORMAT.md).
abstract final class BackupFormat {
  static const String formatId = 'velvet-backup';
  static const int version = 1;
  static const int maxPlainBytes = 16 * 1024 * 1024;
  static const int maxSessions = 20000;
  static const int maxProfiles = 24;
  static const int maxEventsPerProfile = 2000;
  static const int maxSamples = 4000;

  static String fileName(DateTime now) =>
      'Velvet_Backup_${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}.velvet';

  static Uint8List encode({
    required DateTime createdAt,
    required String appVersion,
    AppSettings? appSettings,
    WellbeingSettings? wellbeing,
    SafetyLimits? safety,
    List<BackupProfile> profiles = const <BackupProfile>[],
    List<SessionEntry> sessions = const <SessionEntry>[],
    bool includeLearning = false,
  }) {
    final JsonMap sections = <String, Object?>{
      if (appSettings != null) 'app': appSettings.toJson(),
      if (wellbeing != null) 'wellbeing': wellbeing.toJson(),
      if (safety != null) 'safety': safety.toJson(),
      if (profiles.isNotEmpty)
        'profiles': profiles
            .map(
              (BackupProfile p) => <String, Object?>{
                ...p.profile.toJson(),
                if (includeLearning)
                  'learning': p.learning.map(_eventToJson).toList(),
                if (p.echo != null) 'echo': p.echo!.toJson(),
              },
            )
            .toList(),
      if (sessions.isNotEmpty)
        'sessions': sessions.map(_sessionToJson).toList(),
    };
    final Uint8List bytes = utf8.encode(
      jsonEncode(<String, Object?>{
        'format': formatId,
        'version': version,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'appVersion': appVersion,
        'includesLearning': includeLearning,
        'sections': sections,
      }),
    );
    if (bytes.length > maxPlainBytes) {
      throw const BackupFormatException('Backup is too large');
    }
    return bytes;
  }

  /// Parses and validates every field. Throws [BackupFormatException] on any problem.
  static BackupContents decode(Uint8List bytes) {
    if (bytes.length > maxPlainBytes) {
      throw const BackupFormatException('Backup is too large');
    }
    try {
      final JsonMap root = asJsonMap(
        jsonDecode(utf8.decode(bytes, allowMalformed: false)),
        'backup',
      );
      if (root.readString('format', maxLength: 32) != formatId) {
        throw const BackupFormatException('Not a Velvet backup');
      }
      final int v = root.readInt('version');
      if (v != version) {
        throw const BackupFormatException('Unsupported backup version');
      }
      final bool hasLearning = root.readBool('includesLearning');
      final JsonMap sections = root.readMap('sections');

      final List<BackupProfile> profiles = <BackupProfile>[];
      if (sections['profiles'] != null) {
        final List<Object?> raw = asJsonList(sections['profiles'], 'profiles');
        if (raw.length > maxProfiles) {
          throw const BackupFormatException('Too many profiles');
        }
        final Set<String> names = <String>{};
        for (final Object? item in raw) {
          final JsonMap m = asJsonMap(item, 'profile');
          final Profile profile = Profile.fromJson(m);
          if (!names.add(profile.name.toLowerCase())) {
            throw const BackupFormatException('Duplicate profile names');
          }
          final List<FeedbackEvent> events = <FeedbackEvent>[];
          if (hasLearning && m['learning'] != null) {
            final List<Object?> rawEvents = asJsonList(
              m['learning'],
              'learning',
            );
            if (rawEvents.length > maxEventsPerProfile) {
              throw const BackupFormatException('Too much learning data');
            }
            events.addAll(
              rawEvents.map(
                (Object? e) => _eventFromJson(asJsonMap(e, 'event')),
              ),
            );
          }
          profiles.add(
            BackupProfile(
              profile: profile,
              learning: events,
              echo: m['echo'] == null
                  ? null
                  : BackupEcho.fromJson(m.readMap('echo')),
            ),
          );
        }
      }

      final List<SessionEntry> sessions = <SessionEntry>[];
      if (sections['sessions'] != null) {
        final List<Object?> raw = asJsonList(sections['sessions'], 'sessions');
        if (raw.length > maxSessions) {
          throw const BackupFormatException('Too many sessions');
        }
        for (final Object? item in raw) {
          sessions.add(_sessionFromJson(asJsonMap(item, 'session')));
        }
      }

      return BackupContents(
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          root.readInt('createdAt', min: 0),
        ),
        appSettings: sections['app'] == null
            ? null
            : AppSettings.fromJson(sections.readMap('app')),
        wellbeing: sections['wellbeing'] == null
            ? null
            : WellbeingSettings.fromJson(sections.readMap('wellbeing')),
        safety: sections['safety'] == null
            ? null
            : SafetyLimits.fromJson(sections.readMap('safety')),
        profiles: profiles,
        sessions: sessions,
        hasLearning: hasLearning,
      );
    } on FormatException catch (e) {
      throw BackupFormatException('Invalid backup: ${e.message}');
    } on ArgumentError {
      throw const BackupFormatException('Invalid backup values');
    }
  }

  static JsonMap _eventToJson(FeedbackEvent e) => <String, Object?>{
    'kind': e.kind.name,
    'style': e.style.name,
    'waveform': e.waveform.name,
    'flow': e.flow.name,
    'createdAt': e.createdAt.millisecondsSinceEpoch,
    'rating': e.rating,
    if (e.motorCount != null) 'motorCount': e.motorCount,
  };

  static FeedbackEvent _eventFromJson(JsonMap m) {
    final FeedbackKind kind = m.readEnum('kind', FeedbackKind.values);
    final int? rating = m.readOptionalInt('rating', min: 1, max: 5);
    if (kind == FeedbackKind.rating && rating == null) {
      throw const FormatException('rating missing');
    }
    return FeedbackEvent(
      kind: kind,
      style: m.readEnum('style', IntensityStyle.values),
      waveform: m.readEnum('waveform', Waveform.values),
      flow: m.readEnum('flow', PatternFlow.values),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        m.readInt('createdAt', min: 0),
      ),
      rating: rating,
      motorCount: m.readOptionalInt('motorCount', min: 1, max: 8),
    );
  }

  static JsonMap _sessionToJson(SessionEntry e) => <String, Object?>{
    'id': e.id,
    'name': e.name,
    'profileId': e.profileId,
    'startedAt': e.startedAt.millisecondsSinceEpoch,
    'durationMs': e.duration.inMilliseconds,
    'durationApproximate': e.durationApproximate,
    'stopReason': e.stopReason.name,
    'stopConfirmation': e.stopConfirmation.name,
    'spec': e.spec?.toWire(),
    'deviceModel': e.deviceModel,
    'peakPercent': e.peakPercent,
    'averagePercent': e.averagePercent,
    'samples': e.samples.toList(),
    'sampleIntervalMs': e.sampleInterval.inMilliseconds,
    'rating': e.rating,
    'liked': e.liked,
    'notes': e.notes,
    'favourite': e.favourite,
    if (e.channels.isNotEmpty)
      'channels': e.channels.map((ChannelTrace c) => c.toJson()).toList(),
  };

  static SessionEntry _sessionFromJson(JsonMap m) {
    final String id = m.readString('id', maxLength: 64);
    if (!RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(id)) {
      throw const FormatException('bad session id');
    }
    final List<Object?> rawSamples = asJsonList(m['samples'], 'samples');
    if (rawSamples.length > maxSamples) {
      throw const FormatException('too many samples');
    }
    final Uint8List samples = Uint8List(rawSamples.length);
    for (int i = 0; i < rawSamples.length; i++) {
      final Object? s = rawSamples[i];
      if (s is! int || s < 0 || s > 100) {
        throw const FormatException('bad sample');
      }
      samples[i] = s;
    }
    return SessionEntry(
      id: id,
      name: m.readString('name', maxLength: 64),
      profileId: m.readOptionalInt('profileId', min: 1),
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        m.readInt('startedAt', min: 0),
      ),
      duration: Duration(
        milliseconds: m.readInt('durationMs', min: 0, max: 3660000),
      ),
      durationApproximate: m.readBool('durationApproximate'),
      stopReason: m.readEnum('stopReason', StopReason.values),
      stopConfirmation: m.readEnum('stopConfirmation', StopConfirmation.values),
      spec: m['spec'] == null ? null : PatternSpec.fromWire(m.readMap('spec')),
      deviceModel: m.readOptionalString('deviceModel', maxLength: 128),
      peakPercent: m.readInt('peakPercent', min: 0, max: 100),
      averagePercent: m.readInt('averagePercent', min: 0, max: 100),
      samples: samples,
      sampleInterval: Duration(
        milliseconds: m.readInt('sampleIntervalMs', min: 1, max: 3600000),
      ),
      rating: m.readOptionalInt('rating', min: 1, max: 5),
      liked: m.readOptionalBool('liked'),
      notes: m.readOptionalString('notes', maxLength: 1000),
      favourite: m.readBool('favourite'),
      channels: ChannelTrace.listFromJson(m['channels'], samples.length),
    );
  }
}
