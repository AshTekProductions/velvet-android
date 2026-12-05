import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../app/app_settings.dart';
import '../../safety/safety_limits.dart';
import '../components/panels.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';

/// Global safety limits (apply to every profile).
class SafetyLimitsScreen extends StatelessWidget {
  const SafetyLimitsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: services.settings,
      builder: (BuildContext context, _) {
        final SafetyLimits l = services.settings.safety;
        void set(SafetyLimits next) => services.settings.updateSafety(next);
        return VelvetPage(
          title: 'Safety limits',
          subtitle: 'These apply to every profile.',
          showBack: true,
          children: <Widget>[
            const NoticePanel(
              title: 'Always on',
              body:
                  'Sessions end after ${SafetyPolicy.absoluteMaxSessionMinutes} minutes at most, and end (and cannot start) '
                  'at ${SafetyPolicy.lowBatteryPercent}% phone battery or below. Pineapples always stops immediately. '
                  'Nothing restarts on its own. These cannot be turned off.',
              tone: NoticeTone.safety,
            ),
            const SectionHeader('Session length'),
            Text(
              'Up to ${l.sessionLimitMinutes} minutes',
              style: style.text.bodyStrong,
            ),
            Slider(
              value: l.sessionLimitMinutes.toDouble(),
              min: 5,
              max: SafetyPolicy.absoluteMaxSessionMinutes.toDouble(),
              divisions: 11,
              label: '${l.sessionLimitMinutes} min',
              semanticFormatterCallback: (double v) => '${v.round()} minutes',
              onChanged: (double v) =>
                  set(l.copyWith(sessionLimitMinutes: v.round())),
            ),
            Text(
              'Shortening applies immediately, even mid-session. Lengthening applies from the next session.',
              style: style.text.caption,
            ),
            const SectionHeader('Intensity limit'),
            Text(
              'Never above ${l.intensityCapPercent}%',
              style: style.text.bodyStrong,
            ),
            Slider(
              value: l.intensityCapPercent.toDouble(),
              min: 10,
              max: 100,
              divisions: 18,
              label: '${l.intensityCapPercent}%',
              semanticFormatterCallback: (double v) => '${v.round()} percent',
              onChanged: (double v) =>
                  set(l.copyWith(intensityCapPercent: v.round())),
            ),
            const SectionHeader('Daily limit'),
            SwitchListTile(
              value: l.dailyLimitMinutes != null,
              title: Text('Limit total time per day', style: style.text.body),
              subtitle: Text(
                'Counts every profile together.',
                style: style.text.caption,
              ),
              onChanged: (bool on) =>
                  set(l.copyWith(dailyLimitMinutes: () => on ? 60 : null)),
            ),
            if (l.dailyLimitMinutes != null) ...<Widget>[
              Text(
                '${l.dailyLimitMinutes} minutes per day',
                style: style.text.bodyStrong,
              ),
              Slider(
                value: l.dailyLimitMinutes!.toDouble(),
                min: 15,
                max: 240,
                divisions: 15,
                label: '${l.dailyLimitMinutes} min',
                onChanged: (double v) =>
                    set(l.copyWith(dailyLimitMinutes: () => v.round())),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Profiles can set stricter limits of their own in Settings › Profiles. '
              'They can never exceed these.',
              style: style.text.caption,
            ),
          ],
        );
      },
    );
  }
}

/// Optional check-ins and aftercare behaviour.
class WellbeingScreen extends StatelessWidget {
  const WellbeingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: services.settings,
      builder: (BuildContext context, _) {
        final WellbeingSettings w = services.settings.wellbeing;
        void set(WellbeingSettings next) =>
            services.settings.updateWellbeing(next);
        return VelvetPage(
          title: 'Check-ins',
          subtitle: 'Optional, gentle and private.',
          showBack: true,
          children: <Widget>[
            SwitchListTile(
              value: w.checkInsEnabled,
              title: Text('Wellbeing check-ins', style: style.text.body),
              subtitle: Text(
                'A short, neutral question during sessions, such as "Are you feeling comfortable and present?" '
                'You can dismiss it or stop.',
                style: style.text.caption,
              ),
              onChanged: (bool v) => set(w.copyWith(checkInsEnabled: v)),
            ),
            if (w.checkInsEnabled) ...<Widget>[
              Text(
                'Every ${w.checkInIntervalMinutes} minutes',
                style: style.text.bodyStrong,
              ),
              Slider(
                value: w.checkInIntervalMinutes.toDouble(),
                min: WellbeingSettings.minIntervalMinutes.toDouble(),
                max: WellbeingSettings.maxIntervalMinutes.toDouble(),
                divisions: 11,
                label: '${w.checkInIntervalMinutes} min',
                onChanged: (double v) =>
                    set(w.copyWith(checkInIntervalMinutes: v.round())),
              ),
            ],
            SwitchListTile(
              value: w.restReminders,
              title: Text(
                'Suggest a rest after several sessions',
                style: style.text.body,
              ),
              onChanged: (bool v) => set(w.copyWith(restReminders: v)),
            ),
            SwitchListTile(
              value: w.offerFeedbackAfterSessions,
              title: Text(
                'Offer to rate sessions afterwards',
                style: style.text.body,
              ),
              subtitle: Text('Always optional.', style: style.text.caption),
              onChanged: (bool v) =>
                  set(w.copyWith(offerFeedbackAfterSessions: v)),
            ),
            const SizedBox(height: 12),
            const NoticePanel(
              title: 'About check-ins',
              body:
                  'Check-ins are reminders, not treatment. Velvet never tries to detect how you are feeling '
                  'or who is using the phone, and it never treats silence as agreement to continue.',
            ),
          ],
        );
      },
    );
  }
}
