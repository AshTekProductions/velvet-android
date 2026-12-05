import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../engine/pattern_spec.dart';
import '../../learning/preference_learner.dart';
import '../../profiles/profile.dart';
import '../../safety/safety_limits.dart';
import '../../storage/profile_repository.dart';
import '../components/panels.dart';
import '../components/profile_widgets.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';

String? _validateName(String raw) => Profile.normaliseName(raw) == null
    ? 'Use 1–${Profile.maxNameLength} characters.'
    : null;

/// Optional local profiles. Not accounts; Velvet never guesses who is using it.
class ProfilesScreen extends StatelessWidget {
  const ProfilesScreen({super.key});

  Future<void> _create(BuildContext context, AppServices services) async {
    final String? name = await promptText(
      context,
      title: 'New profile',
      label: 'Name',
      validate: _validateName,
      maxLength: Profile.maxNameLength,
      confirmLabel: 'Create',
    );
    if (name == null || !context.mounted) return;
    try {
      services.profiles.create(name: name, emblem: ProfileEmblem.rose);
    } on ProfileNameTakenException {
      showVelvetMessage(context, 'A profile with that name already exists.');
    } on StateError {
      showVelvetMessage(
        context,
        'You have reached the maximum number of profiles.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: services.profiles,
      builder: (BuildContext context, _) => VelvetPage(
        title: 'Profiles',
        subtitle: 'Optional. Each keeps its own preferences and learning.',
        showBack: true,
        children: <Widget>[
          for (final Profile p in services.profiles.profiles)
            SettingsRow(
              title: p.name,
              description: p.id == services.profiles.active.id
                  ? 'In use'
                  : null,
              trailing: ProfileBadge(profile: p),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ProfileEditScreen(profileId: p.id),
                ),
              ),
            ),
          const SizedBox(height: 12),
          VelvetButton(
            label: 'New profile',
            icon: VelvetIcons.plus,
            onPressed: () => _create(context, services),
          ),
          const SizedBox(height: 8),
          VelvetButton(
            label: 'Change profile',
            icon: VelvetIcons.profile,
            kind: VelvetButtonKind.quiet,
            onPressed: () => unawaited(showProfileSwitcher(context)),
          ),
          const SizedBox(height: 14),
          NoticePanel(
            title: 'Shared safety',
            body:
                'Every profile follows the global safety limits. A profile can set stricter limits, never looser ones. '
                'Daily time is counted across all profiles. Changing profile stops any running session, '
                'and nothing starts until someone chooses to begin.',
            tone: NoticeTone.safety,
            action: Text(
              'Anyone can always press Pineapples.',
              style: style.text.caption,
            ),
          ),
        ],
      ),
    );
  }
}

class ProfileEditScreen extends StatelessWidget {
  const ProfileEditScreen({super.key, required this.profileId});
  final int profileId;

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        services.profiles,
        services.settings,
      ]),
      builder: (BuildContext context, _) {
        final Profile? p = services.profiles.profiles
            .where((Profile x) => x.id == profileId)
            .firstOrNull;
        if (p == null) {
          return const VelvetPage(
            title: 'Profile',
            showBack: true,
            children: <Widget>[
              NoticePanel(
                title: 'Deleted',
                body: 'This profile no longer exists.',
              ),
            ],
          );
        }
        final SafetyLimits global = services.settings.safety;
        void save(Profile next) {
          try {
            services.profiles.save(next);
          } on ProfileNameTakenException {
            showVelvetMessage(
              context,
              'A profile with that name already exists.',
            );
          }
        }

        final LearnedWeights weights = services.profiles.learnedWeightsFor(
          p.id,
        );
        return VelvetPage(
          title: p.name,
          showBack: true,
          children: <Widget>[
            Center(child: ProfileBadge(profile: p, size: 34)),
            const SectionHeader('Look'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final ProfileEmblem e in ProfileEmblem.values)
                  VelvetIconButton(
                    icon: emblemIcon(e),
                    label:
                        'Emblem ${e.name}${p.emblem == e ? ', selected' : ''}',
                    bordered: p.emblem == e,
                    color: p.emblem == e
                        ? VelvetColors.profile(p.colour)
                        : VelvetColors.silver,
                    onPressed: () => save(p.copyWith(emblem: () => e)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final ProfileColour c in ProfileColour.values)
                  Semantics(
                    button: true,
                    selected: p.colour == c,
                    label: 'Colour ${c.name}',
                    excludeSemantics: true,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => save(p.copyWith(colour: c)),
                      child: Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: VelvetColors.profile(c),
                            border: Border.all(
                              color: p.colour == c
                                  ? VelvetColors.silverBright
                                  : const Color(0x00000000),
                              width: 3,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SectionHeader('Session view'),
            SwitchListTile(
              value: p.minimalSessionView,
              title: Text('Minimal session view', style: style.text.body),
              subtitle: Text(
                'Hides graphs and pattern controls. Time, batteries, connection, warnings and the stop button always stay visible.',
                style: style.text.caption,
              ),
              onChanged: (bool v) => save(p.copyWith(minimalSessionView: v)),
            ),
            const SectionHeader('Stricter limits for this profile'),
            _BoundarySlider(
              label: 'Session length',
              unit: 'min',
              value: p.boundaries.sessionLimitMinutes,
              globalMax: global.sessionLimitMinutes,
              min: 5,
              onChanged: (int? v) => save(
                p.copyWith(
                  boundaries: ProfileBoundaries(
                    sessionLimitMinutes: v,
                    intensityCapPercent: p.boundaries.intensityCapPercent,
                    dailyLimitMinutes: p.boundaries.dailyLimitMinutes,
                  ),
                ),
              ),
            ),
            _BoundarySlider(
              label: 'Intensity limit',
              unit: '%',
              value: p.boundaries.intensityCapPercent,
              globalMax: global.intensityCapPercent,
              min: 10,
              onChanged: (int? v) => save(
                p.copyWith(
                  boundaries: ProfileBoundaries(
                    sessionLimitMinutes: p.boundaries.sessionLimitMinutes,
                    intensityCapPercent: v,
                    dailyLimitMinutes: p.boundaries.dailyLimitMinutes,
                  ),
                ),
              ),
            ),
            Text(
              'In effect: up to ${global.restrictedBy(p.boundaries).sessionLimitMinutes} min, '
              '${global.restrictedBy(p.boundaries).intensityCapPercent}% intensity.',
              style: style.text.caption,
            ),
            const SectionHeader('Learning data'),
            Text(
              weights.eventCount == 0
                  ? 'Nothing learned yet. Only explicit feedback (More like that, Never again, ratings) is used.'
                  : '${weights.eventCount} feedback entries.',
              style: style.text.body,
            ),
            if (weights.eventCount > 0) ...<Widget>[
              const SizedBox(height: 6),
              for (final Waveform w in Waveform.values)
                _WeightLine(
                  'Pattern ${w.label} (${w.detail})',
                  weights.waveform(w),
                ),
              for (final PatternFlow f in PatternFlow.values)
                _WeightLine('Flow ${f.label}', weights.flow(f)),
            ],
            const SizedBox(height: 8),
            VelvetButton(
              label: 'Reset learning for ${p.name}',
              kind: VelvetButtonKind.destructive,
              onPressed: weights.eventCount == 0
                  ? null
                  : () async {
                      final bool ok = await confirmAction(
                        context,
                        title: 'Reset learning?',
                        message:
                            "This deletes only ${p.name}'s feedback history. Preferences and the archive are kept.",
                        confirmLabel: 'Reset learning',
                        destructive: true,
                      );
                      if (ok) services.profiles.resetLearning(p.id);
                    },
            ),
            const SectionHeader('Manage'),
            VelvetButton(
              label: 'Rename',
              icon: VelvetIcons.edit,
              onPressed: () async {
                final String? name = await promptText(
                  context,
                  title: 'Rename profile',
                  label: 'Name',
                  initial: p.name,
                  validate: _validateName,
                  maxLength: Profile.maxNameLength,
                );
                if (name != null) save(p.copyWith(name: name));
              },
            ),
            const SizedBox(height: 8),
            VelvetButton(
              label: 'Duplicate',
              icon: VelvetIcons.copy,
              onPressed: () async {
                final String? name = await promptText(
                  context,
                  title: 'Duplicate profile',
                  label: 'Name for the copy',
                  initial: '${p.name} copy'.substring(
                    0,
                    ('${p.name} copy').length.clamp(0, Profile.maxNameLength),
                  ),
                  validate: _validateName,
                  maxLength: Profile.maxNameLength,
                );
                if (name == null || !context.mounted) return;
                try {
                  services.profiles.duplicate(p.id, name);
                  showVelvetMessage(
                    context,
                    'Copied settings (not learning data).',
                  );
                } on ProfileNameTakenException {
                  showVelvetMessage(
                    context,
                    'A profile with that name already exists.',
                  );
                }
              },
            ),
            const SizedBox(height: 8),
            VelvetButton(
              label: 'Delete profile',
              icon: VelvetIcons.trash,
              kind: VelvetButtonKind.destructive,
              onPressed: !services.profiles.hasMultiple
                  ? null
                  : () async {
                      final bool ok = await confirmAction(
                        context,
                        title: 'Delete ${p.name}?',
                        message:
                            'This deletes the profile, its preferences and its learning data. Archive entries are kept '
                            'but no longer linked to a profile. If it is in use, any running session stops first.',
                        confirmLabel: 'Delete profile',
                        destructive: true,
                      );
                      if (!ok || !context.mounted) return;
                      await services.profiles.delete(p.id);
                      if (context.mounted) Navigator.of(context).pop();
                    },
            ),
          ],
        );
      },
    );
  }
}

class _BoundarySlider extends StatelessWidget {
  const _BoundarySlider({
    required this.label,
    required this.unit,
    required this.value,
    required this.globalMax,
    required this.min,
    required this.onChanged,
  });

  final String label;
  final String unit;
  final int? value;
  final int globalMax;
  final int min;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final bool on = value != null;
    final int shown = (value ?? globalMax).clamp(
      min,
      globalMax < min ? min : globalMax,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SwitchListTile(
          value: on,
          title: Text(label, style: style.text.body),
          subtitle: Text(
            on
                ? '$shown $unit (global: $globalMax $unit)'
                : 'Uses global limit ($globalMax $unit)',
            style: style.text.caption,
          ),
          onChanged: (bool v) => onChanged(v ? shown : null),
        ),
        if (on && globalMax > min)
          Slider(
            value: shown.toDouble(),
            min: min.toDouble(),
            max: globalMax.toDouble(),
            label: '$shown $unit',
            onChanged: (double v) => onChanged(v.round()),
          ),
      ],
    );
  }
}

class _WeightLine extends StatelessWidget {
  const _WeightLine(this.label, this.weight);
  final String label;
  final double weight;

  @override
  Widget build(BuildContext context) {
    final String text = weight > 0.5
        ? 'Preferred'
        : weight < -1.5
        ? 'Avoided'
        : weight < -0.5
        ? 'Less liked'
        : 'Neutral';
    return Text('$label: $text', style: VelvetStyle.of(context).text.caption);
  }
}
