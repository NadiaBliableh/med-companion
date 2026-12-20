// قواعد ABG: كل رقم هنا له مدخل بنفس المعرّف في assets/abg_trainer/sources.json
// (المصدر، الاقتباس، needs_review). اختبار abg_trainer_test يتأكد أن القيمتين متطابقتان.
// Dart صافٍ: لا Flutter، فيُختبر وحده.
import 'dart:math' as math;

class AbgRules {
  AbgRules._();

  // ---- الحدود الطبيعية (sources.json: values[].id) ----
  static const double phLow = 7.35; // ph_low
  static const double phHigh = 7.45; // ph_high
  static const double paco2Low = 35; // paco2_low (mmHg) — needs_review
  static const double paco2High = 45; // paco2_high (mmHg) — needs_review
  static const double hco3Low = 22; // hco3_low (mmol/L)
  static const double hco3High = 26; // hco3_high (mmol/L): كتيّب «6 Easy Steps» للطلاب؛ البديل 29 في sources.json

  /// pH طبيعي مع غازات غير طبيعية: الجهة تُحدَّد بالمقارنة مع 7.40.
  static const double phSideRef = 7.40; // ph_side_ref — needs_review

  /// نقطة الصفر لحساب التعويض المتوقع.
  static const double paco2Ref = 40; // paco2_ref
  static const double hco3Ref = 24; // hco3_ref — needs_review

  // ---- التعويض ----
  /// Winter's: PaCO2 المتوقع = 1.5 × HCO3 + 8 ± 2 (mmHg).
  static const double wintersSlope = 1.5; // winters_slope
  static const double wintersIntercept = 8; // winters_intercept
  static const double wintersTolerance = 2; // winters_tolerance

  /// Metabolic alkalosis: PaCO2 يرتفع 0.6–0.75 mmHg لكل 1 mmol/L زيادة في HCO3.
  static const double metAlkSlopeLow = 0.6; // metalk_slope_low
  static const double metAlkSlopeHigh = 0.75; // metalk_slope_high
  static const double metAlkTolerance = 2; // metalk_tolerance — needs_review (قرار فريق)
  static const double metAlkMaxPaco2 = 55; // metalk_max_paco2

  /// تغيّر HCO3 (mmol/L) لكل 10 mmHg تغيّر في PaCO2.
  static const double respAcidAcuteLow = 1; // racid_acute_low
  static const double respAcidAcuteHigh = 2; // racid_acute_high
  static const double respAcidChronicLow = 3; // racid_chronic_low
  static const double respAcidChronicHigh = 4; // racid_chronic_high
  static const double respAlkAcuteLow = 1; // ralk_acute_low
  static const double respAlkAcuteHigh = 2; // ralk_acute_high
  static const double respAlkChronicLow = 4; // ralk_chronic_low — needs_review
  static const double respAlkChronicHigh = 5; // ralk_chronic_high — needs_review
  static const double respTolerance = 2; // resp_tolerance — needs_review (قرار فريق)

  // ---- Anion gap ----
  static const double agHigh = 12; // ag_high — needs_review (يختلف بين المختبرات)
  static const double albuminRef = 40; // albumin_ref (g/L)
  static const double albuminFactor = 0.25; // albumin_factor (لكل 1 g/L)

  // ---- Henderson–Hasselbalch والوحدات ----
  static const double hhPk = 6.1; // hh_pk
  static const double hhSolubility = 0.03; // hh_solubility (mmol/L/mmHg) — needs_review
  static const double pascalPerMmHg = 133.322387415; // pa_per_mmhg

  static double get mmHgPerKpa => 1000 / pascalPerMmHg;
  static double kpaToMmHg(double kpa) => kpa * mmHgPerKpa;
  static double mmHgToKpa(double mmHg) => mmHg / mmHgPerKpa;

  /// pH = 6.1 + log10(HCO3 / (0.03 × PaCO2)).
  static double hendersonHasselbalch(double hco3, double paco2MmHg) =>
      hhPk + math.log(hco3 / (hhSolubility * paco2MmHg)) / math.ln10;

  // ---- الحسابات ----
  static double wintersExpected(double hco3) => wintersSlope * hco3 + wintersIntercept;

  static double anionGap(double na, double cl, double hco3) => na - (cl + hco3);

  /// AG + 0.25 × (40 − albumin g/L).
  static double correctedAnionGap(double ag, double albumin) => ag + albuminFactor * (albuminRef - albumin);

  /// مدى HCO3 المتوقّع لـrespiratory acidosis (low, high) لمعاملين لكل 10 mmHg.
  static (double, double) respAcidBand(double paco2, double perTenLow, double perTenHigh) {
    final d = (paco2 - paco2Ref) / 10;
    return (hco3Ref + perTenLow * d, hco3Ref + perTenHigh * d);
  }

  /// مدى HCO3 المتوقّع لـrespiratory alkalosis (low, high).
  static (double, double) respAlkBand(double paco2, double perTenLow, double perTenHigh) {
    final d = (paco2Ref - paco2) / 10;
    return (hco3Ref - perTenHigh * d, hco3Ref - perTenLow * d);
  }

  /// مدى PaCO2 المتوقّع في metabolic alkalosis قبل السماحية (low, high).
  static (double, double) metAlkBand(double hco3) {
    final d = hco3 - hco3Ref;
    return (paco2Ref + metAlkSlopeLow * d, paco2Ref + metAlkSlopeHigh * d);
  }
}
