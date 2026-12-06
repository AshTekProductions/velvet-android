import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../resonance/resonance_controller.dart';
import '../../resonance/resonance_models.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_icon.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'audio_settings_screen.dart';
import 'playlists_screen.dart';
import 'resonance_page.dart';
import 'resonance_widgets.dart';

enum LibraryView {
  tracks('Songs'),
  albums('Albums'),
  artists('Artists'),
  playlists('Playlists');

  const LibraryView(this.label);
  final String label;
}

class MusicLibraryScreen extends StatefulWidget {
  const MusicLibraryScreen({
    super.key,
    this.initial = LibraryView.tracks,
    this.embedded = false,
  });
  final LibraryView initial;

  /// Shown as the Resonance tab itself (no back button).
  final bool embedded;

  @override
  State<MusicLibraryScreen> createState() => _MusicLibraryScreenState();
}

class _MusicLibraryScreenState extends State<MusicLibraryScreen> {
  late LibraryView _view = widget.initial;
  final TextEditingController _search = TextEditingController();
  TrackSort _sort = TrackSort.title;
  TrackFilter _filter = TrackFilter.all;

  // Memoised results: recomputed only when the library or the query changes.
  Object? _key;
  List<Object> _rows = const <Object>[];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Object> _compute(ResonanceController r) {
    final Object key = (r.libraryVersion, _view, _search.text, _sort, _filter);
    if (key == _key) return _rows;
    _key = key;
    final String q = _search.text;
    _rows = switch (_view) {
      LibraryView.tracks => r.query(search: q, sort: _sort, filter: _filter),
      LibraryView.albums => r.albums(search: q),
      LibraryView.artists => <Object>[
        for (final (String, int) a in r.artists(search: q)) a,
      ],
      LibraryView.playlists =>
        r.playlists
            .where(
              (Playlist p) =>
                  q.isEmpty || p.name.toLowerCase().contains(q.toLowerCase()),
            )
            .toList(),
    };
    return _rows;
  }

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: r,
        builder: (BuildContext context, _) {
          final VelvetStyle style = VelvetStyle.of(context);
          final List<Object> rows = _compute(r);
          return ResonanceListPage(
            title: widget.embedded ? 'Resonance' : 'Library',
            subtitle:
                '${r.tracks.length} ${r.tracks.length == 1 ? 'song' : 'songs'}',
            showBack: !widget.embedded,
            actions: <Widget>[
              VelvetIconButton(
                icon: VelvetIcons.plus,
                label: 'Add music',
                color: VelvetColors.silver,
                onPressed: () => showVelvetSheet<void>(
                  context,
                  (BuildContext sheet) => const Padding(
                    padding: EdgeInsets.fromLTRB(18, 18, 18, 18),
                    child: ImportButtons(),
                  ),
                ),
              ),
              audioSettingsIcon(context),
            ],
            header: <Widget>[
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final LibraryView v in LibraryView.values)
                    ChoiceChip(
                      label: Text(v.label),
                      selected: _view == v,
                      onSelected: (_) => setState(() => _view = v),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: _view == LibraryView.playlists
                      ? 'Search playlists'
                      : 'Search songs, artists, albums',
                  prefixIcon: const Padding(
                    padding: EdgeInsets.all(12),
                    child: VelvetIcon(VelvetIcons.search, size: 20),
                  ),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : VelvetIconButton(
                          icon: VelvetIcons.close,
                          label: 'Clear search',
                          onPressed: () => setState(_search.clear),
                        ),
                ),
              ),
              if (_view == LibraryView.tracks) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    ActionChip(
                      avatar: const VelvetIcon(VelvetIcons.sort, size: 16),
                      label: Text(_sort.label),
                      tooltip: 'Sort order',
                      onPressed: _chooseSort,
                    ),
                    FilterChip(
                      label: const Text('Favourites'),
                      selected: _filter == TrackFilter.favourites,
                      onSelected: (bool on) => setState(
                        () => _filter = on
                            ? TrackFilter.favourites
                            : TrackFilter.all,
                      ),
                    ),
                    FilterChip(
                      label: const Text('Unavailable'),
                      selected: _filter == TrackFilter.unavailable,
                      onSelected: (bool on) => setState(
                        () => _filter = on
                            ? TrackFilter.unavailable
                            : TrackFilter.all,
                      ),
                    ),
                  ],
                ),
                if (rows.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  _PlayShuffleRow(tracks: rows.cast<MusicTrack>()),
                ],
              ],
              if (_view == LibraryView.playlists) ...<Widget>[
                const SizedBox(height: 10),
                VelvetButton(
                  label: 'New playlist',
                  icon: VelvetIcons.plus,
                  onPressed: () => createPlaylistDialog(context),
                ),
                const SizedBox(height: 6),
                PlaylistRow(
                  icon: VelvetIcons.heart,
                  title: 'Favourites',
                  count: r.query(filter: TrackFilter.favourites).length,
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
              ],
              if (r.scanningFolder != null) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  'Indexing “${r.scanningFolder}”: ${r.scannedCount} files so far…',
                  style: style.text.caption,
                  textAlign: TextAlign.center,
                ),
              ],
              if (r.tracks.isEmpty) ...<Widget>[
                const SizedBox(height: 16),
                const NoticePanel(
                  title: 'Bring your own music',
                  body:
                      'Choose a folder of music or individual songs already on this phone. Velvet plays them '
                      'where they are: nothing is copied, uploaded or streamed, and the microphone is never used.',
                ),
                const SizedBox(height: 12),
                const ImportButtons(),
              ] else if (rows.isEmpty) ...<Widget>[
                const SizedBox(height: 24),
                Text(
                  _view == LibraryView.playlists && _search.text.isEmpty
                      ? 'No playlists yet. Make one here, or long-press a song and choose “Add to playlist”.'
                      : 'Nothing matches.',
                  style: style.text.body,
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 8),
            ],
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (BuildContext context, int i) =>
                  _row(context, r, rows, i),
            ),
          );
        },
      ),
    );
  }

  Widget _row(
    BuildContext context,
    ResonanceController r,
    List<Object> rows,
    int i,
  ) {
    final VelvetStyle style = VelvetStyle.of(context);
    final Object row = rows[i];
    switch (row) {
      case final MusicTrack t:
        return TrackTile(
          track: t,
          playing: r.player.trackId == t.id,
          onTap: () => r.playTracks(rows.cast<MusicTrack>(), start: i),
        );
      case final AlbumGroup a:
        return _GroupRow(
          art: Artwork(artKey: a.artKey, size: 52),
          title: a.name.isEmpty ? 'Unknown album' : a.name,
          subtitle:
              '${a.artist.isEmpty ? 'Unknown artist' : a.artist}'
              '${a.year == null ? '' : ' · ${a.year}'} · ${a.tracks.length}',
          onTap: () => openResonancePage<void>(
            context,
            TrackListScreen(
              title: a.name.isEmpty ? 'Unknown album' : a.name,
              subtitle: a.artist,
              artKey: a.artKey,
              tracksOf: (ResonanceController r) =>
                  r
                      .albums()
                      .where((AlbumGroup x) => x.key == a.key)
                      .firstOrNull
                      ?.tracks ??
                  const <MusicTrack>[],
            ),
          ),
        );
      case (final String name, final int count):
        return _GroupRow(
          art: const _IconBox(VelvetIcons.profile),
          title: name,
          subtitle: '$count ${count == 1 ? 'track' : 'tracks'}',
          onTap: () => openResonancePage<void>(
            context,
            TrackListScreen(
              title: name,
              tracksOf: (ResonanceController r) =>
                  r.query(artist: name, sort: TrackSort.album),
            ),
          ),
        );
      case final Playlist p:
        return PlaylistRow(
          icon: VelvetIcons.playlist,
          title: p.name,
          count: p.trackIds.length,
          onTap: () => openResonancePage<void>(
            context,
            PlaylistDetailScreen(playlistId: p.id),
          ),
        );
      default:
        return Text('$row', style: style.text.caption);
    }
  }

  Future<void> _chooseSort() async {
    final TrackSort? s = await showVelvetSheet<TrackSort>(context, (
      BuildContext sheet,
    ) {
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
        children: <Widget>[
          for (final TrackSort s in TrackSort.values)
            SheetAction(
              icon: s == _sort ? VelvetIcons.check : VelvetIcons.sort,
              label: s.label,
              onTap: () => Navigator.of(sheet).pop(s),
            ),
        ],
      );
    });
    if (s != null) setState(() => _sort = s);
  }
}

class _IconBox extends StatelessWidget {
  const _IconBox(this.icon);
  final VelvetIcons icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 52,
    height: 52,
    decoration: BoxDecoration(
      color: VelvetColors.panelRaised,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: VelvetColors.border, width: 0.8),
    ),
    child: Center(child: VelvetIcon(icon)),
  );
}

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.art,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Widget art;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return MergeSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: <Widget>[
                art,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: style.text.bodyStrong,
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.text.caption,
                      ),
                    ],
                  ),
                ),
                const VelvetIcon(
                  VelvetIcons.chevron,
                  size: 18,
                  color: VelvetColors.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayShuffleRow extends StatelessWidget {
  const _PlayShuffleRow({required this.tracks});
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

/// An album, artist or source: its tracks with Play and Shuffle.
class TrackListScreen extends StatelessWidget {
  const TrackListScreen({
    super.key,
    required this.title,
    required this.tracksOf,
    this.subtitle,
    this.artKey,
  });

  final String title;
  final String? subtitle;
  final String? artKey;
  final List<MusicTrack> Function(ResonanceController) tracksOf;

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: r,
        builder: (BuildContext context, _) {
          final List<MusicTrack> tracks = tracksOf(r);
          final int total = tracks.fold<int>(
            0,
            (int s, MusicTrack t) => s + (t.durationMs ?? 0),
          );
          return ResonanceListPage(
            title: title,
            subtitle:
                '${subtitle == null || subtitle!.isEmpty ? '' : '$subtitle · '}'
                '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'} · ${formatDuration(total)}',
            header: <Widget>[
              if (artKey != null) ...<Widget>[
                Center(child: Artwork(artKey: artKey, size: 180, small: false)),
                const SizedBox(height: 12),
              ],
              if (tracks.isNotEmpty) _PlayShuffleRow(tracks: tracks),
              const SizedBox(height: 8),
              if (tracks.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: VelvetButton(
                    label: 'Add all to playlist',
                    icon: VelvetIcons.playlist,
                    kind: VelvetButtonKind.quiet,
                    expand: false,
                    onPressed: () => choosePlaylistFor(context, <int>[
                      for (final MusicTrack t in tracks) t.id,
                    ]),
                  ),
                ),
            ],
            sliver: SliverList.builder(
              itemCount: tracks.length,
              itemBuilder: (BuildContext context, int i) => TrackTile(
                track: tracks[i],
                showArt: artKey == null,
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
