import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../engine/core_state.dart';
import '../../engine/pattern_spec.dart';
import '../../resonance/resonance_controller.dart';
import '../../resonance/resonance_models.dart';
import '../components/velvet_button.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../layout/responsive.dart';
import '../screens/session_launcher.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'resonance_widgets.dart';
import 'visualiser.dart';

/// An ordinary music player: artwork, title, progress, controls, volume,
/// queue and Silent Resonance. Analysis details live in Developer diagnostics.
class NowPlayingScreen extends StatelessWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final ResonanceController r = services.resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[r, services.sessions]),
        builder: (BuildContext context, _) {
          final MusicTrack? t = r.current;
          final VelvetStyle style = VelvetStyle.of(context);
          final Widget artwork = LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final double side = math.min(c.maxWidth, 320);
              // The halo ring moves with the music around the cover; other
              // visualiser styles are chosen in Audio settings.
              final VisualiserStyle vstyle = r.settings.visualiser;
              return VisualFeed(
                builder: (BuildContext context, VisualState vs) =>
                    vstyle == VisualiserStyle.halo
                    ? SizedBox.square(
                        dimension: side,
                        child: Visualiser(
                          state: vs,
                          style: vstyle,
                          child: Center(
                            child: Artwork(
                              artKey: t?.artKey,
                              size: side * 0.7,
                              radius: side,
                              small: false,
                            ),
                          ),
                        ),
                      )
                    : Column(
                        children: <Widget>[
                          Artwork(
                            artKey: t?.artKey,
                            size: side * 0.82,
                            radius: 18,
                            small: false,
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: side,
                            height: 56,
                            child: Visualiser(state: vs, style: vstyle),
                          ),
                        ],
                      ),
              );
            },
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
              const SizedBox(height: 4),
              // Scales down rather than overflowing on narrow columns.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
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
                    const TransportControls(large: true),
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
                  ],
                ),
              ),
              const VolumeSlider(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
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
                  const SizedBox(width: 8),
                  VelvetButton(
                    label: 'Queue',
                    icon: VelvetIcons.queue,
                    kind: VelvetButtonKind.quiet,
                    expand: false,
                    onPressed: r.hasQueue
                        ? () => showQueueSheet(context)
                        : null,
                  ),
                ],
              ),
              const SilentToggle(),
              const SizedBox(height: 6),
              _FollowMusicStatus(services: services),
            ],
          );
          return VelvetPage(
            title: 'Now Playing',
            showBack: true,
            crest: false,
            children: <Widget>[
              const SizedBox(height: 8),
              ResponsiveColumns(first: artwork, second: controls),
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

/// Whether this music can drive a session, in plain words, with the one
/// action that starts it. Music never starts a session by itself.
class _FollowMusicStatus extends StatelessWidget {
  const _FollowMusicStatus({required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final DeviceState d = services.sessions.device;
    final SessionSnapshot s = services.sessions.session;
    final bool following = s.isActive && s.spec?.source == PatternSource.music;
    final bool available = d.followMusicAvailable;
    final String text;
    if (following) {
      text = d.simulated
          ? 'Following this music on the simulated device. Nothing physical moves.'
          : 'Following this music on ${d.displayName}. Music timing on this '
                'device is still being checked; Pineapples stops at once.';
    } else if (s.isActive) {
      text =
          'A pattern session is running. End it to follow the music instead.';
    } else if (!d.isReady) {
      text =
          'Follow Music: connect a device first. Music never starts a session.';
    } else if (d.simulated) {
      text = 'Follow Music: ready with the simulated device. Nothing physical moves.';
    } else if (available) {
      text =
          'Follow Music: ready with ${d.displayName} (beta). Its stop has '
          'been checked on the device; music timing is still being checked. '
          'Music never starts a session by itself.';
    } else {
      text =
          'Follow Music: locked for ${d.displayName} until its stop has been '
          'checked on the device (see the physical checklist). '
          'Simulated device only until then.';
    }
    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              VelvetIcon(
                available || following ? VelvetIcons.music : VelvetIcons.lock,
                size: 18,
                color: d.simulated ? VelvetColors.warning : VelvetColors.muted,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: style.text.caption)),
            ],
          ),
          if (available && !s.isActive && services.resonance.current != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: VelvetButton(
                key: const ValueKey<String>('now-playing-follow-music'),
                label: d.simulated
                    ? 'Follow music (simulated)'
                    : 'Follow music (beta)',
                icon: VelvetIcons.music,
                kind: VelvetButtonKind.quiet,
                onPressed: () =>
                    unawaited(beginSession(context, followMusic: true)),
              ),
            ),
        ],
      ),
    );
  }
}
