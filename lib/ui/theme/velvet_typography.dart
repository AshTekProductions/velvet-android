import 'package:flutter/widgets.dart';

import 'velvet_colors.dart';

/// Velvet's type scale. Gothic faces for branding and headings; Manrope for
/// anything functional (settings, safety, accessibility) so it stays legible.
///
/// With [highLegibility], blackletter is replaced by Cormorant Garamond.
@immutable
class VelvetTypography {
  const VelvetTypography({required this.highLegibility});

  final bool highLegibility;

  static const String _brand = 'UnifrakturMaguntia';
  static const String _decor = 'PirataOne';
  static const String _serif = 'CormorantGaramond';
  static const String _sans = 'Manrope';

  static List<FontVariation> _w(double weight) => <FontVariation>[
    FontVariation('wght', weight),
  ];

  TextStyle get brand => TextStyle(
    fontFamily: highLegibility ? _serif : _brand,
    fontVariations: highLegibility ? _w(700) : null,
    fontSize: 44,
    height: 1.05,
    color: VelvetColors.silverBright,
    shadows: _glow,
  );

  TextStyle get title => TextStyle(
    fontFamily: highLegibility ? _serif : _decor,
    fontVariations: highLegibility ? _w(700) : null,
    fontSize: 34,
    height: 1.1,
    color: VelvetColors.silverBright,
    shadows: _glow,
  );

  TextStyle get heading => TextStyle(
    fontFamily: highLegibility ? _serif : _decor,
    fontVariations: highLegibility ? _w(700) : null,
    fontSize: 22,
    height: 1.2,
    color: VelvetColors.silver,
  );

  /// Button labels: Pirata One per the approved design.
  TextStyle get button => TextStyle(
    fontFamily: highLegibility ? _serif : _decor,
    fontVariations: highLegibility ? _w(700) : null,
    fontSize: 22,
    height: 1.1,
    color: VelvetColors.silverBright,
  );

  /// Large numerals (timer, intensity).
  TextStyle get numeral => TextStyle(
    fontFamily: _serif,
    fontVariations: _w(500),
    fontSize: 56,
    height: 1.0,
    color: VelvetColors.silverBright,
    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
  );

  TextStyle get serifBody => TextStyle(
    fontFamily: _serif,
    fontVariations: _w(500),
    fontSize: 18,
    height: 1.3,
    color: VelvetColors.silver,
  );

  TextStyle get body => TextStyle(
    fontFamily: _sans,
    fontVariations: _w(450),
    fontSize: 15,
    height: 1.45,
    color: VelvetColors.silver,
  );

  TextStyle get bodyStrong =>
      body.copyWith(fontVariations: _w(650), color: VelvetColors.silverBright);

  TextStyle get caption => TextStyle(
    fontFamily: _sans,
    fontVariations: _w(500),
    fontSize: 12.5,
    height: 1.35,
    color: VelvetColors.muted,
  );

  /// Small capitals labels ("INTENSITY", "STOP IMMEDIATELY").
  TextStyle get label => TextStyle(
    fontFamily: _sans,
    fontVariations: _w(600),
    fontSize: 12,
    letterSpacing: 2.2,
    color: VelvetColors.silver,
  );

  static const List<Shadow> _glow = <Shadow>[
    Shadow(color: Color(0xAAD01E45), blurRadius: 18),
    Shadow(color: Color(0x66000000), blurRadius: 4, offset: Offset(0, 2)),
  ];
}
