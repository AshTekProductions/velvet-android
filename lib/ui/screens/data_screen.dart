import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../app/velvet_app.dart';
import '../../engine/core_state.dart';
import '../components/panels.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';

class DataScreen extends StatelessWidget {
  const DataScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    return VelvetPage(
      title: 'Your data',
      showBack: true,
      children: <Widget>[
        SettingsRow(
          icon: VelvetIcons.archive,
          title: 'Clear Session History',
          description: 'Deletes every archive entry. Settings, profiles and learning stay.',
          destructive: true,
          onTap: () async {
            final bool ok = await confirmAction(
              context,
              title: 'Clear session history?',
              message:
                  'All archive entries will be deleted from this phone. Preferences, profiles, safety limits '
                  'and learning data are not affected.',
              confirmLabel: 'Clear history',
              destructive: true,
            );
            if (!ok || !context.mounted) return;
            services.sessionRepository.clearAll();
            services.sessions.notifyArchiveChanged();
            showVelvetMessage(context, 'Session history cleared.');
          },
        ),
        SettingsRow(
          icon: VelvetIcons.shuffle,
          title: 'Reset Learning Data',
          description: 'For every profile. Preferences and history stay.',
          destructive: true,
          onTap: () async {
            final bool ok = await confirmAction(
              context,
              title: 'Reset all learning data?',
              message: "Every profile's feedback history will be deleted. Explicit preferences are kept.",
              confirmLabel: 'Reset learning',
              destructive: true,
            );
            if (!ok || !context.mounted) return;
            services.profileRepository.resetAllLearning();
            services.profiles.reload();
            showVelvetMessage(context, 'Learning data reset.');
          },
        ),
        SettingsRow(
          icon: VelvetIcons.music,
          title: 'Remove Music Library',
          description: 'Resonance folders, tracks, playlists, favourites and play counts. Music files are not touched.',
          destructive: true,
          onTap: () async {
            final bool ok = await confirmAction(
              context,
              title: 'Remove the music library?',
              message:
                  'Velvet forgets every music folder and track, deletes playlists, favourites, play counts and '
                  'cached artwork, and gives up access to your music. The music files themselves stay where they are.',
              confirmLabel: 'Remove library',
              destructive: true,
            );
            if (!ok || !context.mounted) return;
            await services.resonance.removeLibrary();
            if (context.mounted) {
              showVelvetMessage(context, 'Music library removed.');
            }
          },
        ),
        SettingsRow(
          icon: VelvetIcons.trash,
          title: 'Wipe All Data',
          description: 'Everything on this phone. Returns to first-run setup.',
          destructive: true,
          onTap: () async {
            final bool ok = await confirmAction(
              context,
              title: 'Wipe all data?',
              message:
                  'This stops any session, disconnects your device and permanently deletes history, preferences, '
                  'profiles, learning, safety settings, device associations, your music library and encryption keys '
                  'on this phone. Your music files themselves are not touched.\n\n'
                  'Backup files you exported stay wherever you saved them. Android flash storage cannot guarantee '
                  'forensic erasure, but Velvet deletes its encryption keys so the old data cannot be read by Velvet.',
              confirmLabel: 'Wipe everything',
              destructive: true,
            );
            if (!ok || !context.mounted) return;
            await VelvetApp.of(context).wipeAndRestart();
          },
        ),
        SettingsRow(
          icon: VelvetIcons.close,
          title: 'Uninstall Velvet',
          description:
              "Stops everything, then opens Android's uninstall screen.",
          destructive: true,
          onTap: () async {
            final bool ok = await confirmAction(
              context,
              title: 'Uninstall Velvet?',
              message: 'Any session will stop and your device will be disconnected. Android will then ask you to confirm.',
              confirmLabel: 'Continue',
              destructive: true,
            );
            if (!ok || !context.mounted) return;
            final StopConfirmation? stop = await services.core
                .releaseForUninstall();
            if (!context.mounted) return;
            if (stop != null && stop != StopConfirmation.acknowledged) {
              final bool proceed = await confirmAction(
                context,
                title: 'Check your device',
                message: "Velvet couldn't confirm your device stopped. Please switch it off manually before uninstalling.",
                confirmLabel: 'It is off, continue',
              );
              if (!proceed) return;
            }
            await services.system.openUninstall();
          },
        ),
        const SizedBox(height: 14),
        const NoticePanel(
          title: 'Deleting a single entry',
          body:
              "Deleting one archive entry keeps any feedback you gave in your profile's learning data. "
              'Reset learning separately to remove it.',
        ),
      ],
    );
  }
}
