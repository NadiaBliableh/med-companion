/// Idealized one-way valve teaching model. This is not a full hemodynamic model.
class ValvePressureModel {
  const ValvePressureModel({required this.upstream, required this.downstream});

  final double upstream;
  final double downstream;

  double get gradient => upstream - downstream;

  /// In this simplified model, a positive gradient opens the valve; otherwise
  /// it closes to limit reverse flow.
  bool get isOpen => gradient > 0;

  bool get permitsForwardFlow => isOpen;

  static bool isValid(double upstream, double downstream) =>
      upstream.isFinite &&
      downstream.isFinite &&
      upstream >= 0 &&
      downstream >= 0;
}
