import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/aftercare/aftercare_messages.dart';
import 'package:velvet/core/json_read.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';

void main() {
  group('Wire enums', () {
    test('convert to native SCREAMING_CASE', () {
      expect(enumToWire(IntensityStyle.slowBuild), 'SLOW_BUILD');
      expect(enumToWire(SessionPhase.stopUnconfirmed), 'STOP_UNCONFIRMED');
      expect(
        enumFromWire('PHONE_BATTERY_LOW', StopReason.values, 'r'),
        StopReason.phoneBatteryLow,
      );
      expect(
        enumFromWire('WELLBEING_STOP', StopReason.values, 'r'),
        StopReason.wellbeingStop,
      );
      expect(
        () => enumFromWire('NOPE', StopReason.values, 'r'),
        throwsFormatException,
      );
    });
  });

  group('PatternSpec', () {
    test('round-trips through the wire format', () {
      const PatternSpec spec = PatternSpec(
        style: IntensityStyle.high,
        waveform: Waveform.intense,
        flow: PatternFlow.falling,
        mode: SessionMode.sadistic,
        targetLevel: 0.42,
        variationSeed: 99,
      );
      expect(PatternSpec.fromWire(spec.toWire()), spec);
    });

    test('copyWith clamps target level', () {
      const PatternSpec spec = PatternSpec(
        style: IntensityStyle.high,
        waveform: Waveform.intense,
        flow: PatternFlow.falling,
        mode: SessionMode.sadistic,
        targetLevel: 0.95,
        variationSeed: 1,
      );
      expect(spec.copyWith(targetLevel: 1.4).targetLevel, 1.0);
      expect(spec.copyWith(targetLevel: -1).targetLevel, 0.0);
    });

    test('rejects out-of-range target level', () {
      expect(
        () => PatternSpec.fromWire(<String, Object?>{
          'style': 'HIGH',
          'waveform': 'STEADY',
          'flow': 'WAVE',
          'mode': 'ADAPTIVE',
          'targetLevel': 2.0,
          'variationSeed': 1,
        }),
        throwsFormatException,
      );
    });
  });

  group('CoreState parsing', () {
    Map<String, Object?> wire({
      Object? phase = 'ACTIVE',
      Object? percent = 30,
    }) => <String, Object?>{
      'session': <String, Object?>{
        'phase': phase,
        'sessionId': 'abc',
        'sessionName': 'Slow Burn #1',
        'startedAtWallMs': 1000,
        'elapsedMs': 5000,
        'effectiveLimitMs': 60000,
        'spec': null,
        'currentPercent': percent,
        'capPercent': 60,
        'stopReason': null,
        'stopConfirmation': null,
        'breakReminderCount': 0,
      },
      'device': <String, Object?>{
        'linkState': 'READY',
        'address': 'AA',
        'advertisedName': 'LVS-S',
        'modelCode': 'S',
        'modelName': 'Lovense Lush',
        'batteryPercent': 90,
        'error': null,
        'capabilities': <String, Object?>{
          'maxIntensityStep': 20,
          'reportsBattery': true,
          'acknowledgesCommands': true,
          'verifiedDeviceSideTimeout': false,
          'safetyValidated': false,
        },
      },
      'phoneBattery': 77,
    };

    test('parses a valid snapshot', () {
      final CoreState s = CoreState.fromWire(wire());
      expect(s.session.isActive, isTrue);
      expect(s.device.isReady, isTrue);
      expect(s.phoneBatteryPercent, 77);
      expect(s.session.elapsed, const Duration(seconds: 5));
    });

    test('rejects unknown phases and out-of-range values', () {
      expect(
        () => CoreState.fromWire(wire(phase: 'RUNNING')),
        throwsFormatException,
      );
      expect(
        () => CoreState.fromWire(wire(percent: 140)),
        throwsFormatException,
      );
      expect(
        () => CoreState.fromWire(wire(percent: '30')),
        throwsFormatException,
      );
    });
  });

  group('Aftercare copy', () {
    test('battery cutoff uses the exact wording', () {
      final AftercareMessage m = AftercareMessages.forEnding(
        StopReason.phoneBatteryLow,
        StopConfirmation.acknowledged,
      );
      expect(m.title, 'Time for a little break 🖤');
      expect(
        m.body,
        contains(
          'Your session has ended because your phone battery is running low.',
        ),
      );
      expect(
        m.body,
        contains(
          'charge your phone, drink some water, have a snack and take care of yourself.',
        ),
      );
      expect(m.deviceWarning, isNull);
    });

    test('time limit uses the exact wording', () {
      final AftercareMessage m = AftercareMessages.forEnding(
        StopReason.timeLimit,
        StopConfirmation.acknowledged,
      );
      expect(m.title, 'Time to look after yourself 🖤');
      expect(m.body, contains("You've reached your session time limit."));
      expect(m.body, contains("There's no rush."));
    });

    test('unconfirmed stops always ask to switch off manually', () {
      for (final StopReason r in StopReason.values) {
        final AftercareMessage m = AftercareMessages.forEnding(
          r,
          StopConfirmation.unconfirmed,
        );
        expect(
          m.deviceWarning,
          contains('switch it off manually'),
          reason: r.name,
        );
      }
    });

    test('connection loss always warns even if acknowledged earlier', () {
      expect(
        AftercareMessages.forEnding(
          StopReason.connectionLost,
          StopConfirmation.acknowledged,
        ).deviceWarning,
        isNotNull,
      );
    });

    test('check-in prompts are the neutral examples and rotate', () {
      expect(
        CheckInMessages.forCount(1),
        'Are you feeling comfortable and present?',
      );
      expect(CheckInMessages.forCount(6), CheckInMessages.forCount(1));
      for (final String p in CheckInMessages.prompts) {
        expect(p.toLowerCase(), isNot(contains('dissociat')));
      }
    });
  });
}
