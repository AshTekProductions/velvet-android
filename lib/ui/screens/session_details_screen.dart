import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../aftercare/aftercare_messages.dart';
import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../core/formatting.dart';
import '../../profiles/profile.dart';
import '../../storage/session_repository.dart';
import '../components/activity_graph.dart';
import '../components/ornaments.dart';
import '../components/panels.dart';
import '../components/star_rating.dart';
import '../components/velvet_button.dart';
import '../components/velvet_dialogs.dart';
import '../components/velvet_icon.dart';
import '../components/velvet_page.dart';
import '../layout/responsive.dart';
import '../theme/velvet_theme.dart';
import 'feedback_screen.dart';
import 'session_launcher.dart';

class SessionDetailsScreen extends StatelessWidget {
  const SessionDetailsScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    return ListenableBuilder(
      listenable: services.sessions,
      builder: (BuildContext context, _) {
        final SessionEntry? e = services.sessionRepository.byId(sessionId);
        if (e == null) {
          return const VelvetPage(
            title: 'Session',
            showBack: true,
            children: <Widget>[
              NoticePanel(title: 'Not found', body: 'This entry was deleted.'),
            ],
          );
        }
        final String? owner = services.profiles.profiles
            .where((Profile p) => p.id == e.profileId)
            .firstOrNull
            ?.name;
        final String feedback = e.liked == null
            ? (e.rating == null ? 'None given' : 'Rated')
            : (e.liked! ? 'Liked' : 'Disliked');
        return VelvetPage(
          title: e.name,
          subtitle: formatDateTime(e.startedAt),
          showBack: true,
          children: <Widget>[
            ResponsiveColumns(
              first: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const SizedBox(height: 8),
                  Center(child: StarRating(value: e.rating, size: 24)),
                  const SizedBox(height: 14),
                  if (e.channels.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        'Strongest motor at each moment',
                        style: VelvetStyle.of(context).text.caption,
                      ),
                    ),
                  ActivityGraph(samples: e.samples, interval: e.sampleInterval),
                  for (final ChannelTrace c in e.channels)
                    _ChannelGraph(trace: c, interval: e.sampleInterval),
                ],
              ),
              second: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const SectionHeader('Session Info'),
                  _Row(
                    VelvetIcons.hourglass,
                    'Duration',
                    '${formatClock(e.duration)}${e.durationApproximate ? ' (approx.)' : ''}',
                  ),
                  _Row(
                    VelvetIcons.pulse,
                    'Peak intensity',
                    '${e.peakPercent}%',
                  ),
                  _Row(
                    VelvetIcons.sliders,
                    'Average intensity',
                    '${e.averagePercent}%',
                  ),
                  _Row(VelvetIcons.thumbUp, 'Your feedback', feedback),
                  _Row(
                    VelvetIcons.info,
                    'Ended',
                    AftercareMessages.reasonLabel(e.stopReason),
                  ),
                  _Row(
                    VelvetIcons.shield,
                    'Device stop',
                    AftercareMessages.confirmationLabel(e.stopConfirmation),
                  ),
                  if (owner != null)
                    _Row(VelvetIcons.profile, 'Profile', owner),
                  if (e.notes != null) ...<Widget>[
                    const SizedBox(height: 8),
                    VelvetPanel(
                      child: Text(
                        e.notes!,
                        style: VelvetStyle.of(context).text.body,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            const OrnateDivider(),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: VelvetButton(
                    label: 'Replay',
                    icon: VelvetIcons.play,
                    kind: VelvetButtonKind.primary,
                    onPressed: e.spec == null
                        ? null
                        : () =>
                              unawaited(beginSession(context, replay: e.spec)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: VelvetButton(
                    label: 'More like this',
                    icon: VelvetIcons.shuffle,
                    onPressed: e.spec == null
                        ? null
                        : () {
                            services.sessions.moreLikeArchived(e);
                            showVelvetMessage(context, 'Noted.');
                          },
                  ),
                ),
                const SizedBox(width: 8),
                VelvetIconButton(
                  icon: VelvetIcons.trash,
                  label: 'Delete entry',
                  bordered: true,
                  onPressed: () async {
                    final bool ok = await confirmAction(
                      context,
                      title: 'Delete this entry?',
                      message:
                          'This removes the session from your archive. Learning data from feedback stays '
                          'until you reset it.',
                      confirmLabel: 'Delete',
                      destructive: true,
                    );
                    if (!ok || !context.mounted) return;
                    services.sessionRepository.delete(e.id);
                    services.sessions.notifyArchiveChanged();
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: VelvetButton(
                    label: e.favourite ? 'Saved' : 'Save',
                    icon: VelvetIcons.heart,
                    onPressed: () {
                      services.sessionRepository.setFavourite(
                        e.id,
                        !e.favourite,
                      );
                      services.sessions.notifyArchiveChanged();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: VelvetButton(
                    label: 'Edit feedback',
                    icon: VelvetIcons.edit,
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => FeedbackScreen(entry: e),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// One motor's recorded output, for sessions on multi-motor devices.
class _ChannelGraph extends StatelessWidget {
  const _ChannelGraph({required this.trace, required this.interval});
  final ChannelTrace trace;
  final Duration interval;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            '${trace.label} · peak ${trace.peakPercent}% · '
            'average ${trace.averagePercent}%',
            style: style.text.caption,
          ),
          const SizedBox(height: 4),
          ActivityGraph(
            samples: trace.samples,
            interval: interval,
            showAxes: false,
            height: 56,
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.icon, this.label, this.value);
  final VelvetIcons icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final VelvetStyle style = VelvetStyle.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: <Widget>[
            VelvetIcon(icon, size: 20),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: style.text.serifBody)),
            Flexible(
              child: Text(
                value,
                style: style.text.serifBody,
                textAlign: TextAlign.right,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
