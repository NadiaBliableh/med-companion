// المفسِّر: قواعد ثابتة (لا LLM)، خطوة بخطوة. Dart صافٍ.
// كل خطوة تُرجع الجواب + أسبابًا قصيرة. السبب = معرّف نص في guide.json (reasons) + أرقام،
// فالنص يراجعه الطبيب في JSON، والأرقام تُكتب بوحدة الطالب (mmHg أو kPa) في الواجهة.
import 'abg_models.dart';
import 'abg_rules.dart';

enum AbgParamKind { ph, pressure, conc, number, diagnosis }

/// قيمة داخل نص السبب. pressure دائمًا بـmmHg هنا؛ الواجهة تحوّلها.
class AbgParam {
  const AbgParam._(this.kind, this.value, this.diagnosis);
  const AbgParam.ph(double v) : this._(AbgParamKind.ph, v, null);
  const AbgParam.pressure(double mmHg) : this._(AbgParamKind.pressure, mmHg, null);
  const AbgParam.conc(double v) : this._(AbgParamKind.conc, v, null);
  const AbgParam.number(double v) : this._(AbgParamKind.number, v, null);
  const AbgParam.dx(AbgDiagnosis d) : this._(AbgParamKind.diagnosis, null, d);

  final AbgParamKind kind;
  final double? value;
  final AbgDiagnosis? diagnosis;
}

class AbgReason {
  const AbgReason(this.id, [this.params = const {}]);
  final String id; // مفتاح في guide.json → reasons
  final Map<String, AbgParam> params;

  @override
  String toString() => id;
}

class AbgStep<T> {
  const AbgStep(this.answer, this.reasons);
  final T answer;
  final List<AbgReason> reasons;
}

class AbgGap {
  const AbgGap({required this.ag, required this.corrected, required this.gapClass, required this.reasons});
  final double ag;
  final double? corrected; // null إذا لم يُعطَ albumin
  final AbgGapClass gapClass;
  final List<AbgReason> reasons;

  /// القيمة التي يُحكم بها (المصحّحة إن وُجدت).
  double get used => corrected ?? ag;
}

class AbgInterpretation {
  const AbgInterpretation({
    required this.acidity,
    required this.primary,
    required this.compensation,
    required this.gap,
    required this.diagnosis,
  });

  final AbgStep<AbgAcidity> acidity; // 1
  final AbgStep<AbgPrimary> primary; // 2
  final AbgStep<AbgCompensation>? compensation; // 3 (null إذا لا اضطراب)
  final AbgGap gap; // 4
  final AbgStep<AbgDiagnosis> diagnosis; // 5 (كامل، بتوقيت acute/chronic)
}

class AbgInterpreter {
  const AbgInterpreter();

  AbgInterpretation interpret(AbgValues v) {
    final acidity = _acidity(v);
    final primary = _primary(v, acidity.answer);
    final comp = _compensation(v, primary.answer);
    final gap = _gap(v);
    final dx = _diagnosis(acidity.answer, primary.answer, comp?.answer, gap);
    return AbgInterpretation(acidity: acidity, primary: primary, compensation: comp, gap: gap, diagnosis: dx);
  }

  // ---- 1 ----
  AbgStep<AbgAcidity> _acidity(AbgValues v) {
    final p = {
      'ph': AbgParam.ph(v.ph),
      'phLow': const AbgParam.ph(AbgRules.phLow),
      'phHigh': const AbgParam.ph(AbgRules.phHigh),
    };
    if (v.ph < AbgRules.phLow) return AbgStep(AbgAcidity.acidaemia, [AbgReason('s1.acidaemia', p)]);
    if (v.ph > AbgRules.phHigh) return AbgStep(AbgAcidity.alkalaemia, [AbgReason('s1.alkalaemia', p)]);
    return AbgStep(AbgAcidity.normal, [
      AbgReason('s1.normal', p),
      // pH طبيعي لا يعني غازات طبيعية
      if (!_normalGas(v))
        AbgReason('s1.normal_gas_abnormal', {'paco2': AbgParam.pressure(v.paco2), 'hco3': AbgParam.conc(v.hco3)}),
    ]);
  }

  static bool _normalGas(AbgValues v) =>
      v.paco2 >= AbgRules.paco2Low &&
      v.paco2 <= AbgRules.paco2High &&
      v.hco3 >= AbgRules.hco3Low &&
      v.hco3 <= AbgRules.hco3High;

  // ---- 2 ----
  AbgStep<AbgPrimary> _primary(AbgValues v, AbgAcidity acidity) {
    final p = {
      'ph': AbgParam.ph(v.ph),
      'paco2': AbgParam.pressure(v.paco2),
      'hco3': AbgParam.conc(v.hco3),
      'paco2Low': const AbgParam.pressure(AbgRules.paco2Low),
      'paco2High': const AbgParam.pressure(AbgRules.paco2High),
      'hco3Low': const AbgParam.conc(AbgRules.hco3Low),
      'hco3High': const AbgParam.conc(AbgRules.hco3High),
    };
    final pre = <AbgReason>[];
    var side = acidity;
    if (acidity == AbgAcidity.normal) {
      if (_normalGas(v)) return AbgStep(AbgPrimary.none, [AbgReason('s2.none', p)]);
      // pH طبيعي وقيم غير طبيعية: الجهة بالمقارنة مع 7.40 (حالات «pH شبه طبيعي» في المستوى 3)
      side = v.ph < AbgRules.phSideRef ? AbgAcidity.acidaemia : AbgAcidity.alkalaemia;
      pre.add(AbgReason('s2.normal_ph_side', {...p, 'ref': const AbgParam.ph(AbgRules.phSideRef)}));
    }
    if (side == AbgAcidity.acidaemia) {
      final resp = v.paco2 > AbgRules.paco2High;
      final met = v.hco3 < AbgRules.hco3Low;
      if (resp && met) return AbgStep(AbgPrimary.mixedAcidosis, [...pre, AbgReason('s2.mixed_acidosis', p)]);
      if (resp) return AbgStep(AbgPrimary.respiratoryAcidosis, [...pre, AbgReason('s2.resp_acidosis', p)]);
      if (met) return AbgStep(AbgPrimary.metabolicAcidosis, [...pre, AbgReason('s2.met_acidosis', p)]);
      // القيمتان داخل الطبيعي: الأكبر انحرافًا نسبيًا باتجاه الحموضة
      final r = (v.paco2 - AbgRules.paco2Ref) / AbgRules.paco2Ref;
      final m = (AbgRules.hco3Ref - v.hco3) / AbgRules.hco3Ref;
      return r >= m
          ? AbgStep(AbgPrimary.respiratoryAcidosis, [...pre, AbgReason('s2.borderline', p)])
          : AbgStep(AbgPrimary.metabolicAcidosis, [...pre, AbgReason('s2.borderline', p)]);
    }
    final resp = v.paco2 < AbgRules.paco2Low;
    final met = v.hco3 > AbgRules.hco3High;
    if (resp && met) return AbgStep(AbgPrimary.mixedAlkalosis, [...pre, AbgReason('s2.mixed_alkalosis', p)]);
    if (resp) return AbgStep(AbgPrimary.respiratoryAlkalosis, [...pre, AbgReason('s2.resp_alkalosis', p)]);
    if (met) return AbgStep(AbgPrimary.metabolicAlkalosis, [...pre, AbgReason('s2.met_alkalosis', p)]);
    final r = (AbgRules.paco2Ref - v.paco2) / AbgRules.paco2Ref;
    final m = (v.hco3 - AbgRules.hco3Ref) / AbgRules.hco3Ref;
    return r >= m
        ? AbgStep(AbgPrimary.respiratoryAlkalosis, [...pre, AbgReason('s2.borderline', p)])
        : AbgStep(AbgPrimary.metabolicAlkalosis, [...pre, AbgReason('s2.borderline', p)]);
  }

  // ---- 3 ----
  AbgStep<AbgCompensation>? _compensation(AbgValues v, AbgPrimary primary) {
    switch (primary) {
      case AbgPrimary.none:
        return null;
      case AbgPrimary.mixedAcidosis:
      case AbgPrimary.mixedAlkalosis:
        return AbgStep(AbgCompensation.bothPrimary, [
          AbgReason('s3.both_primary', {'paco2': AbgParam.pressure(v.paco2), 'hco3': AbgParam.conc(v.hco3)}),
        ]);
      case AbgPrimary.metabolicAcidosis:
        final exp = AbgRules.wintersExpected(v.hco3);
        final lo = exp - AbgRules.wintersTolerance;
        final hi = exp + AbgRules.wintersTolerance;
        final p = {
          'hco3': AbgParam.conc(v.hco3),
          'exp': AbgParam.pressure(exp),
          'lo': AbgParam.pressure(lo),
          'hi': AbgParam.pressure(hi),
          'paco2': AbgParam.pressure(v.paco2),
        };
        if (v.paco2 > hi) return AbgStep(AbgCompensation.plusRespAcidosis, [AbgReason('s3.winters_high', p)]);
        if (v.paco2 < lo) return AbgStep(AbgCompensation.plusRespAlkalosis, [AbgReason('s3.winters_low', p)]);
        return AbgStep(AbgCompensation.appropriate, [AbgReason('s3.winters_ok', p)]);
      case AbgPrimary.metabolicAlkalosis:
        final (bLo, bHi) = AbgRules.metAlkBand(v.hco3);
        final lo = bLo - AbgRules.metAlkTolerance;
        final hi = bHi + AbgRules.metAlkTolerance;
        final p = {
          'hco3': AbgParam.conc(v.hco3),
          'dh': AbgParam.conc(v.hco3 - AbgRules.hco3Ref),
          'bLo': AbgParam.pressure(bLo),
          'bHi': AbgParam.pressure(bHi),
          'lo': AbgParam.pressure(lo),
          'hi': AbgParam.pressure(hi),
          'paco2': AbgParam.pressure(v.paco2),
          'cap': const AbgParam.pressure(AbgRules.metAlkMaxPaco2),
        };
        if (v.paco2 > hi) return AbgStep(AbgCompensation.plusRespAcidosis, [AbgReason('s3.metalk_high', p)]);
        if (v.paco2 < lo) return AbgStep(AbgCompensation.plusRespAlkalosis, [AbgReason('s3.metalk_low', p)]);
        return AbgStep(AbgCompensation.appropriate, [AbgReason('s3.metalk_ok', p)]);
      case AbgPrimary.respiratoryAcidosis:
        final (aLo, aHi) = AbgRules.respAcidBand(v.paco2, AbgRules.respAcidAcuteLow, AbgRules.respAcidAcuteHigh);
        final (cLo, cHi) = AbgRules.respAcidBand(v.paco2, AbgRules.respAcidChronicLow, AbgRules.respAcidChronicHigh);
        final p = _respParams(v, aLo, aHi, cLo, cHi, v.paco2 - AbgRules.paco2Ref,
            low: aLo - AbgRules.respTolerance, high: cHi + AbgRules.respTolerance, mid: (aHi + cLo) / 2);
        if (v.hco3 < aLo - AbgRules.respTolerance) {
          return AbgStep(AbgCompensation.plusMetAcidosis, [AbgReason('s3.racid_plus_met_acid', p)]);
        }
        if (v.hco3 > cHi + AbgRules.respTolerance) {
          return AbgStep(AbgCompensation.plusMetAlkalosis, [AbgReason('s3.racid_plus_met_alk', p)]);
        }
        return v.hco3 <= (aHi + cLo) / 2
            ? AbgStep(AbgCompensation.acute, [AbgReason('s3.racid_acute', p)])
            : AbgStep(AbgCompensation.chronic, [AbgReason('s3.racid_chronic', p)]);
      case AbgPrimary.respiratoryAlkalosis:
        final (aLo, aHi) = AbgRules.respAlkBand(v.paco2, AbgRules.respAlkAcuteLow, AbgRules.respAlkAcuteHigh);
        final (cLo, cHi) = AbgRules.respAlkBand(v.paco2, AbgRules.respAlkChronicLow, AbgRules.respAlkChronicHigh);
        final p = _respParams(v, aLo, aHi, cLo, cHi, AbgRules.paco2Ref - v.paco2,
            low: cLo - AbgRules.respTolerance, high: aHi + AbgRules.respTolerance, mid: (aLo + cHi) / 2);
        if (v.hco3 > aHi + AbgRules.respTolerance) {
          return AbgStep(AbgCompensation.plusMetAlkalosis, [AbgReason('s3.ralk_plus_met_alk', p)]);
        }
        if (v.hco3 < cLo - AbgRules.respTolerance) {
          return AbgStep(AbgCompensation.plusMetAcidosis, [AbgReason('s3.ralk_plus_met_acid', p)]);
        }
        return v.hco3 >= (aLo + cHi) / 2
            ? AbgStep(AbgCompensation.acute, [AbgReason('s3.ralk_acute', p)])
            : AbgStep(AbgCompensation.chronic, [AbgReason('s3.ralk_chronic', p)]);
    }
  }

  Map<String, AbgParam> _respParams(AbgValues v, double aLo, double aHi, double cLo, double cHi, double dp,
          {required double low, required double high, required double mid}) =>
      {
        'paco2': AbgParam.pressure(v.paco2),
        'dp': AbgParam.pressure(dp),
        'hco3': AbgParam.conc(v.hco3),
        'aLo': AbgParam.conc(aLo),
        'aHi': AbgParam.conc(aHi),
        'cLo': AbgParam.conc(cLo),
        'cHi': AbgParam.conc(cHi),
        'low': AbgParam.conc(low),
        'high': AbgParam.conc(high),
        'mid': AbgParam.conc(mid),
      };

  // ---- 4 ----
  AbgGap _gap(AbgValues v) {
    final ag = AbgRules.anionGap(v.na, v.cl, v.hco3);
    final reasons = <AbgReason>[
      AbgReason('s4.ag', {
        'na': AbgParam.conc(v.na),
        'cl': AbgParam.conc(v.cl),
        'hco3': AbgParam.conc(v.hco3),
        'ag': AbgParam.number(ag),
      }),
    ];
    double? corrected;
    final alb = v.albumin;
    if (alb != null) {
      corrected = AbgRules.correctedAnionGap(ag, alb);
      reasons.add(AbgReason('s4.ag_corrected', {
        'alb': AbgParam.number(alb),
        'ag': AbgParam.number(ag),
        'agc': AbgParam.number(corrected),
      }));
    }
    final used = corrected ?? ag;
    final high = used > AbgRules.agHigh;
    reasons.add(AbgReason(high ? 's4.high' : 's4.normal', {
      'used': AbgParam.number(used),
      'agHigh': const AbgParam.number(AbgRules.agHigh),
    }));
    return AbgGap(ag: ag, corrected: corrected, gapClass: high ? AbgGapClass.high : AbgGapClass.normal, reasons: reasons);
  }

  // ---- 5 ----
  AbgStep<AbgDiagnosis> _diagnosis(AbgAcidity acidity, AbgPrimary primary, AbgCompensation? comp, AbgGap gap) {
    final metAcid = primary == AbgPrimary.metabolicAcidosis ||
        primary == AbgPrimary.mixedAcidosis ||
        comp == AbgCompensation.plusMetAcidosis;
    final metAlk = primary == AbgPrimary.metabolicAlkalosis ||
        primary == AbgPrimary.mixedAlkalosis ||
        comp == AbgCompensation.plusMetAlkalosis;
    final met = metAcid
        ? (gap.gapClass == AbgGapClass.high ? AbgMet.acidosisHighAg : AbgMet.acidosisNormalAg)
        : (metAlk ? AbgMet.alkalosis : AbgMet.none);

    final AbgResp resp;
    switch (primary) {
      case AbgPrimary.respiratoryAcidosis:
        resp = switch (comp) {
          AbgCompensation.acute => AbgResp.acidosisAcute,
          AbgCompensation.chronic => AbgResp.acidosisChronic,
          _ => AbgResp.acidosis, // مع اضطراب استقلابي: التوقيت غير محدَّد
        };
      case AbgPrimary.respiratoryAlkalosis:
        resp = switch (comp) {
          AbgCompensation.acute => AbgResp.alkalosisAcute,
          AbgCompensation.chronic => AbgResp.alkalosisChronic,
          _ => AbgResp.alkalosis,
        };
      case AbgPrimary.mixedAcidosis:
        resp = AbgResp.acidosis;
      case AbgPrimary.mixedAlkalosis:
        resp = AbgResp.alkalosis;
      default:
        resp = switch (comp) {
          AbgCompensation.plusRespAcidosis => AbgResp.acidosis,
          AbgCompensation.plusRespAlkalosis => AbgResp.alkalosis,
          _ => AbgResp.none,
        };
    }
    final dx = AbgDiagnosis(met, resp);
    return AbgStep(dx, [
      AbgReason('s5.final', {'dx': AbgParam.dx(dx)}),
      // الدرس: pH طبيعي واضطرابان متعاكسان
      if (acidity == AbgAcidity.normal && dx.isMixed) const AbgReason('s5.normal_ph_mixed'),
      // AG مرتفع بلا حماض استقلابي ظاهر: تنبيه فقط (يحتاج delta ratio، خارج هذا المدرّب)
      if (!met.isAcidosis && gap.gapClass == AbgGapClass.high)
        AbgReason('s5.high_ag_note', {'used': AbgParam.number(gap.used)}),
    ]);
  }
}
