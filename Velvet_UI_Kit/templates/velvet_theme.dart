import 'package:flutter/material.dart';

abstract final class VelvetColors {
  static const background = Color(0xFF090406);
  static const panel = Color(0xFF190A0F);
  static const crimson = Color(0xFF940D2B);
  static const border = Color(0xFF9A626B);
  static const silver = Color(0xFFE4C9CB);
  static const muted = Color(0xFFBCA6AA);
}

ThemeData velvetTheme() => ThemeData(
  brightness: Brightness.dark,
  scaffoldBackgroundColor: VelvetColors.background,
  colorScheme: const ColorScheme.dark(primary: VelvetColors.crimson,
    surface: VelvetColors.panel, onSurface: VelvetColors.silver),
  fontFamily: 'Manrope',
  textTheme: const TextTheme(
    headlineLarge: TextStyle(fontFamily: 'UnifrakturMaguntia', fontSize: 38),
    headlineMedium: TextStyle(fontFamily: 'PirataOne', fontSize: 30),
    bodyMedium: TextStyle(fontSize: 15),
  ),
);

class VelvetButton extends StatelessWidget {
  const VelvetButton({super.key, required this.label, required this.onPressed,
    this.primary = false});
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: OutlinedButton(onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        backgroundColor: primary ? VelvetColors.crimson : VelvetColors.panel,
        foregroundColor: VelvetColors.silver,
        side: const BorderSide(color: VelvetColors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ), child: Text(label, textAlign: TextAlign.center)),
  );
}
