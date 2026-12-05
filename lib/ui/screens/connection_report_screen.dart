import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/app_log.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';

/// The latest connection attempt, stage by stage, for troubleshooting a
/// device that won't connect or identify.
///
/// The report is held in memory by the native core and read only when this
/// screen opens or the person taps Refresh. It never leaves the phone unless
/// the person copies it and pastes it somewhere themselves. It contains no
/// device address or serial number.
class ConnectionReportScreen extends StatefulWidget {
  const ConnectionReportScreen({super.key});

  @override
  State<ConnectionReportScreen> createState() => _ConnectionReportScreenState();
}

class _ConnectionReportScreenState extends State<ConnectionReportScreen> {
  bool _started = false;
  bool _loading = true;
  bool _failed = false;
  String? _report;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? report = await AppScope.read(context).core
          .connectionReport();
      if (!mounted) return;
      setState(() {
        _report = report;
        _failed = false;
        _loading = false;
      });
    } on Exception catch (e) {
      logDiagnostic('connectionReport.read', e);
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _copy(String report) async {
    await Clipboard.setData(ClipboardData(text: report));
    if (mounted) showVelvetMessage(context, 'Report copied.');
  }

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final String? report = _report;
    return VelvetPage(
      title: 'Connection report',
      subtitle:
          'The last connection attempt, step by step. Stays on this phone.',
      showBack: true,
      children: <Widget>[
        Text(
          'Shows each step Velvet took with the last device you chose, and '
          'what the device sent back. The device address and serial number '
          'are left out. Nothing is uploaded; copying puts the report on '
          'this phone\'s clipboard so you can paste it where you choose.',
          style: style.text.caption,
        ),
        const SizedBox(height: 12),
        if (_failed)
          const NoticePanel(
            title: 'Report unavailable',
            body: 'The native core did not answer. Safety features are not affected.',
            tone: NoticeTone.warning,
          ),
        if (_loading && report == null && !_failed)
          Text('Reading…', style: style.text.caption),
        if (!_loading && !_failed && report == null)
          const NoticePanel(
            title: 'No connection attempt yet',
            body: 'Choose a device on the Let\'s Connect screen, then come back here.',
          ),
        if (report != null) ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: VelvetButton(
                  key: const ValueKey<String>('copy-connection-report'),
                  label: 'Copy report',
                  icon: VelvetIcons.edit,
                  kind: VelvetButtonKind.primary,
                  onPressed: () => unawaited(_copy(report)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: VelvetButton(
                  label: 'Refresh',
                  icon: VelvetIcons.shuffle,
                  onPressed: _loading ? null : () => unawaited(_load()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          VelvetPanel(
            child: SelectableText(
              report,
              key: const ValueKey<String>('connection-report-text'),
              style: style.text.caption.copyWith(
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
