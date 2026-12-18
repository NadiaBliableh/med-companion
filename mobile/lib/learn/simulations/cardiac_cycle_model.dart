enum CardiacPhase {
  ventricularFilling,
  atrialSystole,
  isovolumetricContraction,
  ventricularEjection,
  isovolumetricRelaxation,
}

extension CardiacPhaseLabels on CardiacPhase {
  String get en => switch (this) {
    CardiacPhase.ventricularFilling => 'Ventricular filling',
    CardiacPhase.atrialSystole => 'Atrial systole',
    CardiacPhase.isovolumetricContraction => 'Isovolumetric contraction',
    CardiacPhase.ventricularEjection => 'Ventricular ejection',
    CardiacPhase.isovolumetricRelaxation => 'Isovolumetric relaxation',
  };
  String get ar => switch (this) {
    CardiacPhase.ventricularFilling => 'امتلاء البطينين',
    CardiacPhase.atrialSystole => 'الانقباض الأذيني',
    CardiacPhase.isovolumetricContraction => 'الانقباض متساوي الحجم',
    CardiacPhase.ventricularEjection => 'قذف البطينين',
    CardiacPhase.isovolumetricRelaxation => 'الارتخاء متساوي الحجم',
  };
}

class CardiacPhaseState {
  const CardiacPhaseState({
    required this.phase,
    required this.atriaContract,
    required this.ventriclesContract,
    required this.avOpen,
    required this.semiluarsOpen,
    required this.volumeFraction,
    required this.ecgMarker,
    required this.durationFraction,
  });
  final CardiacPhase phase;
  final bool atriaContract;
  final bool ventriclesContract;
  final bool avOpen;
  final bool semiluarsOpen;
  final double volumeFraction;
  final String ecgMarker;
  final double durationFraction;
}

// needs_review: cardiac_phase_volume_fraction, cardiac_phase_duration_fraction (see simulations/number_review.dart)
const cardiacCycle = <CardiacPhaseState>[
  CardiacPhaseState(
    phase: CardiacPhase.ventricularFilling,
    atriaContract: false,
    ventriclesContract: false,
    avOpen: true,
    semiluarsOpen: false,
    volumeFraction: .65,
    ecgMarker: 'T',
    durationFraction: .45,
  ),
  CardiacPhaseState(
    phase: CardiacPhase.atrialSystole,
    atriaContract: true,
    ventriclesContract: false,
    avOpen: true,
    semiluarsOpen: false,
    volumeFraction: .95,
    ecgMarker: 'P',
    durationFraction: .1,
  ),
  CardiacPhaseState(
    phase: CardiacPhase.isovolumetricContraction,
    atriaContract: false,
    ventriclesContract: true,
    avOpen: false,
    semiluarsOpen: false,
    volumeFraction: 1,
    ecgMarker: 'QRS',
    durationFraction: .05,
  ),
  CardiacPhaseState(
    phase: CardiacPhase.ventricularEjection,
    atriaContract: false,
    ventriclesContract: true,
    avOpen: false,
    semiluarsOpen: true,
    volumeFraction: .35,
    ecgMarker: 'ST',
    durationFraction: .3,
  ),
  CardiacPhaseState(
    phase: CardiacPhase.isovolumetricRelaxation,
    atriaContract: false,
    ventriclesContract: false,
    avOpen: false,
    semiluarsOpen: false,
    volumeFraction: .35,
    ecgMarker: 'T',
    durationFraction: .1,
  ),
];

class CardiacParameters {
  const CardiacParameters({
    required this.heartRate,
    required this.edv,
    required this.esv,
  });
  final double heartRate;
  final double edv;
  final double esv;
  bool get isValid =>
      heartRate > 0 &&
      edv > 0 &&
      esv >= 0 &&
      esv <= edv &&
      heartRate.isFinite &&
      edv.isFinite &&
      esv.isFinite;
  double? get strokeVolume => isValid ? edv - esv : null;
  double? get cardiacOutputLitersPerMinute =>
      isValid ? heartRate * (edv - esv) / 1000 : null;
  double? get ejectionFractionPercent =>
      isValid ? (edv - esv) / edv * 100 : null;
}

class CardiacCycleController {
  int _index = 0;
  int get index => _index;
  CardiacPhaseState get state => cardiacCycle[_index];
  CardiacPhaseState next() {
    _index = (_index + 1) % cardiacCycle.length;
    return state;
  }

  CardiacPhaseState previous() {
    _index = (_index - 1 + cardiacCycle.length) % cardiacCycle.length;
    return state;
  }

  CardiacPhaseState reset() {
    _index = 0;
    return state;
  }

  CardiacPhaseState select(int index) {
    _index = index.clamp(0, cardiacCycle.length - 1).toInt();
    return state;
  }
}
