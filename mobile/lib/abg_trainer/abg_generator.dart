// مولّد حالات ABG من seed. Dart صافٍ.
//
// الفكرة: لكل نوع (AbgKind) نسحب PaCO2 وHCO3 من القاعدة التي تعرّف هذا النوع (Winter's، أو
// تغيّر HCO3 لكل 10 mmHg...)، ثم pH من Henderson–Hasselbalch على القيم المقرّبة كما تُعرض،
// ثم الكهارل من anion gap مقصود. الحالة تُقبل فقط إذا كانت «واضحة»: كل قيمة بعيدة عن حدّ
// القرار بهامش (AbgClarity)، فلا يتغيّر الجواب بتقريب رقم أو بالتحويل إلى kPa.
// المولّد لا يستدعي المفسِّر: الاختبارات تتأكد أن المفسِّر يجد التشخيص وحده.
import 'dart:math' as math;

import 'abg_models.dart';
import 'abg_rules.dart';

/// PRNG صغير بعمليات 32-bit فقط (عدّاد + خلط murmur3 fmix32): نفس التسلسل على الهاتف
/// والويب (dart:math Random لا يَعِد بذلك)، وseeds متجاورة تعطي حالات مستقلة.
class AbgRng {
  AbgRng(int seed) : _s = _fmix(seed & 0xFFFFFFFF);

  int _s;

  /// ضرب 32-bit مقطوع، آمن على الويب (كل ناتج وسيط < 2^53).
  static int _mul32(int a, int b) {
    final lo = (a & 0xFFFF) * b;
    final hi = (((a >> 16) & 0xFFFF) * b) & 0xFFFF;
    return (lo + hi * 0x10000) & 0xFFFFFFFF;
  }

  static int _fmix(int h) {
    h = (h ^ (h >> 16)) & 0xFFFFFFFF;
    h = _mul32(h, 0x85EBCA6B);
    h = (h ^ (h >> 13)) & 0xFFFFFFFF;
    h = _mul32(h, 0xC2B2AE35);
    return (h ^ (h >> 16)) & 0xFFFFFFFF;
  }

  int nextU32() {
    _s = (_s + 0x9E3779B9) & 0xFFFFFFFF;
    return _fmix(_s);
  }

  /// [0, 1)
  double nextDouble() => nextU32() / 4294967296.0;

  double uniform(double a, double b) => a + (b - a) * nextDouble();

  /// عدد صحيح في [a, b] (الطرفان داخلان).
  int intIn(int a, int b) => a + (nextDouble() * (b - a + 1)).floor().clamp(0, b - a);

  bool chance(double p) => nextDouble() < p;

  T pick<T>(List<T> items) => items[intIn(0, items.length - 1)];
}

/// هوامش الوضوح: الحالة المولَّدة تبتعد عن كل حدّ قرار بهذه المسافة على الأقل.
/// ليست أرقامًا طبية، بل قرار تصميم للتمارين (sources.json: generator_*).
class AbgClarity {
  AbgClarity._();
  static const double phMargin = 0.02; // pH ≤ 7.33 أو ≥ 7.47
  static const double paco2Margin = 2; // mmHg بعيدًا عن 35 و45
  static const double hco3Margin = 2; // mmol/L بعيدًا عن 22 و26
  static const double compInside = 0.5; // «مناسب» = داخل المدى بهامش 0.5 من حافة السماحية
  static const double compOutside = 1.5; // «غير مناسب» = خارج السماحية بـ1.5 على الأقل
  static const double timingMargin = 1; // acute/chronic: بعيدًا عن منتصف المسافة بين المديين
  static const double agNormalMax = 10.5; // AG (المصحّح) الطبيعي في التمارين ≤ 10.5
  static const double agHighMin = 15.5; // AG المرتفع ≥ 15.5 (الحد 12)

  /// «pH شبه طبيعي» (حُماض استقلابي + قُلاء تنفسي): داخل 7.35–7.45 بهامش 0.01، وتحت 7.40
  /// فتشير قاعدة 7.40 إلى الجهة الحمضية (أعلى منها غير ممكن بهذه الهوامش).
  static const double normalPhMin = 7.36, normalPhMax = 7.39;

  // نطاقات واقعية للقيم المولّدة (sources.json: generator_ranges، needs_review)
  static const double phMin = 7.00, phMax = 7.65;
  static const double paco2Min = 20, paco2Max = 85; // mmHg
  static const double hco3Min = 8, hco3Max = 45; // mmol/L
  static const int naMin = 134, naMax = 146;
  static const int clMin = 85, clMax = 120;
  static const int albuminMin = 20, albuminMax = 45;
  static const double albuminShownChance = 0.5; // المستوى 2 و3 فقط
}

class AbgGenerator {
  const AbgGenerator();

  static const int maxTries = 2000;

  /// في المستوى 3 نسبة الحالات المختلطة (الباقي بسيط، حتى لا يفترض الطالب أن كل شيء مختلط).
  static const double mixedShare = 0.6;

  AbgCase generate({required AbgLevel level, required int seed, AbgKind? kind}) {
    if (kind != null && !kind.generated) {
      throw ArgumentError.value(kind.code, 'kind', 'not generated (see AbgKind.notGenerated)');
    }
    final rng = AbgRng(seed);
    final k = kind ?? _pickKind(level, rng);
    for (var i = 0; i < maxTries; i++) {
      final v = _try(k, level, rng);
      if (v != null) return AbgCase(seed: seed, level: level, kind: k, values: v);
    }
    throw StateError('no clear ${k.code} case for seed $seed'); // الاختبارات تضمن ألا يحدث
  }

  AbgKind _pickKind(AbgLevel level, AbgRng rng) {
    if (level != AbgLevel.mixed) return rng.pick(AbgKind.simpleKinds);
    return rng.chance(mixedShare) ? rng.pick(AbgKind.mixedKinds) : rng.pick(AbgKind.simpleKinds);
  }

  AbgValues? _try(AbgKind kind, AbgLevel level, AbgRng rng) {
    final gas = _gas(kind, rng);
    if (gas == null) return null;
    final (paco2, hco3) = gas;
    if (paco2 < AbgClarity.paco2Min || paco2 > AbgClarity.paco2Max) return null;
    if (hco3 < AbgClarity.hco3Min || hco3 > AbgClarity.hco3Max) return null;
    final ph = _round2(AbgRules.hendersonHasselbalch(hco3, paco2));
    if (ph < AbgClarity.phMin || ph > AbgClarity.phMax) return null;
    switch (intendedAcidity(kind)) {
      case AbgAcidity.acidaemia:
        if (ph > AbgRules.phLow - AbgClarity.phMargin + 1e-9) return null;
      case AbgAcidity.alkalaemia:
        if (ph < AbgRules.phHigh + AbgClarity.phMargin - 1e-9) return null;
      case AbgAcidity.normal:
        if (ph < AbgClarity.normalPhMin - 1e-9 || ph > AbgClarity.normalPhMax + 1e-9) return null;
    }
    return _electrolytes(kind, level, rng, ph, paco2, hco3);
  }

  /// جهة pH المقصودة لكل نوع. المختلطة اختيرت بحيث يكون الاتجاه ممكنًا بهوامش واضحة.
  static AbgAcidity intendedAcidity(AbgKind k) => switch (k) {
        AbgKind.metAcidHighAg ||
        AbgKind.metAcidNormalAg ||
        AbgKind.respAcidAcute ||
        AbgKind.respAcidChronic ||
        AbgKind.mixHagRespAcid ||
        AbgKind.mixNagRespAcid =>
          AbgAcidity.acidaemia,
        AbgKind.mixHagRespAlk || AbgKind.mixNagRespAlk => AbgAcidity.normal,
        _ => AbgAcidity.alkalaemia,
      };

  /// (PaCO2 mmHg, HCO3) أعداد صحيحة كما تُعرض، أو null إذا لم تكن الحالة واضحة.
  (double, double)? _gas(AbgKind kind, AbgRng rng) {
    switch (kind) {
      case AbgKind.metAcidHighAg:
      case AbgKind.metAcidNormalAg:
        final h = rng.intIn(8, 17).toDouble(); // HCO3 8 ← Winter's 20 mmHg، أدنى PaCO2 مسموح
        final exp = AbgRules.wintersExpected(h);
        final p = exp + rng.uniform(-1.5, 1.5);
        final pr = p.roundToDouble();
        if ((pr - exp).abs() > AbgRules.wintersTolerance - AbgClarity.compInside) return null;
        if (pr > AbgRules.paco2High - AbgClarity.paco2Margin) return null;
        return (pr, h);

      case AbgKind.metAlk:
        final h = rng.intIn(31, 45).toDouble();
        final (lo, hi) = AbgRules.metAlkBand(h);
        final pr = (40 + rng.uniform(AbgRules.metAlkSlopeLow, AbgRules.metAlkSlopeHigh) * (h - 24)).roundToDouble();
        final slack = AbgRules.metAlkTolerance - AbgClarity.compInside;
        if (pr < lo - slack || pr > hi + slack) return null;
        if (pr > AbgRules.metAlkMaxPaco2) return null;
        if (pr < AbgRules.paco2Low + AbgClarity.paco2Margin) return null;
        return (pr, h);

      case AbgKind.respAcidAcute:
      case AbgKind.respAcidChronic:
        final p = rng.intIn(52, 85).toDouble();
        final (aLo, aHi) = AbgRules.respAcidBand(p, AbgRules.respAcidAcuteLow, AbgRules.respAcidAcuteHigh);
        final (cLo, cHi) = AbgRules.respAcidBand(p, AbgRules.respAcidChronicLow, AbgRules.respAcidChronicHigh);
        final mid = (aHi + cLo) / 2;
        final acute = kind == AbgKind.respAcidAcute;
        final k = acute
            ? rng.uniform(AbgRules.respAcidAcuteLow, AbgRules.respAcidAcuteHigh)
            : rng.uniform(AbgRules.respAcidChronicLow, AbgRules.respAcidChronicHigh);
        final h = (24 + k * (p - 40) / 10).roundToDouble();
        if (acute && (h < aLo - AbgClarity.compInside || h > mid - AbgClarity.timingMargin)) return null;
        if (!acute && (h > cHi + AbgClarity.compInside || h < mid + AbgClarity.timingMargin)) return null;
        if (h < AbgRules.hco3Low + AbgClarity.hco3Margin) return null;
        return (p, h);

      case AbgKind.respAlkAcute:
      case AbgKind.respAlkChronic:
        final acute = kind == AbgKind.respAlkAcute;
        final p = (acute ? rng.intIn(20, 32) : rng.intIn(20, 30)).toDouble();
        final (aLo, aHi) = AbgRules.respAlkBand(p, AbgRules.respAlkAcuteLow, AbgRules.respAlkAcuteHigh);
        final (cLo, cHi) = AbgRules.respAlkBand(p, AbgRules.respAlkChronicLow, AbgRules.respAlkChronicHigh);
        final mid = (aLo + cHi) / 2;
        final k = acute
            ? rng.uniform(AbgRules.respAlkAcuteLow, AbgRules.respAlkAcuteHigh)
            : rng.uniform(AbgRules.respAlkChronicLow, AbgRules.respAlkChronicHigh);
        final h = (24 - k * (40 - p) / 10).roundToDouble();
        if (acute && (h > aHi + AbgClarity.compInside || h < mid + AbgClarity.timingMargin)) return null;
        if (!acute && (h < cLo - AbgClarity.compInside || h > mid - AbgClarity.timingMargin)) return null;
        if (h > AbgRules.hco3High - AbgClarity.hco3Margin) return null;
        return (p, h);

      case AbgKind.mixHagRespAcid:
      case AbgKind.mixNagRespAcid:
        // PaCO2 أعلى من Winter's: إمّا ≤ 43 (استقلابي أولي) أو ≥ 47 (المكوّنان أوليّان).
        final h = rng.intIn(8, 18).toDouble();
        final from = (AbgRules.wintersExpected(h) + AbgRules.wintersTolerance + AbgClarity.compOutside).ceil();
        if (from > 75) return null;
        final p = rng.intIn(from, 75).toDouble();
        if ((p - AbgRules.paco2High).abs() < AbgClarity.paco2Margin) return null;
        return (p, h);

      case AbgKind.mixHagRespAlk:
        // pH شبه طبيعي: HCO3 منخفض بوضوح (≤ 20)، وPaCO2 منخفض بوضوح (≤ 33) وأقل من Winter's.
        final h = rng.intIn(12, 20).toDouble();
        final to = math.min((AbgRules.wintersExpected(h) - AbgRules.wintersTolerance - AbgClarity.compOutside).floor(),
            (AbgRules.paco2Low - AbgClarity.paco2Margin).floor());
        if (to < AbgClarity.paco2Min) return null;
        return (rng.intIn(AbgClarity.paco2Min.toInt(), to).toDouble(), h);

      case AbgKind.mixNagRespAlk:
        return null; // لا يُولَّد (AbgKind.notGenerated): generate() يرفضه قبل الوصول هنا

      case AbgKind.mixMetAlkRespAcid:
        // استقلابي أولي (pH قلوي)، PaCO2 فوق المتوقّع.
        final h = rng.intIn(34, 45).toDouble();
        final (_, hi) = AbgRules.metAlkBand(h);
        final from = (hi + AbgRules.metAlkTolerance + AbgClarity.compOutside).ceil();
        if (from > 80) return null;
        return (rng.intIn(from, 80).toDouble(), h);

      case AbgKind.mixMetAlkRespAlk:
        // PaCO2 دون المتوقّع: إمّا 37–43 (استقلابي أولي) أو ≤ 33 (المكوّنان أوليّان). لا نتجاوز
        // 43 حتى لا يُسمّى PaCO2 فوق الطبيعي «قُلاء تنفسي» (صحيح بالمعادلة لكنه مربك للتعلّم).
        final h = rng.intIn(31, 45).toDouble();
        final (lo, _) = AbgRules.metAlkBand(h);
        final to = math.min((lo - AbgRules.metAlkTolerance - AbgClarity.compOutside).floor(),
            (AbgRules.paco2High - AbgClarity.paco2Margin).floor());
        if (to < 24) return null;
        final p = rng.intIn(24, to).toDouble();
        if ((p - AbgRules.paco2Low).abs() < AbgClarity.paco2Margin) return null;
        return (p, h);
    }
  }

  /// Na وCl (وalbumin أحيانًا) من anion gap مقصود.
  AbgValues? _electrolytes(AbgKind kind, AbgLevel level, AbgRng rng, double ph, double paco2, double hco3) {
    final albumin = level != AbgLevel.simple && rng.chance(AbgClarity.albuminShownChance)
        ? rng.intIn(AbgClarity.albuminMin, AbgClarity.albuminMax).toDouble()
        : null;
    for (var i = 0; i < 20; i++) {
      final na = rng.intIn(AbgClarity.naMin, AbgClarity.naMax).toDouble();
      // AG المقصود بعد التصحيح، ثم AG الخام الذي يعطيه
      final target = kind.highAg ? rng.uniform(16, 30) : rng.uniform(5, 10);
      final correction = albumin == null ? 0.0 : AbgRules.albuminFactor * (AbgRules.albuminRef - albumin);
      final raw = (target - correction).roundToDouble();
      if (raw < 3) continue;
      final used = raw + correction;
      if (kind.highAg ? used < AbgClarity.agHighMin : used > AbgClarity.agNormalMax) continue;
      final cl = na - hco3 - raw;
      if (cl < AbgClarity.clMin || cl > AbgClarity.clMax) continue;
      return AbgValues(ph: ph, paco2: paco2, hco3: hco3, na: na, cl: cl, albumin: albumin);
    }
    return null;
  }

  static double _round2(double v) => (v * 100).roundToDouble() / 100;
}
