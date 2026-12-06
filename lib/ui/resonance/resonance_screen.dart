import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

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
import 'music_library_screen.dart';
import 'now_playing_screen.dart';
import 'playlists_screen.dart';
import 'resonance_widgets.dart';
import 'visualiser.dart';

/// The Resonance tab: what's playing, the way into the library and playlists,
/// and recently played. Music here is independent of device sessions.
class ResonanceScreen extends StatefulWidget {
  const ResonanceScreen({super.key});

  @override
  State<ResonanceScreen> createState() => _ResonanceScreenState();
}

class _ResonanceScreenState extends State<ResonanceScreen> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Once per launch (the controller remembers), when the tab is first shown.
    if (TickerMode.valuesOf(context).enabled) {
      unawaited(AppScope.read(context).resonance.refreshAvailability());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: r,
        builder: (BuildContext context, _) {
          final VelvetStyle style = VelvetStyle.of(context);
          final bool empty = r.tracks.isEmpty && r.sources.isEmpty;
          final List<MusicTrack> recent = r.recentlyPlayed(limit: 12);
          final Widget nowPlaying = _NowPlayingCard(resonance: r);
          final Widget browse = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const SectionHeader('Your music'),
              SettingsRow(
                icon: VelvetIcons.music,
                title: 'Library',
                description:
                    '${r.tracks.length} ${r.tracks.length == 1 ? 'track' : 'tracks'} · search, sort, albums, artists',
                onTap: () => openResonancePage<void>(
                  context,
                  const MusicLibraryScreen(),
                ),
              ),
              SettingsRow(
                icon: VelvetIcons.album,
                title: 'Albums',
                description: 'Browse by cover',
                onTap: () => openResonancePage<void>(
                  context,
                  const MusicLibraryScreen(initial: LibraryView.albums),
                ),
              ),
              SettingsRow(
                icon: VelvetIcons.playlist,
                title: 'Playlists',
                description:
                    '${r.playlists.length} ${r.playlists.length == 1 ? 'playlist' : 'playlists'} · favourites · recently played',
                onTap: () =>
                    openResonancePage<void>(context, const PlaylistsScreen()),
              ),
              SettingsRow(
                icon: VelvetIcons.equaliser,
                title: 'Audio settings',
                description: 'Equaliser, visualiser, sensitivity, sources',
                onTap: () => openResonancePage<void>(
                  context,
                  const AudioSettingsScreen(),
                ),
              ),
              if (r.tracks.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                VelvetButton(
                  label: 'Shuffle everything',
                  icon: VelvetIcons.shuffle,
                  onPressed: r.shuffleAll,
                ),
              ],
            ],
          );
          return VelvetPage(
            title: 'Resonance',
            subtitle: 'Your music, felt',
            children: <Widget>[
              if (empty) ...<Widget>[
                const NoticePanel(
                  title: 'Bring your own music',
                  body:
                      'Choose music already on this phone. Resonance plays it, analyses rhythm and dynamics as it '
                      'plays, and shows it back to you. Nothing is copied, uploaded or streamed, and the microphone '
                      'is never used.',
                ),
                const SizedBox(height: 14),
                const ImportButtons(),
                const SizedBox(height: 8),
                Text(
                  'Supports MP3, FLAC, WAV, AAC, M4A, Ogg Vorbis and Opus.',
                  style: style.text.caption,
                  textAlign: TextAlign.center,
                ),
              ] else ...<Widget>[
                ResponsiveColumns(first: nowPlaying, second: browse),
                if (recent.isNotEmpty) ...<Widget>[
                  const SectionHeader('Recently played'),
                  SizedBox(
                    height:
                        168 *
                        MediaQuery.textScalerOf(context)
                            .scale(1)
                            .clamp(1.0, 1.6),
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: recent.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (BuildContext context, int i) =>
                          _RecentCard(track: recent[i], all: recent, index: i),
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 16),
              Text(
                'Music never starts, resumes or stops a device session. Pineapples always comes first.',
                style: style.text.caption,
                textAlign: TextAlign.center,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({required this.resonance});
  final ResonanceController resonance;

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = resonance;
    final VelvetStyle style = VelvetStyle.of(context);
    final MusicTrack? t = r.current;
    void open() => openResonancePage<void>(context, const NowPlayingScreen());
    return VelvetPanel(
      highlighted: r.player.playing,
      child: Column(
        children: <Widget>[
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final double side = math.min(c.maxWidth, 240);
              return Semantics(
                button: true,
                label: 'Open Now Playing',
                child: GestureDetector(
                  onTap: open,
                  child: VisualFeed(
                    builder: (BuildContext context, VisualState vs) =>
                        SizedBox.square(
                          dimension: side,
                          child: Visualiser(
                            state: vs,
                            style: VisualiserStyle.halo,
                            child: Center(
                              child: Artwork(
                                artKey: t?.artKey,
                                size: side * 0.66,
                                radius: side,
                                small: false,
                              ),
                            ),
                          ),
                        ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 6),
          Text(
            t?.name ?? (r.hasQueue ? 'Ready' : 'Nothing playing'),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style.text.heading,
          ),
          Text(
            t == null ? 'Pick something from your library' : t.artistName,
            textAlign: TextAlign.center,
            style: style.text.serifBody,
          ),
          const SizedBox(height: 8),
          const TransportControls(),
          const SizedBox(height: 4),
          const SilentToggle(),
          if (r.hasQueue)
            VelvetButton(
              label: 'Now Playing',
              icon: VelvetIcons.wave,
              kind: VelvetButtonKind.quiet,
              onPressed: open,
            ),
          if (!r.connected)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'The player isn\'t running yet.',
                style: style.text.caption.copyWith(color: VelvetColors.warning),
              ),
            ),
        ],
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({
    required this.track,
    required this.all,
    required this.index,
  });

  final MusicTrack track;
  final List<MusicTrack> all;
  final int index;

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    final VelvetStyle style = VelvetStyle.of(context);
    return Semantics(
      button: true,
      label: 'Play ${track.name} by ${track.artistName}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => r.playTracks(all, start: index),
        onLongPress: () => showTrackActions(context, track),
        child: SizedBox(
          width: 112,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Artwork(artKey: track.artKey, size: 112, small: false),
              const SizedBox(height: 6),
              Text(
                track.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.text.bodyStrong.copyWith(fontSize: 14),
              ),
              Text(
                track.artistName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.text.caption,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
