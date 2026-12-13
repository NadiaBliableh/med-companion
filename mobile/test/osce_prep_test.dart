// قسم OSCE Prep: سلامة ملفات المحتوى + التنقّل + الدرس + الكويز (لا شبكة).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/osce/osce_models.dart';
import 'package:mobile/osce/patient_station_screen.dart';
import 'package:mobile/osce_prep/prep_lesson_screen.dart';
import 'package:mobile/osce_prep/prep_models.dart';
import 'package:mobile/osce_prep/prep_repository.dart';
import 'package:mobile/osce_prep/prep_screens.dart';
import 'package:mobile/osce_prep/prep_values.dart';

/// يقرأ ملفات assets الحقيقية من القرص: الاختبار يفحص المحتوى الذي يُشحن مع التطبيق.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(File(key).readAsBytesSync()); // متزامن: يعمل داخل ساعة الاختبار الوهمية
}

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

void _bothLanguages(Object? j, String where) {
  final m = j as Map;
  expect((m['ar'] as String).trim(), isNotEmpty, reason: '$where: ar');
  expect((m['en'] as String).trim(), isNotEmpty, reason: '$where: en');
}

OsceCase _case(int id, String title) =>
    OsceCase(id: id, title: title, specialty: 'Cardiology', difficulty: 'medium');

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(600, 12000); // كل القائمة مبنية بلا تمرير
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: home)); // تطبيق جديد: بلا صفحات سابقة
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// يجيب السؤال الافتتاحي (الخيار الأول) ثم يفتح الدرس.
Future<void> _start(WidgetTester tester) async {
  await _tap(tester, find.byKey(const ValueKey('prep-pre-0')));
  await _tap(tester, find.byKey(const ValueKey('prep-start')));
}

Future<void> _openSection(WidgetTester tester, String id) =>
    _tap(tester, find.byKey(ValueKey('prep-section-$id-header')));

void main() {
  setUp(() => appLanguage.value = 'en');

  group('numeric values', () {
    List<String> chips(String text) =>
        prepValues(text).where((v) => v.chip).map((v) => v.label).toList();

    test('thresholds, doses and durations are found with their units', () {
      expect(chips('oral prednisolone 30 mg daily for 5 days'), ['30 mg', '5 days']);
      expect(chips('aiming for a saturation of 88 to 92%'), ['88 to 92%']);
      expect(chips('pH stays below 7.35 with PaCO2 above 6.5 kPa'), ['7.35', '6.5 kPa']);
      expect(chips('A 24% or 28% Venturi mask'), ['24%', '28%']);
      expect(chips('count below 50 × 10⁹/L'), ['50 × 10⁹/L']);
      expect(chips('a blood pressure of 75/40'), ['75/40']);
      expect(chips('respiratory rate of 25 or more per minute'), ['25']);
    });

    test('Arabic text gives Arabic units', () {
      expect(chips('بريدنيزولون فموي 30 ملغ يومياً لمدة 5 أيام'), ['30 ملغ', '5 أيام']);
      expect(chips('بهدف تشبّع 88 إلى 92%'), ['88 إلى 92%']);
      expect(chips('مع PaCO2 أعلى من 6.5 كيلوباسكال'), ['6.5 كيلوباسكال']);
      expect(chips('بريدنيزولون 30 ملغ لمدة 5 أيام، ومضاد حيوي'), ['30 ملغ', '5 أيام']); // فاصلة عربية
      expect(chips('وضعية 45 درجة ثم انتظار 30 ثانية'), ['45 درجة', '30 ثانية']);
    });

    test('names that contain digits are not values', () {
      expect(prepValues('PaCO2 and FT4 with CHA2DS2-VASc, HbA1c and vitamin B12'), isEmpty);
      expect(prepValues('12-lead ECG, knee jerk (L3/L4), ankle jerk (S1), T10'), isEmpty);
      expect(chips('more than 5 beats'), ['5 beats']);
      expect(chips('more than 5 is abnormal'), isEmpty); // رقم مفرد بلا وحدة: لا بطاقة
    });
  });

  group('content files', () {
    final catalogJson = _json(PrepRepository.catalogAsset);
    final catalog = PrepCatalog.fromJson(catalogJson);

    test('Internal Medicine is open, the other specialties are locked', () {
      final open = catalog.specialties.where((s) => s.available).map((s) => s.id).toList();
      expect(open, ['im']);
      expect(catalog.specialties.length, greaterThan(1));
    });

    test('CVS, Resp, GI and Minor are open in Internal Medicine', () {
      final im = catalog.specialties.firstWhere((s) => s.id == 'im');
      final open = im.systems.where((s) => s.available).map((s) => s.id).toSet();
      expect(open, {'im.cvs', 'im.resp', 'im.gi', 'im.minor'});
    });

    test('lesson ids are unique and prefixed by their system id', () {
      final ids = catalog.allLessons.map((l) => l.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final sp in catalog.specialties) {
        for (final sys in sp.systems) {
          expect(sys.id, startsWith('${sp.id}.'));
          for (final l in sys.lessons) {
            expect(l.id, startsWith('${sys.id}.'));
          }
        }
      }
    });

    test('every title has Arabic and English', () {
      for (final sp in catalogJson['specialties'] as List) {
        _bothLanguages(sp['title'], 'specialty ${sp['id']}');
        for (final sys in sp['systems'] as List) {
          _bothLanguages(sys['title'], 'system ${sys['id']}');
          for (final l in sys['lessons'] as List) {
            _bothLanguages(l['title'], 'lesson ${l['id']}');
          }
        }
      }
    });

    test('the catalog holds the final lesson list (four exam rooms)', () {
      expect(catalog.allLessons.map((l) => l.id).toList(), [
        'im.cvs.chest-pain',
        'im.cvs.aortic-stenosis',
        'im.cvs.atrial-fibrillation',
        'im.resp.examination',
        'im.resp.copd-exacerbation',
        'im.resp.acute-asthma',
        'im.gi.examination',
        'im.gi.cirrhosis-ascites',
        'im.gi.upper-gi-bleed',
        'im.minor.lower-limb-neuro',
        'im.minor.thyroid',
        'im.minor.osa',
      ]);
    });

    test('a lesson is available exactly when its content file exists', () {
      for (final l in catalog.allLessons) {
        expect(l.asset, 'assets/osce_prep/lessons/${l.id}.json');
        expect(l.available, File(l.asset!).existsSync(), reason: l.id);
      }
    });

    test('practice links exist only for lessons with a station case', () {
      final linked = <String, String>{};
      for (final ref in catalog.allLessons.where((l) => l.available)) {
        final practice = PrepLesson.fromJson(_json(ref.asset!)).practice;
        if (practice != null) {
          linked[ref.id] = practice.caseTitle;
          expect(practice.stationTitle.isEmpty, isFalse, reason: ref.id);
        }
      }
      const allowed = {
        'im.cvs.chest-pain': 'Chest pain – Anterior STEMI',
        'im.resp.copd-exacerbation': 'Breathlessness – Infective exacerbation of COPD',
        'im.gi.upper-gi-bleed': 'Vomiting blood – Upper GI bleed',
      };
      linked.forEach((id, title) => expect(allowed[id], title, reason: id));
    });

    test('every available lesson has a complete content file', () {
      for (final ref in catalog.allLessons.where((l) => l.available)) {
        expect(File(ref.asset!).existsSync(), isTrue, reason: ref.asset);
        final raw = _json(ref.asset!);
        final lesson = PrepLesson.fromJson(raw);
        expect(lesson.id, ref.id);
        expect(lesson.objectives, isNotEmpty);
        expect(lesson.history, isNotEmpty);
        expect(lesson.examination, isNotEmpty);
        expect(lesson.investigations, isNotEmpty);
        expect(lesson.pitfalls, isNotEmpty);
        expect(lesson.quiz.length, inInclusiveRange(3, 5));
        final qids = lesson.quiz.map((q) => q.id).toList();
        expect(qids.toSet().length, qids.length);
        for (final q in lesson.quiz) {
          expect(q.options.length, greaterThanOrEqualTo(3), reason: q.id);
          expect(q.answer, inInclusiveRange(0, q.options.length - 1), reason: q.id);
        }
        // سؤال ما قبل الدرس: اختيار من متعدد واحد مع شرح
        final pre = PrepQuestion.fromJson((raw['pre_question'] as Map).cast<String, dynamic>());
        expect(pre.id, 'pre', reason: ref.id);
        expect(pre.options.length, greaterThanOrEqualTo(3), reason: ref.id);
        expect(pre.answer, inInclusiveRange(0, pre.options.length - 1), reason: ref.id);
        expect(pre.explanation.isEmpty, isFalse, reason: ref.id);
        // أهم خمس نقاط
        expect((raw['key_points'] as List).length, 5, reason: '${ref.id}: key_points');
        for (final q in lesson.quiz) {
          expect(q.explanation.isEmpty, isFalse, reason: '${ref.id} ${q.id}');
        }
        expect(lesson.sources, isNotEmpty, reason: ref.id);
        // ids ثابتة وفريدة داخل كل قسم
        for (final section in ['history', 'examination', 'investigations']) {
          final ids = (raw[section] as List).map((e) => (e as Map)['id'] as String).toList();
          expect(ids.every((i) => i.trim().isNotEmpty), isTrue, reason: '${ref.id}.$section');
          expect(ids.toSet().length, ids.length, reason: '${ref.id}.$section');
        }
        // كل نص في الدرس بلغتين، وعلامة المراجعة معها سببها
        void walk(Object? node, String where) {
          if (node is Map) {
            if (node.containsKey('needs_review')) {
              expect(node['needs_review'], isTrue, reason: where);
              expect((node['review_note'] as String).trim(), isNotEmpty, reason: where);
            }
            if (node.containsKey('source')) {
              expect((node['source'] as String).trim(), isNotEmpty, reason: where);
            }
            if (node.containsKey('ar') || node.containsKey('en')) {
              _bothLanguages(node, where);
            } else {
              node.forEach((k, v) => walk(v, '$where.$k'));
            }
            if (node.containsKey('options')) walk(node['options'], '$where.options');
          } else if (node is List) {
            for (var i = 0; i < node.length; i++) {
              walk(node[i], '$where[$i]');
            }
          }
        }
        walk(raw, ref.id);
      }
    });

    test('content files are shipped with the app (declared in pubspec)', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final repo = PrepRepository(); // rootBundle: ما يُشحن فعلًا مع التطبيق
      final shipped = await repo.catalog();
      for (final ref in shipped.allLessons.where((l) => l.available)) {
        expect((await repo.lesson(ref)).id, ref.id);
      }
    });

    test('repository rejects a lesson file with a different id', () async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final wrong = PrepLessonRef(
          id: 'im.cvs.other',
          title: const PrepText('x', 'x'),
          available: true,
          asset: 'assets/osce_prep/lessons/im.cvs.chest-pain.json');
      await expectLater(repo.lesson(wrong), throwsStateError);
    });
  });

  group('screens', () {
    testWidgets('specialties -> systems -> lessons -> lesson', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      await _pump(tester, PrepSpecialtiesScreen(repository: repo));

      expect(find.text('Internal Medicine'), findsOneWidget);
      expect(find.text('Surgery'), findsOneWidget);
      expect(find.text('Coming soon'), findsNWidgets(4));

      // تخصص مقفل: لا ينتقل
      await _tap(tester, find.byKey(const ValueKey('prep-card-surgery')));
      expect(find.byType(PrepSystemsScreen), findsNothing);

      await _tap(tester, find.byKey(const ValueKey('prep-card-im')));
      expect(find.byType(PrepSystemsScreen), findsOneWidget);
      expect(find.text('Cardiovascular · CVS'), findsOneWidget);
      expect(find.text('Respiratory · Resp'), findsOneWidget);
      expect(find.text('Gastrointestinal · GI'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('prep-card-im.neuro')));
      expect(find.byType(PrepLessonsScreen), findsNothing);

      await _tap(tester, find.byKey(const ValueKey('prep-card-im.cvs')));
      expect(find.byType(PrepLessonsScreen), findsOneWidget);
      expect(find.text('Chest pain assessment'), findsOneWidget);
      expect(find.text('Atrial fibrillation'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('prep-card-im.cvs.chest-pain')));
      expect(find.byType(PrepLessonScreen), findsOneWidget);
      // السؤال الافتتاحي أولًا، وباقي الدرس بعده
      expect(find.byKey(const ValueKey('prep-pre-question')), findsOneWidget);
      expect(find.text('Learning objectives'), findsNothing);
      await _start(tester);
      for (final title in [
        'Key points',
        'Learning objectives',
        'Focused history',
        'Examination steps',
        'Investigations',
        'Common mistakes',
        'Quick quiz',
      ]) {
        expect(find.text(title), findsOneWidget, reason: title);
      }
      // بلا رابط حالات: لا زر تدريب
      expect(find.byKey(const ValueKey('prep-practice')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Resp, GI and Minor open and list their lessons', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final im = catalog!.specialties.first;
      await _pump(tester, PrepSystemsScreen(specialty: im, repository: repo));
      await _tap(tester, find.byKey(const ValueKey('prep-card-im.resp')));
      expect(find.byType(PrepLessonsScreen), findsOneWidget);
      expect(find.text('Full chest examination'), findsOneWidget);
      expect(find.text('COPD exacerbation'), findsOneWidget);
      expect(find.text('Acute asthma attack'), findsOneWidget);

      await _pump(tester, PrepSystemsScreen(key: UniqueKey(), specialty: im, repository: repo));
      expect(find.text('Minor cases · Minor'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('prep-card-im.minor')));
      expect(find.text('Obstructive sleep apnoea (OSA)'), findsOneWidget);
    });

    testWidgets('every available lesson opens with all its sections, in both languages',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      for (final lang in ['en', 'ar']) {
        appLanguage.value = lang;
        for (final ref in catalog!.allLessons.where((l) => l.available)) {
          await _pump(
              tester, PrepLessonScreen(key: UniqueKey(), lessonRef: ref, repository: repo));
          final lesson = PrepLesson.fromJson(_json(ref.asset!));
          expect(find.text(lesson.title.text), findsWidgets, reason: ref.id);
          expect(find.text(lesson.preQuestion!.question.text), findsOneWidget, reason: ref.id);
          await _start(tester);
          expect(find.byKey(const ValueKey('prep-key-points')), findsOneWidget, reason: ref.id);
          for (final id in ['history', 'examination', 'investigations', 'pitfalls']) {
            await _openSection(tester, id);
          }
          expect(find.text(lesson.history.first.items.first.text, findRichText: true),
              findsWidgets, reason: ref.id);
          expect(find.text(lesson.examination.last.title.text), findsOneWidget, reason: ref.id);
          expect(find.text(lesson.investigations.last.title.text), findsOneWidget,
              reason: ref.id);
          expect(find.text(lesson.pitfalls.last.text, findRichText: true), findsWidgets,
              reason: ref.id);
          for (final q in lesson.quiz) {
            expect(find.byKey(ValueKey('quiz-${q.id}-0')), findsOneWidget,
                reason: '${ref.id} ${q.id}');
          }
          expect(tester.takeException(), isNull, reason: ref.id);
        }
      }
    });

    PrepLessonRef chestPain(PrepCatalog c) => c.lessonById('im.cvs.chest-pain')!;

    testWidgets('quiz marks the answer at once and explains it', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      await _pump(tester, PrepLessonScreen(lessonRef: chestPain(catalog!), repository: repo));
      await _start(tester);

      expect(find.byKey(const ValueKey('quiz-q1-explanation')), findsNothing);
      expect(find.text('0/5'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('quiz-q1-0'))); // خطأ (الصحيح 1)
      expect(find.byKey(const ValueKey('quiz-q1-explanation')), findsOneWidget);
      expect(find.text('Not correct'), findsOneWidget);
      expect(find.byIcon(Icons.cancel), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget); // الصحيح يُعلَّم أيضًا

      // لا تغيير بعد الإجابة
      await _tap(tester, find.byKey(const ValueKey('quiz-q1-1')));
      expect(find.text('Not correct'), findsOneWidget);
      expect(find.text('Correct'), findsNothing);

      await _tap(tester, find.byKey(const ValueKey('quiz-q2-2')));
      expect(find.text('Correct'), findsOneWidget);
      expect(find.byKey(const ValueKey('prep-quiz-score')), findsNothing);

      await _tap(tester, find.byKey(const ValueKey('quiz-q3-0')));
      await _tap(tester, find.byKey(const ValueKey('quiz-q4-3')));
      await _tap(tester, find.byKey(const ValueKey('quiz-q5-0')));
      expect(find.text('Score: 4 of 5'), findsOneWidget);
      expect(find.text('5/5'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('prep-quiz-retry')));
      expect(find.byKey(const ValueKey('prep-quiz-score')), findsNothing);
      expect(find.byKey(const ValueKey('quiz-q1-explanation')), findsNothing);
    });

    testWidgets('practice button appears only when the linked case exists', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);

      await _pump(
          tester,
          PrepLessonScreen(
              lessonRef: chestPain(catalog!),
              repository: repo,
              loadCases: () async => [_case(9, 'Breathlessness – COPD')]));
      await _start(tester);
      expect(find.byKey(const ValueKey('prep-practice')), findsNothing);

      await _pump(
          tester,
          PrepLessonScreen(
              key: UniqueKey(),
              lessonRef: chestPain(catalog),
              repository: repo,
              loadCases: () async => throw Exception('offline')));
      await _start(tester);
      expect(find.text('Learning objectives'), findsOneWidget); // الدرس يعمل بلا خادم
      expect(find.byKey(const ValueKey('prep-practice')), findsNothing);

      await _pump(
          tester,
          PrepLessonScreen(
              key: UniqueKey(),
              lessonRef: chestPain(catalog),
              repository: repo,
              loadCases: () async =>
                  [_case(9, 'Breathlessness – COPD'), _case(7, 'Chest pain – Anterior STEMI')]));
      await _start(tester);
      expect(find.byKey(const ValueKey('prep-practice')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('prep-practice')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final station = tester.widget<PatientStationScreen>(find.byType(PatientStationScreen));
      expect(station.caseId, 7);
      expect(station.caseTitle, 'Practice station: chest pain'); // بلا ذكر التشخيص
    });

    testWidgets('Arabic: right-to-left with Arabic titles', (tester) async {
      appLanguage.value = 'ar';
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      await _pump(tester, PrepLessonScreen(lessonRef: chestPain(catalog!), repository: repo));
      expect(find.text('تقييم ألم الصدر'), findsOneWidget);
      expect(find.text('سؤال قبل البدء'), findsOneWidget);
      TextDirection dirOf(Finder f) =>
          Directionality.of(tester.element(f.first));
      expect(dirOf(find.text('سؤال قبل البدء')), TextDirection.rtl);
      await _tap(tester, find.byKey(const ValueKey('prep-pre-1')));
      expect(find.text('إجابة صحيحة'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ElevatedButton, 'ابدأ الدرس'));

      expect(find.text('أهم النقاط'), findsOneWidget);
      expect(find.text('أهداف التعلّم'), findsOneWidget);
      expect(find.text('الأخطاء الشائعة'), findsOneWidget);
      expect(dirOf(find.text('أهداف التعلّم')), TextDirection.rtl);
      // عنوان القسم يبدأ من اليمين والسهم في اليسار
      final header = find.byKey(const ValueKey('prep-section-history-header'));
      final title = tester.getCenter(find.text('التاريخ المرضي المركّز'));
      final arrow = tester.getCenter(
          find.descendant(of: header, matching: find.byIcon(Icons.expand_more)));
      expect(title.dx, greaterThan(arrow.dx));
      // القيم الرقمية بوحدات عربية، والعدّاد يبقى مقروءًا من اليسار
      expect(find.byKey(const ValueKey('prep-value-10 دقائق')), findsOneWidget);
      await _openSection(tester, 'examination');
      await _tap(tester, find.byKey(const ValueKey('prep-check-prepare')));
      expect(find.text('1/8'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opening question: answer, marking and explanation, then the lesson',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      await _pump(tester, PrepLessonScreen(lessonRef: chestPain(catalog!), repository: repo));

      expect(find.byKey(const ValueKey('prep-pre-question')), findsOneWidget);
      expect(find.text('Before you start'), findsOneWidget);
      expect(find.byKey(const ValueKey('prep-start')), findsNothing); // لا تخطّي قبل الإجابة
      expect(find.byKey(const ValueKey('prep-key-points')), findsNothing);
      expect(find.byKey(const ValueKey('prep-section-quiz')), findsNothing);

      await _tap(tester, find.byKey(const ValueKey('prep-pre-0'))); // خطأ (الصحيح 1)
      expect(find.text('Not correct'), findsOneWidget);
      expect(find.byKey(const ValueKey('prep-pre-explanation')), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('prep-pre-1'))); // لا تغيير بعد الإجابة
      expect(find.text('Not correct'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('prep-start')));
      expect(find.byKey(const ValueKey('prep-pre-question')), findsNothing);
      expect(find.byKey(const ValueKey('prep-key-points')), findsOneWidget);
      expect(find.byKey(const ValueKey('prep-section-quiz')), findsOneWidget);
    });

    testWidgets('key points card shows the five points with their values', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final ref = chestPain(catalog!);
      await _pump(tester, PrepLessonScreen(lessonRef: ref, repository: repo));
      await _start(tester);

      final card = find.byKey(const ValueKey('prep-key-points'));
      final lesson = PrepLesson.fromJson(_json(ref.asset!));
      expect(lesson.keyPoints.length, 5);
      for (final point in lesson.keyPoints) {
        expect(find.descendant(of: card, matching: find.text(point.text, findRichText: true)),
            findsOneWidget);
      }
      // قيمة لها مصدر: بطاقة صغيرة واسم المصدر تحتها
      expect(find.descendant(of: card, matching: find.byKey(const ValueKey('prep-value-10 minutes'))),
          findsOneWidget);
      expect(find.descendant(of: card, matching: find.byKey(const ValueKey('prep-value-94%'))),
          findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('NICE CG95')), findsOneWidget);
    });

    testWidgets('sections are collapsed except the first and open one at a time',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final ref = chestPain(catalog!);
      await _pump(tester, PrepLessonScreen(lessonRef: ref, repository: repo));
      await _start(tester);
      final lesson = PrepLesson.fromJson(_json(ref.asset!));

      expect(find.text(lesson.objectives.first.text), findsOneWidget); // الأول مفتوح
      expect(find.text(lesson.history.first.title.text), findsNothing);
      expect(find.text(lesson.examination.first.title.text), findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('prep-section-investigations')),
              matching: find.text(lesson.investigations.first.title.text)),
          findsNothing);
      expect(find.text(lesson.pitfalls.first.text), findsNothing);

      await _openSection(tester, 'history');
      expect(find.text(lesson.history.first.title.text), findsOneWidget);
      expect(find.text(lesson.objectives.first.text), findsOneWidget); // لا يُغلق غيره

      await _openSection(tester, 'history');
      expect(find.text(lesson.history.first.title.text), findsNothing);
      await _openSection(tester, 'objectives');
      expect(find.text(lesson.objectives.first.text), findsNothing);
    });

    testWidgets('examination steps are a checklist with a progress counter', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      await _pump(tester, PrepLessonScreen(lessonRef: chestPain(catalog!), repository: repo));
      await _start(tester);

      Text counter() => tester.widget<Text>(find.descendant(
          of: find.byKey(const ValueKey('prep-exam-progress')), matching: find.byType(Text)));
      expect(counter().data, '0/8'); // ظاهر والقسم مطوي
      expect(find.byKey(const ValueKey('prep-check-prepare')), findsNothing);

      await _openSection(tester, 'examination');
      await _tap(tester, find.byKey(const ValueKey('prep-check-prepare')));
      await _tap(tester, find.byKey(const ValueKey('prep-check-vitals')));
      await _tap(tester, find.byKey(const ValueKey('prep-check-heart')));
      expect(counter().data, '3/8');
      expect(find.byIcon(Icons.check), findsNWidgets(3));

      await _tap(tester, find.byKey(const ValueKey('prep-check-vitals'))); // إلغاء التعليم
      expect(counter().data, '2/8');

      // التعليم يبقى عند طيّ القسم وفتحه، ولا يُحفظ بعد إغلاق الدرس
      await _openSection(tester, 'examination');
      await _openSection(tester, 'examination');
      expect(counter().data, '2/8');
      await _pump(
          tester,
          PrepLessonScreen(
              key: UniqueKey(), lessonRef: chestPain(catalog), repository: repo));
      await _start(tester);
      expect(counter().data, '0/8');
    });

    testWidgets('numeric values with a source stand out as chips', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      await _pump(
          tester,
          PrepLessonScreen(
              lessonRef: catalog!.lessonById('im.resp.copd-exacerbation')!, repository: repo));
      await _start(tester);
      await _openSection(tester, 'investigations');
      final section = find.byKey(const ValueKey('prep-section-investigations'));
      for (final value in ['30 mg', '5 days', '88 to 92%', '7.35', '6.5 kPa', '24%', '28%']) {
        expect(find.descendant(of: section, matching: find.byKey(ValueKey('prep-value-$value'))),
            findsWidgets, reason: value);
      }
      // بند بلا مصدر: لا بطاقات
      await _openSection(tester, 'pitfalls');
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('prep-section-pitfalls')),
              matching: find.byWidgetPredicate((w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith('prep-value-'))),
          findsNothing);
    });
  });
}
