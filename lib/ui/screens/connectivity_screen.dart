import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../updates/update_bridge.dart';
import '../../updates/update_controller.dart';
import '../components/panels.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'updates_screen.dart';

/// Exact consent text. Shown only when the person turns internet access on;
/// Velvet never prompts for it on its own.
const String connectivityConsentText =
    'Velvet works entirely offline. Enabling internet access allows Velvet to '
    'retrieve official software updates from GitHub. Your personal profiles, '
    'preferences, connected devices and session history are never uploaded.';

/// Asks for explicit consent, then enables connectivity. Returns true if enabled.
Future<bool> requestConnectivity(BuildContext context) async {
  final UpdateController updates = AppScope.read(context).updates;
  final bool ok = await confirmAction(
    context,
    title: 'Enable internet access?',
    message: connectivityConsentText,
    confirmLabel: 'Enable update access',
    cancelLabel: 'Stay offline',
  );
  if (ok) await updates.enableConnectivity();
  return ok;
}

/// Settings › Connectivity & privacy.
class ConnectivityScreen extends StatelessWidget {
  const ConnectivityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final UpdateController updates = AppScope.of(context).updates;
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: updates,
      builder: (BuildContext context, _) {
        final UpdateStatus s = updates.status;
        return VelvetPage(
          title: 'Connectivity',
          subtitle: 'Privacy by design. Connectivity by choice.',
          showBack: true,
          children: <Widget>[
            Center(child: ConnectivityPill(online: s.online)),
            const SizedBox(height: 12),
            SwitchListTile(
              value: s.online,
              title: Text('Internet access', style: style.text.bodyStrong),
              subtitle: Text(
                s.online
                    ? 'On for updates only. Turns itself off when the update step finishes, and whenever Velvet restarts.'
                    : 'Off. Velvet makes no network connections.',
                style: style.text.caption,
              ),
              onChanged: (bool on) {
                if (on) {
                  unawaited(requestConnectivity(context));
                } else {
                  unawaited(updates.goOffline());
                }
              },
            ),
            const SectionHeader('Software updates'),
            SettingsRow(
              icon: VelvetIcons.refresh,
              title: 'Software updates',
              description:
                  'Installed: Velvet ${s.installedVersionName.isEmpty ? AppScope.of(context).appInfo.versionName : s.installedVersionName}',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const UpdatesScreen()),
              ),
            ),
            const SectionHeader('What this means'),
            const NoticePanel(
              title: 'Off by default, every time',
              body:
                  'Velvet starts offline, including after an update. All features work without internet. '
                  'There are no accounts, analytics, advertising, tracking or cloud storage, and nothing runs in the background.',
            ),
            const SizedBox(height: 10),
            const NoticePanel(
              title: "About Android's internet permission",
              body:
                  'Android lists an internet permission for Velvet because the optional updater needs it. '
                  "Android doesn't let an app switch that permission off with an ordinary setting, so Velvet "
                  'blocks every connection itself whenever internet access is off. The permission is still '
                  "listed in Android's app info.",
            ),
            const SizedBox(height: 10),
            const NoticePanel(
              title: 'What GitHub can see',
              tone: NoticeTone.warning,
              body:
                  'When you check for or download an update, GitHub receives ordinary connection information, '
                  "such as your IP address, as with any website visit. This isn't anonymous. "
                  'Velvet never sends profiles, DID-related information, preferences, learning, session history, '
                  'safety settings, devices, Bluetooth addresses, usage statistics or any identifier.',
            ),
          ],
        );
      },
    );
  }
}

/// Offline / online status in text and colour.
class ConnectivityPill extends StatelessWidget {
  const ConnectivityPill({super.key, required this.online});
  final bool online;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: StatusPill(
      text: online ? 'Online for updates' : 'Offline',
      colour: online ? VelvetColors.warning : VelvetColors.ok,
      icon: VelvetIcons.globe,
    ),
  );
}
