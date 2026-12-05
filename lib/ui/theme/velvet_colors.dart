import 'package:flutter/widgets.dart';

import '../../profiles/profile.dart';

/// Palette from the approved UI kit (templates/velvet_theme.dart), extended.
abstract final class VelvetColors {
  static const Color background = Color(0xFF090406);
  static const Color backgroundDeep = Color(0xFF040203);
  static const Color panel = Color(0xFF190A0F);
  static const Color panelRaised = Color(0xFF22101A);
  static const Color crimson = Color(0xFF940D2B);
  static const Color crimsonBright = Color(0xFFD01E45);
  static const Color crimsonMuted = Color(0xFF6E0A21);
  static const Color burgundy = Color(0xFF3A0712);
  static const Color border = Color(0xFF9A626B);
  static const Color silver = Color(0xFFE4C9CB);
  static const Color silverBright = Color(0xFFF6E8EA);
  static const Color muted = Color(0xFFBCA6AA);

  /// Status colours are always paired with text or an icon, never used alone.
  static const Color ok = Color(0xFF3FC66B);
  static const Color warning = Color(0xFFF0B44C);
  static const Color danger = Color(0xFFFF5D6E);

  static Color profile(ProfileColour c) => switch (c) {
    ProfileColour.crimson => crimsonBright,
    ProfileColour.rose => const Color(0xFFF07A92),
    ProfileColour.silver => silver,
    ProfileColour.violet => const Color(0xFFB48CF0),
    ProfileColour.amber => const Color(0xFFF0B44C),
    ProfileColour.emerald => const Color(0xFF5ED6A0),
    ProfileColour.azure => const Color(0xFF7DB8F5),
  };
}
