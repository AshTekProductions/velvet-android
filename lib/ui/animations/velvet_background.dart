import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../app/app_settings.dart';
import '../theme/velvet_colors.dart';

/// Shared app-wide backdrop: black velvet gradient, crimson glow and the
/// smoke shader. One instance lives under every route, so only one effect
/// ever animates.
///
/// Animation runs only while the app is resumed, motion is allowed and the
/// effect is enabled. Otherwise a single static frame is drawn. Time is
/// advanced by a Ticker, so a backgrounded or locked app schedules no frames.
class VelvetBackground extends StatefulWidget {
  const VelvetBackground({
    super.key,
    required this.child,
    required this.effects,
    required this.reduceMotion,
    this.energy,
  });

  final Widget child;
  final AmbientEffects effects;
  final bool reduceMotion;

  /// Optional 0..1 glow driven by the active session level.
  final ValueListenable<double>? energy;

  @override
  State<VelvetBackground> createState() => _VelvetBackgroundState();
}

class _VelvetBackgroundState extends State<VelvetBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static ui.FragmentProgram? _program;
  static Future<ui.FragmentProgram>? _loading;

  late final Ticker _ticker = createTicker(_onTick);
  final ValueNotifier<double> _time = ValueNotifier<double>(0);
  ui.FragmentShader? _shader;
  bool _appVisible = true;
  Duration _lastTick = Duration.zero;
  double _timeBase = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadShader());
  }

  Future<void> _loadShader() async {
    if (widget.effects == AmbientEffects.off) return;
    try {
      _loading ??= ui.FragmentProgram.fromAsset(
        'assets/shaders/velvet_smoke.frag',
      );
      _program ??= await _loading;
      if (!mounted) return;
      setState(() => _shader = _program!.fragmentShader());
      _updateTicker();
    } on Exception {
      // Without the shader the static gradient backdrop is still shown.
    }
  }

  @override
  void didUpdateWidget(VelvetBackground old) {
    super.didUpdateWidget(old);
    if (old.effects == AmbientEffects.off &&
        widget.effects != AmbientEffects.off) {
      unawaited(_loadShader());
    }
    _updateTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible = state == AppLifecycleState.resumed;
    _updateTicker();
  }

  bool get _shouldAnimate =>
      _appVisible &&
      _shader != null &&
      !widget.reduceMotion &&
      widget.effects != AmbientEffects.off &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _updateTicker() {
    if (!mounted) return;
    if (_shouldAnimate) {
      if (!_ticker.isActive) {
        _lastTick = Duration.zero;
        _timeBase = _time.value;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    // Smoke drifts slowly; ~30 updates per second is visually identical and halves GPU work.
    if (elapsed - _lastTick < const Duration(milliseconds: 33)) return;
    _lastTick = elapsed;
    _time.value = _timeBase + elapsed.inMicroseconds / 1e6;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateTicker();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _time.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui.FragmentShader? shader = _shader;
    final double strength = switch (widget.effects) {
      AmbientEffects.full => 1.0,
      AmbientEffects.subtle => 0.5,
      AmbientEffects.off => 0.0,
    };
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        const RepaintBoundary(
          child: CustomPaint(painter: _VelvetBasePainter()),
        ),
        if (shader != null && strength > 0)
          RepaintBoundary(
            child: CustomPaint(
              painter: _SmokePainter(
                shader: shader,
                time: _time,
                energy: widget.energy,
                strength: strength,
              ),
            ),
          ),
        widget.child,
      ],
    );
  }
}

/// Static velvet: deep gradient, central crimson bloom and vignette.
class _VelvetBasePainter extends CustomPainter {
  const _VelvetBasePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            VelvetColors.backgroundDeep,
            VelvetColors.background,
            Color(0xFF12050A),
          ],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.1),
          radius: 0.85,
          colors: <Color>[
            VelvetColors.crimson.withValues(alpha: 0.28),
            VelvetColors.burgundy.withValues(alpha: 0.12),
            const Color(0x00000000),
          ],
          stops: const <double>[0, 0.45, 1],
        ).createShader(rect),
    );
    // Soft vertical velvet folds.
    final Paint fold = Paint()..blendMode = BlendMode.plus;
    for (int i = 0; i < 9; i++) {
      final double x = size.width * (i + 0.5) / 9;
      fold.shader = LinearGradient(
        colors: <Color>[
          const Color(0x00000000),
          VelvetColors.crimson.withValues(alpha: 0.035),
          const Color(0x00000000),
        ],
      ).createShader(Rect.fromLTWH(x - 24, 0, 48, size.height));
      canvas.drawRect(Rect.fromLTWH(x - 24, 0, 48, size.height), fold);
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          radius: 1.05,
          colors: <Color>[Color(0x00000000), Color(0xCC000000)],
          stops: <double>[0.55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_VelvetBasePainter oldDelegate) => false;
}

class _SmokePainter extends CustomPainter {
  _SmokePainter({
    required this.shader,
    required this.time,
    required this.energy,
    required this.strength,
  }) : super(
         repaint: energy == null
             ? time
             : Listenable.merge(<Listenable>[time, energy]),
       );

  final ui.FragmentShader shader;
  final ValueListenable<double> time;
  final ValueListenable<double>? energy;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, time.value)
      ..setFloat(3, strength)
      ..setFloat(4, (energy?.value ?? 0.25).clamp(0.0, 1.0));
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_SmokePainter old) =>
      old.shader != shader || old.strength != strength;
}
