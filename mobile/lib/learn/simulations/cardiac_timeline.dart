import 'dart:math' as math;

import 'cardiac_cycle_model.dart';

// needs_review: resting_cycle_defaults (see simulations/number_review.dart)
const restingCycle = CardiacParameters(heartRate: 75, edv: 120, esv: 50);

/// Illustrative timing at 75 bpm. Increasing rate reduces the fraction
/// reserved for passive filling, redistributing it across the other phases.
class CardiacTimeline {
  CardiacTimeline(this.parameters) : assert(parameters.isValid) {
    // needs_review: cardiac_phase_duration_fraction (see simulations/number_review.dart)
    final filling = (.45 - (parameters.heartRate - 75) * .002).clamp(.19, .60);
    final other = (1 - filling) / .55;
    starts = List.unmodifiable([
      0.0,
      filling,
      filling + .10 * other,
      filling + .15 * other,
      filling + .45 * other,
      1.0,
    ]);
  }

  final CardiacParameters parameters;
  late final List<double> starts;
  double get seconds => 60 / parameters.heartRate;

  CardiacFrame at(double fraction) {
    final position = fraction.clamp(0.0, 1.0);
    final index = starts
        .skip(1)
        .takeWhile((edge) => edge <= position)
        .length
        .clamp(0, cardiacCycle.length - 1);
    final local =
        (position - starts[index]) / (starts[index + 1] - starts[index]);
    final fill = switch (index) {
      0 => .8 * (1 - math.pow(1 - local, 2)),
      1 => .8 + .2 * local,
      2 => 1.0,
      3 => math.pow(1 - local, 1.35),
      _ => 0.0,
    };
    double interpolate(List<double> values) =>
        values[index] + (values[index + 1] - values[index]) * local;
    double wave(double center, double width) =>
        math.exp(-math.pow((position - center) / width, 2));
    final qrs = starts[2] - .009;
    final ecg =
        .22 * wave(starts[1] - .026, .018) -
        .12 * wave(qrs - .008, .004) +
        wave(qrs, .004) -
        .25 * wave(qrs + .008, .005) +
        .32 * wave(starts[4] - .05, .029);
    final ejectionPulse = index == 3 ? math.sin(math.pi * local) : 0.0;
    return CardiacFrame(
      phase: cardiacCycle[index],
      position: position,
      elapsed: seconds * position,
      phaseProgress: local,
      volume: parameters.esv + (parameters.edv - parameters.esv) * fill,
      // needs_review: wiggers_pressures_mmhg (see simulations/number_review.dart)
      atrialPressure: interpolate([7, 5, 10, 7, 9, 7]),
      ventricularPressure:
          interpolate([7, 4, 10, 80, 95, 7]) + 32 * ejectionPulse,
      aorticPressure:
          interpolate([86, 81, 80, 80, 95, 86]) + 27 * ejectionPulse,
      ecg: ecg,
    );
  }
}

class CardiacFrame {
  const CardiacFrame({
    required this.phase,
    required this.position,
    required this.elapsed,
    required this.phaseProgress,
    required this.volume,
    required this.atrialPressure,
    required this.ventricularPressure,
    required this.aorticPressure,
    required this.ecg,
  });
  final CardiacPhaseState phase;
  final double position, elapsed, phaseProgress, volume;
  final double atrialPressure, ventricularPressure, aorticPressure, ecg;
}
