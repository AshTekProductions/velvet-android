import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../../app/app_scope.dart';
import '../../resonance/resonance_controller.dart';
import '../../resonance/resonance_models.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../layout/responsive.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'audio_settings_screen.dart';
import 'resonance_widgets.dart';
import 'visualiser.dart';

class NowPlayingScreen extends StatelessWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: r,
        builder: (BuildContext context, _) {
          final MusicTrack? t = r.current;
          final VelvetStyle style = VelvetStyle.of(context);
          final Widget visual = VisualFeed(
            builder: (BuildContext context, VisualState vs) => Column(
              children: <Widget>[
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final double side = math.min(c.maxWidth, 340);
                    final VisualiserStyle vstyle = r.settings.visualiser;
                    final Widget art = Artwork(
                      artKey: t?.artKey,
                      size: vstyle == VisualiserStyle.halo
                          ? side * 0.66
                          : side * 0.8,
                      radius: vstyle == VisualiserStyle.halo ? side : 18,
                      small: false,
                    );
                    if (vstyle == VisualiserStyle.halo) {
                      return SizedBox.square(
                        dimension: side,
                        child: Visualiser(
                          state: vs,
                          style: vstyle,
                          child: Center(child: art),
                        ),
                      );
                    }
                    return Column(
                      children: <Widget>[
                        art,
                        const SizedBox(height: 14),
                        SizedBox(
                          width: side,
                          height: 72,
                          child: Visualiser(state: vs, style: vstyle),
                        ),
                      ],
                    );
                  },
                ),
                if (r.settings.showAnalysis) ...<Widget>[
                  const SizedBox(height: 14),
                  VelvetPanel(
                    padding: const EdgeInsets.all(12),
                    child: AnalysisReadout(state: vs),
                  ),
                ],
              ],
            ),
          );
          final Widget controls = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                t?.name ?? 'Nothing playing',
                textAlign: TextAlign.center,
                style: style.text.heading,
              ),
              const SizedBox(height: 2),
              Text(
                t == null
                    ? 'Choose music from your library'
                    : '${t.artistName} · ${t.albumName}',
                textAlign: TextAlign.center,
                style: style.text.serifBody,
              ),
              const SizedBox(height: 8),
              const SeekBar(),
              const SizedBox(height: 6),
              const Center(child: TransportControls(large: true)),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 4,
                children: <Widget>[
                  VelvetIconButton(
                    icon: VelvetIcons.shuffle,
                    label: r.player.shuffle ? 'Shuffle on' : 'Shuffle off',
                    color: r.player.shuffle
                        ? VelvetColors.crimsonBright
                        : VelvetColors.silver,
                    onPressed: r.hasQueue
                        ? () => r.setShuffle(!r.player.shuffle)
                        : null,
                  ),
                  VelvetIconButton(
                    icon: r.player.repeat == RepeatMode.one
                        ? VelvetIcons.repeatOne
                        : VelvetIcons.repeat,
                    label: switch (r.player.repeat) {
                      RepeatMode.off => 'Repeat off',
                      RepeatMode.all => 'Repeat all',
                      RepeatMode.one => 'Repeat this track',
                    },
                    color: r.player.repeat == RepeatMode.off
                        ? VelvetColors.silver
                        : VelvetColors.crimsonBright,
                    onPressed: r.hasQueue ? r.cycleRepeat : null,
                  ),
                  VelvetIconButton(
                    icon: VelvetIcons.heart,
                    label: t?.favourite == true
                        ? 'Remove from favourites'
                        : 'Add to favourites',
                    color: t?.favourite == true
                        ? VelvetColors.crimsonBright
                        : VelvetColors.silver,
                    onPressed: t == null ? null : () => r.toggleFavourite(t),
                  ),
                  VelvetIconButton(
                    icon: VelvetIcons.queue,
                    label: 'Queue',
                    onPressed: r.hasQueue
                        ? () => showQueueSheet(context)
                        : null,
                  ),
                  VelvetIconButton(
                    icon: VelvetIcons.equaliser,
                    label: 'Audio settings',
                    onPressed: () => openResonancePage<void>(
                      context,
                      const AudioSettingsScreen(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const SilentToggle(),
              const VolumeSlider(),
            ],
          );
          return VelvetPage(
            title: 'Now Playing',
            showBack: true,
            crest: false,
            children: <Widget>[
              const SizedBox(height: 8),
              ResponsiveColumns(first: visual, second: controls),
            ],
          );
        },
      ),
    );
  }
}

/// Resonance's own volume (the phone's media volume is never changed).
class VolumeSlider extends StatelessWidget {
  const VolumeSlider({super.key});

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    // Listens itself: const instances are not rebuilt by their parent.
    return ListenableBuilder(
      listenable: r,
      builder: (BuildContext context, _) => _build(context, r),
    );
  }

  Widget _build(BuildContext context, ResonanceController r) {
    final VelvetStyle style = VelvetStyle.of(context);
    final double v = r.settings.volume;
    return Row(
      children: <Widget>[
        const SizedBox(width: 12),
        const VelvetIcon(VelvetIcons.volume, size: 20),
        Expanded(
          child: Slider(
            value: v,
            divisions: 20,
            label: '${(v * 100).round()}%',
            semanticFormatterCallback: (double x) =>
                'Music volume ${(x * 100).round()} percent',
            onChanged: r.settings.muted ? null : r.setVolume,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text('${(v * 100).round()}%', style: style.text.caption),
        ),
      ],
    );
  }
}

/// Up next, in play order. Drag to reorder (with shuffle off), swipe to remove.
Future<void> showQueueSheet(BuildContext context) {
  return showVelvetSheet<void>(context, (BuildContext sheet) {
    final ResonanceController r = AppScope.of(sheet).resonance;
    return ListenableBuilder(
      listenable: r,
      builder: (BuildContext context, _) {
        final VelvetStyle style = VelvetStyle.of(context);
        final List<int> order = r.playbackOrder;
        final bool canReorder = !r.player.shuffle;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 8, 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Queue · ${r.queue.length}',
                      style: style.text.heading,
                    ),
                  ),
                  VelvetButton(
                    label: 'Clear',
                    kind: VelvetButtonKind.quiet,
                    expand: false,
                    onPressed: r.hasQueue
                        ? () {
                            unawaited(r.clearQueue());
                            Navigator.of(context).pop();
                          }
                        : null,
                  ),
                ],
              ),
            ),
            if (!canReorder)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Text(
                  'Shown in shuffled order. Turn shuffle off to rearrange.',
                  style: style.text.caption,
                ),
              ),
            Flexible(
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
                itemCount: order.length,
                onReorderItem: (int from, int to) {
                  if (!canReorder) return;
                  unawaited(r.moveInQueue(from, to));
                },
                itemBuilder: (BuildContext context, int i) {
                  final int qi = order[i];
                  final MusicTrack? t = r.trackById(r.queue[qi]);
                  final bool current = qi == r.player.index;
                  final Widget tile = t == null
                      ? ListTile(
                          title: Text(
                            'Removed track',
                            style: style.text.caption,
                          ),
                        )
                      : TrackTile(
                          track: t,
                          playing: current,
                          showArt: false,
                          onTap: () => r.jumpTo(qi),
                          trailing: canReorder
                              ? ReorderableDragStartListener(
                                  index: i,
                                  child: const SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: Center(
                                      child: VelvetIcon(
                                        VelvetIcons.sort,
                                        size: 18,
                                        semanticLabel: 'Drag to reorder',
                                      ),
                                    ),
                                  ),
                                )
                              : const SizedBox(width: 12),
                        );
                  return Dismissible(
                    key: ValueKey<String>('q$qi-${r.queue[qi]}'),
                    direction: current
                        ? DismissDirection.none
                        : DismissDirection.endToStart,
                    onDismissed: (_) => r.removeFromQueue(qi),
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      child: const VelvetIcon(
                        VelvetIcons.trash,
                        color: VelvetColors.danger,
                        semanticLabel: 'Remove',
                      ),
                    ),
                    child: Semantics(
                      customSemanticsActions: current
                          ? null
                          : <CustomSemanticsAction, VoidCallback>{
                              const CustomSemanticsAction(
                                label: 'Remove from queue',
                              ): () =>
                                  r.removeFromQueue(qi),
                            },
                      child: tile,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  });
}
