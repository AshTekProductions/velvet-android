import 'package:material_ui/material_ui.dart';

import 'velvet_colors.dart';
import 'velvet_typography.dart';

/// Theme extension giving widgets access to Velvet typography and motion prefs.
@immutable
class VelvetStyle extends ThemeExtension<VelvetStyle> {
  const VelvetStyle({required this.text, required this.reduceMotion});

  final VelvetTypography text;
  final bool reduceMotion;

  static VelvetStyle of(BuildContext context) =>
      Theme.of(context).extension<VelvetStyle>() ??
      const VelvetStyle(
        text: VelvetTypography(highLegibility: false),
        reduceMotion: false,
      );

  @override
  VelvetStyle copyWith({VelvetTypography? text, bool? reduceMotion}) =>
      VelvetStyle(
        text: text ?? this.text,
        reduceMotion: reduceMotion ?? this.reduceMotion,
      );

  @override
  VelvetStyle lerp(VelvetStyle? other, double t) =>
      t < 0.5 ? this : other ?? this;
}

/// Builds Velvet's ThemeData from the approved kit palette. Material widgets
/// that are used (switches, sliders, text fields, dialogs) are restyled so
/// nothing looks like default Material.
ThemeData velvetTheme({
  required bool highLegibility,
  required bool reduceMotion,
}) {
  final VelvetTypography type = VelvetTypography(
    highLegibility: highLegibility,
  );
  const ColorScheme scheme = ColorScheme.dark(
    primary: VelvetColors.crimsonBright,
    onPrimary: VelvetColors.silverBright,
    secondary: VelvetColors.silver,
    surface: VelvetColors.panel,
    onSurface: VelvetColors.silver,
    error: VelvetColors.danger,
    outline: VelvetColors.border,
  );
  final OutlineInputBorder inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: VelvetColors.border),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: VelvetColors.background,
    fontFamily: 'Manrope',
    splashFactory: InkRipple.splashFactory,
    textTheme: TextTheme(
      displaySmall: type.title,
      headlineMedium: type.heading,
      titleMedium: type.bodyStrong,
      bodyLarge: type.body,
      bodyMedium: type.body,
      bodySmall: type.caption,
      labelLarge: type.bodyStrong,
    ),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: reduceMotion
            ? const _NoTransitionBuilder()
            : const FadeForwardsPageTransitionsBuilder(),
      },
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (Set<WidgetState> s) => s.contains(WidgetState.selected)
            ? VelvetColors.silverBright
            : VelvetColors.muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (Set<WidgetState> s) => s.contains(WidgetState.selected)
            ? VelvetColors.crimson
            : VelvetColors.panelRaised,
      ),
      trackOutlineColor: const WidgetStatePropertyAll<Color>(
        VelvetColors.border,
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: VelvetColors.crimsonBright,
      inactiveTrackColor: VelvetColors.panelRaised,
      thumbColor: VelvetColors.silverBright,
      overlayColor: Color(0x33D01E45),
      valueIndicatorColor: VelvetColors.crimson,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xCC12070B),
      labelStyle: type.body,
      hintStyle: type.body.copyWith(color: VelvetColors.muted),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: const BorderSide(
          color: VelvetColors.crimsonBright,
          width: 1.5,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: VelvetColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: VelvetColors.border),
      ),
      titleTextStyle: type.heading,
      contentTextStyle: type.body,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: VelvetColors.panelRaised,
      contentTextStyle: type.body,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: VelvetColors.border),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: const Color(0xCC12070B),
      selectedColor: VelvetColors.crimsonMuted,
      checkmarkColor: VelvetColors.silverBright,
      labelStyle: type.body.copyWith(fontSize: 15),
      side: const BorderSide(color: VelvetColors.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: VelvetColors.crimsonBright,
    ),
    extensions: <ThemeExtension<dynamic>>[
      VelvetStyle(text: type, reduceMotion: reduceMotion),
    ],
  );
}

class _NoTransitionBuilder extends PageTransitionsBuilder {
  const _NoTransitionBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
