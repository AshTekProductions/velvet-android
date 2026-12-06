import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/core_bridge.dart' show StopTiming;
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

/// The emergency stop. Muted crimson, centred "Pineapples", clear
/// "STOP IMMEDIATELY" subtitle, no emblem, large target.
///
/// Fires on pointer-down, not on tap-up, so there is no gesture-arena delay;
/// no confirmation, no animation before the stop request.
class PineapplesButton extends StatelessWidget {
  const PineapplesButton({
    super.key,
    required this.onStop,
    this.compact = false,
  });

  final VoidCallback onStop;
  final bool compact;

  static const String semanticsLabel = 'Pineapples. Stop immediately.';

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Semantics(
      button: true,
      label: semanticsLabel,
      excludeSemantics: true,
      onTap: onStop,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (PointerDownEvent event) {
          // Android stamps touches on its uptime clock; native measures the
          // time from this touch to the stop for diagnostics.
          StopTiming.touchUptimeMs = event.timeStamp.inMilliseconds;
          onStop();
          unawaited(HapticFeedback.heavyImpact());
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 72 : 88),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[Color(0xFFA3203F), Color(0xFF5C0A1C)],
              ),
              border: Border.all(color: const Color(0xFFEAA2AE), width: 1.2),
              boxShadow: const <BoxShadow>[
                BoxShadow(color: Color(0x99D01E45), blurRadius: 24),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                // One line each, as large as the width allows: at big text
                // sizes or in narrow landscape columns the label shrinks to
                // fit instead of wrapping, so the button's height (and its
                // place on screen) stays predictable.
                children: <Widget>[
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Pineapples',
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: style.text.title.copyWith(
                        fontSize: compact ? 30 : 36,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'STOP IMMEDIATELY',
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: style.text.label.copyWith(
                        color: VelvetColors.silverBright,
                        fontSize: 13,
                      ),
                    ),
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
