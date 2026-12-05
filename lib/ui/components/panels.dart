import 'package:material_ui/material_ui.dart';

import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'ornaments.dart';
import 'velvet_icon.dart';

/// Dark translucent panel with a silver hairline border.
class VelvetPanel extends StatelessWidget {
  const VelvetPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.highlighted = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool highlighted;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xD9140810),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(
        color: highlighted ? VelvetColors.crimsonBright : VelvetColors.border,
        width: highlighted ? 1.3 : 1,
      ),
      boxShadow: highlighted
          ? const <BoxShadow>[
              BoxShadow(color: Color(0x55D01E45), blurRadius: 14),
            ]
          : null,
    ),
    child: Padding(padding: padding, child: child),
  );
}

enum NoticeTone { info, safety, warning }

/// Plain-language notice (info / safety / warning). Always icon + text, never colour alone.
class NoticePanel extends StatelessWidget {
  const NoticePanel({
    super.key,
    required this.title,
    required this.body,
    this.tone = NoticeTone.info,
    this.action,
  });

  final String title;
  final String body;
  final NoticeTone tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final (VelvetIcons icon, Color colour) = switch (tone) {
      NoticeTone.info => (VelvetIcons.info, VelvetColors.silver),
      NoticeTone.safety => (VelvetIcons.shield, VelvetColors.silver),
      NoticeTone.warning => (VelvetIcons.warning, VelvetColors.warning),
    };
    return Semantics(
      container: true,
      liveRegion: tone == NoticeTone.warning,
      child: VelvetPanel(
        highlighted: tone == NoticeTone.warning,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: VelvetIcon(icon, color: colour, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: style.text.bodyStrong),
                  const SizedBox(height: 4),
                  Text(body, style: style.text.body),
                  if (action != null) ...<Widget>[
                    const SizedBox(height: 10),
                    action!,
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Intensity Style" style section label with a small filigree flourish.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Row(
        children: <Widget>[
          Flexible(
            flex: 3,
            child: Semantics(
              header: true,
              child: Text(
                text,
                style: style.text.serifBody.copyWith(
                  fontSize: 19,
                  color: VelvetColors.silverBright,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Ornament(Ornament.divider, height: 14, opacity: 0.55),
          ),
          if (trailing != null) ...<Widget>[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Screen title in the gothic display face with optional subtitle.
class ScreenTitle extends StatelessWidget {
  const ScreenTitle(this.title, {super.key, this.subtitle, this.brand = false});

  final String title;
  final String? subtitle;
  final bool brand;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Column(
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: brand ? style.text.brand : style.text.title,
          ),
        ),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: style.text.serifBody,
          ),
        ],
      ],
    );
  }
}

/// A row in a settings list: label, optional description, trailing control.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.description,
    this.icon,
    this.trailing,
    this.onTap,
    this.destructive = false,
  });

  final String title;
  final String? description;
  final VelvetIcons? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final Color colour = destructive
        ? VelvetColors.danger
        : VelvetColors.silverBright;
    return MergeSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: <Widget>[
                  if (icon != null) ...<Widget>[
                    VelvetIcon(
                      icon!,
                      color: destructive
                          ? VelvetColors.danger
                          : VelvetColors.silver,
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          title,
                          style: style.text.bodyStrong.copyWith(color: colour),
                        ),
                        if (description != null)
                          Text(description!, style: style.text.caption),
                      ],
                    ),
                  ),
                  if (trailing != null)
                    trailing!
                  else if (onTap != null)
                    const VelvetIcon(
                      VelvetIcons.chevron,
                      size: 18,
                      color: VelvetColors.muted,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Status chip: coloured dot + text (text always present).
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.text,
    required this.colour,
    this.icon,
  });

  final String text;
  final Color colour;
  final VelvetIcons? icon;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xCC12070B),
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: VelvetColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                style: style.text.serifBody.copyWith(fontSize: 16),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (icon != null) ...<Widget>[
              const SizedBox(width: 8),
              VelvetIcon(icon!, size: 18),
            ],
          ],
        ),
      ),
    );
  }
}
