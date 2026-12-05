import 'package:flutter/foundation.dart';

import '../engine/core_state.dart';

/// Plain, neutral copy shown when a session ends. Independent of profiles
/// and persona. Never shaming, never encouraging another session.
@immutable
class AftercareMessage {
  const AftercareMessage({
    required this.title,
    required this.body,
    this.deviceWarning,
  });

  final String title;
  final String body;

  /// Shown prominently when Velvet could not confirm the device stopped.
  final String? deviceWarning;
}

abstract final class AftercareMessages {
  static const String deviceUnconfirmed =
      "Velvet couldn't confirm that your device has stopped. "
      'Please switch it off manually.';

  static const String deviceSentNotAcknowledged =
      'The stop command was sent, but your device did not confirm it. '
      'Please check that it has stopped, and switch it off if needed.';

  static AftercareMessage forEnding(
    StopReason reason,
    StopConfirmation confirmation,
  ) {
    final String? warning = switch (confirmation) {
      StopConfirmation.acknowledged => null,
      StopConfirmation.commandSent => deviceSentNotAcknowledged,
      StopConfirmation.unconfirmed => deviceUnconfirmed,
    };
    return switch (reason) {
      StopReason.phoneBatteryLow => AftercareMessage(
        title: 'Time for a little break 🖤',
        body:
            'Your session has ended because your phone battery is running low.\n\n'
            'Now is a good time to charge your phone, drink some water, '
            'have a snack and take care of yourself.',
        deviceWarning: warning,
      ),
      StopReason.timeLimit => AftercareMessage(
        title: 'Time to look after yourself 🖤',
        body:
            "You've reached your session time limit.\n\n"
            'Take some time to relax, drink some water, have a snack and '
            "check in with how you're feeling. There's no rush.",
        deviceWarning: warning,
      ),
      StopReason.dailyLimit => AftercareMessage(
        title: 'Time to look after yourself 🖤',
        body:
            "You've reached the daily limit you set for yourself.\n\n"
            "Take some time to relax, drink some water and check in with how you're feeling. "
            "There's no rush.",
        deviceWarning: warning,
      ),
      StopReason.wellbeingStop => AftercareMessage(
        title: "You're safe to rest 🖤",
        body:
            'Your session has ended. Take all the time you need.\n\n'
            'It can help to sit somewhere comfortable, notice your surroundings, '
            'sip some water and breathe slowly. If you feel unwell, '
            'reach out to someone you trust.',
        deviceWarning: warning,
      ),
      StopReason.connectionLost => AftercareMessage(
        title: 'The session has ended.',
        body:
            'The connection to your device was lost, so your session has ended. '
            'Velvet will not restart it.',
        deviceWarning: warning ?? deviceUnconfirmed,
      ),
      StopReason.appTerminated => const AftercareMessage(
        title: 'The session has ended.',
        body:
            'Velvet was closed by Android while a session was running. '
            'The session has ended and will not restart.',
        deviceWarning: deviceUnconfirmed,
      ),
      StopReason.profileChange => AftercareMessage(
        title: 'The session has ended.',
        body:
            'The session stopped because the profile was changed. '
            'Nothing will start until someone chooses to begin a new session.',
        deviceWarning: warning,
      ),
      _ => AftercareMessage(
        title: 'The session has ended.',
        body: 'Take a moment for yourself. There is no rush.',
        deviceWarning: warning,
      ),
    };
  }

  /// One-line explanation of why a session ended, for the archive.
  static String reasonLabel(StopReason reason) => switch (reason) {
    StopReason.emergencyStop => 'Stopped with Pineapples',
    StopReason.notificationStop => 'Stopped from notification',
    StopReason.profileChange => 'Profile changed',
    StopReason.wellbeingStop => 'Stopped at a check-in',
    StopReason.timeLimit => 'Session time limit reached',
    StopReason.dailyLimit => 'Daily limit reached',
    StopReason.phoneBatteryLow => 'Phone battery low',
    StopReason.connectionLost => 'Connection lost',
    StopReason.deviceError => 'Device stopped responding to commands',
    StopReason.serviceUnavailable => 'Stopped by Android',
    StopReason.appTerminated => 'Velvet was closed',
    StopReason.dataWipe => 'Data wiped',
    StopReason.uninstall => 'Uninstall',
  };

  static String confirmationLabel(StopConfirmation c) => switch (c) {
    StopConfirmation.acknowledged => 'Device acknowledged stop',
    StopConfirmation.commandSent => 'Stop sent, not acknowledged',
    StopConfirmation.unconfirmed => 'Device stop not confirmed',
  };
}

/// Neutral prompts for optional check-ins. Not treatment, not diagnosis.
abstract final class CheckInMessages {
  static const List<String> prompts = <String>[
    'Are you feeling comfortable and present?',
    'Would you like to take a break?',
    'Take a moment to check in with yourself.',
    'Remember that you can stop at any time.',
    'Have some water and give yourself time to rest.',
  ];

  static String forCount(int count) =>
      prompts[(count - 1).clamp(0, 1 << 20) % prompts.length];
}
