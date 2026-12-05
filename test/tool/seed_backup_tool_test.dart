// Developer tool, not a regular test: writes the PLAINTEXT of a Velvet backup
// with recognisable test data, for the emulator update test (profiles,
// preferences, limits and history must survive an update). Encrypt it with
// tools/dev/EncryptBackup.java. Skipped unless VELVET_SEED_OUT is set:
//   set VELVET_SEED_OUT=C:\path\seed.json && flutter test test/tool
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/app/app_services.dart';
import 'package:velvet/backup/backup_format.dart';
import 'package:velvet/engine/core_state.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/profiles/profile.dart';
import 'package:velvet/storage/session_repository.dart';

import '../support/fakes.dart';

void main() {
  final String? out = Platform.environment['VELVET_SEED_OUT'];
  test(
    'write seed backup plaintext',
    () async {
      final AppServices s = buildServices();
      final Profile raven = s.profiles.create(
        name: 'Raven (test)',
        emblem: ProfileEmblem.raven,
        colour: ProfileColour.violet,
      );
      s.profiles.save(
        raven.copyWith(
          preferences: raven.preferences.copyWith(
            style: IntensityStyle.high,
            flow: PatternFlow.rising,
          ),
          minimalSessionView: true,
        ),
      );
      s.settings.updateSafety(
        s.settings.safety.copyWith(
          sessionLimitMinutes: 20,
          intensityCapPercent: 45,
        ),
      );
      final DateTime base = DateTime(2026, 12, 1, 21);
      for (int i = 0; i < 3; i++) {
        s.sessionRepository.insert(
          SessionEntry(
            id: 'seed-session-$i',
            name: 'Seed Session #${i + 1}',
            profileId: i == 0 ? raven.id : s.profiles.active.id,
            startedAt: base.add(Duration(days: i)),
            duration: Duration(minutes: 10 + i),
            durationApproximate: false,
            stopReason: StopReason.timeLimit,
            stopConfirmation: StopConfirmation.acknowledged,
            peakPercent: 40,
            averagePercent: 25,
            samples: Uint8List.fromList(
              List<int>.generate(40, (int k) => (k * 3) % 41),
            ),
            sampleInterval: const Duration(seconds: 15),
            favourite: i == 1,
            rating: 4,
            liked: true,
          ),
        );
      }
      final Uint8List plain = s.backup.buildPlain(
        BackupSelection(
          settings: true,
          safetyLimits: true,
          sessionHistory: true,
          learning: true,
          profileIds: s.profiles.profiles.map((Profile p) => p.id).toSet(),
        ),
        now: DateTime.now(),
        appVersion: '1.1.0',
      );
      File(out!).writeAsBytesSync(plain);
    },
    skip: out == null
        ? 'Set VELVET_SEED_OUT to generate the seed backup'
        : false,
  );
}
