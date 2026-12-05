import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../layout/responsive.dart';
import 'ornaments.dart';
import 'panels.dart';
import 'velvet_button.dart';
import 'velvet_icon.dart';

/// Standard screen layout: gothic frame, safe area, optional back button,
/// title, and scrollable content that adapts to any height and text scale.
class VelvetPage extends StatelessWidget {
  const VelvetPage({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.showBack = false,
    this.crest = true,
    this.chains = false,
    this.roses = false,
    this.footer,
    this.padding = const EdgeInsets.fromLTRB(22, 0, 22, 24),
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final bool showBack;
  final bool crest;
  final bool chains;
  final bool roses;

  /// Pinned below the scrollable content (e.g. a primary action).
  final Widget? footer;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: GothicFrame(
          crest: crest,
          chains: chains,
          roses: roses,
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              // On wide screens (landscape, tablets) keep a readable column
              // centred instead of stretching rows edge to edge.
              final bool scrollFooter =
                  isLandscape(context) && c.maxHeight < 480;
              final double inset = math.max(
                0,
                (c.maxWidth - maxReadableWidth) / 2,
              );
              return Column(
                children: <Widget>[
                  Expanded(
                    child: CustomScrollView(
                      slivers: <Widget>[
                        SliverToBoxAdapter(
                          child: Padding(
                            // Start the title just below the (scaled) crest's
                            // arch so the two never collide.
                            padding: EdgeInsets.only(
                              top: crest ? titleTopForCrest(context) : 26,
                              left: 8 + inset,
                              right: 8 + inset,
                            ),
                            child: Stack(
                              children: <Widget>[
                                // Full width so the title is centred; a bare
                                // Stack child would shrink-wrap to the left.
                                SizedBox(
                                  width: double.infinity,
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: showBack ? 52 : 0,
                                    ),
                                    child: ScreenTitle(
                                      title,
                                      subtitle: subtitle,
                                    ),
                                  ),
                                ),
                                if (showBack)
                                  Positioned(
                                    left: 4,
                                    top: 0,
                                    child: VelvetIconButton(
                                      icon: VelvetIcons.back,
                                      label: 'Back',
                                      onPressed: () =>
                                          Navigator.of(context).maybePop(),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: padding.add(
                            EdgeInsets.symmetric(horizontal: inset),
                          ),
                          sliver: SliverList.list(
                            children: <Widget>[
                              ...children,
                              // Short landscape screens: the footer scrolls with
                              // the content instead of taking a fixed share.
                              if (footer != null && scrollFooter) ...<Widget>[
                                const SizedBox(height: 16),
                                footer!,
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (footer != null && !scrollFooter)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        22 + inset,
                        4,
                        22 + inset,
                        18,
                      ),
                      child: footer,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
