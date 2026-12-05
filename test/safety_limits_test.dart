import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/safety/safety_limits.dart';

void main() {
  const SafetyLimits global = SafetyLimits(
    sessionLimitMinutes: 40,
    intensityCapPercent: 70,
    dailyLimitMinutes: 120,
  );

  group('SafetyLimits validation', () {
    test('cannot exceed 60 minutes', () {
      expect(global.copyWith(sessionLimitMinutes: 60).isValid, isTrue);
      expect(global.copyWith(sessionLimitMinutes: 61).isValid, isFalse);
      expect(global.copyWith(sessionLimitMinutes: 0).isValid, isFalse);
    });

    test('rejects invalid caps and daily limits', () {
      expect(global.copyWith(intensityCapPercent: 101).isValid, isFalse);
      expect(global.copyWith(intensityCapPercent: 4).isValid, isFalse);
      expect(global.copyWith(dailyLimitMinutes: () => 1).isValid, isFalse);
    });

    test('fromJson rejects out-of-range values', () {
      expect(
        () => SafetyLimits.fromJson(<String, Object?>{
          'sessionLimitMinutes': 90,
          'intensityCapPercent': 50,
          'dailyLimitMinutes': null,
        }),
        throwsFormatException,
      );
    });

    test('battery cutoff is at 15% inclusive', () {
      expect(SafetyPolicy.isPhoneBatteryTooLow(15), isTrue);
      expect(SafetyPolicy.isPhoneBatteryTooLow(16), isFalse);
    });
  });

  group('Profile boundaries', () {
    test('only ever tighten global limits', () {
      final SafetyLimits looser = global.restrictedBy(
        const ProfileBoundaries(
          sessionLimitMinutes: 60,
          intensityCapPercent: 100,
          dailyLimitMinutes: 600,
        ),
      );
      expect(looser, global);

      final SafetyLimits stricter = global.restrictedBy(
        const ProfileBoundaries(
          sessionLimitMinutes: 15,
          intensityCapPercent: 40,
          dailyLimitMinutes: 30,
        ),
      );
      expect(stricter.sessionLimitMinutes, 15);
      expect(stricter.intensityCapPercent, 40);
      expect(stricter.dailyLimitMinutes, 30);
    });

    test('profile daily limit applies even when the global one is off', () {
      const SafetyLimits noDaily = SafetyLimits(
        sessionLimitMinutes: 30,
        intensityCapPercent: 60,
        dailyLimitMinutes: null,
      );
      expect(
        noDaily
            .restrictedBy(const ProfileBoundaries(dailyLimitMinutes: 45))
            .dailyLimitMinutes,
        45,
      );
    });

    test('boundaries above 60 minutes are invalid', () {
      expect(const ProfileBoundaries(sessionLimitMinutes: 61).isValid, isFalse);
    });
  });

  group('Importing limits', () {
    test('never loosens any field', () {
      const SafetyLimits imported = SafetyLimits(
        sessionLimitMinutes: 60,
        intensityCapPercent: 100,
        dailyLimitMinutes: null,
      );
      expect(global.mergeImported(imported), global);
    });

    test('adopts stricter imported values', () {
      const SafetyLimits imported = SafetyLimits(
        sessionLimitMinutes: 20,
        intensityCapPercent: 50,
        dailyLimitMinutes: 60,
      );
      expect(global.mergeImported(imported), imported);
    });
  });

  group('Session limit request', () {
    test('counts cumulative use across profiles', () {
      final SessionLimitsRequest r = SessionLimitsRequest.build(
        effective: global,
        usedToday: const Duration(minutes: 100),
        checkInInterval: null,
      );
      expect(r.dailyRemaining, const Duration(minutes: 20));
      expect(r.sessionLimit, const Duration(minutes: 40));
      expect(r.intensityCap, 0.7);
    });

    test('remaining allowance never goes negative', () {
      final SessionLimitsRequest r = SessionLimitsRequest.build(
        effective: global,
        usedToday: const Duration(minutes: 500),
        checkInInterval: null,
      );
      expect(r.dailyRemaining, Duration.zero);
    });

    test('wire format matches native keys', () {
      final Map<String, Object?> wire = SessionLimitsRequest.build(
        effective: global,
        usedToday: Duration.zero,
        checkInInterval: const Duration(minutes: 15),
      ).toWire();
      expect(wire['sessionLimitMs'], 40 * 60000);
      expect(wire['breakReminderIntervalMs'], 15 * 60000);
      expect(wire['dailyRemainingMs'], 120 * 60000);
    });
  });
}
