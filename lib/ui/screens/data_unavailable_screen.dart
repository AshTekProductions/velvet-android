import 'package:material_ui/material_ui.dart';

import '../components/panels.dart';
import '../components/pineapples_button.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_page.dart';

/// Shown when existing data cannot be opened. Never deletes anything without
/// an explicit, confirmed choice. The stop control stays available because a
/// session may be running natively even when storage is unreadable.
class DataUnavailableScreen extends StatelessWidget {
  const DataUnavailableScreen({
    super.key,
    required this.reason,
    required this.onRetry,
    required this.onReset,
    required this.onEmergencyStop,
  });

  /// Startup failed for a reason other than unreadable data.
  static const String startupFailed = 'startup-failed';

  final String reason;
  final Future<void> Function() onRetry;
  final Future<void> Function() onReset;
  final VoidCallback onEmergencyStop;

  String get _explanation => switch (reason) {
    'newer-schema' => 'This data was saved by a newer version of Velvet. Install the newer version to open it.',
    'key-missing' || 'cannot-decrypt' =>
      "Velvet's encrypted data could not be unlocked. This can happen after restoring the phone "
          'from a system backup or if the data was damaged.',
    startupFailed =>
      "Velvet couldn't finish starting. Nothing has been changed. "
          'Please try again, or restart your phone if this continues.',
    _ => "Velvet's saved data could not be opened.",
  };

  @override
  Widget build(BuildContext context) => VelvetPage(
    title: 'Data unavailable',
    children: <Widget>[
      NoticePanel(
        title: 'Your data has not been deleted',
        body:
            '$_explanation\n\nIf you have a Velvet backup file, you can reset and then restore it.',
        tone: NoticeTone.warning,
      ),
      const SizedBox(height: 18),
      VelvetButton(
        label: 'Try again',
        kind: VelvetButtonKind.primary,
        onPressed: onRetry,
      ),
      // A startup failure is not a data problem, so never offer deletion.
      if (reason != startupFailed) ...<Widget>[
        const SizedBox(height: 12),
        VelvetButton(
          label: 'Reset Velvet data',
          kind: VelvetButtonKind.destructive,
          onPressed: () async {
            final bool ok = await confirmAction(
              context,
              title: 'Reset Velvet data?',
              message:
                  'This permanently deletes the unreadable data on this phone and starts fresh. '
                  'Backup files you saved elsewhere are not affected.',
              confirmLabel: 'Delete and start fresh',
              destructive: true,
            );
            if (ok) await onReset();
          },
        ),
      ],
      const SizedBox(height: 28),
      PineapplesButton(onStop: onEmergencyStop, compact: true),
    ],
  );
}
