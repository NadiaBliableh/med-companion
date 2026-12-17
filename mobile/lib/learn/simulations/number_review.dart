/// الأرقام في دروس القلب 02–05 (شغل Nadia) التي يجب أن يراجعها الطبيب.
///
/// نفس قاعدة محتوى JSON: كل رقم له مصدر، وإلا needs_review: true.
/// المصادر المعتمدة لهذه الدروس (أساسيات السنة الثانية): NHLBI و OpenStax
/// Anatomy & Physiology 2e (§19.2 التوصيل، §19.3 الدورة القلبية). هذه المصادر
/// تعطي التسلسل والمفاهيم؛ القيم الرقمية أدناه توضيحية من النموذج التعليمي ولم
/// تُطابَق مع رقم في المصدر بعد، لذلك كلها needs_review إلى أن يراجعها الطبيب.
/// عند المراجعة: يُكتب المصدر (والصفحة) في source، ويصير needsReview: false.
class NumberReview {
  const NumberReview({
    required this.id,
    required this.where,
    required this.values,
    required this.source,
    this.needsReview = true,
  });

  /// مفتاح ثابت يُذكر في تعليق `needs_review:` بجانب الرقم في الكود.
  final String id;

  /// الملف والثابت/الحقل.
  final String where;

  /// القيم كما في الكود، مع الوحدة.
  final String values;

  /// المصدر إن وُجد، أو سبب عدم وجوده.
  final String source;
  final bool needsReview;
}

const cardioNumberReviews = <NumberReview>[
  NumberReview(
    id: 'conduction_timing_ms',
    where: 'simulations/conduction_model.dart: conductionEvents[].timeMs',
    values: 'SA 0, atria 35, AV node 110, His 145, bundle branches 160, '
        'Purkinje 185, ventricles 210 (ms)',
    source: 'Sequence: OpenStax A&P 2e §19.2. Times are illustrative, no source yet.',
  ),
  NumberReview(
    id: 'schematic_ecg_shape',
    where: 'simulations/conduction_model.dart: schematicEcg; '
        'simulations/cardiac_timeline.dart: ecg wave constants',
    values: 'Normalised schematic P/QRS/T shape (no units)',
    source: 'Teaching schematic only; not a real tracing.',
  ),
  NumberReview(
    id: 'cardiac_phase_volume_fraction',
    where: 'simulations/cardiac_cycle_model.dart: cardiacCycle[].volumeFraction',
    values: 'filling .65, atrial systole .95, IVC 1.0, ejection .35, IVR .35 (of EDV)',
    source: 'Phases: OpenStax A&P 2e §19.3. Fractions are illustrative, no source yet.',
  ),
  NumberReview(
    id: 'cardiac_phase_duration_fraction',
    where: 'simulations/cardiac_cycle_model.dart: cardiacCycle[].durationFraction; '
        'simulations/cardiac_timeline.dart: filling share .45 - (HR-75)×.002, '
        'clamped .19–.60',
    values: 'filling .45, atrial systole .10, IVC .05, ejection .30, IVR .10 (of one beat)',
    source: 'Illustrative, no source yet.',
  ),
  NumberReview(
    id: 'resting_cycle_defaults',
    where: 'simulations/cardiac_timeline.dart: restingCycle; '
        'simulations/simulation_lab_view.dart: _heartRate/_edv/_esv',
    values: 'HR 75 bpm (lab: 72 bpm), EDV 120 mL, ESV 50 mL',
    source: 'Typical teaching values, no source yet.',
  ),
  NumberReview(
    id: 'cardiac_cycle_presets',
    where: 'cardiac_cycle_lesson.dart: _presets',
    values: 'Exercise 135 bpm/130/48 mL; increased HR 120 bpm/120/50 mL; '
        'reduced SV 75 bpm/105/65 mL; reduced EF 75 bpm/140/90 mL',
    source: 'Illustrative scenarios, no source yet.',
  ),
  NumberReview(
    id: 'wiggers_pressures_mmhg',
    where: 'simulations/cardiac_timeline.dart: atrialPressure, '
        'ventricularPressure, aorticPressure',
    values: 'LA 4–10, LV 4–127 (95 + 32 pulse), aorta 80–122 (95 + 27 pulse) mmHg',
    source: 'Illustrative curve, no source yet.',
  ),
  NumberReview(
    id: 'slider_ranges',
    where: 'simulations/simulation_lab_view.dart: HR 40–180 bpm, EDV 60–200 mL, '
        'valve pressures 0–140 mmHg (default 90/80); '
        'interactive_cardiovascular_lesson.dart: 90/80 mmHg',
    values: 'see where',
    source: 'Range limits for the teaching model, no source yet.',
  ),
  NumberReview(
    id: 'cardiac_review_exercises',
    where: 'cardiac_review.dart: SV/CO/EF practice questions',
    values: 'EDV 120 / ESV 50 mL; 80 bpm × 75 mL; EDV 150 / SV 90 mL',
    source: 'Arithmetic practice; the physiological range needs review.',
  ),
];
