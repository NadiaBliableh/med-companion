// ABG Trainer: المولّد + المفسِّر (property-based) + أمثلة منشورة + التصحيح + المحتوى + شاشة.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/abg_trainer/abg_generator.dart';
import 'package:mobile/abg_trainer/abg_interpreter.dart';
import 'package:mobile/abg_trainer/abg_models.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/abg_trainer/abg_rules.dart';
import 'package:mobile/abg_trainer/abg_scoring.dart';
import 'package:mobile/abg_trainer/abg_screens.dart';
import 'package:mobile/l10n/app_language.dart';

/// يقرأ ملفات assets الحقيقية من القرص.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

const _gen = AbgGenerator();
const _interp = AbgInterpreter();
const _perKind = 10000;

/// الاضطراب الأولي المقبول لكل نوع (المختلط قد يظهر بطريقتين حسب PaCO2).
Set<AbgPrimary> _primaries(AbgKind k) => switch (k) {
      AbgKind.metAcidHighAg || AbgKind.metAcidNormalAg => {AbgPrimary.metabolicAcidosis},
      AbgKind.metAlk => {AbgPrimary.metabolicAlkalosis},
      AbgKind.respAcidAcute || AbgKind.respAcidChronic => {AbgPrimary.respiratoryAcidosis},
      AbgKind.respAlkAcute || AbgKind.respAlkChronic => {AbgPrimary.respiratoryAlkalosis},
      AbgKind.mixHagRespAcid || AbgKind.mixNagRespAcid => {AbgPrimary.metabolicAcidosis, AbgPrimary.mixedAcidosis},
      AbgKind.mixHagRespAlk || AbgKind.mixNagRespAlk => {AbgPrimary.metabolicAcidosis},
      AbgKind.mixMetAlkRespAcid => {AbgPrimary.metabolicAlkalosis},
      AbgKind.mixMetAlkRespAlk => {AbgPrimary.metabolicAlkalosis, AbgPrimary.mixedAlkalosis},
    };

AbgCompensation _compensation(AbgKind k, AbgPrimary p) {
  if (p.isMixed) return AbgCompensation.bothPrimary;
  return switch (k) {
    AbgKind.metAcidHighAg || AbgKind.metAcidNormalAg || AbgKind.metAlk => AbgCompensation.appropriate,
    AbgKind.respAcidAcute || AbgKind.respAlkAcute => AbgCompensation.acute,
    AbgKind.respAcidChronic || AbgKind.respAlkChronic => AbgCompensation.chronic,
    AbgKind.mixHagRespAcid || AbgKind.mixNagRespAcid || AbgKind.mixMetAlkRespAcid => AbgCompensation.plusRespAcidosis,
    AbgKind.mixHagRespAlk || AbgKind.mixNagRespAlk || AbgKind.mixMetAlkRespAlk => AbgCompensation.plusRespAlkalosis,
  };
}

/// جهة pH المتوقّعة (مكتوبة هنا مستقلة عن المولّد). حُماض استقلابي + قُلاء تنفسي = pH شبه طبيعي.
AbgAcidity _side(AbgKind k) {
  if (k == AbgKind.mixHagRespAlk || k == AbgKind.mixNagRespAlk) return AbgAcidity.normal;
  final acid = k.diagnosis.met.isAcidosis || k == AbgKind.respAcidAcute || k == AbgKind.respAcidChronic;
  return acid ? AbgAcidity.acidaemia : AbgAcidity.alkalaemia;
}

AbgGuide _guide() =>
    AbgGuide.fromJson(jsonDecode(File(AbgRepository.guideAsset).readAsStringSync()) as Map<String, dynamic>);

Map<String, dynamic> _sources() =>
    jsonDecode(File(AbgRepository.sourcesAsset).readAsStringSync()) as Map<String, dynamic>;

void main() {
  setUp(() => appLanguage.value = 'en');

  group('property: $_perKind generated cases per disorder', () {
    for (final kind in AbgKind.values.where((k) => k.generated)) {
      final level = kind.isMixed ? AbgLevel.mixed : AbgLevel.compensation;
      test('${kind.code}: interpreter recovers the diagnosis; values obey Henderson–Hasselbalch', () {
        final primaries = <AbgPrimary>{};
        var albumins = 0;
        for (var seed = 1; seed <= _perKind; seed++) {
          final c = _gen.generate(level: level, seed: seed, kind: kind);
          final v = c.values;
          final why = '${kind.code} seed $seed: $v';

          // Henderson–Hasselbalch: pH معروض بخانتين، فالفرق ≤ 0.005 (+ هامش أرقام عشرية)
          final hh = AbgRules.hendersonHasselbalch(v.hco3, v.paco2);
          expect((v.ph - hh).abs(), lessThanOrEqualTo(0.005 + 1e-9), reason: why);
          // نفس المعادلة بالـkPa (0.03 mmHg⁻¹ = 0.03 × 7.50062 kPa⁻¹)
          final hhKpa = AbgRules.hhPk +
              math.log(v.hco3 / (AbgRules.hhSolubility * AbgRules.mmHgPerKpa * v.paco2Kpa)) / math.ln10;
          expect((hh - hhKpa).abs(), lessThan(1e-9), reason: why);

          // نطاقات واقعية
          expect(v.ph, inInclusiveRange(7.00, 7.65), reason: why);
          expect(v.paco2, inInclusiveRange(20, 85), reason: why);
          expect(v.hco3, inInclusiveRange(8, 45), reason: why);
          expect(v.na, inInclusiveRange(134, 146), reason: why);
          expect(v.cl, inInclusiveRange(85, 120), reason: why);
          if (v.albumin != null) {
            albumins++;
            expect(v.albumin, inInclusiveRange(20, 45), reason: why);
          }
          // وضوح pH: بعيد عن الحدّين (شبه الطبيعي: 7.36–7.39، تحت 7.40)
          final side = _side(kind);
          switch (side) {
            case AbgAcidity.acidaemia:
              expect(v.ph, lessThanOrEqualTo(7.33 + 1e-9), reason: why);
            case AbgAcidity.alkalaemia:
              expect(v.ph, greaterThanOrEqualTo(7.47 - 1e-9), reason: why);
            case AbgAcidity.normal:
              expect(v.ph, inInclusiveRange(7.36, 7.39), reason: why);
              // PaCO2 منخفض وHCO3 منخفض، كلاهما بوضوح
              expect(v.paco2, lessThanOrEqualTo(AbgRules.paco2Low - 2), reason: why);
              expect(v.hco3, lessThanOrEqualTo(AbgRules.hco3Low - 2), reason: why);
          }
          // هوامش الخطوة 2: الحدّ الذي يقرّر في هذه الجهة بعيد بـ2 على الأقل (22/45 حمضي، 26/35 قلوي)
          if (side != AbgAcidity.alkalaemia) {
            expect((v.hco3 - AbgRules.hco3Low).abs(), greaterThanOrEqualTo(2), reason: why);
            expect((v.paco2 - AbgRules.paco2High).abs(), greaterThanOrEqualTo(2), reason: why);
          } else {
            expect((v.hco3 - AbgRules.hco3High).abs(), greaterThanOrEqualTo(2), reason: why);
            expect((v.paco2 - AbgRules.paco2Low).abs(), greaterThanOrEqualTo(2), reason: why);
          }

          // المفسِّر وحده يجد ما ولّده المولّد
          final r = _interp.interpret(v);
          expect(r.acidity.answer, side, reason: why);
          if (side == AbgAcidity.normal) {
            // الدرس يظهر في الخطوة 1 والخطوة 5
            expect(r.acidity.reasons.map((e) => e.id), contains('s1.normal_gas_abnormal'), reason: why);
            expect(r.primary.reasons.first.id, 's2.normal_ph_side', reason: why);
            expect(r.diagnosis.reasons.map((e) => e.id), contains('s5.normal_ph_mixed'), reason: why);
          }
          expect(_primaries(kind), contains(r.primary.answer), reason: why);
          primaries.add(r.primary.answer);
          expect(r.compensation?.answer, _compensation(kind, r.primary.answer), reason: why);
          expect(r.gap.gapClass, kind.highAg ? AbgGapClass.high : AbgGapClass.normal, reason: why);
          expect(r.diagnosis.answer, kind.diagnosis, reason: why);
          expect(r.diagnosis.answer.forLevel(c.level), c.expected, reason: why);
          // المستوى 1: نفس القيم، والتشخيص بلا توقيت
          expect(r.diagnosis.answer.forLevel(AbgLevel.simple), kind.diagnosis.forLevel(AbgLevel.simple));
          // كل خطوة لها سبب
          for (final step in [r.acidity.reasons, r.primary.reasons, r.gap.reasons, r.diagnosis.reasons]) {
            expect(step, isNotEmpty, reason: why);
          }
        }
        // المختلط يظهر بشكليه (حيث ممكن)، والألبومين يظهر في حوالي نصف الحالات
        expect(primaries, _primaries(kind), reason: kind.code);
        expect(albumins, inInclusiveRange(_perKind * 0.4, _perKind * 0.6), reason: kind.code);
      });
    }

    test('kPa display keeps every decision: rounding to 0.1 kPa never changes the answer', () {
      for (final kind in AbgKind.values.where((k) => k.generated)) {
        for (var seed = 1; seed <= 2000; seed++) {
          final c = _gen.generate(level: AbgLevel.mixed, seed: seed, kind: kind);
          final v = c.values;
          final shown = AbgValues.kpa(
              ph: v.ph,
              paco2Kpa: double.parse(v.paco2Kpa.toStringAsFixed(1)),
              hco3: v.hco3,
              na: v.na,
              cl: v.cl,
              albumin: v.albumin);
          final a = _interp.interpret(v);
          final b = _interp.interpret(shown);
          expect(b.primary.answer, a.primary.answer, reason: '${kind.code} $seed');
          expect(b.compensation?.answer, a.compensation?.answer, reason: '${kind.code} $seed');
          expect(b.diagnosis.answer, a.diagnosis.answer, reason: '${kind.code} $seed');
        }
      }
    });

    test('same seed → same case; different seeds → different cases; levels pick their kinds', () {
      final a = _gen.generate(level: AbgLevel.mixed, seed: 42);
      final b = _gen.generate(level: AbgLevel.mixed, seed: 42);
      expect(a.kind, b.kind);
      expect(a.values.toString(), b.values.toString());
      expect(a.id, 'L3-42');

      final seen = <String>{};
      final kinds = {for (final l in AbgLevel.values) l: <AbgKind>{}};
      var mixed = 0;
      for (var s = 0; s < 3000; s++) {
        for (final l in AbgLevel.values) {
          final c = _gen.generate(level: l, seed: s);
          kinds[l]!.add(c.kind);
          if (l == AbgLevel.mixed) {
            seen.add(c.values.toString());
            if (c.kind.isMixed) mixed++;
          }
          if (l == AbgLevel.simple) expect(c.values.albumin, isNull);
        }
      }
      expect(seen.length, greaterThan(2500)); // متنوّعة
      expect(kinds[AbgLevel.simple], AbgKind.simpleKinds.toSet());
      expect(kinds[AbgLevel.compensation], AbgKind.simpleKinds.toSet());
      expect(kinds[AbgLevel.mixed], AbgKind.values.where((k) => k.generated).toSet());
      expect(mixed / 3000, closeTo(AbgGenerator.mixedShare, 0.05));
    });

    test('met acidosis + resp alkalosis: only as near-normal pH (high AG); normal AG not generated', () {
      expect(AbgKind.notGenerated, {AbgKind.mixNagRespAlk});
      expect(() => _gen.generate(level: AbgLevel.mixed, seed: 1, kind: AbgKind.mixNagRespAlk), throwsArgumentError);
      // القوة الغاشمة (كما في sources.json): مع PaCO2 ≥ 20 وPaCO2 أقل من Winter's بـ3.5، pH لا يخرج
      // عن 7.34–7.46 أبدًا، فلا حالة واضحة إلا بـpH شبه طبيعي
      for (var h = 4; h <= 30; h++) {
        for (var p = 20; p <= 60; p++) {
          final ph = (AbgRules.hendersonHasselbalch(h.toDouble(), p.toDouble()) * 100).round() / 100;
          // جهة حمضية (استقلابي أولي): PaCO2 أقل من Winter's بوضوح ← pH لا يصل 7.33
          final belowWinters = p <= AbgRules.wintersExpected(h.toDouble()) - AbgRules.wintersTolerance - 1.5;
          if (h <= 20 && belowWinters) expect(ph > 7.33, isTrue, reason: 'acid side h $h p $p');
          // جهة قلوية (تنفسي أولي): HCO3 أقل من مدى المزمن بوضوح ← pH لا يصل 7.47
          final (chronicLow, _) =
              AbgRules.respAlkBand(p.toDouble(), AbgRules.respAlkChronicLow, AbgRules.respAlkChronicHigh);
          if (p <= 33 && h <= chronicLow - AbgRules.respTolerance - 1.5) {
            expect(ph < 7.47, isTrue, reason: 'alkaline side h $h p $p');
          }
        }
      }
      // المستوى 3 يولّده فعلًا
      final kinds = {for (var s = 0; s < 2000; s++) _gen.generate(level: AbgLevel.mixed, seed: s).kind};
      expect(kinds, contains(AbgKind.mixHagRespAlk));
      // المفسِّر يجد نسخة normal AG أيضًا، وتبقى خيارًا في الخطوة 5 بالمستوى 3
      final r = _interp.interpret(const AbgValues(ph: 7.38, paco2: 23, hco3: 13, na: 140, cl: 119));
      expect(r.diagnosis.answer, AbgKind.mixNagRespAlk.diagnosis);
      expect(AbgScoring.diagnosesFor(AbgLevel.mixed), contains(AbgKind.mixNagRespAlk.diagnosis));
    });

    test('PRNG: 32-bit only and repeatable', () {
      final r1 = AbgRng(7), r2 = AbgRng(7);
      for (var i = 0; i < 1000; i++) {
        final x = r1.nextU32();
        expect(x, r2.nextU32());
        expect(x, inInclusiveRange(0, 0xFFFFFFFF));
      }
      final r = AbgRng(0);
      for (var i = 0; i < 1000; i++) {
        expect(r.intIn(3, 5), inInclusiveRange(3, 5));
      }
    });
  });

  group('published worked examples', () {
    // Hamilton PK et al. Understanding Acid-Base Disorders. Ulster Med J 2017;86(3):161-166 (PMC5849971).
    // القيم كما طُبعت (PaCO2 بالـkPa). نختبر ما تذكره المقالة صراحةً.
    final h1 = AbgValues.kpa(ph: 7.18, paco2Kpa: 2.1, hco3: 7, na: 138, cl: 95); // Case 1, septic shock
    final h2 = AbgValues.kpa(ph: 7.49, paco2Kpa: 5.8, hco3: 42, na: 142, cl: 85); // Case 2, diuretics
    final h3 = AbgValues.kpa(ph: 7.21, paco2Kpa: 11.1, hco3: 35, na: 140, cl: 94); // Case 3, COPD
    final h4 = AbgValues.kpa(ph: 7.25, paco2Kpa: 4.2, hco3: 17, na: 134, cl: 104); // Case 4, diarrhoea
    final hv = AbgValues.kpa(ph: 7.1, paco2Kpa: 2.5, hco3: 5.3, na: 136, cl: 95); // opening vignette, ethylene glycol

    test('Hamilton 2017: pH and primary disorder as the article states', () {
      final expected = {
        h1: (AbgAcidity.acidaemia, AbgPrimary.metabolicAcidosis),
        h2: (AbgAcidity.alkalaemia, AbgPrimary.metabolicAlkalosis),
        h3: (AbgAcidity.acidaemia, AbgPrimary.respiratoryAcidosis),
        h4: (AbgAcidity.acidaemia, AbgPrimary.metabolicAcidosis),
        hv: (AbgAcidity.acidaemia, AbgPrimary.metabolicAcidosis),
      };
      for (final e in expected.entries) {
        final r = _interp.interpret(e.key);
        expect(r.acidity.answer, e.value.$1, reason: '${e.key}');
        expect(r.primary.answer, e.value.$2, reason: '${e.key}');
      }
    });

    test('Hamilton 2017: anion gap where the article agrees (cases 1, 3, vignette) and case 4 compensation', () {
      final r1 = _interp.interpret(h1);
      expect(r1.gap.ag, 36);
      expect(r1.gap.gapClass, AbgGapClass.high); // «high, indicating HAGMA»
      final r3 = _interp.interpret(h3);
      expect(r3.gap.ag, 11);
      expect(r3.gap.gapClass, AbgGapClass.normal); // «12 mmol/L i.e. normal»
      final rv = _interp.interpret(hv);
      expect(rv.gap.ag, closeTo(35.7, 1e-9));
      expect(rv.diagnosis.answer.met, AbgMet.acidosisHighAg); // «high anion gap metabolic acidosis»
      final r4 = _interp.interpret(h4);
      expect(r4.compensation!.answer, AbgCompensation.appropriate); // 4.2 kPa = 31.5 mmHg, Winter's 31.5–35.5
    });

    test('MSD Manual example: AG 25, Winter 41 ± 2; normal pH but high AG is flagged', () {
      const msd = AbgValues(ph: 7.40, paco2: 41, hco3: 22, na: 137, cl: 90);
      expect(AbgRules.anionGap(msd.na, msd.cl, msd.hco3), 25); // «137 − (90 + 22) = 25»
      expect(AbgRules.wintersExpected(22), 41); // «1.5 (22) + 8 ± 2 = 41 ± 2»
      final r = _interp.interpret(msd);
      expect(r.acidity.answer, AbgAcidity.normal);
      expect(r.gap.gapClass, AbgGapClass.high);
      expect(r.diagnosis.reasons.map((e) => e.id), contains('s5.high_ag_note'));
    });

    test('documented differences from Hamilton 2017 (for the doctor to review)', () {
      // 1) المقالة تحسب AG بـtotal CO2 لا HCO3 (المطلوب في المهمة: Na − (Cl + HCO3)):
      expect(_interp.interpret(h2).gap.ag, 15); // المقالة 13 (142 − 85 − 44)
      expect(_interp.interpret(h4).gap.ag, 13); // المقالة 12 (134 − 104 − 18)
      expect(_interp.interpret(h4).gap.gapClass, AbgGapClass.high); // المقالة: normal
      // 2) المقالة تصف التعويض وصفًا؛ المعادلات تعطي حكمًا صارمًا:
      expect(_interp.interpret(h1).compensation!.answer, AbgCompensation.plusRespAlkalosis); // 15.8 < 16.5
      expect(_interp.interpret(hv).compensation!.answer, AbgCompensation.plusRespAcidosis); // 18.8 > 17.95
      expect(_interp.interpret(h2).compensation!.answer, AbgCompensation.plusRespAlkalosis); // «partial»
      expect(_interp.interpret(h3).compensation!.answer, AbgCompensation.chronic); // المقالة: acute on chronic
      // 3) قيم منشورة لا تحقق Henderson–Hasselbalch (pH محسوب 7.61 مقابل 7.49 المطبوع):
      expect(AbgRules.hendersonHasselbalch(h2.hco3, h2.paco2), closeTo(7.61, 0.01));
    });
  });

  group('rules and formulas', () {
    test('Henderson–Hasselbalch: 24 mmol/L and 40 mmHg give 7.40', () {
      expect(AbgRules.hendersonHasselbalch(24, 40), closeTo(7.401, 0.001));
    });

    test('kPa ↔ mmHg: 1 mmHg = 133.322387415 Pa', () {
      expect(AbgRules.mmHgPerKpa, closeTo(7.50062, 1e-5));
      expect(AbgRules.kpaToMmHg(6.0), closeTo(45.0, 0.01));
      expect(AbgRules.mmHgToKpa(35), closeTo(4.67, 0.01));
    });

    test('compensation bands', () {
      expect(AbgRules.wintersExpected(12), 26);
      expect(AbgRules.metAlkBand(34), (46.0, 47.5));
      expect(AbgRules.respAcidBand(60, 1, 2), (26.0, 28.0));
      expect(AbgRules.respAcidBand(60, 3, 4), (30.0, 32.0));
      expect(AbgRules.respAlkBand(20, 1, 2), (20.0, 22.0));
      expect(AbgRules.respAlkBand(20, 4, 5), (14.0, 16.0));
      expect(AbgRules.correctedAnionGap(10, 20), 15);
    });

    test('interpreter edges: thresholds, borderline, normal values, normal pH with abnormal gas', () {
      AbgInterpretation i(double ph, double p, double h) =>
          _interp.interpret(AbgValues(ph: ph, paco2: p, hco3: h, na: 140, cl: 104));
      expect(i(7.35, 40, 24).acidity.answer, AbgAcidity.normal); // الحد نفسه طبيعي
      expect(i(7.45, 40, 24).acidity.answer, AbgAcidity.normal);
      expect(i(7.40, 40, 24).primary.answer, AbgPrimary.none);
      expect(i(7.40, 40, 24).compensation, isNull);
      expect(i(7.40, 40, 24).diagnosis.answer, const AbgDiagnosis(AbgMet.none, AbgResp.none));
      expect(i(7.31, 45, 22).primary.reasons.single.id, 's2.borderline');
      final side = i(7.38, 50, 30);
      expect(side.primary.reasons.first.id, 's2.normal_ph_side');
      expect(side.primary.answer, AbgPrimary.respiratoryAcidosis);
      // Winter's: الحدّ ± 2 نفسه «مناسب»
      expect(i(7.20, 28, 12).compensation!.answer, AbgCompensation.appropriate);
      expect(i(7.20, 28.5, 12).compensation!.answer, AbgCompensation.plusRespAcidosis);
      expect(i(7.20, 24, 12).compensation!.answer, AbgCompensation.appropriate);
      expect(i(7.20, 23.5, 12).compensation!.answer, AbgCompensation.plusRespAlkalosis);
    });
  });

  group('scoring and progress', () {
    const s = AbgScoring();
    final acute = _gen.generate(level: AbgLevel.compensation, seed: 5, kind: AbgKind.respAcidAcute);
    final truth = _interp.interpret(acute.values);

    test('steps per level: no compensation step at level 1 or for same-direction mixed', () {
      expect(AbgScoring.stepsFor(AbgLevel.simple, truth), isNot(contains(AbgStepId.compensation)));
      expect(AbgScoring.stepsFor(AbgLevel.compensation, truth), hasLength(6));
      AbgCase? both;
      for (var seed = 1; both == null; seed++) {
        final c = _gen.generate(level: AbgLevel.mixed, seed: seed, kind: AbgKind.mixHagRespAcid);
        if (_interp.interpret(c.values).primary.answer.isMixed) both = c;
      }
      final t = _interp.interpret(both.values);
      expect(t.compensation!.answer, AbgCompensation.bothPrimary);
      expect(AbgScoring.stepsFor(AbgLevel.mixed, t), [
        AbgStepId.acidity, AbgStepId.primary, AbgStepId.agValue, AbgStepId.agClass, AbgStepId.finalDx,
      ]);
    });

    test('each step graded alone; AG value ±1 (boundary counts)', () {
      expect(s.acidity(AbgAcidity.acidaemia, truth), isTrue);
      expect(s.acidity(AbgAcidity.alkalaemia, truth), isFalse);
      expect(s.primary(AbgPrimary.respiratoryAcidosis, truth), isTrue);
      expect(s.primary(AbgPrimary.mixedAcidosis, truth), isFalse);
      expect(s.compensation(AbgCompensation.acute, truth), isTrue);
      expect(s.compensation(AbgCompensation.chronic, truth), isFalse);
      final ag = truth.gap.used;
      expect(s.agValue(ag + 1, truth), isTrue);
      expect(s.agValue(ag - 1, truth), isTrue);
      expect(s.agValue(ag + 1.01, truth), isFalse);
      expect(s.agClass(AbgGapClass.normal, truth), isTrue);
      // المستوى 1: «حُماض تنفسي» بلا توقيت هو الصحيح، والمستوى 2 يطلب acute
      const untimed = AbgDiagnosis(AbgMet.none, AbgResp.acidosis);
      const timed = AbgDiagnosis(AbgMet.none, AbgResp.acidosisAcute);
      expect(s.finalDx(untimed, truth, AbgLevel.simple), isTrue);
      expect(s.finalDx(untimed, truth, AbgLevel.compensation), isFalse);
      expect(s.finalDx(timed, truth, AbgLevel.compensation), isTrue);
    });

    test('final options: 4, unique, include the answer, from the level, stable per seed', () {
      for (final level in AbgLevel.values) {
        final pool = AbgScoring.diagnosesFor(level);
        expect(pool, hasLength(level == AbgLevel.mixed ? 13 : (level == AbgLevel.simple ? 5 : 7)));
        for (var seed = 0; seed < 300; seed++) {
          final c = _gen.generate(level: level, seed: seed);
          final o = AbgScoring.finalOptions(c.expected, level, seed);
          expect(o, hasLength(4));
          expect(o.toSet(), hasLength(4));
          expect(o, contains(c.expected));
          expect(pool.toSet().containsAll(o), isTrue);
          expect(AbgScoring.finalOptions(c.expected, level, seed), o);
        }
      }
      // قريبة: خيار HAG يرافقه NAG
      final o = AbgScoring.finalOptions(AbgKind.metAcidHighAg.diagnosis, AbgLevel.compensation, 1);
      expect(o, contains(AbgKind.metAcidNormalAg.diagnosis));
    });

    test('number input: Arabic digits, Arabic comma, minus; nonsense rejected', () {
      expect(AbgScoring.parseNumber('١٢'), 12);
      expect(AbgScoring.parseNumber('۱۳٫۵'), 13.5);
      expect(AbgScoring.parseNumber(' 12,25 '), 12.25);
      expect(AbgScoring.parseNumber('−3'), -3);
      expect(AbgScoring.parseNumber('abc'), isNull);
      expect(AbgScoring.parseNumber(''), isNull);
      expect(AbgScoring.parseNumber('500'), isNull);
    });

    test('progress: record, JSON round trip, damaged JSON tolerated', () async {
      final p = AbgProgress(level: AbgLevel.compensation, unit: AbgUnit.kPa);
      p.record(AbgCaseAttempt(caseId: acute.id, kind: acute.kind, level: AbgLevel.compensation, results: {
        AbgStepId.acidity: true,
        AbgStepId.primary: true,
        AbgStepId.compensation: false,
        AbgStepId.agValue: true,
        AbgStepId.agClass: true,
        AbgStepId.finalDx: false,
      }));
      final l2 = p.levels[AbgLevel.compensation]!;
      expect([l2.cases, l2.points, l2.maxPoints, l2.perfect, l2.percent], [1, 4, 6, 0, 67]);
      expect(p.steps[AbgStepId.compensation]!.toJson(), [1, 0]);
      expect(p.kinds[AbgKind.respAcidAcute]!.toJson(), [1, 0]);

      final store = MemoryAbgProgressStore();
      await store.save(p);
      final back = await store.load();
      expect(back.level, AbgLevel.compensation);
      expect(back.unit, AbgUnit.kPa);
      expect(back.levels[AbgLevel.compensation]!.toJson(), [1, 4, 6, 0]);
      expect(back.totalCases, 1);

      final bad = AbgProgress.fromJson({'level': 9, 'unit': 'x', 'levels': {'1': 'oops'}, 'steps': [], 'kinds': {'??': [1, 1]}});
      expect(bad.level, AbgLevel.simple);
      expect(bad.unit, AbgUnit.mmHg);
      expect(bad.totalCases, 0);
    });
  });

  group('content files', () {
    final guide = _guide();
    final sources = _sources();

    test('every rule number has a sources.json entry with the same value and real sources', () {
      final rules = <String, double>{
        'ph_low': AbgRules.phLow, 'ph_high': AbgRules.phHigh,
        'paco2_low': AbgRules.paco2Low, 'paco2_high': AbgRules.paco2High,
        'hco3_low': AbgRules.hco3Low, 'hco3_high': AbgRules.hco3High,
        'paco2_ref': AbgRules.paco2Ref, 'hco3_ref': AbgRules.hco3Ref, 'ph_side_ref': AbgRules.phSideRef,
        'winters_slope': AbgRules.wintersSlope, 'winters_intercept': AbgRules.wintersIntercept,
        'winters_tolerance': AbgRules.wintersTolerance,
        'metalk_slope_low': AbgRules.metAlkSlopeLow, 'metalk_slope_high': AbgRules.metAlkSlopeHigh,
        'metalk_tolerance': AbgRules.metAlkTolerance, 'metalk_max_paco2': AbgRules.metAlkMaxPaco2,
        'racid_acute_low': AbgRules.respAcidAcuteLow, 'racid_acute_high': AbgRules.respAcidAcuteHigh,
        'racid_chronic_low': AbgRules.respAcidChronicLow, 'racid_chronic_high': AbgRules.respAcidChronicHigh,
        'ralk_acute_low': AbgRules.respAlkAcuteLow, 'ralk_acute_high': AbgRules.respAlkAcuteHigh,
        'ralk_chronic_low': AbgRules.respAlkChronicLow, 'ralk_chronic_high': AbgRules.respAlkChronicHigh,
        'resp_tolerance': AbgRules.respTolerance,
        'ag_high': AbgRules.agHigh, 'albumin_ref': AbgRules.albuminRef, 'albumin_factor': AbgRules.albuminFactor,
        'hh_pk': AbgRules.hhPk, 'hh_solubility': AbgRules.hhSolubility, 'pa_per_mmhg': AbgRules.pascalPerMmHg,
        'ag_answer_tolerance': AbgScoring.agTolerance,
      };
      // مصدر مقبول = فُتح وتُحقّق منه، أو كتيّب سمّاه الفريق (provided_by_team)
      final refs = {
        for (final r in sources['references'] as List)
          (r as Map)['id'] as String: r['opened'] == true || r['provided_by_team'] == true,
      };
      final values = {for (final v in sources['values'] as List) (v as Map)['id'] as String: v};
      for (final e in rules.entries) {
        final v = values[e.key];
        expect(v, isNotNull, reason: '${e.key} missing in sources.json');
        expect((v!['value'] as num).toDouble(), e.value, reason: e.key);
        expect(v['needs_review'], isA<bool>(), reason: e.key);
        final srcs = (v['sources'] as List).cast<String>();
        for (final id in srcs) {
          expect(refs[id], isTrue, reason: '${e.key} cites $id, which was not opened');
        }
        // بلا مصدر = قرار فريق: لازم يُشرح
        if (srcs.isEmpty) expect(v['_why'], isA<String>(), reason: e.key);
      }
      // صفحات لم تُفتح لا يستشهد بها أي رقم
      for (final v in values.values) {
        for (final id in (v['sources'] as List).cast<String>()) {
          expect(refs[id], isTrue, reason: '${v['id']} cites unopened $id');
        }
      }
      // البديل 29 موثّق وغير مستعمل
      final alt = values['hco3_high_alt']!;
      expect([alt['value'], alt['used'], alt['needs_review']], [29, false, true]);
      expect(AbgRules.hco3High, 26);
    });

    test('guide: every label, hint and reason exists in Arabic and English, placeholders all filled', () {
      void both(AbgText? t, String id) {
        expect(t, isNotNull, reason: id);
        expect(t!.ar.trim(), isNotEmpty, reason: id);
        expect(t.en.trim(), isNotEmpty, reason: id);
      }

      for (final a in AbgAcidity.values) {
        both(guide.labels['acidity.${a.code}'], a.code);
      }
      for (final p in AbgPrimary.values) {
        both(guide.labels['primary.${p.code}'], p.code);
      }
      for (final c in AbgCompensation.values) {
        both(guide.labels['comp.${c.code}'], c.code);
      }
      for (final g in AbgGapClass.values) {
        both(guide.labels['gap.${g.code}'], g.code);
      }
      for (final m in AbgMet.values.where((m) => m != AbgMet.none)) {
        both(guide.labels['met.${m.code}'], m.code);
      }
      for (final r in AbgResp.values.where((r) => r != AbgResp.none)) {
        both(guide.labels['resp.${r.code}'], r.code);
      }
      for (final h in ['acidity', 'primary', 'compensation', 'ag', 'final']) {
        both(guide.hints[h], 'hint $h');
      }
      both(guide.intro, 'intro');

      // كل سبب يمكن أن يُصدره المفسِّر: من حالات مولّدة + حالات حدّية مكتوبة باليد
      final emitted = <String, AbgReason>{};
      void collect(AbgValues v) {
        final r = _interp.interpret(v);
        for (final x in [
          ...r.acidity.reasons, ...r.primary.reasons, ...?r.compensation?.reasons, ...r.gap.reasons,
          ...r.diagnosis.reasons,
        ]) {
          emitted[x.id] = x;
        }
      }

      for (final k in AbgKind.values.where((k) => k.generated)) {
        for (var seed = 1; seed <= 300; seed++) {
          collect(_gen.generate(level: AbgLevel.mixed, seed: seed, kind: k).values);
        }
      }
      for (final v in [
        const AbgValues(ph: 7.40, paco2: 40, hco3: 24, na: 140, cl: 104),
        const AbgValues(ph: 7.31, paco2: 45, hco3: 22, na: 140, cl: 104),
        const AbgValues(ph: 7.48, paco2: 35, hco3: 29, na: 140, cl: 104),
        const AbgValues(ph: 7.38, paco2: 50, hco3: 30, na: 140, cl: 90),
        const AbgValues(ph: 7.30, paco2: 60, hco3: 20, na: 140, cl: 104), // racid + met acid
        const AbgValues(ph: 7.34, paco2: 80, hco3: 45, na: 140, cl: 85), // racid + met alk
        const AbgValues(ph: 7.56, paco2: 30, hco3: 26, na: 140, cl: 104), // ralk + met alk (26 > 23 + 2، وليس «مرتفعًا»)
        const AbgValues(ph: 7.46, paco2: 20, hco3: 10, na: 140, cl: 110), // ralk + met acid
        const AbgValues(ph: 7.27, paco2: 16, hco3: 7, na: 138, cl: 95), // met acid + ralk (لا يُولَّد)
      ]) {
        collect(v);
      }
      final ids = guide.reasons.keys.toSet();
      expect(emitted.keys.toSet().difference(ids), isEmpty, reason: 'reasons without text');
      expect(ids.difference(emitted.keys.toSet()), isEmpty, reason: 'texts never used');
      for (final r in emitted.values) {
        final t = guide.reasons[r.id]!;
        both(t, r.id);
        for (final text in [t.ar, t.en]) {
          expect(AbgGuide.placeholders(text).difference(r.params.keys.toSet()), isEmpty, reason: r.id);
        }
        for (final unit in AbgUnit.values) {
          for (final lang in ['ar', 'en']) {
            appLanguage.value = lang;
            expect(guide.reason(r, unit, AbgLevel.mixed), isNot(contains('{')), reason: '${r.id} $lang');
          }
        }
      }
      appLanguage.value = 'en';
      expect(
          guide.reason(
              const AbgReason('s3.winters_ok', {
                'hco3': AbgParam.conc(12),
                'exp': AbgParam.pressure(26),
                'lo': AbgParam.pressure(24),
                'hi': AbgParam.pressure(28),
                'paco2': AbgParam.pressure(27),
              }),
              AbgUnit.kPa,
              AbgLevel.compensation),
          contains('3.5 kPa (26 mmHg)'));
    });

    test('pubspec lists the ABG asset folder', () {
      expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/abg_trainer/'));
    });
  });

  group('screens', () {
    testWidgets('home → level 2 case: hint, validation, feedback per step, kPa, saved, next case, RTL',
        (tester) async {
      tester.view.physicalSize = const Size(600, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // seed معروف: chronic respiratory acidosis في المستوى 2 (خطوة التعويض موجودة)
      var seed = 1;
      while (_gen.generate(level: AbgLevel.compensation, seed: seed).kind != AbgKind.respAcidChronic) {
        seed++;
      }
      final seeds = [seed, seed + 1, seed + 2];
      final c = _gen.generate(level: AbgLevel.compensation, seed: seed);
      final t = _interp.interpret(c.values);
      final store = MemoryAbgProgressStore();

      await tester.pumpWidget(DefaultAssetBundle(
        bundle: _DiskBundle(),
        child: MaterialApp(
          home: AbgHomeScreen(
              repository: AbgRepository(bundle: _DiskBundle()), store: store, seedSource: () => seeds.removeAt(0)),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('ABG exercises'), findsOneWidget);
      expect(find.byKey(const ValueKey('abg-level-3')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('abg-level-2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('abg-values')), findsOneWidget);
      expect(find.text(c.values.ph.toStringAsFixed(2)), findsOneWidget);
      expect(find.text(abgNum(c.values.paco2)), findsOneWidget);

      Future<void> tap(String key) async {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }

      // 1: بلا اختيار → خطأ؛ تلميح؛ ثم الإجابة الصحيحة
      await tap('abg-check');
      expect(find.byKey(const ValueKey('abg-error')), findsOneWidget);
      await tap('abg-hint-acidity');
      expect(find.byKey(const ValueKey('abg-hint-text')), findsOneWidget);
      await tap('abg-opt-acidity-acidaemia');
      await tap('abg-check');
      expect(find.byKey(const ValueKey('abg-verdict-acidity')), findsOneWidget);
      expect(find.byKey(const ValueKey('abg-reason-s1.acidaemia')), findsOneWidget);

      // 2: خطأ مقصود → «غير صحيح» مع الصحيح
      await tap('abg-opt-primary-met_acidosis');
      await tap('abg-check');
      expect(find.textContaining('correct: Respiratory acidosis'), findsOneWidget);

      // الوحدة: kPa تغيّر الجدول والأسباب
      await tap('abg-unit-kPa');
      expect(find.text(c.values.paco2Kpa.toStringAsFixed(1)), findsOneWidget);

      // 3: التعويض (مزمن)
      await tap('abg-opt-compensation-chronic');
      await tap('abg-check');
      expect(find.byKey(const ValueKey('abg-reason-s3.racid_chronic')), findsOneWidget);
      expect(find.textContaining(' kPa ('), findsWidgets);

      // 4: AG: قيمة بأرقام عربية + تصنيف
      await tester.enterText(find.byKey(const ValueKey('abg-ag-input')),
          abgNum(t.gap.used).split('').map((d) => d == '.' ? '٫' : (int.tryParse(d) == null ? d : String.fromCharCode(0x0660 + int.parse(d)))).join());
      await tap('abg-opt-ag-${t.gap.gapClass.code}');
      await tap('abg-check');
      expect(find.byKey(const ValueKey('abg-verdict-ag_value')), findsOneWidget);
      expect(find.byKey(const ValueKey('abg-reason-s4.ag')), findsOneWidget);

      // 5: التفسير النهائي
      await tap('abg-opt-final-${t.diagnosis.answer.forLevel(AbgLevel.compensation).code}');
      await tap('abg-check');
      expect(find.text('Result: 5 of 6'), findsOneWidget);
      final saved = await store.load();
      expect(saved.levels[AbgLevel.compensation]!.toJson(), [1, 5, 6, 0]);
      expect(saved.steps[AbgStepId.primary]!.toJson(), [1, 0]);
      expect(saved.unit, AbgUnit.kPa);
      expect(saved.kinds[AbgKind.respAcidChronic]!.toJson(), [1, 0]);

      // حالة جديدة: القيم تتغيّر والخطوات تبدأ من جديد
      await tap('abg-next');
      final next = _gen.generate(level: AbgLevel.compensation, seed: seed + 1);
      expect(find.textContaining(next.id), findsOneWidget);
      expect(find.byKey(const ValueKey('abg-result')), findsNothing);
      expect(find.byKey(const ValueKey('abg-card-primary')), findsNothing);

      // عربي، RTL: نفس الشاشة
      appLanguage.value = 'ar';
      await tap('abg-switch-level-1');
      expect(find.text('الخطوة 1: حموضة الدم'), findsOneWidget);
      expect(find.text('حُماض الدم (Acidaemia)'), findsOneWidget);
      final title = tester.getTopRight(find.text('الخطوة 1: حموضة الدم'));
      final card = tester.getTopRight(find.byKey(const ValueKey('abg-card-acidity')));
      expect(card.dx - title.dx, lessThan(30)); // العنوان ملتصق باليمين
      expect(saved.level, AbgLevel.compensation);
      expect((await store.load()).level, AbgLevel.simple);

      // رجوع: الصفحة الرئيسية تعرض الإحصاء
      await tester.tap(find.byTooltip('رجوع')); // زر الرجوع في PrepScaffold
      await tester.pumpAndSettle();
      expect(find.textContaining('الحالات: 1'), findsOneWidget);
    });
  });
}
