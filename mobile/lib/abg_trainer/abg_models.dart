// نماذج ABG: Dart صافٍ (بلا Flutter). [code] في كل enum ثابت: يُحفظ في التقدّم وتُبنى
// منه معرّفات النصوص في guide.json، فلا يُغيَّر.
import 'abg_rules.dart';

enum AbgUnit {
  mmHg('mmHg'),
  kPa('kPa');

  const AbgUnit(this.code);
  final String code;

  static AbgUnit fromCode(Object? c) => c == 'kPa' ? kPa : mmHg;
}

/// الخطوة 1.
enum AbgAcidity {
  acidaemia('acidaemia'),
  alkalaemia('alkalaemia'),
  normal('normal');

  const AbgAcidity(this.code);
  final String code;
}

/// الخطوة 2: الاضطراب الأولي. mixed = المكوّنان التنفسي والاستقلابي يدفعان pH بنفس الاتجاه.
enum AbgPrimary {
  respiratoryAcidosis('resp_acidosis'),
  metabolicAcidosis('met_acidosis'),
  respiratoryAlkalosis('resp_alkalosis'),
  metabolicAlkalosis('met_alkalosis'),
  mixedAcidosis('mixed_acidosis'),
  mixedAlkalosis('mixed_alkalosis'),
  none('none');

  const AbgPrimary(this.code);
  final String code;

  bool get isMixed => this == mixedAcidosis || this == mixedAlkalosis;
  bool get isRespiratory => this == respiratoryAcidosis || this == respiratoryAlkalosis;
  bool get isMetabolic => this == metabolicAcidosis || this == metabolicAlkalosis;

  /// الخيارات المعروضة للطالب في هذا المستوى (none لا تُولَّد أبدًا).
  static List<AbgPrimary> optionsFor(AbgLevel level) => [
        respiratoryAcidosis,
        metabolicAcidosis,
        respiratoryAlkalosis,
        metabolicAlkalosis,
        if (level == AbgLevel.mixed) ...[mixedAcidosis, mixedAlkalosis],
      ];
}

/// الخطوة 3: هل التعويض كما هو متوقّع؟
enum AbgCompensation {
  appropriate('appropriate'), // استقلابي أولي، والتعويض التنفسي كما هو متوقّع
  acute('acute'), // تنفسي أولي، بلا تعويض كلوي يُذكر بعد
  chronic('chronic'), // تنفسي أولي، مع تعويض كلوي
  plusRespAcidosis('plus_resp_acidosis'),
  plusRespAlkalosis('plus_resp_alkalosis'),
  plusMetAcidosis('plus_met_acidosis'),
  plusMetAlkalosis('plus_met_alkalosis'),
  bothPrimary('both_primary'); // mixed: لا تعويض، المكوّنان أوليّان

  const AbgCompensation(this.code);
  final String code;

  /// الخيارات حسب الاضطراب الأولي الصحيح (يُكشف بعد الخطوة 2).
  static List<AbgCompensation> optionsFor(AbgPrimary p) {
    if (p.isMetabolic) return const [appropriate, plusRespAcidosis, plusRespAlkalosis];
    if (p.isRespiratory) return const [acute, chronic, plusMetAcidosis, plusMetAlkalosis];
    return const [bothPrimary];
  }
}

/// الخطوة 4.
enum AbgGapClass {
  normal('normal'),
  high('high');

  const AbgGapClass(this.code);
  final String code;
}

/// المكوّن الاستقلابي في التفسير النهائي.
enum AbgMet {
  none('none'),
  acidosisHighAg('acidosis_high_ag'),
  acidosisNormalAg('acidosis_normal_ag'),
  alkalosis('alkalosis');

  const AbgMet(this.code);
  final String code;

  bool get isAcidosis => this == acidosisHighAg || this == acidosisNormalAg;
}

/// المكوّن التنفسي. acidosis/alkalosis بلا توقيت = حين لا يُحدَّد acute/chronic
/// (المستوى 1، أو مكوّن تنفسي ثانٍ في اضطراب مختلط).
enum AbgResp {
  none('none'),
  acidosis('acidosis'),
  acidosisAcute('acidosis_acute'),
  acidosisChronic('acidosis_chronic'),
  alkalosis('alkalosis'),
  alkalosisAcute('alkalosis_acute'),
  alkalosisChronic('alkalosis_chronic');

  const AbgResp(this.code);
  final String code;

  AbgResp get untimed => switch (this) {
        acidosisAcute || acidosisChronic => acidosis,
        alkalosisAcute || alkalosisChronic => alkalosis,
        _ => this,
      };
}

/// التفسير النهائي (الخطوة 5).
class AbgDiagnosis {
  const AbgDiagnosis(this.met, this.resp);
  final AbgMet met;
  final AbgResp resp;

  bool get isMixed => met != AbgMet.none && resp != AbgResp.none;

  /// المستوى 1 لا يفحص التعويض، فلا acute/chronic.
  AbgDiagnosis forLevel(AbgLevel level) =>
      level.checksCompensation ? this : AbgDiagnosis(met, resp.untimed);

  String get code => '${met.code}+${resp.code}';

  @override
  bool operator ==(Object other) => other is AbgDiagnosis && other.met == met && other.resp == resp;

  @override
  int get hashCode => Object.hash(met, resp);

  @override
  String toString() => 'AbgDiagnosis($code)';
}

enum AbgLevel {
  simple(1),
  compensation(2),
  mixed(3);

  const AbgLevel(this.number);
  final int number;

  bool get checksCompensation => number >= 2;

  static AbgLevel fromNumber(Object? n) =>
      values.firstWhere((l) => l.number == n, orElse: () => simple);

  /// ما يولّده المولّد في هذا المستوى.
  List<AbgKind> get kinds => this == mixed ? [...AbgKind.simpleKinds, ...AbgKind.mixedKinds] : AbgKind.simpleKinds;
}

/// ما يولّده المولّد. [code] ثابت (التقدّم يُحفظ به).
enum AbgKind {
  metAcidHighAg('MA_HAG', AbgDiagnosis(AbgMet.acidosisHighAg, AbgResp.none)),
  metAcidNormalAg('MA_NAG', AbgDiagnosis(AbgMet.acidosisNormalAg, AbgResp.none)),
  metAlk('MALK', AbgDiagnosis(AbgMet.alkalosis, AbgResp.none)),
  respAcidAcute('RA_ACUTE', AbgDiagnosis(AbgMet.none, AbgResp.acidosisAcute)),
  respAcidChronic('RA_CHRONIC', AbgDiagnosis(AbgMet.none, AbgResp.acidosisChronic)),
  respAlkAcute('RALK_ACUTE', AbgDiagnosis(AbgMet.none, AbgResp.alkalosisAcute)),
  respAlkChronic('RALK_CHRONIC', AbgDiagnosis(AbgMet.none, AbgResp.alkalosisChronic)),
  mixHagRespAcid('MIX_HAG_RA', AbgDiagnosis(AbgMet.acidosisHighAg, AbgResp.acidosis)),
  mixNagRespAcid('MIX_NAG_RA', AbgDiagnosis(AbgMet.acidosisNormalAg, AbgResp.acidosis)),
  mixHagRespAlk('MIX_HAG_RALK', AbgDiagnosis(AbgMet.acidosisHighAg, AbgResp.alkalosis)),
  mixNagRespAlk('MIX_NAG_RALK', AbgDiagnosis(AbgMet.acidosisNormalAg, AbgResp.alkalosis)),
  mixMetAlkRespAcid('MIX_MALK_RA', AbgDiagnosis(AbgMet.alkalosis, AbgResp.acidosis)),
  mixMetAlkRespAlk('MIX_MALK_RALK', AbgDiagnosis(AbgMet.alkalosis, AbgResp.alkalosis));

  const AbgKind(this.code, this.diagnosis);
  final String code;
  final AbgDiagnosis diagnosis;

  bool get isMixed => diagnosis.isMixed;
  bool get highAg => diagnosis.met == AbgMet.acidosisHighAg;

  static const List<AbgKind> simpleKinds = [
    metAcidHighAg, metAcidNormalAg, metAlk, respAcidAcute, respAcidChronic, respAlkAcute, respAlkChronic,
  ];

  /// حُماض استقلابي + قُلاء تنفسي: مع PaCO2 ≥ 20 mmHg وهوامش الوضوح لا توجد حالة pH فيها خارج
  /// 7.35–7.45. نسخة high AG تُولَّد «بـpH شبه طبيعي» (7.36–7.39، انظر AbgGenerator)؛ نسخة normal AG
  /// لا تُولَّد. تبقى تشخيصًا صحيحًا يجده المفسِّر، وخيارًا في الخطوة 5.
  static const Set<AbgKind> notGenerated = {mixNagRespAlk};

  bool get generated => !notGenerated.contains(this);

  /// الأنواع المختلطة التي يولّدها المولّد.
  static List<AbgKind> get mixedKinds => [for (final k in values) if (k.isMixed && k.generated) k];

  static AbgKind? fromCode(Object? c) {
    for (final k in values) {
      if (k.code == c) return k;
    }
    return null;
  }
}

/// قيم غاز الدم والكهارل كما تُعرض. PaCO2 مخزّن بـmmHg دائمًا.
class AbgValues {
  const AbgValues({
    required this.ph,
    required this.paco2,
    required this.hco3,
    required this.na,
    required this.cl,
    this.albumin,
  });

  final double ph;
  final double paco2; // mmHg
  final double hco3; // mmol/L
  final double na; // mmol/L
  final double cl; // mmol/L
  final double? albumin; // g/L، اختياري

  double get paco2Kpa => AbgRules.mmHgToKpa(paco2);

  /// من قيم مكتوبة بالـkPa (أمثلة الكتب البريطانية).
  factory AbgValues.kpa({
    required double ph,
    required double paco2Kpa,
    required double hco3,
    required double na,
    required double cl,
    double? albumin,
  }) =>
      AbgValues(ph: ph, paco2: AbgRules.kpaToMmHg(paco2Kpa), hco3: hco3, na: na, cl: cl, albumin: albumin);

  @override
  String toString() =>
      'pH $ph PaCO2 ${paco2.toStringAsFixed(1)} HCO3 $hco3 Na $na Cl $cl${albumin == null ? '' : ' Alb $albumin'}';
}

/// حالة مولَّدة: نفس [seed] ونفس [level] (ونفس [kind] إن حُدِّد) = نفس الحالة دائمًا.
class AbgCase {
  const AbgCase({required this.seed, required this.level, required this.kind, required this.values});
  final int seed;
  final AbgLevel level;
  final AbgKind kind;
  final AbgValues values;

  String get id => 'L${level.number}-$seed';

  /// التفسير الصحيح حسب ما ولّده المولّد (الاختبارات تقارنه بما يجده المفسِّر).
  AbgDiagnosis get expected => kind.diagnosis.forLevel(level);
}
