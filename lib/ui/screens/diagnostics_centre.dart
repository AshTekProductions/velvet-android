import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/json_read.dart';
import '../components/panels.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

/// Pieces of the diagnostics centre that read the native runtime section
/// (`runtime` and `extras` of the diagnostics snapshot). Everything here is
/// local, bounded on the native side, and free of names, addresses and audio.

/// Plain-text report for export. Contains no profile names, device
/// addresses, recording names, music titles or session names.
String buildDiagnosticsReport(
  JsonMap d, {
  required String appVersion,
  required JsonMap effectivePreferences,
  required JsonMap effectiveLimits,
  DateTime? now,
}) {
  final StringBuffer b = StringBuffer()
    ..writeln('Velvet diagnostics report')
    ..writeln('Created: ${(now ?? DateTime.now()).toIso8601String()}')
    ..writeln('App version: $appVersion')
    ..writeln('Contains no names, addresses, recordings or music titles.')
    ..writeln();
  void section(String title, Map<String, Object?> rows) {
    b.writeln('== $title ==');
    rows.forEach((String k, Object? v) => b.writeln('$k: ${v ?? '—'}'));
    b.writeln();
  }

  section('Device', <String, Object?>{
    'link': d['linkState'],
    'model code': d['modelCode'],
    'firmware': d['firmware'],
    'simulated': d['simulated'],
    'physically validated': d['safetyValidated'],
    'channels': (d['channels'] as List<Object?>?)?.length,
    'last device error': d['lastDeviceError'],
  });
  section('Bluetooth link', <String, Object?>{
    ...?(d['link'] as Map<Object?, Object?>?)?.map(
      (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
    ),
  });
  section('Safety', <String, Object?>{
    'session phase': d['sessionPhase'],
    'stop in progress': d['stopInProgress'],
    'update interlock': d['updateInProgress'],
    'manual switch-off pending': d['manualSwitchOffPending'],
    'phone battery %': d['phoneBatteryPercent'],
    'battery cutoff %': d['lowBatteryCutoffPercent'],
    'hard limit ms': d['absoluteMaxSessionMs'],
    'music on physical devices': d['musicOnPhysicalDevices'],
    'last stop reason': d['lastStopReason'],
    'last stop confirmation': d['lastStopConfirmation'],
  });
  section('Effective preferences', effectivePreferences);
  section('Effective limits', effectiveLimits);
  final JsonMap? rt = d['runtime'] is Map
      ? (d['runtime']! as Map<Object?, Object?>).cast<String, Object?>()
      : null;
  if (rt != null) {
    section('Engine', <String, Object?>{
      'source': rt['source'],
      'spec': rt['spec'] == null ? null : jsonEncode(rt['spec']),
      'elapsed ms': rt['elapsedMs'],
      'limit ms': rt['effectiveLimitMs'],
      'cap %': rt['capPercent'],
      'channel %': rt['channelPercents'],
      'standalone stop': rt['standaloneStop'],
      ...?(rt['pattern'] as Map<Object?, Object?>?)?.map(
        (Object? k, Object? v) =>
            MapEntry<String, Object?>('pattern.$k', _round(v)),
      ),
    });
    section('Music signal path', <String, Object?>{
      ...?(rt['music'] as Map<Object?, Object?>?)?.map(
        (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
      ),
    });
    b.writeln('== Command counts (kind: stage=count) ==');
    final Map<Object?, Object?> counts =
        (rt['counts'] as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
    counts.forEach((Object? kind, Object? stages) {
      final Map<Object?, Object?> s = stages! as Map<Object?, Object?>;
      b.writeln(
        '$kind: ${s.entries.where((MapEntry<Object?, Object?> e) => e.value != 0).map((MapEntry<Object?, Object?> e) => '${e.key}=${e.value}').join(', ')}',
      );
    });
    b.writeln();
    final int nowMs = (rt['now'] as num?)?.toInt() ?? 0;
    for (final (String title, String key) in <(String, String)>[
      ('Stop lifecycle', 'stops'),
      ('Transitions', 'transitions'),
      ('Errors', 'errors'),
      ('Recent commands', 'commands'),
    ]) {
      b.writeln('== $title ==');
      for (final Object? e
          in (rt[key] as List<Object?>?) ?? const <Object?>[]) {
        final Map<Object?, Object?> m = e! as Map<Object?, Object?>;
        final int t = (m['t'] as num?)?.toInt() ?? 0;
        final String stage = m['stage'] == null
            ? ''
            : '${m['stage']} ${m['kind']} ';
        b.writeln('-${_seconds(nowMs - t)}  $stage${m['text']}');
      }
      b.writeln();
    }
    b.writeln('== Output (t, requested → output) ==');
    for (final Object? e
        in (rt['outputs'] as List<Object?>?) ?? const <Object?>[]) {
      final Map<Object?, Object?> m = e! as Map<Object?, Object?>;
      b.writeln(
        '-${_seconds(nowMs - ((m['t'] as num?)?.toInt() ?? 0))}  ${m['req']} → ${m['out']}',
      );
    }
    b.writeln();
  }
  for (final Object? extra
      in (d['extras'] as List<Object?>?) ?? const <Object?>[]) {
    if (extra is Map) {
      section('Extra: ${extra['section'] ?? 'other'}', <String, Object?>{
        for (final MapEntry<Object?, Object?> e in extra.entries)
          if (e.key != 'section') '${e.key}': _round(e.value),
      });
    }
  }
  return b.toString();
}

Object? _round(Object? v) =>
    v is double ? double.parse(v.toStringAsFixed(3)) : v;

String _seconds(int ms) => '${(ms / 1000).toStringAsFixed(1)}s';

/// Requested (dashed) vs actually output (solid) levels per channel over the
/// last couple of minutes, as recorded by the native runtime.
class OutputGraph extends StatelessWidget {
  const OutputGraph({super.key, required this.samples, required this.nowMs});

  /// Each: {t, req: [..], out: [..]} (percent per channel).
  final List<Object?> samples;
  final int nowMs;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final int channels = samples.isEmpty
        ? 0
        : ((samples.last! as Map<Object?, Object?>)['out'] as List<Object?>?)
                  ?.length ??
              0;
    return Semantics(
      label:
          'Graph of requested and output level for $channels channels over the last ${samples.length} ticks',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            height: 140,
            width: double.infinity,
            child: CustomPaint(
              painter: _OutputPainter(samples: samples, nowMs: nowMs),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            children: <Widget>[
              for (int c = 0; c < channels; c++)
                Text(
                  'Motor ${c + 1}: solid = output, faint = requested',
                  style: style.text.caption.copyWith(color: _colour(c)),
                ),
              if (channels == 0)
                Text('No output recorded yet.', style: style.text.caption),
            ],
          ),
        ],
      ),
    );
  }
}

Color _colour(int channel) =>
    channel == 0 ? VelvetColors.crimsonBright : VelvetColors.silverBright;

class _OutputPainter extends CustomPainter {
  _OutputPainter({required this.samples, required this.nowMs});
  final List<Object?> samples;
  final int nowMs;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint grid = Paint()
      ..color = VelvetColors.border
      ..strokeWidth = 1;
    for (int i = 0; i <= 4; i++) {
      final double y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (samples.length < 2) return;
    final int first = ((samples.first! as Map<Object?, Object?>)['t'] as num)
        .toInt();
    // The recorded window, so a finished session still fills the graph.
    final int last = ((samples.last! as Map<Object?, Object?>)['t'] as num)
        .toInt();
    final int span = math.max(1, last - first);
    final int channels =
        ((samples.last! as Map<Object?, Object?>)['out'] as List<Object?>)
            .length;
    for (int c = 0; c < channels; c++) {
      for (final (String key, double alpha, double width)
          in <(String, double, double)>[('req', 0.35, 1.5), ('out', 1.0, 2)]) {
        final Path path = Path();
        bool started = false;
        for (final Object? e in samples) {
          final Map<Object?, Object?> m = e! as Map<Object?, Object?>;
          final List<Object?>? values = m[key] as List<Object?>?;
          if (values == null || c >= values.length) continue;
          final double x =
              size.width * (((m['t'] as num).toInt() - first) / span);
          final double y =
              size.height *
              (1 - ((values[c]! as num).toDouble() / 100).clamp(0, 1));
          if (started) {
            path.lineTo(x, y);
          } else {
            path.moveTo(x, y);
            started = true;
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..color = _colour(c).withValues(alpha: alpha),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_OutputPainter old) =>
      old.samples != samples || old.nowMs != nowMs;
}

/// A titled list of timestamped events (newest first), relative to now.
class EventList extends StatelessWidget {
  const EventList({
    super.key,
    required this.title,
    required this.events,
    required this.nowMs,
    this.limit = 12,
  });

  final String title;
  final List<Object?> events;
  final int nowMs;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final List<Map<Object?, Object?>> recent = <Map<Object?, Object?>>[
      for (final Object? e in events.reversed.take(limit))
        if (e is Map<Object?, Object?>) e,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionHeader(title),
        VelvetPanel(
          padding: const EdgeInsets.all(12),
          child: recent.isEmpty
              ? Text('Nothing recorded yet.', style: style.text.caption)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (final Map<Object?, Object?> m in recent)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          '−${_seconds(nowMs - ((m['t'] as num?)?.toInt() ?? nowMs))}  '
                          '${m['stage'] == null ? '' : '${m['stage']} · '}${m['text']}',
                          style: style.text.caption,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
