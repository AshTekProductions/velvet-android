import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../layout/responsive.dart';
import '../theme/velvet_colors.dart';

/// Decorative SVG ornament. Always excluded from semantics.
class Ornament extends StatelessWidget {
  const Ornament(
    this.asset, {
    super.key,
    this.width,
    this.height,
    this.mirror = false,
    this.flipVertical = false,
    this.opacity = 1,
  });

  static const String corner = 'assets/ornaments/corner_filigree.svg';
  static const String crest = 'assets/ornaments/crest.svg';
  static const String divider = 'assets/ornaments/divider.svg';
  static const String rose = 'assets/ornaments/rose.svg';
  static const String moon = 'assets/ornaments/moon.svg';
  static const String pentagram = 'assets/ornaments/pentagram.svg';
  static const String sigilRing = 'assets/ornaments/sigil_ring.svg';

  final String asset;
  final double? width;
  final double? height;
  final bool mirror;
  final bool flipVertical;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    Widget svg = SvgPicture.asset(
      asset,
      width: width,
      height: height,
      excludeFromSemantics: true,
    );
    if (mirror || flipVertical) {
      svg = Transform.scale(
        scaleX: mirror ? -1 : 1,
        scaleY: flipVertical ? -1 : 1,
        child: svg,
      );
    }
    if (opacity < 1) svg = Opacity(opacity: opacity, child: svg);
    return ExcludeSemantics(child: svg);
  }
}

/// Ornate divider with optional centred label.
class OrnateDivider extends StatelessWidget {
  const OrnateDivider({super.key, this.width = 220});
  final double width;

  @override
  Widget build(BuildContext context) =>
      Center(child: Ornament(Ornament.divider, width: width, opacity: 0.85));
}

/// Silver filigree frame around a screen: four corners, thin double border
/// and an optional pentagram crest. Painted once and cached.
class GothicFrame extends StatelessWidget {
  const GothicFrame({
    super.key,
    required this.child,
    this.crest = true,
    this.chains = false,
    this.roses = false,
  });

  final Widget child;
  final bool crest;
  final bool chains;
  final bool roses;

  @override
  Widget build(BuildContext context) {
    // Ornaments scale with the shortest side, so landscape and tablets keep
    // the portrait proportions instead of stretching or overlapping.
    final double cornerSize = math.min(
      96,
      MediaQuery.sizeOf(context).shortestSide * 0.24,
    );
    final double crestSize = crestWidth(context);
    final double scale = ornamentScale(context);
    // Expand: the content always fills the whole frame. A loose Stack let
    // scrollable content shrink-wrap to its widest child (v1.1.0 landscape bug).
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: Stack(
                children: <Widget>[
                  const Positioned.fill(
                    child: CustomPaint(painter: _FrameBorderPainter()),
                  ),
                  if (chains)
                    Positioned.fill(
                      child: CustomPaint(
                        painter: ChainDrapePainter(sag: 70 * scale),
                      ),
                    ),
                  Positioned(
                    left: 2,
                    top: 2,
                    child: Ornament(Ornament.corner, width: cornerSize),
                  ),
                  Positioned(
                    right: 2,
                    top: 2,
                    child: Ornament(
                      Ornament.corner,
                      width: cornerSize,
                      mirror: true,
                    ),
                  ),
                  Positioned(
                    left: 2,
                    bottom: 2,
                    child: Ornament(
                      Ornament.corner,
                      width: cornerSize,
                      flipVertical: true,
                    ),
                  ),
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Ornament(
                      Ornament.corner,
                      width: cornerSize,
                      mirror: true,
                      flipVertical: true,
                    ),
                  ),
                  if (crest)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Ornament(Ornament.crest, width: crestSize),
                      ),
                    ),
                  if (roses) ...<Widget>[
                    Positioned(
                      left: 6,
                      top: 150 * scale,
                      child: Ornament(Ornament.rose, width: 72 * scale),
                    ),
                    Positioned(
                      right: 6,
                      top: 150 * scale,
                      child: Ornament(
                        Ornament.rose,
                        width: 72 * scale,
                        mirror: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _FrameBorderPainter extends CustomPainter {
  const _FrameBorderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final Paint outer = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          VelvetColors.silver,
          VelvetColors.border,
          VelvetColors.silver,
          VelvetColors.border,
        ],
      ).createShader(Offset.zero & size);
    final RRect r1 = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(6),
      const Radius.circular(22),
    );
    canvas.drawRRect(r1, outer);
    canvas.drawRRect(
      r1.deflate(5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = VelvetColors.border.withValues(alpha: 0.6),
    );
  }

  @override
  bool shouldRepaint(_FrameBorderPainter old) => false;
}

/// Hanging silver chains (catenary) from the top corners, as in the mockup.
class ChainDrapePainter extends CustomPainter {
  const ChainDrapePainter({this.sag = 70});

  /// Lowest point of each swag below its anchors, in logical pixels.
  final double sag;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint link = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..shader = const LinearGradient(
        colors: <Color>[VelvetColors.silverBright, VelvetColors.border],
      ).createShader(Offset.zero & size);
    final Paint shade = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4
      ..color = const Color(0x99000000);
    _chain(
      canvas,
      Offset(size.width * 0.06, 18),
      Offset(size.width * 0.42, 22),
      sag,
      link,
      shade,
    );
    _chain(
      canvas,
      Offset(size.width * 0.58, 22),
      Offset(size.width * 0.94, 18),
      sag,
      link,
      shade,
    );
  }

  void _chain(
    Canvas canvas,
    Offset a,
    Offset b,
    double sag,
    Paint link,
    Paint shade,
  ) {
    const int links = 22;
    for (int i = 0; i < links; i++) {
      final double t = (i + 0.5) / links;
      final Offset p = Offset.lerp(
        a,
        b,
        t,
      )!.translate(0, sag * 4 * t * (1 - t));
      final double t2 = (i + 0.6) / links;
      final Offset q = Offset.lerp(
        a,
        b,
        t2,
      )!.translate(0, sag * 4 * t2 * (1 - t2));
      final double angle = math.atan2(q.dy - p.dy, q.dx - p.dx);
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(angle);
      final Rect r = i.isEven
          ? const Rect.fromLTWH(-6.5, -3.5, 13, 7)
          : const Rect.fromLTWH(-6.5, -1.2, 13, 2.4);
      canvas.drawOval(r.shift(const Offset(0.8, 1.2)), shade);
      canvas.drawOval(r, link);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(ChainDrapePainter old) => old.sag != sag;
}
