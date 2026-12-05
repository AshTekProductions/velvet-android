import 'package:flutter/widgets.dart';

import '../theme/velvet_colors.dart';

/// Replaces Flutter's blank grey release-mode error box. Uses only plain
/// widgets with an explicit text direction, because it may be built where
/// no Theme or Directionality exists. Contains no error details.
class ReleaseErrorView extends StatelessWidget {
  const ReleaseErrorView({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: VelvetColors.panel,
    child: Padding(
      padding: EdgeInsets.all(12),
      child: Text(
        "This part of the screen couldn't be shown. Please go back and try again.",
        textDirection: TextDirection.ltr,
        style: TextStyle(color: VelvetColors.silver, fontSize: 14),
      ),
    ),
  );
}
