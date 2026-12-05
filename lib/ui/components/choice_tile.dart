import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

/// Selectable option tile used in Preferences (e.g. "Slow Build").
/// Selection is shown by border, glow and a check-style semantics flag.
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.detail,
    this.glyph,
  });

  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  /// Optional small waveform glyph painter.
  final CustomPainter? glyph;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      button: true,
      label: detail == null ? label : '$label, $detail',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? const Color(0xE0420A1A) : const Color(0xCC12070B),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? VelvetColors.crimsonBright
                  : VelvetColors.border,
              width: selected ? 1.5 : 1,
            ),
            boxShadow: selected
                ? const <BoxShadow>[
                    BoxShadow(color: Color(0x66D01E45), blurRadius: 12),
                  ]
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (glyph != null)
                SizedBox(
                  width: 40,
                  height: 14,
                  child: CustomPaint(painter: glyph),
                ),
              Text(
                label,
                textAlign: TextAlign.center,
                style: style.text.serifBody.copyWith(
                  fontSize: 16,
                  color: selected
                      ? VelvetColors.silverBright
                      : VelvetColors.silver,
                ),
              ),
              if (detail != null)
                Text(
                  '($detail)',
                  textAlign: TextAlign.center,
                  // Serif, like the mockup's "(Dull)" / "(Intense)".
                  style: style.text.serifBody.copyWith(
                    fontSize: 14,
                    color: VelvetColors.muted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lays out [ChoiceTile]s in equal columns, wrapping on narrow or scaled text.
class ChoiceRow extends StatelessWidget {
  const ChoiceRow({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final bool narrow =
        MediaQuery.textScalerOf(context).scale(14) > 22 ||
        MediaQuery.sizeOf(context).width < 340;
    if (narrow) {
      return Column(
        children: <Widget>[
          for (final Widget c in children)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: c),
        ],
      );
    }
    // Tiles in a row share one height, as in the approved mockup, even when
    // one label wraps to more lines than its neighbours.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );
  }
}

/// Tiny waveform icon for preference tiles.
class WaveGlyph extends CustomPainter {
  const WaveGlyph({
    required this.cycles,
    required this.amplitude,
    this.sharp = false,
  });

  final double cycles;
  final double amplitude;
  final bool sharp;

  @override
  void paint(Canvas canvas, Size size) {
    final Path path = Path();
    const int steps = 40;
    for (int i = 0; i <= steps; i++) {
      final double t = i / steps;
      final double phase = t * cycles;
      final double y = sharp
          ? ((phase % 1) < 0.5 ? -1.0 : 1.0)
          : math.sin(phase * 2 * math.pi);
      final Offset p = Offset(
        t * size.width,
        size.height / 2 + y * amplitude * size.height / 2,
      );
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = VelvetColors.silver,
    );
  }

  @override
  bool shouldRepaint(WaveGlyph old) =>
      old.cycles != cycles || old.amplitude != amplitude || old.sharp != sharp;
}
