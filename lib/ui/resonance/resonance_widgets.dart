import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../resonance/resonance_controller.dart';
import '../../resonance/resonance_models.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

/// `m:ss` or `h:mm:ss`.
String formatDuration(int? ms) {
  if (ms == null || ms < 0) return '–:––';
  final int s = ms ~/ 1000;
  final int h = s ~/ 3600;
  final int m = (s % 3600) ~/ 60;
  final String ss = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

Future<T?> openResonancePage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute<T>(builder: (_) => page));

/// Cached cover art (never decoded at full size), or a gothic placeholder.
class Artwork extends StatelessWidget {
  const Artwork({
    super.key,
    required this.artKey,
    this.size = 56,
    this.radius = 10,
    this.small = true,
  });

  final String? artKey;
  final double size;
  final double radius;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    final String? path = r.artPath(artKey, small: small);
    final int cache = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final Widget placeholder = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          colors: <Color>[VelvetColors.burgundy, VelvetColors.backgroundDeep],
        ),
      ),
      child: Center(
        child: VelvetIcon(
          VelvetIcons.rose,
          size: size * 0.42,
          color: VelvetColors.crimsonBright.withValues(alpha: 0.8),
        ),
      ),
    );
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: VelvetColors.border, width: 0.8),
        ),
        child: path == null
            ? placeholder
            : Image.file(
                File(path),
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: cache,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

/// A library row: art, title, artist · album, length; status when unavailable.
class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.trailing,
    this.playing = false,
    this.showArt = true,
  });

  final MusicTrack track;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool playing;
  final bool showArt;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final String? problem = switch (track.status) {
      TrackStatus.ok => null,
      TrackStatus.missing => 'Not found. Moved, deleted or access removed',
      TrackStatus.unreadable => 'Can\'t be read. Damaged or unsupported',
    };
    return MergeSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          onLongPress: () => showTrackActions(context, track),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                children: <Widget>[
                  if (showArt) ...<Widget>[
                    Opacity(
                      opacity: track.playable ? 1 : 0.45,
                      child: Artwork(artKey: track.artKey, size: 48),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            if (playing) ...<Widget>[
                              const VelvetIcon(
                                VelvetIcons.wave,
                                size: 16,
                                color: VelvetColors.crimsonBright,
                                semanticLabel: 'Now playing',
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(
                                track.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: style.text.bodyStrong.copyWith(
                                  color: playing
                                      ? VelvetColors.crimsonBright
                                      : track.playable
                                      ? VelvetColors.silverBright
                                      : VelvetColors.muted,
                                ),
                              ),
                            ),
                            if (track.favourite) ...<Widget>[
                              const SizedBox(width: 6),
                              const VelvetIcon(
                                VelvetIcons.heart,
                                size: 14,
                                color: VelvetColors.crimsonBright,
                                semanticLabel: 'Favourite',
                              ),
                            ],
                          ],
                        ),
                        Text(
                          problem ?? '${track.artistName} · ${track.albumName}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: style.text.caption.copyWith(
                            color: problem == null
                                ? null
                                : VelvetColors.warning,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatDuration(track.durationMs),
                    style: style.text.caption,
                  ),
                  trailing ??
                      VelvetIconButton(
                        icon: VelvetIcons.more,
                        label: 'More for ${track.name}',
                        onPressed: () => showTrackActions(context, track),
                      ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<T?> showVelvetSheet<T>(
  BuildContext context,
  Widget Function(BuildContext) builder,
) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  backgroundColor: VelvetColors.panel,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    side: BorderSide(color: VelvetColors.border),
  ),
  builder: (BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: builder(context),
    ),
  ),
);

class SheetAction extends StatelessWidget {
  const SheetAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final VelvetIcons icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final Color c = destructive ? VelvetColors.danger : VelvetColors.silver;
    return ListTile(
      minTileHeight: 52,
      leading: VelvetIcon(icon, color: c),
      title: Text(
        label,
        style: style.text.body.copyWith(
          color: destructive ? VelvetColors.danger : VelvetColors.silverBright,
        ),
      ),
      onTap: onTap,
    );
  }
}

/// Play next, add to queue, add to playlist, favourite, details.
Future<void> showTrackActions(BuildContext context, MusicTrack track) {
  final ResonanceController r = AppScope.read(context).resonance;
  return showVelvetSheet<void>(context, (BuildContext sheet) {
    final VelvetStyle style = VelvetStyle.of(sheet);
    void close() => Navigator.of(sheet).pop();
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
      children: <Widget>[
        Text(
          track.name,
          textAlign: TextAlign.center,
          style: style.text.heading,
        ),
        Text(
          '${track.artistName} · ${track.albumName}',
          textAlign: TextAlign.center,
          style: style.text.caption,
        ),
        const SizedBox(height: 8),
        if (track.playable) ...<Widget>[
          SheetAction(
            icon: VelvetIcons.play,
            label: 'Play',
            onTap: () {
              close();
              unawaited(r.playTracks(<MusicTrack>[track]));
            },
          ),
          SheetAction(
            icon: VelvetIcons.next,
            label: 'Play next',
            onTap: () {
              close();
              unawaited(r.playNext(<MusicTrack>[track]));
            },
          ),
          SheetAction(
            icon: VelvetIcons.queue,
            label: 'Add to queue',
            onTap: () {
              close();
              unawaited(r.addToQueue(<MusicTrack>[track]));
            },
          ),
        ],
        SheetAction(
          icon: VelvetIcons.playlist,
          label: 'Add to playlist',
          onTap: () async {
            close();
            await choosePlaylistFor(context, <int>[track.id]);
          },
        ),
        SheetAction(
          icon: VelvetIcons.heart,
          label: track.favourite
              ? 'Remove from favourites'
              : 'Add to favourites',
          onTap: () {
            close();
            unawaited(r.toggleFavourite(track));
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Text(
            <String>[
              track.formatLabel,
              if (track.genre != null) track.genre!,
              if (track.year != null) '${track.year}',
              if (track.playCount > 0)
                'Played ${track.playCount} ${track.playCount == 1 ? 'time' : 'times'}',
              if (track.relativePath.isNotEmpty) track.relativePath,
            ].join(' · '),
            style: style.text.caption,
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  });
}

/// Pick an existing playlist or create one, then add [ids].
Future<void> choosePlaylistFor(BuildContext context, List<int> ids) async {
  final ResonanceController r = AppScope.read(context).resonance;
  const int create = -1;
  final int? chosen = await showVelvetSheet<int>(context, (BuildContext sheet) {
    final VelvetStyle style = VelvetStyle.of(sheet);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
      children: <Widget>[
        Text(
          'Add to playlist',
          textAlign: TextAlign.center,
          style: style.text.heading,
        ),
        const SizedBox(height: 8),
        SheetAction(
          icon: VelvetIcons.plus,
          label: 'New playlist…',
          onTap: () => Navigator.of(sheet).pop(create),
        ),
        for (final Playlist p in r.playlists)
          SheetAction(
            icon: VelvetIcons.playlist,
            label: '${p.name} (${p.trackIds.length})',
            onTap: () => Navigator.of(sheet).pop(p.id),
          ),
      ],
    );
  });
  if (chosen == null || !context.mounted) return;
  if (chosen == create) {
    await createPlaylistDialog(context, trackIds: ids);
    return;
  }
  final Playlist? p = r.playlists
      .where((Playlist p) => p.id == chosen)
      .firstOrNull;
  if (p != null) r.addToPlaylist(p, ids);
}

Future<void> createPlaylistDialog(
  BuildContext context, {
  List<int> trackIds = const <int>[],
}) async {
  final ResonanceController r = AppScope.read(context).resonance;
  final String? name = await promptText(
    context,
    title: 'New playlist',
    label: 'Name',
    confirmLabel: 'Create',
    maxLength: 60,
    validate: (String v) => v.trim().isEmpty ? 'Give it a name' : null,
  );
  if (name == null || !context.mounted) return;
  final String? problem = r.createPlaylist(name, trackIds: trackIds);
  if (problem != null) {
    showVelvetMessage(context, problem);
  } else if (trackIds.isNotEmpty) {
    showVelvetMessage(context, 'Playlist “${name.trim()}” created.');
  }
}

/// Shows the controller's notices as snackbars, once each.
class ResonanceNotices extends StatefulWidget {
  const ResonanceNotices({super.key, required this.child});
  final Widget child;

  @override
  State<ResonanceNotices> createState() => _ResonanceNoticesState();
}

class _ResonanceNoticesState extends State<ResonanceNotices> {
  ResonanceController? _r;
  int _shown = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ResonanceController r = AppScope.of(context).resonance;
    if (!identical(r, _r)) {
      _r?.removeListener(_onChange);
      _r = r..addListener(_onChange);
      _shown = r.notice?.seq ?? 0;
    }
  }

  void _onChange() {
    final ResonanceNotice? n = _r?.notice;
    if (n == null || n.seq == _shown || !mounted) return;
    _shown = n.seq;
    showVelvetMessage(context, n.text);
  }

  @override
  void dispose() {
    _r?.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Previous · play/pause · next. [large] for Now Playing.
class TransportControls extends StatelessWidget {
  const TransportControls({super.key, this.large = false});
  final bool large;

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
    final bool playing =
        r.player.playing || (r.player.playWhenReady && r.player.buffering);
    final bool hasQueue = r.hasQueue;
    final double big = large ? 72 : 52;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        VelvetIconButton(
          icon: VelvetIcons.previous,
          label: 'Previous track',
          onPressed: hasQueue ? r.previous : null,
        ),
        SizedBox(width: large ? 18 : 6),
        Semantics(
          button: true,
          label: playing ? 'Pause music' : 'Play music',
          excludeSemantics: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: hasQueue ? r.togglePlay : null,
              child: Container(
                width: big,
                height: big,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(
                    colors: <Color>[
                      Color(0xFFB0163A),
                      VelvetColors.crimsonMuted,
                    ],
                  ),
                  border: Border.all(color: const Color(0xFFE88A9A)),
                  boxShadow: hasQueue
                      ? const <BoxShadow>[
                          BoxShadow(color: Color(0x88D01E45), blurRadius: 16),
                        ]
                      : null,
                ),
                child: VelvetIcon(
                  playing ? VelvetIcons.pause : VelvetIcons.play,
                  size: large ? 32 : 24,
                  color: VelvetColors.silverBright,
                ),
              ),
            ),
          ),
        ),
        SizedBox(width: large ? 18 : 6),
        VelvetIconButton(
          icon: VelvetIcons.next,
          label: 'Next track',
          onPressed: hasQueue ? r.next : null,
        ),
      ],
    );
  }
}

/// Silent Resonance switch: keeps playing and analysing, inaudibly.
class SilentToggle extends StatelessWidget {
  const SilentToggle({super.key, this.compact = false});
  final bool compact;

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
    final bool silent = r.settings.muted;
    if (compact) {
      return VelvetIconButton(
        icon: silent ? VelvetIcons.silent : VelvetIcons.volume,
        label: silent
            ? 'Silent Resonance on. Turn sound back on'
            : 'Turn on Silent Resonance',
        color: silent ? VelvetColors.crimsonBright : VelvetColors.silver,
        onPressed: () => r.setSilent(!silent),
      );
    }
    return VelvetSwitchTile(
      icon: silent ? VelvetIcons.silent : VelvetIcons.volume,
      iconColor: silent ? VelvetColors.crimsonBright : VelvetColors.silver,
      title: 'Silent Resonance',
      subtitle: silent
          ? 'Music keeps playing and being analysed, without sound. Your phone\'s volume is unchanged.'
          : 'Mute the music without pausing it.',
      value: silent,
      onChanged: r.setSilent,
    );
  }
}

/// Position slider with elapsed and remaining time. Repaints itself once a
/// second while playing (nothing runs while paused or hidden).
class SeekBar extends StatefulWidget {
  const SeekBar({super.key});

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _dragging;

  /// One update a second while playing and on screen; nothing otherwise.
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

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
    final bool run = r.player.playing && TickerMode.valuesOf(context).enabled;
    if (run && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!run && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
    final VelvetStyle style = VelvetStyle.of(context);
    final int d = r.durationMs ?? 0;
    final int p = _dragging?.round() ?? r.positionMs;
    return Column(
      children: <Widget>[
        Slider(
          value: d > 0 ? p.clamp(0, d).toDouble() : 0,
          max: d > 0 ? d.toDouble() : 1,
          semanticFormatterCallback: (double v) =>
              '${formatDuration(v.round())} of ${formatDuration(d)}',
          onChanged: d > 0 ? (double v) => setState(() => _dragging = v) : null,
          onChangeEnd: d > 0
              ? (double v) {
                  setState(() => _dragging = null);
                  unawaited(r.seek(v.round()));
                }
              : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: <Widget>[
              Text(formatDuration(p), style: style.text.caption),
              const Spacer(),
              Text(
                d > 0 ? '−${formatDuration(d - p)}' : formatDuration(null),
                style: style.text.caption,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Compact player shown above the navigation and inside the session details.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.onOpen});
  final VoidCallback? onOpen;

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
    final MusicTrack? t = r.current;
    final VelvetStyle style = VelvetStyle.of(context);
    final int d = r.durationMs ?? 0;
    final double progress = d > 0 ? (r.positionMs / d).clamp(0.0, 1.0) : 0;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xF2140810),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: VelvetColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onOpen,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 4, 4),
                child: Row(
                  children: <Widget>[
                    Artwork(artKey: t?.artKey, size: 44, radius: 8),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Semantics(
                        label: t == null
                            ? 'Resonance, nothing playing'
                            : 'Now playing ${t.name} by ${t.artistName}',
                        button: onOpen != null,
                        excludeSemantics: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              t?.name ?? 'Nothing playing',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: style.text.bodyStrong,
                            ),
                            Text(
                              r.settings.muted
                                  ? 'Silent Resonance'
                                  : t?.artistName ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: style.text.caption.copyWith(
                                color: r.settings.muted
                                    ? VelvetColors.crimsonBright
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SilentToggle(compact: true),
                    VelvetIconButton(
                      icon: r.player.playing
                          ? VelvetIcons.pause
                          : VelvetIcons.play,
                      label: r.player.playing ? 'Pause music' : 'Play music',
                      onPressed: r.hasQueue ? r.togglePlay : null,
                    ),
                    VelvetIconButton(
                      icon: VelvetIcons.next,
                      label: 'Next track',
                      onPressed: r.hasQueue ? r.next : null,
                    ),
                  ],
                ),
              ),
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 2,
                  color: VelvetColors.crimsonBright,
                  backgroundColor: VelvetColors.burgundy,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Empty library: explains what Resonance reads and offers the two pickers.
class ImportButtons extends StatelessWidget {
  const ImportButtons({super.key});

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
    final bool busy = r.scanningFolder != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        VelvetButton(
          label: 'Add a music folder',
          subtitle: 'Indexed now and whenever you rescan',
          icon: VelvetIcons.folder,
          kind: VelvetButtonKind.primary,
          onPressed: busy ? null : r.importFolder,
        ),
        const SizedBox(height: 10),
        VelvetButton(
          label: 'Add individual tracks',
          icon: VelvetIcons.music,
          onPressed: busy ? null : r.importFiles,
        ),
      ],
    );
  }
}

/// A switch row that works inside decorated panels (own Material layer).
class VelvetSwitchTile extends StatelessWidget {
  const VelvetSwitchTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.icon,
    this.iconColor = VelvetColors.silver,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final VelvetIcons? icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Material(
      type: MaterialType.transparency,
      child: MergeSemantics(
        child: SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          secondary: icon == null ? null : VelvetIcon(icon!, color: iconColor),
          title: Text(title, style: style.text.bodyStrong),
          subtitle: Text(subtitle, style: style.text.caption),
          value: value,
          onChanged: onChanged,
        ),
      ),
    );
  }
}
