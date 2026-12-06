import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../engine/core_state.dart';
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
            const SizedBox(height: 6),
            Text(
              'Pattern changes apply from your next session; a session '
              'already running keeps its pattern. Motor settings apply as '
              'soon as you save.',
              style: style.text.caption,
              textAlign: TextAlign.center,
            ),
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
            const SectionHeader('Transitions'),
            for (final List<TransitionStyle> row
                in const <List<TransitionStyle>>[
                  <TransitionStyle>[
                    TransitionStyle.instant,
                    TransitionStyle.gentle,
                  ],
                  <TransitionStyle>[
                    TransitionStyle.smooth,
                    TransitionStyle.flowing,
                  ],
                ])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ChoiceRow(
                  children: <Widget>[
                    for (final TransitionStyle t in row)
                      ChoiceTile(
                        label: t.label,
                        detail: t.detail,
                        selected: p.transition == t,
                        onTap: () => set(p.copyWith(transition: t)),
                      ),
                  ],
                ),
              ),
            Text(
              'Pineapples and every safety stop are always immediate.',
              style: style.text.caption,
            ),
            ListenableBuilder(
              listenable: services.sessions,
              builder: (BuildContext context, _) => _MotorSettings(
                device: services.sessions.device,
                preferences: p,
                onChanged: set,
              ),
            ),
            const SectionHeader('Starting intensity'),
            Text(
              'Starts at ${p.startingIntensityPercent}% of your intensity limit, then builds towards your limit '
              '(Slow Build over 5 minutes, Medium over 2½, High within a minute).',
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

/// Per-motor settings for the connected device, saved per model with the
/// profile. Shown only for devices with more than one motor.
class _MotorSettings extends StatelessWidget {
  const _MotorSettings({
    required this.device,
    required this.preferences,
    required this.onChanged,
  });

  final DeviceState device;
  final SessionPreferences preferences;
  final ValueChanged<SessionPreferences> onChanged;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final List<ActuatorChannelInfo> channels =
        device.capabilities?.channels ?? const <ActuatorChannelInfo>[];
    final String? model = device.modelCode;
    if (!device.isReady || model == null || channels.length < 2) {
      return const SizedBox.shrink();
    }
    final List<ChannelSetting> settings = preferences.channelsFor(
      model,
      channels.length,
    );
    final bool placementKnown = channels.every(
      (ActuatorChannelInfo c) => c.placement != null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionHeader('Motors · ${device.displayName}'),
        Text(
          'Each motor follows its own rhythm. Its limit is a share of your '
          'overall intensity limit, which always applies.',
          style: style.text.body,
        ),
        if (!placementKnown)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Velvet hasn’t yet confirmed which motor sits where on this '
              'model. Switching one off for a moment is an easy way to find out.',
              style: style.text.caption,
            ),
          ),
        for (int i = 0; i < channels.length; i++) ...<Widget>[
          SwitchListTile(
            key: ValueKey<String>('motor-switch-$i'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              channels[i].placement == null
                  ? channels[i].label
                  : '${channels[i].label} (${channels[i].placement})',
            ),
            subtitle: Text(
              settings[i].enabled
                  ? 'Up to ${settings[i].limitPercent}% of your intensity limit'
                  : 'Off for this profile',
            ),
            value: settings[i].enabled,
            onChanged: (bool on) => onChanged(
              preferences.withChannelSetting(
                model,
                channels.length,
                i,
                settings[i].copyWith(enabled: on),
              ),
            ),
          ),
          if (settings[i].enabled)
            Slider(
              key: ValueKey<String>('motor-limit-$i'),
              value: settings[i].limitPercent.toDouble(),
              min: 10,
              max: 100,
              divisions: 18,
              label: '${settings[i].limitPercent}%',
              semanticFormatterCallback: (double v) =>
                  '${channels[i].label}: ${v.round()} percent of your limit',
              onChanged: (double v) => onChanged(
                preferences.withChannelSetting(
                  model,
                  channels.length,
                  i,
                  settings[i].copyWith(limitPercent: v.round()),
                ),
              ),
            ),
        ],
        if (settings.every((ChannelSetting s) => !s.enabled))
          Text(
            'Switch at least one motor on to start a session.',
            style: style.text.caption,
          ),
      ],
    );
  }
}
