import 'package:material_ui/material_ui.dart';

import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'velvet_icon.dart';

enum VelvetButtonKind { primary, secondary, quiet, destructive }

/// Gothic button from the UI kit template, rebuilt: crimson glow for primary,
/// dark panel with silver hairline for secondary. Minimum 52dp tall.
class VelvetButton extends StatelessWidget {
  const VelvetButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = VelvetButtonKind.secondary,
    this.icon,
    this.subtitle,
    this.expand = true,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final VelvetButtonKind kind;
  final VelvetIcons? icon;
  final String? subtitle;
  final bool expand;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final bool enabled = onPressed != null;
    final (
      Gradient? fill,
      Color background,
      Color borderColor,
    ) = switch (kind) {
      VelvetButtonKind.primary => (
        const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFFB0163A), VelvetColors.crimsonMuted],
        ),
        VelvetColors.crimson,
        const Color(0xFFE88A9A),
      ),
      VelvetButtonKind.destructive => (
        null,
        const Color(0xFF2A0A12),
        VelvetColors.danger,
      ),
      VelvetButtonKind.secondary => (
        null,
        const Color(0xD9190A0F),
        VelvetColors.border,
      ),
      VelvetButtonKind.quiet => (
        null,
        const Color(0x00000000),
        const Color(0x00000000),
      ),
    };
    final TextStyle labelStyle = kind == VelvetButtonKind.quiet
        ? style.text.body.copyWith(color: VelvetColors.silver)
        : style.text.button.copyWith(fontSize: subtitle == null ? 20 : 21);

    final Widget content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (icon != null) ...<Widget>[
          VelvetIcon(icon!, size: 22, color: VelvetColors.silverBright),
          const SizedBox(width: 10),
        ],
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(label, style: labelStyle, textAlign: TextAlign.center),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: style.text.caption.copyWith(
                    color: VelvetColors.silver,
                  ),
                  textAlign: TextAlign.center,
                ),
            ],
          ),
        ),
      ],
    );

    return Semantics(
      // Its own node, so screen readers never merge it into nearby text.
      container: true,
      button: true,
      enabled: enabled,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52, minWidth: 48),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: fill,
              color: fill == null ? background : null,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor, width: 1),
              boxShadow: kind == VelvetButtonKind.primary && enabled
                  ? const <BoxShadow>[
                      BoxShadow(color: Color(0x88D01E45), blurRadius: 18),
                    ]
                  : null,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onPressed,
                borderRadius: BorderRadius.circular(14),
                splashColor: const Color(0x33E4C9CB),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small square icon button (48dp target) with a required accessibility label.
class VelvetIconButton extends StatelessWidget {
  const VelvetIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color = VelvetColors.silver,
    this.bordered = false,
  });

  final VelvetIcons icon;
  final String label;
  final VoidCallback? onPressed;
  final Color color;
  final bool bordered;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: Tooltip(
      message: label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: bordered
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: VelvetColors.border),
                    color: const Color(0xB3190A0F),
                  )
                : null,
            child: VelvetIcon(
              icon,
              color: onPressed == null ? VelvetColors.muted : color,
            ),
          ),
        ),
      ),
    ),
  );
}
