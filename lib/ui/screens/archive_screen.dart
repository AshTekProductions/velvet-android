import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../core/formatting.dart';
import '../../profiles/profile.dart';
import '../../storage/session_repository.dart';
import '../components/activity_graph.dart';
import '../components/choice_tile.dart';
import '../components/panels.dart';
import '../components/star_rating.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';
import 'session_details_screen.dart';
import 'session_launcher.dart';

/// Private session archive with filters.
class ArchiveScreen extends StatefulWidget {
  const ArchiveScreen({super.key});

  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends State<ArchiveScreen> {
  ArchiveFilter _filter = ArchiveFilter.all;
  bool _thisProfileOnly = false;

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        services.sessions,
        services.profiles,
      ]),
      builder: (BuildContext context, _) {
        final List<SessionEntry> entries = services.sessionRepository.list(
          filter: _filter,
          profileId: _thisProfileOnly ? services.profiles.active.id : null,
        );
        return VelvetPage(
          title: 'The Archive',
          children: <Widget>[
            const SizedBox(height: 12),
            ChoiceRow(
              children: <Widget>[
                for (final (ArchiveFilter f, String label)
                    in const <(ArchiveFilter, String)>[
                      (ArchiveFilter.all, 'All'),
                      (ArchiveFilter.liked, 'Liked'),
                      (ArchiveFilter.disliked, 'Disliked'),
                      (ArchiveFilter.favourites, 'Saved'),
                    ])
                  ChoiceTile(
                    label: label,
                    selected: _filter == f,
                    onTap: () => setState(() => _filter = f),
                  ),
              ],
            ),
            if (services.profiles.hasMultiple)
              SwitchListTile(
                value: _thisProfileOnly,
                onChanged: (bool v) => setState(() => _thisProfileOnly = v),
                title: Text(
                  'Only ${services.profiles.active.name}',
                  style: VelvetStyle.of(context).text.body,
                ),
              ),
            const SizedBox(height: 12),
            if (entries.isEmpty)
              const NoticePanel(
                title: 'Nothing here yet',
                body: 'Finished sessions appear here. They never leave this phone unless you export a backup.',
              ),
            for (final SessionEntry e in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _ArchiveCard(
                  entry: e,
                  profiles: services.profiles.profiles,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ArchiveCard extends StatelessWidget {
  const _ArchiveCard({required this.entry, required this.profiles});
  final SessionEntry entry;
  final List<Profile> profiles;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    final AppServices services = AppScope.read(context);
    final String? owner = profiles
        .where((Profile p) => p.id == entry.profileId)
        .firstOrNull
        ?.name;
    return VelvetPanel(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      child: Column(
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SessionDetailsScreen(sessionId: entry.id),
              ),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        entry.name,
                        style: style.text.serifBody.copyWith(fontSize: 19),
                      ),
                      Text(
                        '${formatDateTime(entry.startedAt)} · ${formatDurationShort(entry.duration)}'
                        '${owner != null && profiles.length > 1 ? ' · $owner' : ''}',
                        style: style.text.caption,
                      ),
                      const SizedBox(height: 4),
                      StarRating(value: entry.rating, size: 16),
                    ],
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: ActivityGraph(
                    samples: entry.samples,
                    interval: entry.sampleInterval,
                    showAxes: false,
                    height: 44,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More options',
                  icon: const VelvetIcon(
                    VelvetIcons.more,
                    semanticLabel: 'More options',
                  ),
                  onSelected: (String v) async {
                    if (v == 'fav') {
                      services.sessionRepository.setFavourite(
                        entry.id,
                        !entry.favourite,
                      );
                      services.sessions.notifyArchiveChanged();
                    } else if (v == 'delete') {
                      final bool ok = await confirmAction(
                        context,
                        title: 'Delete this entry?',
                        message:
                            'This removes the session from your archive. Feedback you gave stays in '
                            "your profile's learning data; reset learning separately if you wish.",
                        confirmLabel: 'Delete',
                        destructive: true,
                      );
                      if (ok) {
                        services.sessionRepository.delete(entry.id);
                        services.sessions.notifyArchiveChanged();
                      }
                    }
                  },
                  itemBuilder: (_) => <PopupMenuEntry<String>>[
                    PopupMenuItem<String>(
                      value: 'fav',
                      child: Text(entry.favourite ? 'Unsave' : 'Save'),
                    ),
                    const PopupMenuItem<String>(
                      value: 'delete',
                      child: Text('Delete'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: VelvetButton(
                  label: 'Replay',
                  icon: VelvetIcons.play,
                  onPressed: entry.spec == null
                      ? null
                      : () => unawaited(
                          beginSession(context, replay: entry.spec),
                        ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: VelvetButton(
                  label: 'More like this',
                  icon: VelvetIcons.shuffle,
                  onPressed: entry.spec == null
                      ? null
                      : () {
                          services.sessions.moreLikeArchived(entry);
                          showVelvetMessage(
                            context,
                            'Noted for ${services.profiles.active.name}.',
                          );
                        },
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ],
      ),
    );
  }
}
