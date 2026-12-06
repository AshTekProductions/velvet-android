import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../echo/echo_controller.dart';
import '../../echo/echo_models.dart';
import '../components/panels.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_page.dart';
import '../resonance/resonance_widgets.dart';
import '../theme/velvet_theme.dart';
import 'echo_widgets.dart';

/// Echo's mixer and safeguards for the active profile. Every change applies
/// at once, including to a voice that is playing (smoothly, never a jump).
class EchoSettingsScreen extends StatelessWidget {
  const EchoSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final EchoController echo = AppScope.of(context).echo;
    return EchoNotices(
      child: ListenableBuilder(
        listenable: echo,
        builder: (BuildContext context, _) {
          final VelvetStyle style = VelvetStyle.of(context);
          final EchoSettings s = echo.settings;
          void set(EchoSettings next) => echo.updateSettings(next);
          return VelvetPage(
            title: 'Voice settings',
            subtitle: 'Echo · applies immediately',
            showBack: true,
            children: <Widget>[
              const EchoNowPlaying(),
              const SectionHeader('Volume'),
              VelvetSwitchTile(
                title: 'Mute voice',
                subtitle: 'Separate from music: Silent Resonance and the music volume never affect Echo.',
                value: s.muted,
                onChanged: (bool v) => set(s.copyWith(muted: v)),
              ),
              EchoLevelSlider(
                label: 'Voice volume',
                value: s.masterPercent,
                onChanged: (int v) => set(s.copyWith(masterPercent: v)),
                help: 'A loudness scale: each step is equally noticeable, so low volumes are easy to fine-tune.',
              ),
              EchoLevelSlider(
                label: 'Maximum loudness',
                value: s.maxPercent,
                min: 10,
                onChanged: (int v) => set(s.copyWith(maxPercent: v)),
                help: 'Nothing Echo plays can be louder than this, whatever the other volumes.',
              ),
              const SectionHeader('Sound'),
              VelvetSwitchTile(
                title: 'Even out loudness',
                subtitle: 'Brings quiet and loud recordings closer together (up to 12 dB). The files are not changed.',
                value: s.normalise,
                onChanged: (bool v) => set(s.copyWith(normalise: v)),
              ),
              VelvetSwitchTile(
                title: 'Peak limiter',
                subtitle:
                    'Holds sudden peaks below clipping so nothing startles.',
                value: s.limiter,
                onChanged: (bool v) => set(s.copyWith(limiter: v)),
              ),
              Text('Fade in: ${s.fadeInMs} ms', style: style.text.body),
              Slider(
                value: s.fadeInMs.toDouble(),
                max: 2000,
                divisions: 40,
                label: '${s.fadeInMs} ms',
                semanticFormatterCallback: (double v) =>
                    'Fade in ${v.round()} milliseconds',
                onChanged: (double v) => set(s.copyWith(fadeInMs: v.round())),
              ),
              Text(
                'Fade out when you stop: ${s.fadeOutMs} ms',
                style: style.text.body,
              ),
              Slider(
                value: s.fadeOutMs.toDouble(),
                max: 2000,
                divisions: 40,
                label: '${s.fadeOutMs} ms',
                semanticFormatterCallback: (double v) =>
                    'Fade out ${v.round()} milliseconds',
                onChanged: (double v) => set(s.copyWith(fadeOutMs: v.round())),
              ),
              Text(
                'Pineapples, a call or a headphone disconnect stop the voice at once, without a fade.',
                style: style.text.caption,
              ),
              const SectionHeader('Where it plays'),
              VelvetSwitchTile(
                title: 'Headphones only',
                subtitle:
                    'Won\'t start on the phone speaker. Whatever this setting, if headphones disconnect the voice stops '
                    'and never continues on the speaker.',
                value: s.headphonesOnly,
                onChanged: (bool v) => set(s.copyWith(headphonesOnly: v)),
              ),
              Text(
                'Now: ${switch (echo.playback.route) {
                  'bluetooth-headphones' => 'Bluetooth headphones connected',
                  'wired-headphones' => 'wired headphones connected',
                  _ => 'no headphones connected (phone speaker)',
                }}',
                style: style.text.caption,
              ),
              const SectionHeader('Consent'),
              Text(
                echo.consentedAt == null
                    ? 'Echo is off for this profile.'
                    : 'Turned on for this profile on ${_date(echo.consentedAt!)}.',
                style: style.text.body,
              ),
              const SizedBox(height: 8),
              VelvetButton(
                key: const ValueKey<String>('echo-read-consent'),
                label: 'Read about Echo again',
                kind: VelvetButtonKind.quiet,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (BuildContext context) => VelvetPage(
                      title: 'About Echo',
                      children: <Widget>[
                        EchoConsentPanel(
                          profileName: AppScope.of(context)
                              .profiles
                              .active
                              .name,
                          readOnly: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              VelvetButton(
                label: 'Turn off Echo for this profile',
                kind: VelvetButtonKind.destructive,
                onPressed: () async {
                  final NavigatorState nav = Navigator.of(context);
                  if (await confirmAction(
                    context,
                    title: 'Turn off Echo?',
                    message:
                        'Any voice stops now and Echo stays off for this profile until you turn it on again. '
                        'Your recordings are kept; delete them from the library if you want them gone.',
                    confirmLabel: 'Turn off',
                    destructive: true,
                  )) {
                    await echo.withdrawConsent();
                    nav.pop();
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}
