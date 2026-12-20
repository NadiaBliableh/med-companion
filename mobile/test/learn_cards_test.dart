// بطاقات «تعلّم» لـ ABG وECG، و«للتعمق»: المحتوى يُحمَّل، الأمثلة تطابق المحرّك، الروابط سليمة،
// ورابط المراجعة في التمرين يفتح البطاقة الصحيحة.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/abg_trainer/abg_generator.dart';
import 'package:mobile/abg_trainer/abg_interpreter.dart';
import 'package:mobile/abg_trainer/abg_learn.dart';
import 'package:mobile/abg_trainer/abg_models.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/abg_trainer/abg_scoring.dart';
import 'package:mobile/abg_trainer/abg_screens.dart';
import 'package:mobile/ecg_trainer/ecg_exercise_screen.dart';
import 'package:mobile/ecg_trainer/ecg_learn.dart';
import 'package:mobile/ecg_trainer/ecg_models.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/ecg_trainer/ecg_screens.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/learn_cards.dart';

/// يقرأ ملفات assets الحقيقية من القرص.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

/// الروابط الوحيدة المسموحة الآن (أضافها الفريق). أي رابط جديد يُضاف هنا عن قصد بعد مراجعته.
const _allowedUrls = {
  'https://www.osmosis.org/learn/ECG_rate_and_rhythm',
  'https://geekymedics.com/how-to-read-an-ecg/',
};

Map<String, dynamic> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

AbgGuide _abgGuide() => AbgGuide.fromJson(_json(AbgRepository.guideAsset));
EcgLearnGuide _ecgLearn() => EcgLearnGuide.fromGuideJson(_json(EcgRepository.guideAsset));
List<EcgExercise> _exercises() =>
    EcgExercise.listFromJson(jsonDecode(File(EcgRepository.exercisesAsset).readAsStringSync()));

/// كل resources[] الخام في ملف guide.
List<Map<String, dynamic>> _rawResources(String path) => [
      for (final c in ((_json(path)['learn'] as Map)['cards'] as List))
        for (final r in ((c as Map)['resources'] as List? ?? const [])) (r as Map).cast<String, dynamic>(),
    ];

void main() {
  setUp(() => appLanguage.value = 'en');

  group('ABG learn cards', () {
    final guide = _abgGuide();
    const interp = AbgInterpreter();

    test('5 cards in step order, 3–5 lines each, Arabic + English, needs_review', () {
      expect([for (final c in guide.learn) c.id], abgLearnCardIds);
      final raw = (_json(AbgRepository.guideAsset)['learn'] as Map)['cards'] as List;
      for (final (i, c) in guide.learn.indexed) {
        expect(c.lines.length, inInclusiveRange(3, 5), reason: c.id);
        for (final t in [c.title, ...c.lines, c.check!.question!]) {
          expect(t.ar.trim(), isNotEmpty, reason: c.id);
          expect(t.en.trim(), isNotEmpty, reason: c.id);
          expect(t.ar, isNot(t.en), reason: '${c.id}: Arabic text missing');
        }
        expect((raw[i] as Map)['needs_review'], isTrue, reason: c.id);
        expect(c.example, isNotNull);
        expect(c.check, isNotNull);
      }
    });

    test('worked examples and check questions: expect == interpreter, same case every time', () {
      for (final c in guide.learn) {
        for (final ref in [c.example!, c.check!]) {
          final a = ref.build();
          final b = ref.build();
          expect(a.values.ph, b.values.ph);
          expect(a.values.paco2, b.values.paco2);
          expect(a.kind, ref.kind);
          final t = interp.interpret(a.values);
          if (c.id == 'compensation') {
            expect(ref.level.checksCompensation, isTrue, reason: '${c.id} needs level 2+');
            expect(t.compensation, isNotNull);
          }
          expect(AbgLearn.answerCode(c.id, t, ref.level), ref.expect, reason: '${c.id} ${a.id}');
          // the generator's intended diagnosis agrees too
          expect(t.diagnosis.answer.forLevel(ref.level), a.expected, reason: '${c.id} ${a.id}');
          // the right answer is one of the options, once
          final codes = [for (final (code, _) in AbgLearn.options(c.id, guide, a, t)) code];
          expect(codes.where((x) => x == ref.expect), hasLength(1), reason: '${c.id} ${a.id} $codes');
          expect(AbgLearn.reasons(c.id, t), isNotEmpty);
        }
      }
      // card ①: the check teaches "normal pH does not mean a normal gas"
      final first = guide.learn.first.check!.build();
      final reasons = interp.interpret(first.values).acidity.reasons.map((r) => r.id);
      expect(reasons, contains('s1.normal_gas_abnormal'));
      // card ④: the example needs the albumin correction to become a high gap
      final gap = interp.interpret(guide.learn[3].example!.build().values).gap;
      expect(gap.corrected, isNotNull);
      expect(gap.ag, lessThanOrEqualTo(12));
      expect(gap.corrected, greaterThan(12));
    });

    test('a wrong step points to its card', () {
      expect([for (final s in AbgStepId.values) abgLearnCardNumber(s)], [1, 2, 3, 4, 4, 5]);
      expect(abgLearnCardIds[abgLearnCardNumber(AbgStepId.agClass) - 1], 'gap');
      // formulas inside Arabic text never break across lines
      expect(learnKeepIsolates('a \u2066300 ÷ 4.7\u2069 b'), 'a \u2066300\u00A0÷\u00A04.7\u2069 b');
    });
  });

  group('ECG learn cards', () {
    final learn = _ecgLearn();
    final byId = {for (final e in _exercises()) e.id: e};
    final ecgGuide = EcgGuide.fromJson(_json(EcgRepository.guideAsset));

    test('4 cards, 3–5 lines, Arabic + English, examples use our exercises', () {
      expect([for (final c in learn.cards) c.id], ecgLearnCardIds);
      expect(ecgLearnCardIds[ecgLearnRateCard - 1], 'rate');
      expect(ecgLearnCardIds[ecgLearnRhythmCard - 1], 'rhythms');
      final raw = (_json(EcgRepository.guideAsset)['learn'] as Map)['cards'] as List;
      for (final (i, c) in learn.cards.indexed) {
        expect(c.lines.length, inInclusiveRange(3, 5), reason: c.id);
        expect((raw[i] as Map)['needs_review'], isTrue, reason: c.id);
        expect(c.examples, isNotEmpty, reason: c.id);
        for (final t in [c.title, ...c.lines, for (final x in c.examples) x.text]) {
          expect(t.ar, isNot(t.en), reason: '${c.id}: Arabic text missing');
        }
        for (final x in c.examples) {
          final e = byId[x.exercise];
          expect(e, isNotNull, reason: x.exercise);
          expect(e!.rPeaksS.length, greaterThan(3));
          expect(File(e.stripAsset).existsSync(), isTrue, reason: e.stripAsset);
          for (final lang in ['ar', 'en']) {
            appLanguage.value = lang;
            final text = EcgLearnMath.fill(x.text.text, EcgLearnMath.placeholders(x, e));
            expect(text, isNot(contains('{')), reason: '${c.id}/${x.method} $lang: $text');
          }
        }
      }
    });

    test('worked numbers: the hand methods land near the true rate; expectations match the data', () {
      for (final c in learn.cards) {
        for (final x in c.examples) {
          final e = byId[x.exercise]!;
          switch (x.method) {
            case 'paper':
              final v = EcgLearnMath.placeholders(x, e);
              expect([v['mm_per_s'], v['mm_per_mv'], v['big_s'], v['small_s'], v['big_count']],
                  ['25', '10', '0.2', '0.04', '50']);
            case 'large_squares':
              expect(EcgLearnMath.regular(e, learn.cvThreshold), isTrue, reason: '300 rule needs a regular rhythm');
              expect((EcgLearnMath.rateByLargeSquares(e) - e.hrTrue).abs(), lessThanOrEqualTo(ecgGuide.hrToleranceBpm));
            case 'six_seconds':
              expect(EcgLearnMath.regular(e, learn.cvThreshold), isFalse, reason: '6-second method for irregular');
              expect((EcgLearnMath.rateBySixSeconds(e) - e.hrTrue).abs(), lessThanOrEqualTo(ecgGuide.hrToleranceBpm));
            case 'rr_range':
              expect(EcgLearnMath.regular(e, learn.cvThreshold) ? 'regular' : 'irregular', x.expect);
            case 'rhythm':
              expect(e.rhythm.code, x.expect);
          }
        }
      }
      // ptbxl-00003: RR 0.94 s = 4.7 large squares → 64 bpm (true 63.8)
      final e3 = byId['ptbxl-00003']!;
      expect(EcgLearnMath.medianRr(e3.rPeaksS), closeTo(0.94, 0.005));
      expect(EcgLearnMath.squares(e3), 4.7);
      expect(EcgLearnMath.rateByLargeSquares(e3), 64);
      // the four rhythms all appear in card ④
      expect({for (final x in learn.cards.last.examples) x.expect}, {for (final r in EcgRhythm.values) r.code});
    });
  });

  group('Go deeper resources', () {
    test('every resource has type, title and an https url; only the two allowed links', () {
      final all = [..._rawResources(AbgRepository.guideAsset), ..._rawResources(EcgRepository.guideAsset)];
      expect(all, hasLength(2));
      for (final j in all) {
        final r = LearnResource.fromJson(j);
        expect(LearnResourceType.values.map((t) => t.code), contains(j['type']));
        expect(r.title.trim(), isNotEmpty);
        expect(r.url.scheme, 'https');
        expect(_allowedUrls, contains(r.url.toString()));
        expect(j['needs_review'], isNotNull);
      }
      final learn = _ecgLearn();
      final rate = learn.cards.firstWhere((c) => c.id == 'rate').resources.single;
      expect([rate.type, rate.source, rate.url.toString()],
          [LearnResourceType.video, 'Osmosis', 'https://www.osmosis.org/learn/ECG_rate_and_rhythm']);
      final paper = learn.cards.firstWhere((c) => c.id == 'paper').resources.single;
      expect([paper.type, paper.source], [LearnResourceType.article, 'Geeky Medics']);
      for (final c in [..._abgGuide().learn.map((c) => c.resources), ...learn.cards.where((c) => c.id != 'rate' && c.id != 'paper').map((c) => c.resources)]) {
        expect(c, isEmpty);
      }
    });

    test('bad resources are rejected', () {
      Map<String, dynamic> r(Map<String, dynamic> over) =>
          {'type': 'video', 'title': 'T', 'source': 'S', 'url': 'https://example.org/x', 'lang': 'en', ...over};
      expect(() => LearnResource.fromJson(r({'url': 'http://example.org/x'})), throwsFormatException);
      expect(() => LearnResource.fromJson(r({'url': 'not a url'})), throwsFormatException);
      expect(() => LearnResource.fromJson(r({'title': ' '})), throwsFormatException);
      expect(() => LearnResource.fromJson(r({'type': 'podcast'})), throwsFormatException);
      expect(LearnResource.fromJson(r({'minutes': 12})).details, 'S · EN · 12 min');
    });

    testWidgets('grouped by type, opens through the opener, empty state', (tester) async {
      final opened = <Uri>[];
      final res = [
        LearnResource.fromJson(const {'type': 'article', 'title': 'A1', 'source': 'S', 'url': 'https://a.org/1', 'lang': 'en'}),
        LearnResource.fromJson(const {'type': 'video', 'title': 'V1', 'source': 'S', 'url': 'https://v.org/1', 'lang': 'en'}),
        LearnResource.fromJson(const {'type': 'article', 'title': 'A2', 'source': 'S', 'url': 'https://a.org/2', 'lang': 'en'}),
      ];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ListView(children: [
            GoDeeperSection(resources: res, opener: (u) async {
              opened.add(u);
              return true;
            }),
            const GoDeeperSection(key: ValueKey('empty'), resources: []),
          ]),
        ),
      ));
      expect(find.byKey(const ValueKey('go-deeper-group-video')), findsOneWidget);
      expect(find.byKey(const ValueKey('go-deeper-group-article')), findsOneWidget);
      expect(find.byKey(const ValueKey('go-deeper-group-lecture')), findsNothing);
      expect(find.byKey(const ValueKey('go-deeper-empty')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('go-deeper-link-https://a.org/2')));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('https://a.org/2')]);
    });
  });

  group('screens', () {
    Future<void> pump(WidgetTester tester, Widget home) async {
      tester.view.physicalSize = const Size(600, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(DefaultAssetBundle(
        bundle: _DiskBundle(),
        child: MaterialApp(key: UniqueKey(), home: home),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    testWidgets('ABG home: learn first (suggested), check question, finish opens level 1; skip opens level 1',
        (tester) async {
      final store = MemoryAbgProgressStore();
      var seed = 100;
      await pump(
          tester,
          AbgHomeScreen(
              repository: AbgRepository(bundle: _DiskBundle()), store: store, seedSource: () => seed++));
      expect(find.byKey(const ValueKey('abg-learn')), findsOneWidget);
      expect(find.byKey(const ValueKey('abg-skip-learn')), findsOneWidget);

      await tap(tester, 'abg-learn');
      expect(find.text('1 / 5'), findsOneWidget);
      expect(find.byKey(const ValueKey('learn-title-abg-acidity')), findsOneWidget);
      expect(find.byKey(const ValueKey('abg-learn-example-acidity')), findsOneWidget);
      expect(find.byKey(const ValueKey('go-deeper-empty')), findsOneWidget);

      // check question: normal pH (the trap) → correct, with the "normal pH ≠ normal gas" reason
      await tap(tester, 'learn-check-abg-acidity-opt-normal');
      await tap(tester, 'learn-check-abg-acidity-check');
      expect(find.text('Correct'), findsOneWidget);
      expect(find.textContaining('a normal pH does not mean a normal gas'), findsWidgets);

      for (var i = 1; i < 5; i++) {
        await tap(tester, 'learn-next');
      }
      expect(find.text('5 / 5'), findsOneWidget);
      // a wrong check answer shows "Not correct"
      final finalCheck = _abgGuide().learn.last.check!;
      final c = finalCheck.build();
      final codes = AbgLearn.options('final', _abgGuide(), c, const AbgInterpreter().interpret(c.values));
      final wrong = codes.firstWhere((o) => o.$1 != finalCheck.expect).$1;
      await tap(tester, 'learn-check-abg-final-opt-$wrong');
      await tap(tester, 'learn-check-abg-final-check');
      expect(find.text('Not correct'), findsOneWidget);

      await tap(tester, 'learn-finish');
      expect(find.text('ABG case'), findsOneWidget);
      expect(find.textContaining('Level 1: single disorder'), findsWidgets);
      expect((await store.load()).level, AbgLevel.simple);

      // back on the home screen, "I already know this" goes straight to level 1
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tap(tester, 'abg-skip-learn');
      expect(find.text('ABG case'), findsOneWidget);
    });

    testWidgets('ABG case: a wrong step links to its card (②), gap mistakes give one link (④)', (tester) async {
      final store = MemoryAbgProgressStore(AbgProgress(level: AbgLevel.simple));
      // a level-1 metabolic acidosis case
      var seed = 1;
      while (const AbgGenerator().generate(level: AbgLevel.simple, seed: seed).kind != AbgKind.metAcidHighAg) {
        seed++;
      }
      final s = AbgSession(
          guide: _abgGuide(), store: store, progress: AbgProgress(level: AbgLevel.simple), seedSource: () => seed);
      await pump(tester, AbgCaseScreen(session: s));

      await tap(tester, 'abg-opt-acidity-acidaemia');
      await tap(tester, 'abg-check');
      expect(find.byKey(const ValueKey('abg-review-card-1')), findsNothing); // right → no link

      await tap(tester, 'abg-opt-primary-resp_acidosis'); // wrong
      await tap(tester, 'abg-check');
      expect(find.byKey(const ValueKey('abg-review-card-2')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('abg-review-card-2')), matching: find.text('2')),
          findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('abg-ag-input')), '0');
      await tap(tester, 'abg-opt-ag-normal'); // both wrong
      await tap(tester, 'abg-check');
      expect(find.byKey(const ValueKey('abg-review-card-4')), findsOneWidget);

      await tap(tester, 'abg-review-card-2');
      expect(find.text('2 / 5'), findsOneWidget);
      expect(find.byKey(const ValueKey('learn-title-abg-primary')), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('ABG case'), findsOneWidget);
      expect(find.byKey(const ValueKey('abg-card-final')), findsOneWidget); // the case is still there

      await tap(tester, 'abg-review-card-4');
      expect(find.text('4 / 5'), findsOneWidget);
      expect(find.byKey(const ValueKey('abg-learn-example-gap')), findsOneWidget);
    });

    testWidgets('ECG: learn card on the list; cards with strips; go deeper opens the link', (tester) async {
      final opened = <Uri>[];
      final ex = _exercises();
      final s = EcgSession(ex, EcgGuide.fromJson(_json(EcgRepository.guideAsset)), MemoryEcgProgressStore(), {});
      await pump(
          tester,
          EcgLearnScreen(
            session: s,
            finishLabel: 'Done',
            onFinish: (ctx) => Navigator.of(ctx).maybePop(),
            opener: (u) async {
              opened.add(u);
              return true;
            },
          ));
      expect(find.text('1 / 4'), findsOneWidget);
      expect(find.byKey(const ValueKey('ecg-learn-example-paper-0')), findsOneWidget);
      expect(find.byType(EcgZoomImage), findsOneWidget);
      expect(find.textContaining('a large square is 0.2 s'), findsOneWidget);
      await tap(tester, 'go-deeper-link-https://geekymedics.com/how-to-read-an-ecg/');
      expect(opened.single.toString(), 'https://geekymedics.com/how-to-read-an-ecg/');

      await tap(tester, 'learn-next');
      expect(find.text('2 / 4'), findsOneWidget);
      expect(find.textContaining('300 ÷ 4.7 ≈ 64 bpm'), findsOneWidget); // English: no isolates
      expect(find.byKey(const ValueKey('go-deeper-group-video')), findsOneWidget);

      // the list shows the learn card first
      await pump(tester, EcgExerciseListScreen(repository: EcgRepository(bundle: _DiskBundle()), store: MemoryEcgProgressStore()));
      expect(find.byKey(const ValueKey('ecg-learn')), findsOneWidget);
      await tap(tester, 'ecg-learn');
      expect(find.text('Learn ECG'), findsOneWidget);
    });

    testWidgets('ECG exercise: wrong rate → card ②, wrong rhythm → card ④', (tester) async {
      final ex = _exercises();
      final i = ex.indexWhere((e) => e.id == 'ptbxl-00003');
      final s = EcgSession(ex, EcgGuide.fromJson(_json(EcgRepository.guideAsset)), MemoryEcgProgressStore(), {});
      await pump(tester, EcgExerciseScreen(session: s, index: i));
      await tester.enterText(find.byKey(const ValueKey('ecg-hr-input')), '150');
      await tap(tester, 'ecg-rhythm-AFIB');
      await tap(tester, 'ecg-check');
      expect(find.byKey(const ValueKey('ecg-review-card-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('ecg-review-card-4')), findsOneWidget);

      await tap(tester, 'ecg-review-card-4');
      expect(find.text('4 / 4'), findsOneWidget);
      expect(find.byKey(const ValueKey('learn-title-ecg-rhythms')), findsOneWidget);
      await tap(tester, 'learn-finish'); // "Back to the exercise"
      expect(find.byKey(const ValueKey('ecg-feedback')), findsOneWidget);

      await tap(tester, 'ecg-review-card-2');
      expect(find.text('2 / 4'), findsOneWidget);
    });
  });
}
