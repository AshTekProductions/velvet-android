import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../components/ornaments.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_icon.dart';
import '../layout/responsive.dart';

/// Like VelvetPage, but for long lists: the list is a lazily built sliver so a
/// library of thousands of tracks only builds the rows on screen.
class ResonanceListPage extends StatelessWidget {
  const ResonanceListPage({
    super.key,
    required this.title,
    required this.header,
    required this.sliver,
    this.subtitle,
    this.showBack = true,
    this.actions = const <Widget>[],
  });

  final String title;
  final String? subtitle;
  final bool showBack;
  final List<Widget> actions;
  final List<Widget> header;
  final Widget sliver;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: GothicFrame(
          crest: false,
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final double inset = math.max(
                0,
                (c.maxWidth - maxReadableWidth) / 2,
              );
              final EdgeInsets pad = EdgeInsets.fromLTRB(
                18 + inset,
                0,
                18 + inset,
                0,
              );
              return CustomScrollView(
                slivers: <Widget>[
                  SliverPadding(
                    padding: pad.copyWith(top: 22),
                    sliver: SliverToBoxAdapter(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          if (showBack)
                            VelvetIconButton(
                              icon: VelvetIcons.back,
                              label: 'Back',
                              onPressed: () => Navigator.of(context).maybePop(),
                            )
                          else
                            const SizedBox(width: 48),
                          Expanded(
                            child: ScreenTitle(title, subtitle: subtitle),
                          ),
                          if (actions.isEmpty)
                            const SizedBox(width: 48)
                          else
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: actions,
                            ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: pad.copyWith(top: 8),
                    sliver: SliverList.list(children: header),
                  ),
                  SliverPadding(
                    padding: pad.copyWith(bottom: 24),
                    sliver: sliver,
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
