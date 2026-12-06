import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../core/app_log.dart';
import '../../core/json_read.dart';
import '../../engine/session_preferences.dart';
import '../../safety/safety_limits.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';
import 'connection_report_screen.dart';
import '../resonance/visualiser.dart';
import 'diagnostics_centre.dart';

/// Optional developer diagnostics. Off unless switched on in Settings.
///
/// Everything shown is read from the native core on request, once a second,
/// only while this screen is open. Nothing is recorded, uploaded or kept, and
/// the snapshot carries no names, addresses or session content.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  static const Duration refreshInterval = Duration(seconds: 1);

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _started = false;
  JsonMap? _data;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      WidgetsBinding.instance.addObserver(this);
      _resume();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Polling stops whenever Velvet is not in the foreground (screen locked,
    // another app open) and picks up again when it returns.
    if (state == AppLifecycleState.resumed) {
      _resume();
    } else {
      _pause();
    }
  }

  void _resume() {
    if (_timer != null) return;
    unawaited(_refresh());
    _timer = Timer.periodic(
      DiagnosticsScreen.refreshInterval,
      (_) => unawaited(_refresh()),
    );
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pause();
    super.dispose();
  }

  Future<void> _refresh() async {
    final AppServices services = AppScope.of(context);
    try {
      final JsonMap next = await services.core.diagnostics();
      if (!mounted) return;
      setState(() {
        _data = next;
        _failed = false;
      });
    } on Exception catch (e) {
      logDiagnostic('diagnostics.read', e);
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final JsonMap? d = _data;
    return VelvetPage(
      title: 'Diagnostics',
      subtitle: 'For troubleshooting. Stays on this phone.',
      children: <Widget>[
        if (_failed)
          const NoticePanel(
            title: 'Diagnostics unavailable',
            body: 'The native core did not answer. Safety features are not affected.',
            tone: NoticeTone.safety,
          ),
        if (d == null && !_failed) Text('Reading…', style: style.text.caption),
        if (d != null) ...<Widget>[
          _Section(
            title: 'Device',
            rows: <(String, String)>[
              ('Link', _text(d['linkState'])),
              ('Model', _model(d)),
              ('Firmware', _text(d['firmware'])),
              ('Hardware validated', _yesNo(d['safetyValidated'])),
              ('Last device error', _text(d['lastDeviceError'])),
            ],
          ),
          _Section(title: 'Actuator channels', rows: _channels(d['channels'])),
          _Section(title: 'Bluetooth command link', rows: _link(d['link'])),
          _Section(
            title: 'Safety',
            rows: <(String, String)>[
              ('Session', _text(d['sessionPhase'])),
              (
                'Update interlock',
                d['updateInProgress'] == true
                    ? 'Update in progress: sessions blocked'
                    : 'Clear',
              ),
              (
                'Manual switch-off pending',
                _yesNo(d['manualSwitchOffPending']),
              ),
              ('Phone battery', _percent(d['phoneBatteryPercent'])),
              ('Battery cutoff', _percent(d['lowBatteryCutoffPercent'])),
              ('Hard session limit', _minutes(d['absoluteMaxSessionMs'])),
            ],
          ),
          _Section(
            title: 'Last session ended',
            rows: <(String, String)>[
              ('Reason', _text(d['lastStopReason'])),
              ('Stop confirmation', _text(d['lastStopConfirmation'])),
            ],
          ),
          ..._runtime(context, d),
        ],
        const SizedBox(height: 12),
        VelvetButton(
          key: const ValueKey<String>('diagnostics-connection-report'),
          label: 'Connection report',
          subtitle: 'The last connection attempt, step by step, to copy',
          icon: VelvetIcons.info,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const ConnectionReportScreen(),
            ),
          ),
        ),
      ],
    );
  }

  // ---- Runtime centre: engine, output, commands, stops, music, Echo ----

  List<Widget> _runtime(BuildContext context, JsonMap d) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    final Map<Object?, Object?> rt =
        (d['runtime'] as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
    final int now = (rt['now'] as num?)?.toInt() ?? 0;
    final Map<Object?, Object?>? pattern =
        rt['pattern'] as Map<Object?, Object?>?;
    final Map<Object?, Object?> spec =
        (rt['spec'] as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
    final Map<Object?, Object?> music =
        (rt['music'] as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
    final Map<Object?, Object?> counts =
        (rt['counts'] as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
    final Map<Object?, Object?>? echo =
        ((d['extras'] as List<Object?>?) ?? const <Object?>[])
            .whereType<Map<Object?, Object?>>()
            .where((Map<Object?, Object?> m) => m['section'] == 'echo')
            .firstOrNull;
    String num3(Object? v) => v is num ? v.toStringAsFixed(3) : '—';
    final bool simulated = d['simulated'] == true;
    final bool idle =
        d['sessionPhase'] != 'ACTIVE' && d['sessionPhase'] != 'STOPPING';
    return <Widget>[
      const SectionHeader('Simulated device'),
      Text(
        simulated
            ? 'Connected. It records what would be sent and transmits nothing over Bluetooth.'
            : 'A pretend two-motor device for checking sessions, Pineapples and music-following '
                  'without hardware. It never transmits anything.',
        style: style.text.caption,
      ),
      const SizedBox(height: 6),
      if (!simulated)
        VelvetButton(
          key: const ValueKey<String>('diagnostics-simulated'),
          label: 'Connect simulated device',
          icon: VelvetIcons.device,
          onPressed: idle
              ? () async {
                  final String? error = await services.core.connectSimulated();
                  if (context.mounted && error != null) {
                    showVelvetMessage(context, 'Not connected: $error');
                  }
                }
              : null,
        ),
      _Section(
        title:
            'Effective preferences (${services.profiles.active.preferences.mode.name})',
        rows: <(String, String)>[
          for (final MapEntry<String, Object?> e in _effectivePreferences(
            services,
          ).entries)
            (e.key, '${e.value}'),
        ],
      ),
      _Section(
        title: 'Engine',
        rows: <(String, String)>[
          ('Source', _text(rt['source'])),
          (
            'Running pattern',
            spec.isEmpty
                ? '—'
                : '${spec['style']} · ${spec['waveform']} · ${spec['flow']} · ${spec['mode']}',
          ),
          ('Starting share of limit', num3(spec['targetLevel'])),
          ('Seed', _text(spec['variationSeed'])),
          ('Limit (cap)', _percent(rt['capPercent'])),
          ('Motors now', _text(rt['channelPercents'])),
          ('Build-up progress', num3(pattern?['buildProgress'])),
          ('Build level', num3(pattern?['buildLevel'])),
          ('Flow cycle', _text(pattern?['cycleIndex'])),
          ('Cycle position', num3(pattern?['cyclePhase'])),
          ('Flow factor', num3(pattern?['flowFactor'])),
          ('Texture factor', num3(pattern?['textureFactor'])),
          ('Sadistic surge', _yesNo(pattern?['surge'])),
          ('Pattern level (share)', num3(pattern?['level'])),
        ],
      ),
      const SectionHeader('Requested vs output'),
      OutputGraph(
        samples: (rt['outputs'] as List<Object?>?) ?? const <Object?>[],
        nowMs: now,
      ),
      _Section(
        title: 'Commands (since Velvet started)',
        rows: <(String, String)>[
          for (final MapEntry<Object?, Object?> k in counts.entries)
            if ((k.value! as Map<Object?, Object?>).values.any(
              (Object? n) => n != 0,
            ))
              (
                '${k.key}',
                (k.value! as Map<Object?, Object?>).entries
                    .where((MapEntry<Object?, Object?> e) => e.value != 0)
                    .map(
                      (MapEntry<Object?, Object?> e) =>
                          '${_stage(e.key)} ${e.value}',
                    )
                    .join(' · '),
              ),
          (
            'Queue depth now',
            _text((d['link'] as Map<Object?, Object?>?)?['queueDepth']),
          ),
        ],
      ),
      Text(
        simulated
            ? 'Simulated device: these commands were recorded, not handed to any radio, '
                  'and the "answers" come from the simulation.'
            : 'Handed to radio → written by Android → answered by the device. '
                  '"Answered" is the device\'s reply, not proof that the motor physically changed.',
        style: style.text.caption,
      ),
      EventList(
        title: 'Stop lifecycle',
        events: (rt['stops'] as List<Object?>?) ?? const <Object?>[],
        nowMs: now,
      ),
      EventList(
        title: 'Transitions',
        events: (rt['transitions'] as List<Object?>?) ?? const <Object?>[],
        nowMs: now,
      ),
      EventList(
        title: 'Recent commands',
        events: (rt['commands'] as List<Object?>?) ?? const <Object?>[],
        nowMs: now,
        limit: 20,
      ),
      EventList(
        title: 'Errors',
        events: (rt['errors'] as List<Object?>?) ?? const <Object?>[],
        nowMs: now,
      ),
      _Section(
        title: 'Music signal path',
        rows: <(String, String)>[
          (
            'Physical music sync',
            d['musicOnPhysicalDevices'] == true
                ? 'Enabled'
                : 'Off: simulated device only (not validated physically)',
          ),
          (
            'Player',
            music['loaded'] == true
                ? (music['playing'] == true ? 'Playing' : 'Paused')
                : 'Nothing loaded',
          ),
          ('Position', _ms(music['positionMs'])),
          ('Analysis frames produced', _text(music['analysisFrames'])),
          ('Analysis held', _text(music['analysisHeld'])),
          ('Newest analysis at', _ms(music['newestAnalysisMs'])),
          (
            'Analysis behind playback',
            music['playing'] == true &&
                    music['positionMs'] is num &&
                    music['newestAnalysisMs'] is num &&
                    (music['newestAnalysisMs'] as num) >= 0
                ? '${(music['positionMs'] as num) - (music['newestAnalysisMs'] as num)} ms '
                      '(negative = analysed ahead of what you hear)'
                : '—',
          ),
          ('Follower status', _text(music['status'])),
          ('Frames used by session', _text(music['framesUsed'])),
          ('Hits used by session', _text(music['hitsUsed'])),
        ],
      ),
      const SectionHeader('Live music analysis'),
      // Tempo, dynamics and detected hits, as the analyser reports them while
      // music plays. Moved here from Now Playing.
      VisualFeed(
        builder: (BuildContext context, VisualState vs) => VelvetPanel(
          padding: const EdgeInsets.all(12),
          child: AnalysisReadout(state: vs),
        ),
      ),
      _Section(
        title: 'Echo voice',
        rows: echo == null
            ? const <(String, String)>[('Echo', 'Not started')]
            : <(String, String)>[
                ('Playing', _yesNo(echo['playing'])),
                ('Preview', _yesNo(echo['previewing'])),
                ('Queued', _text(echo['queued'])),
                ('Clips played', _text(echo['clipsPlayed'])),
                ('Last stop', _text(echo['lastStop'])),
                ('Last error', _text(echo['lastError'])),
                ('Route', _text(echo['route'])),
                ('Headphones only', _yesNo(echo['headphonesOnly'])),
                ('Muted', _yesNo(echo['muted'])),
                ('Voice volume', '${num3(echo['masterDb'])} dB'),
                ('Ceiling', '${num3(echo['maxDb'])} dB'),
                (
                  'Target gain',
                  echo['targetGainDb'] == null
                      ? '—'
                      : '${num3(echo['targetGainDb'])} dB',
                ),
                ('Applied gain (linear)', num3(echo['appliedGain'])),
                ('Audio focus', _text(echo['audioFocus'])),
              ],
      ),
      const SectionHeader('Export'),
      Text(
        'A plain-text report of everything above. It contains no names, Bluetooth addresses, '
        'recordings or music titles, and is only saved or copied where you choose.',
        style: style.text.caption,
      ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          Expanded(
            child: VelvetButton(
              label: 'Copy',
              icon: VelvetIcons.copy,
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: _report(services, d)),
                );
                if (context.mounted) {
                  showVelvetMessage(context, 'Report copied.');
                }
              },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: VelvetButton(
              label: 'Save',
              icon: VelvetIcons.download,
              onPressed: () async {
                try {
                  final bool saved = await services.system.saveDocument(
                    'Velvet_Diagnostics.txt',
                    Uint8List.fromList(utf8.encode(_report(services, d))),
                  );
                  if (context.mounted && saved) {
                    showVelvetMessage(context, 'Report saved.');
                  }
                } on Exception catch (e) {
                  logDiagnostic('diagnostics.save', e);
                  if (context.mounted) {
                    showVelvetMessage(
                      context,
                      'The report could not be saved.',
                    );
                  }
                }
              },
            ),
          ),
        ],
      ),
    ];
  }

  static String _report(AppServices services, JsonMap d) =>
      buildDiagnosticsReport(
        d,
        appVersion: services.appInfo.versionName,
        effectivePreferences: _effectivePreferences(services),
        effectiveLimits: _effectiveLimits(services),
      );

  static JsonMap _effectivePreferences(AppServices services) {
    final SessionPreferences p = services.profiles.active.preferences;
    return <String, Object?>{
      'Intensity style': '${p.style.name} (applies next session)',
      'Texture': '${p.waveform.name} (next session)',
      'Flow': '${p.flow.name} (next session)',
      'Mode': '${p.mode.name} (next session)',
      'Starting intensity':
          '${p.startingIntensityPercent}% of your limit (next session)',
      'Transitions': '${p.transition.name} (next session)',
      'Motor settings':
          '${p.channelSettings.length} device types (applies as soon as saved)',
    };
  }

  static JsonMap _effectiveLimits(AppServices services) {
    final SessionLimitsRequest l = services.sessions.buildLimits();
    return <String, Object?>{
      'Session limit': '${l.sessionLimit.inMinutes} min',
      'Intensity cap': '${(l.intensityCap * 100).round()}%',
      'Daily remaining': l.dailyRemaining == null
          ? 'no daily limit'
          : '${l.dailyRemaining!.inMinutes} min',
      'Check-in interval': l.checkInInterval == null
          ? 'off'
          : '${l.checkInInterval!.inMinutes} min',
      'Motor shares': '${l.channelShares ?? 'all equal'}',
    };
  }

  static String _stage(Object? stage) => switch (stage) {
    'SENT' => 'to radio',
    'WRITTEN' => 'written',
    'ACKNOWLEDGED' => 'answered',
    'NO_REPLY' => 'no reply',
    'FAILED' => 'failed',
    'DROPPED' => 'dropped',
    _ => '$stage',
  };

  static String _text(Object? v) => v == null ? '—' : '$v';

  static String _yesNo(Object? v) => switch (v) {
    true => 'Yes',
    false => 'No',
    _ => '—',
  };

  static String _percent(Object? v) => v is int ? '$v%' : '—';

  static String _minutes(Object? v) => v is int ? '${v ~/ 60000} min' : '—';

  static String _ms(Object? v) => v is int ? '$v ms' : '—';

  static String _model(JsonMap d) {
    final Object? name = d['modelName'];
    final Object? code = d['modelCode'];
    if (name == null && code == null) return '—';
    return code == null ? '$name' : '${name ?? 'Unknown'} (“$code”)';
  }

  static List<(String, String)> _channels(Object? raw) {
    if (raw is! List || raw.isEmpty) {
      return const <(String, String)>[('Channels', '—')];
    }
    return <(String, String)>[
      for (final Object? c in raw)
        if (c is Map)
          (
            '${c['label']}',
            '${c['kind']} · 0–${c['maxStep']} · '
                '${c['placement'] ?? 'position not verified'}',
          ),
    ];
  }

  static List<(String, String)> _link(Object? raw) {
    if (raw is! Map) return const <(String, String)>[('Link', 'Not connected')];
    return <(String, String)>[
      ('Acknowledgements', _ackMode(raw['acknowledgementMode'])),
      ('Latency (last)', _ms(raw['lastAckLatencyMs'])),
      ('Latency (average)', _ms(raw['averageAckLatencyMs'])),
      ('Latency (worst)', _ms(raw['maxAckLatencyMs'])),
      ('Queue depth', _text(raw['queueDepth'])),
      ('Acknowledged', _text(raw['acknowledgedCommands'])),
      ('Acknowledgement failures', _text(raw['acknowledgementFailures'])),
      ('Write failures', _text(raw['writeFailures'])),
      ('Superseded frames', _text(raw['supersededFrames'])),
      (
        'Sent without acknowledgement',
        _text(raw['sentWithoutAcknowledgement']),
      ),
      ('Missed check-ins', _text(raw['missedCheckIns'])),
      ('Output fault', _yesNo(raw['outputFaulted'])),
    ];
  }

  static String _ackMode(Object? v) => switch (v) {
    'reply' => 'Device replies “OK”',
    'write_only' => 'Device does not reply; checked every second',
    _ => '—',
  };
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.rows});
  final String title;
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionHeader(title),
        VelvetPanel(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: <Widget>[
              for (final (String label, String value) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(child: Text(label, style: style.text.caption)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          value,
                          textAlign: TextAlign.end,
                          style: style.text.body,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
