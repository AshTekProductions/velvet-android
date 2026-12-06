import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../echo/echo_controller.dart';
import '../../echo/echo_models.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'echo_settings_screen.dart';
import 'echo_widgets.dart';

/// Echo: consent, then the profile's voice library.
class EchoScreen extends StatelessWidget {
  const EchoScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final EchoController echo = services.echo;
    return EchoNotices(
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[echo, services.profiles]),
        builder: (BuildContext context, _) {
          final String profile = services.profiles.active.name;
          if (!echo.consented) {
            return VelvetPage(
              title: 'Echo',
              subtitle: 'Voice recordings · $profile',
              showBack: true,
              children: <Widget>[EchoConsentPanel(profileName: profile)],
            );
          }
          final VelvetStyle style = VelvetStyle.of(context);
          final EchoSettings s = echo.settings;
          return VelvetPage(
            title: 'Echo',
            subtitle: 'Voice recordings · $profile',
            showBack: true,
            children: <Widget>[
              const EchoNowPlaying(),
              Text(
                s.muted
                    ? 'Voice is muted. Previews still play at their own quiet level.'
                    : 'Voice volume ${s.masterPercent}% · never louder than ${s.maxPercent}%'
                          '${s.headphonesOnly ? ' · headphones only' : ''}',
                style: style.text.caption,
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: VelvetButton(
                      label: echo.importing ? 'Importing…' : 'Import recording',
                      icon: VelvetIcons.plus,
                      kind: VelvetButtonKind.primary,
                      onPressed: echo.importing ? null : echo.importRecording,
                    ),
                  ),
                  const SizedBox(width: 10),
                  VelvetIconButton(
                    icon: VelvetIcons.sliders,
                    label: 'Voice settings',
                    bordered: true,
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const EchoSettingsScreen(),
                      ),
                    ),
                  ),
                ],
              ),
              const SectionHeader('Library'),
              if (echo.recordings.isEmpty)
                Text(
                  'No recordings yet. Import an audio file (MP3, M4A, AAC, OGG, Opus, FLAC or WAV, '
                  'up to 10 minutes). Velvet keeps a private copy; the original is not changed.',
                  style: style.text.body,
                ),
              for (final EchoRecording r in echo.recordings)
                _RecordingRow(recording: r),
            ],
          );
        },
      ),
    );
  }
}

class _RecordingRow extends StatelessWidget {
  const _RecordingRow({required this.recording});
  final EchoRecording recording;

  @override
  Widget build(BuildContext context) {
    final EchoController echo = AppScope.of(context).echo;
    final bool playingThis =
        echo.playback.playing && echo.playback.fileName == recording.fileName;
    final String trimmed =
        recording.trimStartMs > 0 || recording.trimEndMs != null
        ? ' · trimmed to ${formatClipLength(recording.playedMs)}'
        : '';
    return SettingsRow(
      icon: VelvetIcons.voice,
      title: recording.name,
      description:
          '${formatClipLength(recording.durationMs)}$trimmed · volume ${recording.volumePercent}%',
      onTap: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: VelvetColors.backgroundDeep,
        builder: (_) => _RecordingSheet(id: recording.id),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (playingThis)
            VelvetIconButton(
              icon: VelvetIcons.close,
              label: 'Stop ${recording.name}',
              onPressed: echo.stop,
            )
          else
            VelvetIconButton(
              icon: VelvetIcons.play,
              label: 'Play ${recording.name}',
              onPressed: () => echo.play(recording),
            ),
          if (echo.playback.playing && !playingThis)
            VelvetIconButton(
              icon: VelvetIcons.queue,
              label: 'Play ${recording.name} next',
              onPressed: () => echo.enqueue(recording),
            ),
        ],
      ),
    );
  }
}

/// Everything about one recording: preview, volumes, trim, rename, delete.
class _RecordingSheet extends StatelessWidget {
  const _RecordingSheet({required this.id});
  final int id;

  @override
  Widget build(BuildContext context) {
    final EchoController echo = AppScope.of(context).echo;
    return ListenableBuilder(
      listenable: echo,
      builder: (BuildContext context, _) {
        final EchoRecording? r = echo.recordings
            .where((EchoRecording x) => x.id == id)
            .firstOrNull;
        if (r == null) return const SizedBox.shrink();
        final VelvetStyle style = VelvetStyle.of(context);
        final int end = r.trimEndMs ?? r.durationMs;
        return SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              16,
              20,
              16 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(r.name, style: style.text.heading),
                Text(
                  '${formatClipLength(r.durationMs)} · '
                  '${r.rmsDb == null ? 'loudness not measured' : 'loudness ${r.rmsDb!.toStringAsFixed(1)} dBFS'}',
                  style: style.text.caption,
                ),
                const EchoNowPlaying(compact: true),
                const SectionHeader('Preview'),
                EchoLevelSlider(
                  label: 'Preview volume',
                  value: r.previewPercent,
                  onChanged: (int v) => echo.setPreviewLevel(r, v),
                  help:
                      'Previews ignore the voice volume and start quietly, so you can find a comfortable level. '
                      'Heard at ${EchoMixer.describeDb(echo.gainDbFor(r, preview: true))}.',
                ),
                VelvetButton(
                  label: 'Preview',
                  icon: VelvetIcons.play,
                  onPressed: () => echo.preview(r),
                ),
                const SectionHeader('Playback'),
                EchoLevelSlider(
                  label: 'Recording volume',
                  value: r.volumePercent,
                  onChanged: (int v) => echo.setVolume(r, v),
                  help:
                      'Combined with the voice volume. Heard at ${EchoMixer.describeDb(echo.gainDbFor(r))}.',
                ),
                const SectionHeader('Trim'),
                Text(
                  'Plays ${formatClipLength(r.trimStartMs)} to ${formatClipLength(end)}. '
                  'The file itself is never changed.',
                  style: style.text.caption,
                ),
                RangeSlider(
                  values: RangeValues(r.trimStartMs.toDouble(), end.toDouble()),
                  max: r.durationMs.toDouble(),
                  divisions: (r.durationMs ~/ 100).clamp(1, 6000),
                  labels: RangeLabels(
                    formatClipLength(r.trimStartMs),
                    formatClipLength(end),
                  ),
                  semanticFormatterCallback: (double v) =>
                      formatClipLength(v.round()),
                  onChanged: (RangeValues v) => echo.trim(
                    r,
                    startMs: v.start.round(),
                    endMs: v.end.round(),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: VelvetButton(
                        label: 'Rename',
                        icon: VelvetIcons.edit,
                        onPressed: () async {
                          final String? name = await promptText(
                            context,
                            title: 'Rename recording',
                            label: 'Name',
                            initial: r.name,
                            maxLength: 80,
                            validate: (String v) =>
                                v.trim().isEmpty ? 'Enter a name' : null,
                          );
                          if (name != null) echo.rename(r, name);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: VelvetButton(
                        label: 'Delete',
                        icon: VelvetIcons.trash,
                        kind: VelvetButtonKind.destructive,
                        onPressed: () async {
                          final NavigatorState nav = Navigator.of(context);
                          if (await confirmAction(
                            context,
                            title: 'Delete “${r.name}”?',
                            message: 'Velvet\'s private copy is deleted. The original file you imported is not touched.',
                            confirmLabel: 'Delete',
                            destructive: true,
                          )) {
                            await echo.delete(r);
                            nav.pop();
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
