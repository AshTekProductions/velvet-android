import 'package:material_ui/material_ui.dart';

import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'velvet_icon.dart';

class NavDestination {
  const NavDestination(this.label, this.icon);
  final String label;
  final VelvetIcons icon;
}

/// Navigation from the mockup: arched dark panel, silver icons, crimson
/// underline glow on the selected tab. Labels always shown.
///
/// Portrait: a bar along the bottom. Landscape ([vertical]): a slim rail on
/// the leading edge, so the short screen height goes to content.
class GothicNavBar extends StatelessWidget {
  const GothicNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.vertical = false,
  });

  final List<NavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool vertical;

  /// Width of the landscape rail, including its outer padding.
  static const double railWidth = 112;

  @override
  Widget build(BuildContext context) {
    final List<Widget> items = <Widget>[
      for (int i = 0; i < destinations.length; i++) _item(context, i),
    ];
    if (vertical) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
        child: SizedBox(
          width: railWidth - 8,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xF20D0508),
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(20),
                right: Radius.circular(32),
              ),
              border: Border.all(color: VelvetColors.border),
            ),
            // Scrolls only if four items don't fit (very short windows).
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (final Widget item in items)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: item,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xF20D0508),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(32),
            bottom: Radius.circular(20),
          ),
          border: Border.all(color: VelvetColors.border),
        ),
        child: Row(
          children: <Widget>[
            for (final Widget item in items) Expanded(child: item),
          ],
        ),
      ),
    );
  }

  Widget _item(BuildContext context, int i) {
    final VelvetStyle style = VelvetStyle.of(context);
    final bool selected = i == selectedIndex;
    return Semantics(
      selected: selected,
      button: true,
      label: destinations[i].label,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => onSelected(i),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64, minWidth: 48),
          // Must be min-sized: Scaffold gives bottomNavigationBar loose
          // constraints up to the full screen height, so a max-sized Column
          // would take the whole screen and leave the body with zero height
          // (the v1.0.0 blank-Home bug).
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              VelvetIcon(
                destinations[i].icon,
                size: 24,
                color: selected
                    ? VelvetColors.crimsonBright
                    : VelvetColors.silver,
              ),
              const SizedBox(height: 4),
              Text(
                destinations[i].label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.text.serifBody.copyWith(
                  fontSize: 14,
                  color: selected
                      ? VelvetColors.silverBright
                      : VelvetColors.silver,
                ),
              ),
              const SizedBox(height: 4),
              AnimatedContainer(
                duration: style.reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                height: 2,
                width: selected ? 34 : 0,
                decoration: const BoxDecoration(
                  color: VelvetColors.crimsonBright,
                  boxShadow: <BoxShadow>[
                    BoxShadow(color: Color(0xCCD01E45), blurRadius: 8),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
