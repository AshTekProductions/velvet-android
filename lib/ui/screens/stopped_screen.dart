import 'package:material_ui/material_ui.dart';

import '../../aftercare/aftercare_messages.dart';
import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../engine/core_state.dart';
import '../../engine/session_controller.dart';
import '../../storage/session_repository.dart';
import '../components/panels.dart';
import '../components/pineapples_button.dart';
import '../components/velvet_button.dart';
import '../components/velvet_page.dart';
import '../theme/velvet_theme.dart';
import 'feedback_screen.dart';

/// Calm, neutral end-of-session view with aftercare and an honest account
/// of whether the device confirmed it stopped. Feedback is optional.
class StoppedScreen extends StatelessWidget {
  const StoppedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppServices services = AppScope.of(context);
    final SessionController sessions = services.sessions;
    final VelvetStyle style = VelvetStyle.of(context);
    return ListenableBuilder(
      listenable: sessions,
      builder: (BuildContext context, _) {
        final SessionSnapshot s = sessions.session;
        final SessionEntry? entry = sessions.lastEnded;
        final StopReason reason =
            (s.isEnded ? s.stopReason : null) ??
            entry?.stopReason ??
            StopReason.emergencyStop;
        final StopConfirmation confirmation =
            (s.isEnded ? s.stopConfirmation : null) ??
            entry?.stopConfirmation ??
            StopConfirmation.unconfirmed;
        final AftercareMessage message = AftercareMessages.forEnding(
          reason,
          confirmation,
        );
        final bool canRate =
            services.settings.wellbeing.offerFeedbackAfterSessions &&
            entry != null;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (bool didPop, Object? _) {
            if (!didPop) sessions.acknowledgeEnded();
          },
          child: VelvetPage(
            title: 'Stopped.',
            subtitle: 'The session has ended.',
            roses: true,
            children: <Widget>[
              const SizedBox(height: 24),
              if (message.deviceWarning != null) ...<Widget>[
                NoticePanel(
                  title: 'Check your device',
                  body: message.deviceWarning!,
                  tone: NoticeTone.warning,
                ),
                const SizedBox(height: 12),
              ],
              // While a device is still connected, one press tells every motor
              // to stop again. Always available here, most of all when the
              // stop could not be confirmed.
              if (sessions.device.isReady) ...<Widget>[
                PineapplesButton(onStop: sessions.emergencyStop, compact: true),
                const SizedBox(height: 6),
                Text(
                  standaloneStopText(
                    s.standaloneStop,
                    sessions.device.simulated,
                  ),
                  style: style.text.caption,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
              ],
              NoticePanel(
                title: message.title,
                body: message.body,
                tone: NoticeTone.safety,
              ),
              const SizedBox(height: 10),
              Text(
                '${AftercareMessages.reasonLabel(reason)} · ${AftercareMessages.confirmationLabel(confirmation)}'
                '${sessions.device.simulated ? ' (simulated device: nothing physical)' : ''}',
                style: style.text.caption,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              if (canRate) ...<Widget>[
                VelvetButton(
                  label: 'Rate that session?',
                  kind: VelvetButtonKind.primary,
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => FeedbackScreen(entry: entry),
                      ),
                    );
                    sessions.acknowledgeEnded();
                  },
                ),
                const SizedBox(height: 8),
              ],
              VelvetButton(
                label: canRate ? 'Skip' : 'Done',
                kind: canRate
                    ? VelvetButtonKind.quiet
                    : VelvetButtonKind.primary,
                onPressed: sessions.acknowledgeEnded,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// What the last press of Pineapples on this screen achieved, in plain words.
String standaloneStopText(StandaloneStop? stop, bool simulated) {
  final String prefix = simulated ? 'Simulated device: ' : '';
  return prefix +
      switch (stop) {
        null => 'Press to tell every motor to stop again.',
        StandaloneStop.pending => 'Sending the stop to every motor…',
        StandaloneStop.acknowledged =>
          'Every motor answered the stop. Velvet still cannot see the '
              'device: check it has stopped.',
        StandaloneStop.commandSent =>
          'The stop was sent to every motor, but the device did not answer. '
              'Check it has stopped; switch it off by hand if not.',
        StandaloneStop.unconfirmed =>
          'The stop could not be sent. Switch the device off by hand.',
      };
}
