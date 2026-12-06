import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../resonance/resonance_controller.dart';
import '../../resonance/resonance_models.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

/// Smoothed visual state built from analysis frames. Transient flashes decay
/// per frame; with reduced motion there are no flashes and values move slowly.
class VisualState extends ChangeNotifier {
  VisualState({required this.reduceMotion});

  bool reduceMotion;
  VisualFrame? frame;
  final List<double> spectrum = List<double>.filled(48, 0);
  List<double> waveform = const <double>[];
  double bass = 0, mid = 0, treble = 0, level = 0;
  double kickFlash = 0, snareFlash = 0, cymbalFlash = 0;

  void push(VisualFrame f) {
    frame = f;
    final double a = reduceMotion ? 0.12 : 0.45;
    double ease(double old, double v) => old + (v - old) * a;
    for (int i = 0; i < spectrum.length && i < f.spectrum.length; i++) {
      // Fast attack, eased release, so peaks read clearly.
      final double v = f.spectrum[i];
      spectrum[i] = v > spectrum[i] && !reduceMotion ? v : ease(spectrum[i], v);
    }
    waveform = f.waveform;
    bass = ease(bass, f.bass);
    mid = ease(mid, f.mid);
    treble = ease(treble, f.treble);
    level = ease(level, ((f.levelDb + 60) / 60).clamp(0.0, 1.0));
    const double decay = 0.82;
    kickFlash = reduceMotion ? 0 : (f.kickOnset ? 1 : kickFlash * decay);
    snareFlash = reduceMotion ? 0 : (f.snareOnset ? 1 : snareFlash * decay);
    cymbalFlash = reduceMotion ? 0 : (f.cymbalOnset ? 1 : cymbalFlash * decay);
    notifyListeners();
  }

  void clear() {
    frame = null;
    spectrum.fillRange(0, spectrum.length, 0);
    waveform = const <double>[];
    bass = mid = treble = level = 0;
    kickFlash = snareFlash = cymbalFlash = 0;
    notifyListeners();
  }
}

/// Listens to analysis frames only while it is on screen in an active tab.
/// The native side sends frames only while Velvet is visible and music plays,
/// so nothing runs when the screen is off or the app is in the background.
class VisualFeed extends StatefulWidget {
  const VisualFeed({super.key, required this.builder});
  final Widget Function(BuildContext, VisualState) builder;

  @override
  State<VisualFeed> createState() => _VisualFeedState();
}

class _VisualFeedState extends State<VisualFeed> {
  VisualState? _state;
  StreamSubscription<VisualFrame>? _sub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool reduce = VelvetStyle.of(context).reduceMotion;
    (_state ??= VisualState(reduceMotion: reduce)).reduceMotion = reduce;
    final bool active = TickerMode.valuesOf(context).enabled;
    if (active && _sub == null) {
      final ResonanceController r = AppScope.of(context).resonance;
      _sub = r.visualFrames.listen(_state!.push, onError: (Object _) {});
    } else if (!active && _sub != null) {
      unawaited(_sub!.cancel());
      _sub = null;
    }
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _state?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _state!);
}

/// The chosen visualiser style, painted from [state].
class Visualiser extends StatelessWidget {
  const Visualiser({
    super.key,
    required this.state,
    required this.style,
    this.child,
  });

  final VisualState state;
  final VisualiserStyle style;

  /// Centre content for the halo (the cover art).
  final Widget? child;

  @override
  Widget build(BuildContext context) => Semantics(
    // Purely visual; the read-out carries the same information as text.
    excludeSemantics: true,
    child: RepaintBoundary(
      child: CustomPaint(
        painter: switch (style) {
          VisualiserStyle.halo => _HaloPainter(state),
          VisualiserStyle.spectrum => _SpectrumPainter(state),
          VisualiserStyle.waveform => _WaveformPainter(state),
          VisualiserStyle.bands => _BandsPainter(state),
        },
        child: child,
      ),
    ),
  );
}

const Color _crimson = VelvetColors.crimsonBright;
const Color _silver = VelvetColors.silver;

class _HaloPainter extends CustomPainter {
  _HaloPainter(this.s) : super(repaint: s);
  final VisualState s;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset c = size.center(Offset.zero);
    final double r0 = size.shortestSide * 0.36;
    final double room = size.shortestSide * 0.13;
    // Bass breath: a soft crimson glow behind the art.
    final double glow = 0.25 + 0.55 * s.bass + 0.3 * s.kickFlash;
    canvas.drawCircle(
      c,
      r0 + room * 0.4,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            _crimson.withValues(alpha: (glow * 0.55).clamp(0, 0.8)),
            _crimson.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: r0 + room)),
    );
    // Spectrum as filigree spokes, mirrored so the ring is symmetrical.
    final Paint spoke = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.6, size.shortestSide / 150);
    final int n = s.spectrum.length;
    for (int i = 0; i < n; i++) {
      final double v = s.spectrum[i];
      final double len = 3 + room * v;
      for (final int side in <int>[-1, 1]) {
        final double ang = -math.pi / 2 + side * (i + 0.5) / n * math.pi;
        final Offset dir = Offset(math.cos(ang), math.sin(ang));
        spoke.color = Color.lerp(
          _silver,
          _crimson,
          (v * 1.4).clamp(0, 1),
        )!.withValues(alpha: 0.35 + 0.65 * v);
        canvas.drawLine(c + dir * (r0 + 4), c + dir * (r0 + 4 + len), spoke);
      }
    }
    // Hairline rings; the outer one flashes silver on cymbals, crimson on kicks.
    canvas.drawCircle(
      c,
      r0,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Color.lerp(VelvetColors.border, _crimson, s.kickFlash)!,
    );
    if (s.cymbalFlash > 0.05 || s.snareFlash > 0.05) {
      canvas.drawCircle(
        c,
        r0 + room + 6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = _silver.withValues(
            alpha: 0.6 * math.max(s.cymbalFlash, s.snareFlash),
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_HaloPainter old) => old.s != s;
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter(this.s) : super(repaint: s);
  final VisualState s;

  @override
  void paint(Canvas canvas, Size size) {
    final int n = s.spectrum.length;
    final double w = size.width / n;
    final Paint p = Paint();
    for (int i = 0; i < n; i++) {
      final double v = s.spectrum[i];
      final double h = math.max(2, v * size.height);
      p.shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: <Color>[VelvetColors.crimsonMuted, _crimson, _silver],
        stops: const <double>[0, 0.7, 1],
      ).createShader(Rect.fromLTWH(0, 0, w, size.height));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * w + w * 0.15, size.height - h, w * 0.7, h),
          Radius.circular(w * 0.3),
        ),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_SpectrumPainter old) => old.s != s;
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter(this.s) : super(repaint: s);
  final VisualState s;

  @override
  void paint(Canvas canvas, Size size) {
    final double mid = size.height / 2;
    canvas.drawLine(
      Offset(0, mid),
      Offset(size.width, mid),
      Paint()
        ..color = VelvetColors.border.withValues(alpha: 0.5)
        ..strokeWidth = 0.8,
    );
    final List<double> w = s.waveform;
    if (w.length < 2) return;
    final Path path = Path();
    for (int i = 0; i < w.length; i++) {
      final Offset o = Offset(
        i / (w.length - 1) * size.width,
        mid - w[i] * mid * 0.92,
      );
      i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = _crimson.withValues(alpha: 0.18 + 0.3 * s.kickFlash),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = _silver,
    );
  }

  @override
  bool shouldRepaint(_WaveformPainter old) => old.s != s;
}

class _BandsPainter extends CustomPainter {
  _BandsPainter(this.s) : super(repaint: s);
  final VisualState s;

  @override
  void paint(Canvas canvas, Size size) {
    final List<(double, double)> bands = <(double, double)>[
      (s.bass, s.kickFlash),
      (s.mid, s.snareFlash),
      (s.treble, s.cymbalFlash),
    ];
    final double w = size.width / 3;
    for (int i = 0; i < 3; i++) {
      final (double v, double flash) = bands[i];
      final double h = math.max(3, v * size.height);
      final Rect r = Rect.fromLTWH(
        i * w + w * 0.22,
        size.height - h,
        w * 0.56,
        h,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(8)),
        Paint()
          ..color = Color.lerp(
            VelvetColors.crimsonMuted,
            _crimson,
            v,
          )!.withValues(alpha: 0.9),
      );
      if (flash > 0.05) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(r.inflate(3), const Radius.circular(10)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = _silver.withValues(alpha: flash),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BandsPainter old) => old.s != s;
}

/// Text read-out of the analysis, refreshed four times a second. Honest about
/// confidence: tempo is shown only once it is reasonably certain.
class AnalysisReadout extends StatefulWidget {
  const AnalysisReadout({super.key, required this.state});
  final VisualState state;

  @override
  State<AnalysisReadout> createState() => _AnalysisReadoutState();
}

class _AnalysisReadoutState extends State<AnalysisReadout> {
  Timer? _timer;
  VisualFrame? _shown;
  bool _kick = false, _snare = false, _cymbal = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_collect);
  }

  void _collect() {
    final VisualFrame? f = widget.state.frame;
    if (f == null) return;
    _kick |= f.kickOnset;
    _snare |= f.snareOnset;
    _cymbal |= f.cymbalOnset;
    _timer ??= Timer(const Duration(milliseconds: 250), () {
      _timer = null;
      if (!mounted) return;
      setState(() => _shown = widget.state.frame);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.state.removeListener(_collect);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final VisualFrame? f = _shown;
    final (bool kick, bool snare, bool cymbal) = (_kick, _snare, _cymbal);
    _kick = _snare = _cymbal = false;
    if (f == null) {
      return Text(
        'Analysis appears here while music plays.',
        style: style.text.caption,
        textAlign: TextAlign.center,
      );
    }
    final String tempo = f.tempoConfidence >= 0.3 && f.tempoBpm > 0
        ? '≈ ${f.tempoBpm.round()} BPM${f.tempoChanged ? ' (changed)' : ''}'
        : 'Finding the tempo…';
    final String character = f.quiet
        ? 'Quiet passage'
        : f.percussiveness > 0.6
        ? 'Percussive'
        : f.sustained > 0.6
        ? 'Sustained, harmonic'
        : f.vocalRange > 0.5
        ? 'Voice-range energy'
        : 'Mixed';
    Widget chip(String label, bool on) => Semantics(
      label: '$label ${on ? 'detected' : 'not detected'}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: on ? VelvetColors.crimsonBright : VelvetColors.border,
          ),
          color: on ? const Color(0x55D01E45) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? VelvetColors.crimsonBright : null,
                border: Border.all(
                  color: on ? VelvetColors.crimsonBright : VelvetColors.muted,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(label, style: style.text.caption),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: <Widget>[
            chip('Low hit', kick),
            chip('Snare-like', snare),
            chip('Cymbal-like', cymbal),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 16,
          runSpacing: 4,
          children: <Widget>[
            Text(tempo, style: style.text.body),
            Text(character, style: style.text.body),
            Text(
              'Level ${f.levelDb.round()} dB · range ${f.dynamicRangeDb.round()} dB',
              style: style.text.caption,
            ),
            if (f.suddenChange)
              Text(
                f.levelChangeDb > 0 ? 'Sudden swell' : 'Sudden drop',
                style: style.text.caption.copyWith(
                  color: VelvetColors.crimsonBright,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
