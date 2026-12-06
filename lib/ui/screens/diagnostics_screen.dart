import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../core/app_log.dart';
import '../../core/json_read.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';
import 'connection_report_screen.dart';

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
