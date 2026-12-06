import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../resonance/resonance_controller.dart';
import '../../resonance/resonance_models.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'resonance_widgets.dart';

class AudioSettingsScreen extends StatelessWidget {
  const AudioSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ResonanceController r = AppScope.of(context).resonance;
    return ResonanceNotices(
      child: ListenableBuilder(
        listenable: r,
        builder: (BuildContext context, _) {
          final VelvetStyle style = VelvetStyle.of(context);
          final ResonanceSettings s = r.settings;
          String hz(int f) => f >= 1000
              ? '${f ~/ 1000}${f % 1000 == 0 ? '' : '.${(f % 1000) ~/ 100}'} kHz'
              : '$f Hz';
          return VelvetPage(
            title: 'Audio',
            subtitle: 'Resonance sound and analysis',
            showBack: true,
            children: <Widget>[
              const SilentToggle(),
              const SectionHeader('Equaliser'),
              VelvetSwitchTile(
                title: 'Equaliser',
                subtitle: 'Shapes what you hear. Analysis always uses the music as recorded.',
                value: s.equaliserEnabled,
                onChanged: (bool on) =>
                    r.updateSettings(s.copyWith(equaliserEnabled: on)),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final EqualiserPreset p in EqualiserPreset.values)
                    if (p != EqualiserPreset.custom ||
                        s.equaliserPreset == EqualiserPreset.custom)
                      ChoiceChip(
                        label: Text(p.label),
                        selected: s.equaliserEnabled && s.equaliserPreset == p,
                        onSelected: (_) => r.applyPreset(p),
                      ),
                ],
              ),
              const SizedBox(height: 8),
              for (int i = 0; i < equaliserBandsHz.length; i++)
                Row(
                  children: <Widget>[
                    SizedBox(
                      width: 64,
                      child: Text(
                        hz(equaliserBandsHz[i]),
                        style: style.text.caption,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: s.equaliserGains[i],
                        min: -ResonanceSettings.maxGainDb,
                        max: ResonanceSettings.maxGainDb,
                        divisions: 48,
                        label:
                            '${s.equaliserGains[i] > 0 ? '+' : ''}${s.equaliserGains[i].toStringAsFixed(1)} dB',
                        semanticFormatterCallback: (double v) =>
                            '${hz(equaliserBandsHz[i])}, ${v.toStringAsFixed(1)} decibels',
                        onChanged: (double v) => r.setBandGain(i, v),
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '${s.equaliserGains[i] > 0 ? '+' : ''}${s.equaliserGains[i].toStringAsFixed(1)}',
                        textAlign: TextAlign.end,
                        style: style.text.caption,
                      ),
                    ),
                  ],
                ),
              Text(
                'Velvet lowers the overall level by the largest boost, so the equaliser never adds distortion.',
                style: style.text.caption,
              ),
              const SectionHeader('Visualiser'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final VisualiserStyle v in VisualiserStyle.values)
                    ChoiceChip(
                      label: Text(switch (v) {
                        VisualiserStyle.halo => 'Halo',
                        VisualiserStyle.spectrum => 'Spectrum',
                        VisualiserStyle.waveform => 'Waveform',
                        VisualiserStyle.bands => 'Bass · Mid · Treble',
                      }),
                      selected: s.visualiser == v,
                      onSelected: (_) =>
                          r.updateSettings(s.copyWith(visualiser: v)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Sensitivity: ${s.sensitivity < 0.85
                    ? 'calmer'
                    : s.sensitivity > 1.2
                    ? 'livelier'
                    : 'balanced'}',
                style: style.text.body,
              ),
              Slider(
                value: s.sensitivity,
                min: 0.5,
                max: 2,
                divisions: 15,
                semanticFormatterCallback: (double v) =>
                    'Transient sensitivity ${v.toStringAsFixed(1)}',
                onChanged: (double v) =>
                    r.updateSettings(s.copyWith(sensitivity: v)),
              ),
              Text(
                'Higher sensitivity reacts to softer hits; lower ignores all but strong ones.',
                style: style.text.caption,
              ),
              VelvetSwitchTile(
                title: 'Show analysis',
                subtitle: 'Tempo, dynamics and detected hits on Now Playing.',
                value: s.showAnalysis,
                onChanged: (bool on) =>
                    r.updateSettings(s.copyWith(showAnalysis: on)),
              ),
              const NoticePanel(
                title: 'What the analysis can and can\'t do',
                body:
                    'Resonance estimates energy, tempo and percussive hits from the sound itself. '
                    '“Low hit”, “snare-like” and “cymbal-like” describe where in the spectrum a hit sits; '
                    'they are not reliable instrument identification. Tempo can read double or half on some music.',
              ),
              const SectionHeader('Library'),
              for (final MusicSource src in r.sources)
                SettingsRow(
                  icon: src.kind == SourceKind.folder
                      ? VelvetIcons.folder
                      : VelvetIcons.music,
                  title: src.name,
                  description: src.kind == SourceKind.folder
                      ? (src.scannedAt == null
                            ? 'Not indexed yet'
                            : 'Indexed ${_ago(src.scannedAt!)}')
                      : 'Single track',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (src.kind == SourceKind.folder)
                        VelvetIconButton(
                          icon: VelvetIcons.refresh,
                          label: 'Rescan ${src.name}',
                          onPressed: r.scanningFolder == null
                              ? () => r.rescan(src.uri)
                              : null,
                        ),
                      VelvetIconButton(
                        icon: VelvetIcons.close,
                        label: 'Remove ${src.name}',
                        onPressed: () async {
                          if (await confirmAction(
                            context,
                            title: 'Remove “${src.name}”?',
                            message:
                                'Its tracks leave your library and playlists, and Velvet gives up access. '
                                'The music files themselves are not touched.',
                            confirmLabel: 'Remove',
                            destructive: true,
                          )) {
                            await r.removeSource(src.uri);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              if (r.scanningFolder != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: <Widget>[
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Indexing “${r.scanningFolder}”: ${r.scannedCount} files',
                          style: style.text.caption,
                        ),
                      ),
                      VelvetButton(
                        label: 'Stop',
                        kind: VelvetButtonKind.quiet,
                        expand: false,
                        onPressed: r.cancelScan,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              const ImportButtons(),
              if (r.sources.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                VelvetButton(
                  label: 'Rescan everything',
                  icon: VelvetIcons.refresh,
                  onPressed: r.scanningFolder == null ? r.rescanAll : null,
                ),
              ],
              const SectionHeader('Navigation'),
              VelvetSwitchTile(
                title: 'Show Resonance tab',
                subtitle: 'Hiding it pauses music. Your library is kept.',
                value: s.showInNavigation,
                onChanged: (bool on) =>
                    r.updateSettings(s.copyWith(showInNavigation: on)),
              ),
              const SectionHeader('Privacy'),
              const NoticePanel(
                title: 'Your music stays on this phone',
                body:
                    'Resonance plays only files you choose, through Android\'s file picker. Nothing is uploaded, '
                    'no microphone is used, and there are no accounts or streaming services. Velvet stores the '
                    'files\' locations and tags, never copies of the audio.',
                tone: NoticeTone.safety,
              ),
              const SizedBox(height: 12),
              if (r.sources.isNotEmpty || r.playlists.isNotEmpty)
                VelvetButton(
                  label: 'Remove music library',
                  kind: VelvetButtonKind.destructive,
                  icon: VelvetIcons.trash,
                  onPressed: () async {
                    if (await confirmAction(
                      context,
                      title: 'Remove the whole music library?',
                      message:
                          'Every folder, track, playlist, favourite and play count is removed, and Velvet gives up '
                          'access to your music. Your music files are not touched. Sessions and profiles are unaffected.',
                      confirmLabel: 'Remove library',
                      destructive: true,
                    )) {
                      await r.removeLibrary();
                      if (context.mounted) {
                        showVelvetMessage(context, 'Music library removed.');
                      }
                    }
                  },
                ),
              const SizedBox(height: 8),
              Text(
                'Hidden tab or not, music never starts, resumes or stops a device session, and Pineapples always works.',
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

String _ago(DateTime t) {
  final Duration d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
}

/// Small helper for screens that link here.
Widget audioSettingsIcon(BuildContext context) => VelvetIconButton(
  icon: VelvetIcons.equaliser,
  label: 'Audio settings',
  color: VelvetColors.silver,
  onPressed: () =>
      openResonancePage<void>(context, const AudioSettingsScreen()),
);
