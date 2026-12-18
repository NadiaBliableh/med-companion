import '../simulations/valve_pressure_model.dart';

enum ValvePhase { filling, ejection, contraction, relaxation }

enum ValveCondition { normal, stenosis, regurgitation }

enum ValveFlow { none, forward, restricted, backward }

enum LessonValve {
  tricuspid('tricuspid', 'right_atrium', 'right_ventricle', false, 22, 40),
  pulmonary(
    'pulmonary_valve',
    'right_ventricle',
    'pulmonary_arteries',
    false,
    45,
    35,
  ),
  mitral('mitral', 'left_atrium', 'left_ventricle', true, 30, 150),
  aortic('aortic_valve', 'left_ventricle', 'aorta', true, 160, 150);

  const LessonValve(
    this.id,
    this.upstream,
    this.downstream,
    this.oxygenRich,
    this.upstreamMax,
    this.downstreamMax,
  );
  final String id, upstream, downstream;
  final bool oxygenRich;
  final double upstreamMax, downstreamMax;

  (double, double) pressures(ValvePhase phase) => switch ((this, phase)) {
    (tricuspid, ValvePhase.filling) => (6, 3),
    (tricuspid, ValvePhase.ejection) => (5, 25),
    (tricuspid, ValvePhase.contraction) => (5, 9),
    (tricuspid, ValvePhase.relaxation) => (5, 8),
    (pulmonary, ValvePhase.filling) => (3, 10),
    (pulmonary, ValvePhase.ejection) => (25, 21),
    (pulmonary, ValvePhase.contraction) => (9, 12),
    (pulmonary, ValvePhase.relaxation) => (8, 14),
    (mitral, ValvePhase.filling) => (10, 5),
    (mitral, ValvePhase.ejection) => (10, 120),
    (mitral, ValvePhase.contraction) => (10, 55),
    (mitral, ValvePhase.relaxation) => (10, 30),
    (aortic, ValvePhase.filling) => (5, 80),
    (aortic, ValvePhase.ejection) => (120, 110),
    (aortic, ValvePhase.contraction) => (55, 80),
    (aortic, ValvePhase.relaxation) => (30, 85),
  };

  List<String> route({bool backward = false}) {
    final points = [upstream, id, downstream];
    return backward ? points.reversed.toList() : points;
  }
}

ValveFlow lessonValveFlow(
  ValvePressureModel pressure,
  ValveCondition condition,
) {
  if (pressure.permitsForwardFlow) {
    return condition == ValveCondition.stenosis
        ? ValveFlow.restricted
        : ValveFlow.forward;
  }
  if (pressure.gradient < 0 && condition == ValveCondition.regurgitation) {
    return ValveFlow.backward;
  }
  return ValveFlow.none;
}

double lessonValveOpening(ValveFlow flow, ValveCondition condition) =>
    switch (flow) {
      ValveFlow.forward => .70,
      ValveFlow.restricted => .32,
      ValveFlow.backward => .15,
      ValveFlow.none => condition == ValveCondition.regurgitation ? .15 : 0,
    };
