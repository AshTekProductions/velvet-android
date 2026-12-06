import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../safety/safety_limits.dart';
import '../components/panels.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../echo/echo_screen.dart';
import '../resonance/audio_settings_screen.dart';
import 'about_screen.dart';
import 'backup_screen.dart';
import 'connectivity_screen.dart';
import 'data_screen.dart';
import 'devices_screen.dart';
import 'diagnostics_screen.dart';
import 'display_privacy_screens.dart';
import 'profiles_screen.dart';
import 'safety_limits_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    void open(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        services.settings,
        services.profiles,
        services.updates,
        services.resonance,
        services.echo,
      ]),
      builder: (BuildContext context, _) {
        final SafetyLimits limits = services.settings.safety;
        return VelvetPage(
          title: 'Settings',
          children: <Widget>[
            const SectionHeader('General'),
            SettingsRow(
              icon: VelvetIcons.device,
              title: 'Connected devices',
              description: 'Connect, disconnect, forget',
              onTap: () => open(const DevicesScreen()),
            ),
            SettingsRow(
              icon: VelvetIcons.profile,
              title: 'Profiles',
              description:
                  'Using ${services.profiles.active.name}. Optional, all on this phone',
              onTap: () => open(const ProfilesScreen()),
            ),
            SettingsRow(
              icon: VelvetIcons.music,
              title: 'Resonance music',
              description: services.resonance.enabled
                  ? 'Equaliser, visualiser, library sources'
                  : 'Hidden from navigation. Tap to show or adjust',
              onTap: () => open(const AudioSettingsScreen()),
            ),
            SettingsRow(
              icon: VelvetIcons.voice,
              title: 'Echo voice',
              description: services.echo.consented
                  ? '${services.echo.recordings.length} recordings · volume, limiter, headphones'
                  : 'Off for this profile. Tap to learn more',
              onTap: () => open(const EchoScreen()),
            ),
            SettingsRow(
              icon: VelvetIcons.moon,
              title: 'Appearance & accessibility',
              description: 'Ambient effects, reduced motion, legible text',
              onTap: () => open(const AppearanceScreen()),
            ),
            SettingsRow(
              icon: VelvetIcons.lock,
              title: 'Privacy & app lock',
              description: services.settings.app.appLockEnabled
                  ? 'App lock on'
                  : 'App lock off',
              onTap: () => open(const PrivacyScreen()),
            ),
            const SectionHeader('Safety & wellbeing'),
            SettingsRow(
              icon: VelvetIcons.shield,
              title: 'Safety limits',
              description:
                  'Sessions up to ${limits.sessionLimitMinutes} min · intensity up to ${limits.intensityCapPercent}%'
                  '${limits.dailyLimitMinutes == null ? '' : ' · ${limits.dailyLimitMinutes} min per day'}',
              onTap: () => open(const SafetyLimitsScreen()),
            ),
            SettingsRow(
              icon: VelvetIcons.heart,
              title: 'Check-ins & aftercare',
              description: services.settings.wellbeing.checkInsEnabled
                  ? 'Check-ins every ${services.settings.wellbeing.checkInIntervalMinutes} min'
                  : 'Check-ins off',
              onTap: () => open(const WellbeingScreen()),
            ),
            const SectionHeader('Connectivity & privacy'),
            SettingsRow(
              icon: VelvetIcons.globe,
              title: 'Internet access & updates',
              description: services.updates.status.online
                  ? 'Online for updates · turns off automatically'
                  : 'Offline · Velvet ${services.appInfo.versionName}',
              onTap: () => open(const ConnectivityScreen()),
            ),
            const SectionHeader('Backup & restore'),
            SettingsRow(
              icon: VelvetIcons.download,
              title: 'Export or import a backup',
              description:
                  'Encrypted with your password, saved where you choose',
              onTap: () => open(const BackupScreen()),
            ),
            const SectionHeader('Data & application'),
            SettingsRow(
              icon: VelvetIcons.trash,
              title: 'Manage data',
              description: 'Clear history, reset learning, wipe, uninstall',
              onTap: () => open(const DataScreen()),
            ),
            const SectionHeader('About'),
            SettingsRow(
              icon: VelvetIcons.info,
              title: 'About Velvet',
              description:
                  'Version ${services.appInfo.versionName} · privacy · licences · devices · limitations',
              onTap: () => open(const AboutScreen()),
            ),
            SwitchListTile(
              key: const ValueKey<String>('diagnostics-switch'),
              title: const Text('Developer diagnostics'),
              subtitle: const Text(
                'Shows device and Bluetooth link details for troubleshooting. '
                'Stays on this phone; nothing is recorded.',
              ),
              value: services.settings.diagnosticsEnabled,
              onChanged: services.settings.setDiagnosticsEnabled,
            ),
            if (services.settings.diagnosticsEnabled)
              SettingsRow(
                icon: VelvetIcons.info,
                title: 'Diagnostics',
                description:
                    'Model, channels, link latency, queue and interlocks',
                onTap: () => open(const DiagnosticsScreen()),
              ),
          ],
        );
      },
    );
  }
}
