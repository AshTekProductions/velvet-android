import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:velvet/engine/pattern_spec.dart';
import 'package:velvet/learning/preference_learner.dart';

void main() {
  const PreferenceLearner learner = PreferenceLearner();
  final DateTime now = DateTime(2026, 11, 28);
  const PatternSpec current = PatternSpec(
    style: IntensityStyle.medium,
    waveform: Waveform.fluctuating,
    flow: PatternFlow.wave,
    mode: SessionMode.adaptive,
    targetLevel: 0.5,
    variationSeed: 1,
  );

  FeedbackEvent ev(
    FeedbackKind k,
    Waveform w,
    PatternFlow f, {
    int? rating,
    int daysAgo = 0,
  }) => FeedbackEvent(
    kind: k,
    style: IntensityStyle.medium,
    waveform: w,
    flow: f,
    createdAt: now.subtract(Duration(days: daysAgo)),
    rating: rating,
  );

  test('no events gives empty weights', () {
    expect(learner.compute(const <FeedbackEvent>[], now).eventCount, 0);
  });

  test(
    '"Never again" is respected: the disliked combination is never suggested',
    () {
      final LearnedWeights w = learner.compute(<FeedbackEvent>[
        ev(FeedbackKind.neverAgain, Waveform.intense, PatternFlow.rising),
        ev(FeedbackKind.neverAgain, Waveform.intense, PatternFlow.falling),
      ], now);
      for (int seed = 0; seed < 200; seed++) {
        final PatternSpec next = learner.alternative(
          current,
          w,
          math.Random(seed),
        );
        expect(next.waveform, isNot(Waveform.intense));
      }
    },
  );

  test('alternative always changes texture or flow and keeps explicit style and mode', () {
    final PatternSpec next = learner.alternative(
      current,
      LearnedWeights.empty,
      math.Random(3),
    );
    expect(
      next.waveform != current.waveform || next.flow != current.flow,
      isTrue,
    );
    expect(next.style, current.style);
    expect(next.mode, current.mode);
    expect(next.targetLevel, current.targetLevel);
  });

  test('positive feedback raises preference for that texture', () {
    final LearnedWeights w = learner.compute(<FeedbackEvent>[
      ev(FeedbackKind.moreLikeThis, Waveform.steady, PatternFlow.rising),
      ev(FeedbackKind.liked, Waveform.steady, PatternFlow.rising),
    ], now);
    expect(w.waveform(Waveform.steady), greaterThan(0));
  });

  test('old feedback decays', () {
    final double fresh = learner
        .compute(<FeedbackEvent>[
          ev(FeedbackKind.liked, Waveform.steady, PatternFlow.wave),
        ], now)
        .waveform(Waveform.steady);
    final double old = learner
        .compute(<FeedbackEvent>[
          ev(
            FeedbackKind.liked,
            Waveform.steady,
            PatternFlow.wave,
            daysAgo: 120,
          ),
        ], now)
        .waveform(Waveform.steady);
    expect(old, lessThan(fresh));
  });

  test('adaptive nudge is small and bounded', () {
    final LearnedWeights loved = learner.compute(<FeedbackEvent>[
      for (int i = 0; i < 50; i++)
        ev(FeedbackKind.liked, Waveform.steady, PatternFlow.wave),
    ], now);
    final double t = learner.adaptiveTarget(0.6, IntensityStyle.medium, loved);
    expect(t, lessThanOrEqualTo(0.7 + 1e-9));
    expect(
      learner.adaptiveTarget(0.98, IntensityStyle.medium, loved),
      lessThanOrEqualTo(1.0),
    );
  });

  test('every feedback kind is explicit: there is no kind for stops or safety events', () {
    final Set<String> names = FeedbackKind.values
        .map((FeedbackKind k) => k.name.toLowerCase())
        .toSet();
    for (final String forbidden in <String>[
      'stop',
      'emergency',
      'cutoff',
      'battery',
      'profile',
      'checkin',
      'timeout',
    ]) {
      expect(
        names.any((String n) => n.contains(forbidden)),
        isFalse,
        reason: forbidden,
      );
    }
  });
}
