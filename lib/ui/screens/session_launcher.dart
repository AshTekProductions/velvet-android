import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/app_services.dart';
import '../../engine/core_state.dart';
import '../../engine/pattern_spec.dart';
import '../../engine/session_controller.dart';
import '../../safety/safety_limits.dart';
import '../../services/core_bridge.dart';
import '../components/velvet_dialogs.dart';
import 'pairing_screen.dart';

/// The single path for starting a session from the UI. Always an explicit
/// user action; the native core re-checks every safety rule.
Future<void> beginSession(
  BuildContext context, {
  PatternSpec? replay,
  bool followMusic = false,
}) async {
  final AppServices services = AppScope.read(context);
  final SessionController sessions = services.sessions;

  if (!sessions.device.isReady) {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const PairingScreen()));
    return;
  }
  final int? battery = sessions.state.phoneBatteryPercent;
  if (battery != null && SafetyPolicy.isPhoneBatteryTooLow(battery)) {
    showVelvetMessage(context, refusalText(StartRefusal.phoneBatteryLow));
    return;
  }
  // The native core refuses this too; checking here avoids a confusing round trip.
  if (services.updates.status.updateInProgress) {
    showVelvetMessage(context, refusalText(StartRefusal.updateInProgress));
    return;
  }
  if (sessions.confirmBeforeNextStart) {
    final bool ok = await confirmAction(
      context,
      title: 'Start a new session?',
      message:
          'The profile was changed. Start a session as ${services.profiles.active.name}?',
      confirmLabel: 'Start session',
    );
    if (!ok || !context.mounted) return;
  }
  if (sessions.shouldSuggestRest()) {
    final bool proceed = await confirmAction(
      context,
      title: 'A gentle pause? 🖤',
      message:
          "You've had a few sessions recently. It might be a good moment for some water and rest. "
          "It's entirely your choice.",
      confirmLabel: 'Continue to session',
      cancelLabel: 'Take a break',
    );
    if (!proceed || !context.mounted) return;
  }
  final StartOutcome outcome = await sessions.start(
    replay: replay,
    followMusic: followMusic,
  );
  if (!context.mounted) return;
  if (outcome is StartRefused) {
    showVelvetMessage(context, refusalText(outcome.reason));
  }
}

String refusalText(StartRefusal reason) => switch (reason) {
  StartRefusal.phoneBatteryLow =>
    'Your phone battery is at ${SafetyPolicy.lowBatteryPercent}% or below. Charge your phone to start a session.',
  StartRefusal.phoneBatteryUnknown => "Velvet couldn't read the phone battery level, so it won't start a session.",
  StartRefusal.dailyLimitReached =>
    "You've reached the daily limit you set. It resets at midnight.",
  StartRefusal.deviceNotReady => 'Connect a compatible device first.',
  StartRefusal.alreadyActive => 'A session is already running.',
  StartRefusal.stopInProgress =>
    'The previous session is still stopping. Try again in a moment.',
  StartRefusal.invalidLimits =>
    'Your safety limits need attention in Settings.',
  StartRefusal.updateInProgress => 'A software update is in progress. Finish or cancel it in Settings › Software updates first.',
  StartRefusal.noOutputEnabled => 'Every motor of this device is switched off in Preferences › Motors. Switch at least one on to start.',
  StartRefusal.musicNeedsSimulatedDevice => 'Follow music is locked for this device until its stop has been checked on the device itself. It works with the simulated device.',
};
