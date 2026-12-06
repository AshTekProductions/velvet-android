import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../resonance/resonance_controller.dart';
import '../../resonance/resonance_models.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'resonance_page.dart';
import 'resonance_widgets.dart';

class PlaylistsScreen extends StatelessWidget {
  const PlaylistsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: r,
        builder: (BuildContext context, _) {
          final VelvetStyle style = VelvetStyle.of(context);
          final List<Playlist> lists = r.playlists;
          final List<MusicTrack> favourites = r.query(
            filter: TrackFilter.favourites,
          );
          return ResonanceListPage(
            title: 'Playlists',
            header: <Widget>[
              VelvetButton(
                label: 'New playlist',
                icon: VelvetIcons.plus,
                kind: VelvetButtonKind.primary,
                onPressed: () => createPlaylistDialog(context),
              ),
              const SizedBox(height: 12),
              PlaylistRow(
                icon: VelvetIcons.heart,
                title: 'Favourites',
                count: favourites.length,
                onTap: () => openResonancePage<void>(
                  context,
                  const SmartListScreen(favourites: true),
                ),
              ),
              PlaylistRow(
                icon: VelvetIcons.hourglass,
                title: 'Recently played',
                count: r.recentlyPlayed().length,
                onTap: () => openResonancePage<void>(
                  context,
                  const SmartListScreen(favourites: false),
                ),
              ),
              const SectionHeader('Your playlists'),
              if (lists.isEmpty)
                Text(
                  'Make a playlist here, or add tracks from the library with “Add to playlist”.',
                  style: style.text.caption,
                ),
            ],
            sliver: SliverList.builder(
              itemCount: lists.length,
              itemBuilder: (BuildContext context, int i) => PlaylistRow(
                icon: VelvetIcons.playlist,
                title: lists[i].name,
                count: lists[i].trackIds.length,
                onTap: () => openResonancePage<void>(
                  context,
                  PlaylistDetailScreen(playlistId: lists[i].id),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class PlaylistRow extends StatelessWidget {
  const PlaylistRow({
    super.key,
    required this.icon,
    required this.title,
    required this.count,
    required this.onTap,
  });

  final VelvetIcons icon;
  final String title;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SettingsRow(
    icon: icon,
    title: title,
    description: '$count ${count == 1 ? 'track' : 'tracks'}',
    onTap: onTap,
  );
}

class SmartListScreen extends StatelessWidget {
  const SmartListScreen({super.key, required this.favourites});
  final bool favourites;

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: r,
        builder: (BuildContext context, _) {
          final List<MusicTrack> tracks = favourites
              ? r.query(filter: TrackFilter.favourites)
              : r.recentlyPlayed(limit: 100);
          return ResonanceListPage(
            title: favourites ? 'Favourites' : 'Recently played',
            header: <Widget>[
              if (tracks.isNotEmpty)
                _PlayRow(tracks: tracks)
              else
                Text(
                  favourites
                      ? 'Tap the heart on any track to keep it here.'
                      : 'Tracks you play appear here.',
                  style: VelvetStyle.of(context).text.caption,
                  textAlign: TextAlign.center,
                ),
              const SizedBox(height: 8),
            ],
            sliver: SliverList.builder(
              itemCount: tracks.length,
              itemBuilder: (BuildContext context, int i) => TrackTile(
                track: tracks[i],
                playing: r.player.trackId == tracks[i].id,
                onTap: () => r.playTracks(tracks, start: i),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PlayRow extends StatelessWidget {
  const _PlayRow({required this.tracks});
  final List<MusicTrack> tracks;

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return Row(
      children: <Widget>[
        Expanded(
          child: VelvetButton(
            label: 'Play',
            icon: VelvetIcons.play,
            kind: VelvetButtonKind.primary,
            onPressed: () => r.playTracks(tracks),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: VelvetButton(
            label: 'Shuffle',
            icon: VelvetIcons.shuffle,
            onPressed: () => r.playTracks(tracks, shuffle: true),
          ),
        ),
      ],
    );
  }
}

/// One playlist: play, rename, delete; drag to reorder, swipe to remove.
class PlaylistDetailScreen extends StatelessWidget {
  const PlaylistDetailScreen({super.key, required this.playlistId});
  final int playlistId;

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: r,
        builder: (BuildContext context, _) {
          final Playlist? p = r.playlists
              .where((Playlist p) => p.id == playlistId)
              .firstOrNull;
          if (p == null) {
            return const ResonanceListPage(
              title: 'Playlist',
              header: <Widget>[SizedBox.shrink()],
              sliver: SliverToBoxAdapter(child: SizedBox.shrink()),
            );
          }
          final VelvetStyle style = VelvetStyle.of(context);
          // Keep positions (duplicates allowed); skip ids no longer in the library.
          final List<(int, MusicTrack)> items = <(int, MusicTrack)>[
            for (int i = 0; i < p.trackIds.length; i++)
              if (r.trackById(p.trackIds[i]) != null)
                (i, r.trackById(p.trackIds[i])!),
          ];
          final List<MusicTrack> tracks = <MusicTrack>[
            for (final (int, MusicTrack) e in items) e.$2,
          ];
          void setIds(List<int> ids) => r.setPlaylistTracks(p, ids);
          return ResonanceListPage(
            title: p.name,
            subtitle:
                '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}',
            actions: <Widget>[
              VelvetIconButton(
                icon: VelvetIcons.more,
                label: 'Playlist options',
                onPressed: () => _options(context, r, p),
              ),
            ],
            header: <Widget>[
              if (tracks.isNotEmpty) _PlayRow(tracks: tracks),
              const SizedBox(height: 6),
              Text(
                tracks.isEmpty
                    ? 'Empty. Add tracks from the library with “Add to playlist”.'
                    : 'Drag the handle to reorder. Swipe left to remove.',
                style: style.text.caption,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
            ],
            sliver: SliverReorderableList(
              itemCount: items.length,
              onReorderItem: (int from, int to) {
                final List<int> ids = <int>[
                  for (final (int, MusicTrack) e in items) e.$2.id,
                ];
                final int id = ids.removeAt(from);
                ids.insert(to, id);
                setIds(ids);
              },
              itemBuilder: (BuildContext context, int i) {
                final (int pos, MusicTrack t) = items[i];
                void remove() {
                  final List<int> ids = List<int>.of(p.trackIds)..removeAt(pos);
                  setIds(ids);
                }

                return Dismissible(
                  key: ValueKey<String>('pl${p.id}-$pos-${t.id}'),
                  direction: DismissDirection.endToStart,
                  onDismissed: (_) => remove(),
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
                    customSemanticsActions:
                        <CustomSemanticsAction, VoidCallback>{
                          const CustomSemanticsAction(
                            label: 'Remove from playlist',
                          ): remove,
                          if (i > 0)
                            const CustomSemanticsAction(label: 'Move up'): () {
                              final List<int> ids = <int>[
                                for (final (int, MusicTrack) e in items)
                                  e.$2.id,
                              ];
                              ids.insert(i - 1, ids.removeAt(i));
                              setIds(ids);
                            },
                          if (i < items.length - 1)
                            const CustomSemanticsAction(
                              label: 'Move down',
                            ): () {
                              final List<int> ids = <int>[
                                for (final (int, MusicTrack) e in items)
                                  e.$2.id,
                              ];
                              ids.insert(i + 1, ids.removeAt(i));
                              setIds(ids);
                            },
                        },
                    child: TrackTile(
                      track: t,
                      playing: r.player.trackId == t.id,
                      onTap: () => r.playTracks(tracks, start: i),
                      trailing: ReorderableDragStartListener(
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
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _options(
    BuildContext context,
    ResonanceController r,
    Playlist p,
  ) async {
    final String? action = await showVelvetSheet<String>(context, (
      BuildContext sheet,
    ) {
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
        children: <Widget>[
          SheetAction(
            icon: VelvetIcons.queue,
            label: 'Add to queue',
            onTap: () => Navigator.of(sheet).pop('queue'),
          ),
          SheetAction(
            icon: VelvetIcons.edit,
            label: 'Rename',
            onTap: () => Navigator.of(sheet).pop('rename'),
          ),
          SheetAction(
            icon: VelvetIcons.trash,
            label: 'Delete playlist',
            destructive: true,
            onTap: () => Navigator.of(sheet).pop('delete'),
          ),
        ],
      );
    });
    if (action == null || !context.mounted) return;
    switch (action) {
      case 'queue':
        await r.addToQueue(r.tracksOf(p));
      case 'rename':
        final String? name = await promptText(
          context,
          title: 'Rename playlist',
          label: 'Name',
          initial: p.name,
          maxLength: 60,
          validate: (String v) => v.trim().isEmpty ? 'Give it a name' : null,
        );
        if (name == null || !context.mounted) return;
        final String? problem = r.renamePlaylist(p, name);
        if (problem != null) showVelvetMessage(context, problem);
      case 'delete':
        if (await confirmAction(
          context,
          title: 'Delete “${p.name}”?',
          message: 'The playlist is removed. The tracks stay in your library.',
          confirmLabel: 'Delete',
          destructive: true,
        )) {
          r.deletePlaylist(p);
          if (context.mounted) Navigator.of(context).maybePop();
        }
    }
  }
}
