import 'package:flutter/foundation.dart';

import '../core/json_read.dart';
import '../engine/session_preferences.dart';
import '../safety/safety_limits.dart';

/// Optional emblem shown beside a profile name.
enum ProfileEmblem { moon, rose, star, flame, key, crown, raven, candle }

/// Accent colours available for profiles. All meet contrast on black.
enum ProfileColour { crimson, rose, silver, violet, amber, emerald, azure }

/// A locally stored personal profile. Profiles are not accounts: there is
/// no authentication, no sync, and Velvet never guesses who is using it.
@immutable
class Profile {
  const Profile({
    required this.id,
    required this.name,
    required this.emblem,
    required this.colour,
    required this.preferences,
    required this.boundaries,
    required this.minimalSessionView,
    required this.createdAt,
    required this.updatedAt,
  });

  static const int maxNameLength = 32;

  final int id;
  final String name;
  final ProfileEmblem? emblem;
  final ProfileColour colour;
  final SessionPreferences preferences;

  /// Stricter-than-global limits for this profile only.
  final ProfileBoundaries boundaries;

  /// Whether this profile prefers the reduced session view.
  final bool minimalSessionView;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Trims and validates a user-entered name. Returns null when unusable.
  static String? normaliseName(String raw) {
    final String name = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.isEmpty || name.length > maxNameLength) return null;
    return name;
  }

  Profile copyWith({
    String? name,
    ProfileEmblem? Function()? emblem,
    ProfileColour? colour,
    SessionPreferences? preferences,
    ProfileBoundaries? boundaries,
    bool? minimalSessionView,
    DateTime? updatedAt,
  }) => Profile(
    id: id,
    name: name ?? this.name,
    emblem: emblem != null ? emblem() : this.emblem,
    colour: colour ?? this.colour,
    preferences: preferences ?? this.preferences,
    boundaries: boundaries ?? this.boundaries,
    minimalSessionView: minimalSessionView ?? this.minimalSessionView,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  /// Portable form used in backups (ids are reassigned on restore).
  JsonMap toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'emblem': emblem?.name,
    'colour': colour.name,
    'preferences': preferences.toJson(),
    'boundaries': boundaries.toJson(),
    'minimalSessionView': minimalSessionView,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  static Profile fromJson(JsonMap m) {
    final String? name = normaliseName(
      m.readString('name', maxLength: maxNameLength * 2),
    );
    if (name == null) throw const FormatException('Invalid profile name');
    return Profile(
      id: m.readInt('id', min: 1),
      name: name,
      emblem: m.readOptionalEnum('emblem', ProfileEmblem.values),
      colour: m.readEnum('colour', ProfileColour.values),
      preferences: SessionPreferences.fromJson(m.readMap('preferences')),
      boundaries: ProfileBoundaries.fromJson(m.readMap('boundaries')),
      minimalSessionView: m.readBool('minimalSessionView'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        m.readInt('createdAt', min: 0),
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        m.readInt('updatedAt', min: 0),
      ),
    );
  }
}
