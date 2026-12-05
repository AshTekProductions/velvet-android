import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../engine/pattern_spec.dart';

/// Explicit feedback a person chose to give. There is deliberately no kind
/// for stops, safety cutoffs, profile changes, check-ins or silence:
/// those are never preference signals.
enum FeedbackKind { moreLikeThis, neverAgain, liked, disliked, rating }

@immutable
class FeedbackEvent {
  const FeedbackEvent({
    required this.kind,
    required this.style,
    required this.waveform,
    required this.flow,
    required this.createdAt,
    this.rating,
    this.motorCount,
  }) : assert(kind != FeedbackKind.rating || rating != null);

  final FeedbackKind kind;
  final IntensityStyle style;
  final Waveform waveform;
  final PatternFlow flow;
  final DateTime createdAt;

  /// 1..5 when [kind] is [FeedbackKind.rating].
  final int? rating;

  /// Independently driven motors in the session the feedback was about
  /// (1 for single-motor devices). Null for feedback given before Velvet 1.3,
  /// which counts fully for every device.
  final int? motorCount;
}

/// Learned affinity for each pattern feature. Inspectable by the user.
@immutable
class LearnedWeights {
  const LearnedWeights({
    required this.styles,
    required this.waveforms,
    required this.flows,
    required this.eventCount,
  });

  static const LearnedWeights empty = LearnedWeights(
    styles: <IntensityStyle, double>{},
    waveforms: <Waveform, double>{},
    flows: <PatternFlow, double>{},
    eventCount: 0,
  );

  final Map<IntensityStyle, double> styles;
  final Map<Waveform, double> waveforms;
  final Map<PatternFlow, double> flows;
  final int eventCount;

  double waveform(Waveform w) => waveforms[w] ?? 0;
  double flow(PatternFlow f) => flows[f] ?? 0;
}

/// Lightweight, deterministic preference learning for one profile.
///
/// Rules it can never break:
///  - It only reads explicit [FeedbackEvent]s.
///  - It never changes explicit preferences, safety limits or session length.
///  - Strongly disliked combinations are never suggested.
///  - Output is a [PatternSpec] request; the native safety controller clamps it.
class PreferenceLearner {
  const PreferenceLearner({this.halfLife = const Duration(days: 60)});

  final Duration halfLife;

  static const double _clampWeight = 5;
  static const double dislikedThreshold = -1.5;

  /// Weight of feedback that was given about a different motor layout than
  /// the device in use: the same pattern feels different on one motor than on
  /// two moving independently, so it still counts, but less. Never applied
  /// to "Never again", which always counts fully.
  static const double otherLayoutWeight = 0.5;

  /// Learned weights from [events]. With [motorCount] (the motors of the
  /// device in use), feedback about another motor layout counts at
  /// [otherLayoutWeight]; without it, every event counts fully.
  LearnedWeights compute(
    Iterable<FeedbackEvent> events,
    DateTime now, {
    int? motorCount,
  }) {
    final Map<IntensityStyle, double> styles = <IntensityStyle, double>{};
    final Map<Waveform, double> waves = <Waveform, double>{};
    final Map<PatternFlow, double> flows = <PatternFlow, double>{};
    int count = 0;
    for (final FeedbackEvent e in events) {
      count++;
      final double ageDays =
          math.max(0, now.difference(e.createdAt).inHours) / 24.0;
      // "Never again" is a boundary, not a taste: it counts fully on every device.
      final bool sameLayout =
          motorCount == null ||
          e.motorCount == null ||
          e.motorCount == motorCount;
      final double layout = (sameLayout || e.kind == FeedbackKind.neverAgain)
          ? 1.0
          : otherLayoutWeight;
      final double decay =
          math.pow(0.5, ageDays / halfLife.inDays).toDouble() * layout;
      final (double all, double texture) = switch (e.kind) {
        FeedbackKind.moreLikeThis => (1.0, 1.0),
        // "Never again" is about what was happening: texture and flow, strongly.
        FeedbackKind.neverAgain => (0.0, -2.5),
        FeedbackKind.liked => (1.0, 1.0),
        FeedbackKind.disliked => (-1.0, -1.0),
        FeedbackKind.rating => (
          ((e.rating ?? 3) - 3) * 0.5,
          ((e.rating ?? 3) - 3) * 0.5,
        ),
      };
      styles[e.style] = (styles[e.style] ?? 0) + all * decay;
      waves[e.waveform] = (waves[e.waveform] ?? 0) + texture * decay;
      flows[e.flow] = (flows[e.flow] ?? 0) + texture * decay;
    }
    double c(double v) => v.clamp(-_clampWeight, _clampWeight);
    return LearnedWeights(
      styles: styles.map((IntensityStyle k, double v) => MapEntry(k, c(v))),
      waveforms: waves.map((Waveform k, double v) => MapEntry(k, c(v))),
      flows: flows.map((PatternFlow k, double v) => MapEntry(k, c(v))),
      eventCount: count,
    );
  }

  bool isDisliked(LearnedWeights w, Waveform wave, PatternFlow flow) =>
      w.waveform(wave) + w.flow(flow) <= dislikedThreshold * 2 ||
      w.waveform(wave) <= dislikedThreshold * 2 ||
      w.flow(flow) <= dislikedThreshold * 2;

  /// Pick a different texture/flow than [current], preferring liked features
  /// and never choosing disliked ones. Style and mode (explicit choices) are kept.
  /// Returns [current] with a new seed if every alternative is disliked.
  PatternSpec alternative(
    PatternSpec current,
    LearnedWeights weights,
    math.Random random,
  ) {
    final List<(Waveform, PatternFlow, double)> options =
        <(Waveform, PatternFlow, double)>[];
    for (final Waveform w in Waveform.values) {
      for (final PatternFlow f in PatternFlow.values) {
        if (w == current.waveform && f == current.flow) continue;
        if (isDisliked(weights, w, f)) continue;
        // Small random term keeps "Surprise me" varied among equals.
        options.add((
          w,
          f,
          weights.waveform(w) + weights.flow(f) + random.nextDouble() * 0.75,
        ));
      }
    }
    final int seed = random.nextInt(1 << 30);
    if (options.isEmpty) return current.copyWith(variationSeed: seed);
    options.sort(
      ((Waveform, PatternFlow, double) a, (Waveform, PatternFlow, double) b) =>
          b.$3.compareTo(a.$3),
    );
    final (Waveform wave, PatternFlow flow, _) = options.first;
    return current.copyWith(waveform: wave, flow: flow, variationSeed: seed);
  }

  /// In adaptive mode, a small nudge (at most ±10 points of the starting level)
  /// from style affinity. Never above 1.0; the cap is applied natively.
  double adaptiveTarget(
    double startingLevel,
    IntensityStyle style,
    LearnedWeights weights,
  ) {
    final double affinity = (weights.styles[style] ?? 0) / _clampWeight;
    return (startingLevel + 0.1 * affinity).clamp(0.05, 1.0);
  }
}
