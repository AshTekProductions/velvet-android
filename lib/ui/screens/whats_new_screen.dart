import 'package:material_ui/material_ui.dart';

import '../../app/changelog.dart';
import '../components/ornaments.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

/// Shown once after an update. Plain text, no persona; dismissing it records
/// that this version's notes were seen so they never appear again.
class WhatsNewScreen extends StatelessWidget {
  const WhatsNewScreen({
    super.key,
    required this.entry,
    required this.onContinue,
  });

  final ChangelogEntry entry;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) onContinue();
      },
      child: VelvetPage(
        title: "What's new",
        subtitle: 'Velvet ${entry.versionName}',
        footer: VelvetButton(
          label: 'Continue',
          kind: VelvetButtonKind.primary,
          onPressed: onContinue,
        ),
        children: <Widget>[
          const Center(child: OrnateDivider()),
          const SizedBox(height: 14),
          VelvetPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final String change in entry.changes)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        ExcludeSemantics(
                          child: Text(
                            '•  ',
                            style: style.text.body.copyWith(
                              color: VelvetColors.crimsonBright,
                            ),
                          ),
                        ),
                        Expanded(child: Text(change, style: style.text.body)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'This message appears once.',
            style: style.text.caption,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
