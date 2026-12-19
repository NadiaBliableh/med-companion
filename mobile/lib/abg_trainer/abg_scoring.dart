// التصحيح والتقدّم: Dart صافٍ، تصحيح ثابت بالقواعد (لا LLM).
import 'abg_generator.dart';
import 'abg_interpreter.dart';
import 'abg_models.dart';

/// خطوات التمرين. [code] ثابت (يُحفظ في التقدّم).
enum AbgStepId {
  acidity('acidity'),
  primary('primary'),
  compensation('compensation'),
  agValue('ag_value'),
  agClass('ag_class'),
  finalDx('final');

  const AbgStepId(this.code);
  final String code;

  static AbgStepId? fromCode(Object? c) {
    for (final s in values) {
      if (s.code == c) return s;
    }
    return null;
  }
}

class AbgScoring {
  const AbgScoring();

  /// قيمة AG مقبولة ضمن ±1 mmol/L من الصحيح (قرار تصحيح، sources.json: ag_answer_tolerance).
  static const double agTolerance = 1;

  /// الخطوات المصحَّحة لهذه الحالة. الخطوة 3 لا تُسأل في المستوى 1، ولا حين يكون
  /// الاضطراب «مختلطًا بنفس الاتجاه» (لا تعويض أصلًا؛ يُعرض الشرح فقط).
  static List<AbgStepId> stepsFor(AbgLevel level, AbgInterpretation truth) => [
        AbgStepId.acidity,
        AbgStepId.primary,
        if (level.checksCompensation &&
            truth.compensation != null &&
            truth.compensation!.answer != AbgCompensation.bothPrimary)
          AbgStepId.compensation,
        AbgStepId.agValue,
        AbgStepId.agClass,
        AbgStepId.finalDx,
      ];

  bool acidity(AbgAcidity a, AbgInterpretation t) => a == t.acidity.answer;
  bool primary(AbgPrimary a, AbgInterpretation t) => a == t.primary.answer;
  bool compensation(AbgCompensation a, AbgInterpretation t) => a == t.compensation?.answer;
  bool agValue(double a, AbgInterpretation t) => (a - t.gap.used).abs() <= agTolerance + 1e-9;
  bool agClass(AbgGapClass a, AbgInterpretation t) => a == t.gap.gapClass;
  bool finalDx(AbgDiagnosis a, AbgInterpretation t, AbgLevel level) =>
      a == t.diagnosis.answer.forLevel(level);

  /// كل التفسيرات الممكنة في هذا المستوى (مصدر الخيارات الخاطئة). المستوى 3 يشمل أيضًا
  /// الأنواع التي لا تُولَّد (AbgKind.notGenerated): تبقى خيارًا معقولًا.
  static List<AbgDiagnosis> diagnosesFor(AbgLevel level) {
    final out = <AbgDiagnosis>[];
    for (final k in level == AbgLevel.mixed ? AbgKind.values : level.kinds) {
      final d = k.diagnosis.forLevel(level);
      if (!out.contains(d)) out.add(d);
    }
    return out;
  }

  /// أربعة خيارات للخطوة 5: الصحيح + 3 قريبة منه (نفس المكوّن، AG مختلف، acute/chronic...).
  /// ثابتة لنفس الـseed.
  static List<AbgDiagnosis> finalOptions(AbgDiagnosis correct, AbgLevel level, int seed, {int count = 4}) {
    final rng = AbgRng(seed ^ 0x5BD1E995);
    final pool = [for (final d in diagnosesFor(level)) if (d != correct) d];
    int closeness(AbgDiagnosis d) {
      var s = 0;
      if (d.met == correct.met) {
        s += 2;
      } else if (d.met.isAcidosis && correct.met.isAcidosis) {
        s += 1;
      }
      if (d.resp == correct.resp) {
        s += 2;
      } else if (d.resp.untimed == correct.resp.untimed) {
        s += 1;
      }
      return s;
    }

    final keyed = [for (final d in pool) (d, closeness(d) * 1000 + rng.intIn(0, 999))]
      ..sort((a, b) => b.$2.compareTo(a.$2));
    final options = [correct, for (final e in keyed.take(count - 1)) e.$1];
    for (var i = options.length - 1; i > 0; i--) {
      final j = rng.intIn(0, i);
      final t = options[i];
      options[i] = options[j];
      options[j] = t;
    }
    return options;
  }

  /// يقرأ رقمًا كما يكتبه الطالب: أرقام عربية أو فارسية، «٫» أو «,» فاصلة، وسالب.
  /// null إذا لم يكن رقمًا بين -50 و100.
  static double? parseNumber(String raw) {
    final buf = StringBuffer();
    for (final c in raw.trim().runes) {
      if (c >= 0x0660 && c <= 0x0669) {
        buf.writeCharCode(0x30 + c - 0x0660);
      } else if (c >= 0x06F0 && c <= 0x06F9) {
        buf.writeCharCode(0x30 + c - 0x06F0);
      } else if (c == 0x066B || c == 0x2C) {
        buf.write('.');
      } else if (c == 0x2212) {
        buf.write('-'); // − (minus sign)
      } else {
        buf.writeCharCode(c);
      }
    }
    final v = double.tryParse(buf.toString());
    if (v == null || v.isNaN || v < -50 || v > 100) return null;
    return v;
  }
}

/// نتيجة حالة واحدة بعد كل الخطوات.
class AbgCaseAttempt {
  const AbgCaseAttempt({required this.caseId, required this.kind, required this.level, required this.results});
  final String caseId;
  final AbgKind kind;
  final AbgLevel level;
  final Map<AbgStepId, bool> results;

  int get score => results.values.where((ok) => ok).length;
  int get maxScore => results.length;
  bool get allCorrect => score == maxScore;
}

class AbgTally {
  AbgTally([this.attempted = 0, this.correct = 0]);
  int attempted;
  int correct;

  double? get accuracy => attempted == 0 ? null : correct / attempted;

  List<int> toJson() => [attempted, correct];

  static AbgTally fromJson(Object? j) {
    if (j is List && j.length == 2 && j[0] is num && j[1] is num) {
      return AbgTally((j[0] as num).toInt(), (j[1] as num).toInt());
    }
    return AbgTally();
  }
}

class AbgLevelStats {
  AbgLevelStats([this.cases = 0, this.points = 0, this.maxPoints = 0, this.perfect = 0]);
  int cases;
  int points;
  int maxPoints;
  int perfect; // حالات بلا أي خطأ

  int? get percent => maxPoints == 0 ? null : (100 * points / maxPoints).round();

  List<int> toJson() => [cases, points, maxPoints, perfect];

  static AbgLevelStats fromJson(Object? j) {
    if (j is List && j.length == 4 && j.every((e) => e is num)) {
      final n = [for (final e in j) (e as num).toInt()];
      return AbgLevelStats(n[0], n[1], n[2], n[3]);
    }
    return AbgLevelStats();
  }
}

/// التقدّم المحفوظ على الجهاز: المستوى والوحدة المختاران، وإحصاءات لكل مستوى وخطوة ونوع.
class AbgProgress {
  AbgProgress({
    this.level = AbgLevel.simple,
    this.unit = AbgUnit.mmHg,
    Map<AbgLevel, AbgLevelStats>? levels,
    Map<AbgStepId, AbgTally>? steps,
    Map<AbgKind, AbgTally>? kinds,
  })  : levels = levels ?? {for (final l in AbgLevel.values) l: AbgLevelStats()},
        steps = steps ?? {for (final s in AbgStepId.values) s: AbgTally()},
        kinds = kinds ?? {for (final k in AbgKind.values) k: AbgTally()};

  AbgLevel level;
  AbgUnit unit;
  final Map<AbgLevel, AbgLevelStats> levels;
  final Map<AbgStepId, AbgTally> steps;
  final Map<AbgKind, AbgTally> kinds; // correct = الحالة كلها صحيحة

  int get totalCases => levels.values.fold(0, (s, l) => s + l.cases);

  void record(AbgCaseAttempt a) {
    final l = levels[a.level]!
      ..cases += 1
      ..points += a.score
      ..maxPoints += a.maxScore;
    if (a.allCorrect) l.perfect += 1;
    for (final e in a.results.entries) {
      final t = steps[e.key]!..attempted += 1;
      if (e.value) t.correct += 1;
    }
    final k = kinds[a.kind]!..attempted += 1;
    if (a.allCorrect) k.correct += 1;
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'level': level.number,
        'unit': unit.code,
        'levels': {for (final e in levels.entries) '${e.key.number}': e.value.toJson()},
        'steps': {for (final e in steps.entries) e.key.code: e.value.toJson()},
        'kinds': {for (final e in kinds.entries) e.key.code: e.value.toJson()},
      };

  /// يتحمّل JSON ناقصًا أو تالفًا: ما لا يُقرأ يبدأ من الصفر.
  factory AbgProgress.fromJson(Map<String, dynamic> j) {
    final p = AbgProgress(level: AbgLevel.fromNumber(j['level']), unit: AbgUnit.fromCode(j['unit']));
    final lv = j['levels'];
    if (lv is Map) {
      for (final l in AbgLevel.values) {
        if (lv.containsKey('${l.number}')) p.levels[l] = AbgLevelStats.fromJson(lv['${l.number}']);
      }
    }
    final st = j['steps'];
    if (st is Map) {
      for (final e in st.entries) {
        final id = AbgStepId.fromCode(e.key);
        if (id != null) p.steps[id] = AbgTally.fromJson(e.value);
      }
    }
    final kd = j['kinds'];
    if (kd is Map) {
      for (final e in kd.entries) {
        final k = AbgKind.fromCode(e.key);
        if (k != null) p.kinds[k] = AbgTally.fromJson(e.value);
      }
    }
    return p;
  }
}
