import 'dart:async';

import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../app/app_settings.dart';
import '../components/choice_tile.dart';
import '../components/panels.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: services.settings,
      builder: (BuildContext context, _) {
        final AppSettings a = services.settings.app;
        void set(AppSettings next) =>
            unawaited(services.settings.updateApp(next));
        return VelvetPage(
          title: 'Appearance',
          showBack: true,
          children: <Widget>[
            const SectionHeader('Ambient effects'),
            ChoiceRow(
              children: <Widget>[
                for (final (AmbientEffects e, String label)
                    in const <(AmbientEffects, String)>[
                      (AmbientEffects.full, 'Full'),
                      (AmbientEffects.subtle, 'Subtle'),
                      (AmbientEffects.off, 'Off'),
                    ])
                  ChoiceTile(
                    label: label,
                    selected: a.ambientEffects == e,
                    onTap: () => set(a.copyWith(ambientEffects: e)),
                  ),
              ],
            ),
            Text(
              'Smoke never animates while Velvet is hidden or the screen is off.',
              style: style.text.caption,
            ),
            const SectionHeader('Accessibility'),
            SwitchListTile(
              value: a.reduceMotion,
              title: Text('Reduce motion', style: style.text.body),
              subtitle: Text(
                "Also follows Android's remove-animations setting.",
                style: style.text.caption,
              ),
              onChanged: (bool v) => set(a.copyWith(reduceMotion: v)),
            ),
            SwitchListTile(
              value: a.highLegibility,
              title: Text('Easier-to-read headings', style: style.text.body),
              subtitle: Text(
                'Replaces blackletter with a plain serif.',
                style: style.text.caption,
              ),
              onChanged: (bool v) => set(a.copyWith(highLegibility: v)),
            ),
            Text(
              'Text size follows your Android font size.',
              style: style.text.caption,
            ),
          ],
        );
      },
    );
  }
}

class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  Future<void> _toggleLock(
    BuildContext context,
    AppServices services,
    bool enable,
  ) async {
    if (enable) {
      final LocalAuthentication auth = LocalAuthentication();
      final bool supported = await auth.isDeviceSupported();
      if (!context.mounted) return;
      if (!supported) {
        showVelvetMessage(context, 'Set up a screen lock on this phone first.');
        return;
      }
      final bool ok = await auth.authenticate(
        localizedReason: 'Turn on Velvet app lock',
      );
      if (!ok || !context.mounted) return;
    }
    await services.settings.updateApp(
      services.settings.app.copyWith(appLockEnabled: enable),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: services.settings,
      builder: (BuildContext context, _) {
        final AppSettings a = services.settings.app;
        return VelvetPage(
          title: 'Privacy',
          showBack: true,
          children: <Widget>[
            SwitchListTile(
              value: a.appLockEnabled,
              title: Text('App lock', style: style.text.body),
              subtitle: Text(
                'Use your fingerprint, face or screen lock to open Velvet. The stop button never needs unlocking.',
                style: style.text.caption,
              ),
              onChanged: (bool v) =>
                  unawaited(_toggleLock(context, services, v)),
            ),
            SwitchListTile(
              value: a.hideInRecents,
              title: Text('Hide in recent apps', style: style.text.body),
              subtitle: Text(
                'On Android 11 and 12 this also blocks screenshots.',
                style: style.text.caption,
              ),
              onChanged: (bool v) => unawaited(
                services.settings.updateApp(a.copyWith(hideInRecents: v)),
              ),
            ),
            SwitchListTile(
              value: a.blockScreenshots,
              title: Text('Block screenshots', style: style.text.body),
              onChanged: (bool v) => unawaited(
                services.settings.updateApp(a.copyWith(blockScreenshots: v)),
              ),
            ),
            const SizedBox(height: 12),
            const NoticePanel(
              title: 'Discreet by design',
              body:
                  'Notifications on the lock screen only say "Velvet · Session active". '
                  'Data is encrypted on this phone and excluded from Android cloud backup and device transfer.',
              tone: NoticeTone.safety,
            ),
          ],
        );
      },
    );
  }
}
