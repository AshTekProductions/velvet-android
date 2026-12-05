import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../engine/pattern_spec.dart';
import '../../engine/session_preferences.dart';
import '../../profiles/profile.dart';
import '../components/choice_tile.dart';
import '../components/panels.dart';
import '../components/profile_widgets.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';

/// "Shape your sessions to your taste." Edits the active profile's explicit
/// preferences. Safety limits live elsewhere and are not affected.
class PreferencesScreen extends StatefulWidget {
  const PreferencesScreen({super.key});

  @override
  State<PreferencesScreen> createState() => _PreferencesScreenState();
}

class _PreferencesScreenState extends State<PreferencesScreen> {
  SessionPreferences? _draft;
  int? _draftProfileId;

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: services.profiles,
      builder: (BuildContext context, _) {
        final Profile profile = services.profiles.active;
        if (_draftProfileId != profile.id) {
          _draftProfileId = profile.id;
          _draft = profile.preferences;
        }
        final SessionPreferences p = _draft!;
        void set(SessionPreferences next) => setState(() => _draft = next);
        final bool dirty = p != profile.preferences;
        return VelvetPage(
          title: 'Preferences',
          subtitle: 'Shape your sessions to your taste.',
          footer: VelvetButton(
            label: 'Save Preferences',
            kind: VelvetButtonKind.primary,
            onPressed: dirty
                ? () {
                    services.profiles.save(profile.copyWith(preferences: p));
                    showVelvetMessage(context, 'Saved for ${profile.name}.');
                  }
                : null,
          ),
          children: <Widget>[
            const Center(child: ProfileChip()),
            const SectionHeader('Intensity Style'),
            ChoiceRow(
              children: <Widget>[
                for (final IntensityStyle s in IntensityStyle.values)
                  ChoiceTile(
                    label: s.label,
                    selected: p.style == s,
                    glyph: WaveGlyph(
                      cycles: 1.5 + s.index,
                      amplitude: 0.3 + 0.3 * s.index,
                    ),
                    onTap: () => set(p.copyWith(style: s)),
                  ),
              ],
            ),
            const SectionHeader('Vibration Pattern'),
            ChoiceRow(
              children: <Widget>[
                for (final Waveform w in Waveform.values)
                  ChoiceTile(
                    label: w.label,
                    detail: w.detail,
                    selected: p.waveform == w,
                    glyph: WaveGlyph(
                      cycles: 2.0 + w.index,
                      amplitude: 0.4 + 0.25 * w.index,
                      sharp: w == Waveform.intense,
                    ),
                    onTap: () => set(p.copyWith(waveform: w)),
                  ),
              ],
            ),
            const SectionHeader('Pattern Flow'),
            ChoiceRow(
              children: <Widget>[
                for (final PatternFlow f in PatternFlow.values)
                  ChoiceTile(
                    label: f.label,
                    selected: p.flow == f,
                    onTap: () => set(p.copyWith(flow: f)),
                  ),
              ],
            ),
            const SectionHeader('Session Mode'),
            ChoiceRow(
              children: <Widget>[
                for (final SessionMode m in SessionMode.values)
                  ChoiceTile(
                    label: m.label,
                    detail: m.detail,
                    selected: p.mode == m,
                    onTap: () => set(p.copyWith(mode: m)),
                  ),
              ],
            ),
            const SectionHeader('Starting intensity'),
            Text(
              '${p.startingIntensityPercent}% of your intensity limit',
              style: style.text.body,
            ),
            Slider(
              value: p.startingIntensityPercent.toDouble(),
              min: 10,
              max: 100,
              divisions: 18,
              label: '${p.startingIntensityPercent}%',
              semanticFormatterCallback: (double v) =>
                  '${v.round()} percent of your limit',
              onChanged: (double v) =>
                  set(p.copyWith(startingIntensityPercent: v.round())),
            ),
            const SizedBox(height: 10),
            const NoticePanel(
              title: 'Your limits remain active.',
              body: 'Preferences never override your safety settings, and adaptive learning never raises your limits.',
              tone: NoticeTone.safety,
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: VelvetButton(
                    label: 'Reset',
                    kind: VelvetButtonKind.quiet,
                    onPressed: () => set(SessionPreferences.defaults),
                  ),
                ),
                if (dirty)
                  Expanded(
                    child: VelvetButton(
                      label: 'Discard',
                      kind: VelvetButtonKind.quiet,
                      onPressed: () => set(profile.preferences),
                    ),
                  ),
                if (services.profiles.hasMultiple)
                  Expanded(
                    child: VelvetButton(
                      label: 'Copy from…',
                      kind: VelvetButtonKind.quiet,
                      onPressed: () =>
                          unawaited(_copyFrom(context, services, profile)),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _copyFrom(
    BuildContext context,
    AppServices services,
    Profile target,
  ) async {
    final Profile? source = await showDialog<Profile>(
      context: context,
      builder: (BuildContext context) => SimpleDialog(
        title: const Text('Copy preferences from'),
        children: <Widget>[
          for (final Profile p in services.profiles.profiles.where(
            (Profile p) => p.id != target.id,
          ))
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(p),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(p.name),
              ),
            ),
        ],
      ),
    );
    if (source != null) setState(() => _draft = source.preferences);
  }
}
