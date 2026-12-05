import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

/// Recorded session activity. Draws only real samples; with no samples it
/// says so instead of drawing anything.
class ActivityGraph extends StatelessWidget {
  const ActivityGraph({
    super.key,
    required this.samples,
    required this.interval,
    this.showAxes = true,
    this.height = 180,
  });

  final Uint8List samples;
  final Duration interval;
  final bool showAxes;
  final double height;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    if (samples.isEmpty) {
      return SizedBox(
        height: showAxes ? height : 40,
        child: Center(
          child: Text(
            showAxes ? 'No activity was recorded for this session.' : '—',
            style: style.text.caption,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final int peak = samples.reduce((int a, int b) => a > b ? a : b);
    final Duration total = interval * samples.length;
    return Semantics(
      label:
          'Activity graph. ${samples.length} points over '
          '${formatDurationShort(total)}. Peak $peak percent.',
      excludeSemantics: true,
      child: SizedBox(
        height: height,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _GraphPainter(
              samples: samples,
              total: total,
              showAxes: showAxes,
              labelStyle: style.text.caption.copyWith(fontSize: 10.5),
            ),
          ),
        ),
      ),
    );
  }
}

class _GraphPainter extends CustomPainter {
  _GraphPainter({
    required this.samples,
    required this.total,
    required this.showAxes,
    required this.labelStyle,
  });

  final Uint8List samples;
  final Duration total;
  final bool showAxes;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final double left = showAxes ? 38 : 0;
    final double bottom = showAxes ? 20 : 0;
    final Rect plot = Rect.fromLTRB(
      left,
      4,
      size.width - 4,
      size.height - bottom,
    );

    if (showAxes) {
      final Paint grid = Paint()
        ..color = VelvetColors.border.withValues(alpha: 0.35)
        ..strokeWidth = 0.6;
      for (int pct = 0; pct <= 100; pct += 25) {
        final double y = plot.bottom - plot.height * pct / 100;
        canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
        _text(canvas, '$pct%', Offset(0, y - 7), 34, TextAlign.right);
      }
      for (int i = 0; i <= 5; i++) {
        final double x = plot.left + plot.width * i / 5;
        _text(
          canvas,
          formatClock(total * (i / 5)),
          Offset(x - 22, plot.bottom + 4),
          44,
          TextAlign.center,
        );
      }
      canvas.drawRect(
        plot,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = VelvetColors.border.withValues(alpha: 0.6),
      );
    }

    final Path line = Path();
    final int n = samples.length;
    for (int i = 0; i < n; i++) {
      final double x = n == 1
          ? plot.left
          : plot.left + plot.width * i / (n - 1);
      final double y = plot.bottom - plot.height * samples[i] / 100;
      i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
    }
    final Path area = Path.from(line)
      ..lineTo(plot.right, plot.bottom)
      ..lineTo(plot.left, plot.bottom)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xCCD01E45), Color(0x223A0712)],
        ).createShader(plot),
    );
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = VelvetColors.crimsonBright,
    );
  }

  void _text(
    Canvas canvas,
    String s,
    Offset at,
    double width,
    TextAlign align,
  ) {
    final TextPainter tp = TextPainter(
      text: TextSpan(text: s, style: labelStyle),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout(minWidth: width, maxWidth: width);
    tp.paint(canvas, at);
    tp.dispose();
  }

  @override
  bool shouldRepaint(_GraphPainter old) =>
      !identical(old.samples, samples) || old.showAxes != showAxes;
}
