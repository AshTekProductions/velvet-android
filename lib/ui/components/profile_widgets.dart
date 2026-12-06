import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../profiles/profile.dart';
import '../../profiles/profile_controller.dart';
import '../theme/velvet_colors.dart';
import '../theme/velvet_theme.dart';
import 'pineapples_button.dart';
import 'velvet_dialogs.dart';
import 'velvet_icon.dart';

VelvetIcons emblemIcon(ProfileEmblem? e) => switch (e) {
  ProfileEmblem.moon => VelvetIcons.moon,
  ProfileEmblem.rose => VelvetIcons.rose,
  ProfileEmblem.star => VelvetIcons.star,
  ProfileEmblem.flame => VelvetIcons.flame,
  ProfileEmblem.key => VelvetIcons.key,
  ProfileEmblem.crown => VelvetIcons.crown,
  ProfileEmblem.raven => VelvetIcons.raven,
  ProfileEmblem.candle => VelvetIcons.candle,
  null => VelvetIcons.profile,
};

/// Profile emblem in its accent colour.
class ProfileBadge extends StatelessWidget {
  const ProfileBadge({super.key, required this.profile, this.size = 20});
  final Profile profile;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size + 14,
    height: size + 14,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: VelvetColors.profile(profile.colour)),
      color: const Color(0xCC12070B),
    ),
    child: VelvetIcon(
      emblemIcon(profile.emblem),
      size: size,
      color: VelvetColors.profile(profile.colour),
    ),
  );
}

/// Shows the active profile; tap to change it. Always labelled with the name.
class ProfileChip extends StatelessWidget {
  const ProfileChip({super.key});

  @override
  Widget build(BuildContext context) {
    final ProfileController profiles = AppScope.of(context).profiles;
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: profiles,
      builder: (BuildContext context, _) {
        final Profile p = profiles.active;
        return Semantics(
          button: true,
          label: 'Profile: ${p.name}. Change profile',
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(30),
            onTap: () => unawaited(showProfileSwitcher(context)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ProfileBadge(profile: p, size: 16),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      p.name,
                      overflow: TextOverflow.ellipsis,
                      style: style.text.serifBody.copyWith(fontSize: 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Lets the person pick a profile. Explains that a running session stops first.
Future<void> showProfileSwitcher(BuildContext context) async {
  final ProfileController profiles = AppScope.read(context).profiles;
  final bool sessionActive = AppScope.read(context).sessions.session.isActive;
  final int? chosen = await showModalBottomSheet<int>(
    context: context,
    backgroundColor: VelvetColors.panel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      side: BorderSide(color: VelvetColors.border),
    ),
    builder: (BuildContext context) {
      final VelvetStyle style = VelvetStyle.of(context);
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
          children: <Widget>[
            // The sheet covers the session screen's Pineapples, so it carries its own.
            if (sessionActive) ...<Widget>[
              PineapplesButton(
                onStop: () {
                  AppScope.read(context).sessions.emergencyStop();
                  Navigator.of(context).pop();
                },
                compact: true,
              ),
              const SizedBox(height: 12),
            ],
            Text(
              'Choose profile',
              style: style.text.heading,
              textAlign: TextAlign.center,
            ),
            if (sessionActive) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                'Changing profile stops the current session first. Nothing restarts on its own.',
                style: style.text.body,
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 12),
            for (final Profile p in profiles.profiles)
              ListTile(
                minTileHeight: 56,
                leading: ProfileBadge(profile: p),
                title: Text(p.name, style: style.text.bodyStrong),
                trailing: p.id == profiles.active.id
                    ? const VelvetIcon(
                        VelvetIcons.check,
                        semanticLabel: 'Selected',
                      )
                    : null,
                onTap: () => Navigator.of(context).pop(p.id),
              ),
          ],
        ),
      );
    },
  );
  if (chosen == null || !context.mounted) return;
  final ProfileSwitchResult result = await profiles.select(chosen);
  if (!context.mounted) return;
  if (result == ProfileSwitchResult.switchedAfterStoppingSession) {
    showVelvetMessage(
      context,
      'The session was stopped and the profile changed.',
    );
  } else if (result == ProfileSwitchResult.switched) {
    showVelvetMessage(context, 'Now using ${profiles.active.name}.');
  }
}
