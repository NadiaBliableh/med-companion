// الخاتمة المشتركة بعد كل درس (مهمة learn1): تم + الاسم، ما تعلّمته (حتى ثلاث نقاط من ملف الدرس
// حرفيًا)، ما أُضيف إلى المراجعة (العدد الحقيقي)، زر واحد للخطوة التالية، ورابط المادة. ثم الخاتمة
// داخل كل نوع: «المريض أولًا»، OSCE Prep، ودروس الخادم cv_* (المختبر في lab/lab_screen_test.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/curriculum/learn_nav.dart';
import 'package:mobile/curriculum/spiral_models.dart';
import 'package:mobile/curriculum/spiral_screens.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/lesson_detail_screen.dart';
import 'package:mobile/learn/lesson_ending.dart';
import 'package:mobile/osce/osce_models.dart';
import 'package:mobile/osce_prep/prep_journey.dart';
import 'package:mobile/osce_prep/prep_lesson_screen.dart';
import 'package:mobile/osce_prep/prep_models.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/osce_prep/prep_repository.dart';
import 'package:mobile/osce_prep/prep_screens.dart' show PrepCaseLoader;
import 'package:mobile/patient_first/pf_journey.dart';
import 'package:mobile/patient_first/pf_lesson_screen.dart';
import 'package:mobile/patient_first/pf_models.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/study/card_bank.dart';

/// ملفات التطبيق من القرص مباشرة (حزمة جديدة في كل اختبار).
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());

  @override
  Future<String> loadString(String key, {bool cache = true}) async => File(key).readAsStringSync();
}

Map<String, dynamic> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

SpiralCurriculum _curriculum() => SpiralCurriculum.fromJson(_json(SpiralRepository.asset));

Finder _k(String key) => find.byKey(ValueKey(key));

/// تقدّم درس «المريض أولًا» أُجيبت كل خطواته، والطالب عند آخر سؤال («إنهاء الأسئلة» يفتح الخاتمة).
PrepProgress _pfAtLastQuestion(PfLesson l) {
  final all = PrepProgress();
  final p = all.of(l.id);
  p.answers[pfPuzzleKey] = 0;
  for (final s in l.explore.structures) {
    p.checked.add(pfExploreKey(s.id));
  }
  p.texts[pfWhyTextKey] = 'An answer written by the student.';
  p.answers[pfWhyRevealedKey] = 1;
  p.answers[pfWhyRatingKey] = 0;
  for (final r in l.compare.fillRows) {
    for (final c in l.compare.columns) {
      p.answers[pfCompareKey(r.id, c.id)] = 0;
    }
  }
  p.answers[pfCompareCheckedKey] = 1;
  for (final q in l.quiz) {
    p.answers[pfQuizKey(q.id)] = q.answer;
  }
  final steps = pfJourney(l);
  p.total = steps.length;
  p.furthest = steps.length - 2;
  p.lastStep = steps[steps.length - 2].id;
  return all;
}

/// تقدّم درس OSCE Prep أُجيبت كل أسئلته، والطالب عند الشاشة قبل النتيجة.
PrepProgress _prepBeforeResult(PrepLesson l) {
  final all = PrepProgress();
  final p = all.of(l.id);
  final steps = prepJourney(l);
  for (final s in steps) {
    final q = s.question;
    if (q != null) p.answers[s.id] = q.answer;
  }
  p.total = steps.length;
  p.furthest = steps.length - 2;
  p.lastStep = steps[steps.length - 2].id;
  return all;
}

void main() {
  late List<SpiralLink> opened;
  late MemoryPrepProgressStore store;

  LearnNav nav() => LearnNav(
        bundle: _DiskBundle(),
        prepStore: store,
        ecgStore: MemoryEcgProgressStore(),
        abgStore: MemoryAbgProgressStore(),
        openLink: (_, link, _) async => opened.add(link),
      );

  Future<void> pump(WidgetTester tester, Widget home, {Size size = const Size(420, 3000)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      builder: (_, child) => Directionality(textDirection: appTextDirection, child: child!),
      home: home,
    ));
    await tester.pumpAndSettle();
  }

  /// الخاتمة وحدها، كأن الدرس فُتح من بطاقة مادته [subject] في Learn.
  Future<void> pumpEnding(
    WidgetTester tester,
    String lessonId, {
    String? subject,
    String title = 'The lesson title',
    List<String> points = const [],
    bool stationIsMain = false,
    bool fromSubject = false,
  }) {
    final ending = Scaffold(
      body: SingleChildScrollView(
        child: LessonEnding(
            lessonId: lessonId, title: title, keyPoints: points, stationIsMain: stationIsMain, store: store),
      ),
    );
    return pump(
        tester,
        subject == null
            ? ending
            : LearnOrigin(nav: nav(), subjectId: subject, fromSubject: fromSubject, child: ending));
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(_k(key));
    await tester.pumpAndSettle();
    await tester.tap(_k(key));
    await tester.pumpAndSettle();
  }

  String text(WidgetTester tester, String key) => tester.widget<Text>(_k(key)).data!;

  String textIn(WidgetTester tester, String key) => tester
      .widgetList<Text>(find.descendant(of: _k(key), matching: find.byType(Text)))
      .map((t) => t.data ?? '')
      .join(' | ');

  Color? fill(WidgetTester tester, String key) =>
      tester.widget<ElevatedButton>(_k(key)).style!.backgroundColor!.resolve(<WidgetState>{});

  Future<void> finish(Iterable<String> ids, {Iterable<String> open = const []}) async {
    final all = await store.load();
    for (final id in ids) {
      all.of(id).completed = true;
    }
    for (final id in open) {
      all.of(id).markOpened();
    }
    await store.save(all);
  }

  Future<int> cardsOf(String lessonId) async =>
      (await CardBankLoader(bundle: _DiskBundle()).load()).cards.where((c) => c.lessonId == lessonId).length;

  setUp(() {
    appLanguage.value = 'en';
    opened = [];
    store = MemoryPrepProgressStore();
    LearnNav.fallback = nav();
  });
  tearDown(() {
    appLanguage.value = 'en';
    LearnNav.fallback = const LearnNav();
  });

  group('the shared ending', () {
    testWidgets('done and the name; up to three key points, word for word and in order', (tester) async {
      const points = [
        'First point, exactly as the lesson file has it.',
        'Second point: with a number 3.5 and a sign > kept as they are.',
        'Third point.',
        'Fourth point, never shown.',
        'Fifth point, never shown.',
      ];
      await pumpEnding(tester, 'cv_blood_flow', subject: 'y2-physiology-1', title: 'Blood Flow Through the Heart', points: points);
      expect(text(tester, 'ending-done'), 'Done');
      expect(text(tester, 'ending-title'), 'Blood Flow Through the Heart');
      expect(find.text('What you learned'), findsOneWidget);
      expect([for (var i = 0; i < 3; i++) text(tester, 'ending-point-$i')], points.take(3));
      expect(_k('ending-point-3'), findsNothing);
      expect(lessonEndingMaxPoints, 3);
      // المحتوى إنجليزي: من اليسار إلى اليمين حتى في الواجهة العربية
      appLanguage.value = 'ar';
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(_k('ending-point-0')).textDirection, TextDirection.ltr);
      expect(text(tester, 'ending-point-0'), points.first);
      expect(find.text('ما تعلّمته'), findsOneWidget);
      expect(text(tester, 'ending-done'), 'تم');
    });

    testWidgets('a lesson without key points: the part is left out, nothing is written for it', (tester) async {
      await pumpEnding(tester, 'cv_blood_flow', subject: 'y2-physiology-1');
      expect(_k('lesson-ending'), findsOneWidget);
      expect(_k('ending-learned'), findsNothing);
      expect(find.text('What you learned'), findsNothing);
      expect(_k('ending-next'), findsOneWidget);
    });

    testWidgets('added to your review: the real number of cards; left out when there are none', (tester) async {
      final cards = await cardsOf('im.cvs.chest-pain');
      expect(cards, greaterThan(0));
      await pumpEnding(tester, 'im.cvs.chest-pain', subject: 'y6-osce-cvs');
      expect(textIn(tester, 'ending-cards'), 'Added to your review: $cards cards');

      // درس بلا بطاقات في البنك
      const none = 'cv_blood_flow';
      expect(await cardsOf(none), 0);
      await pumpEnding(tester, none, subject: 'y2-physiology-1');
      expect(_k('ending-cards'), findsNothing);
      expect(find.textContaining('Added to your review'), findsNothing);
    });

    test('the number of cards in words, in both languages', () {
      expect([for (final n in [1, 2, 5, 12]) reviewCardsLabel(n)], ['1 card', '2 cards', '5 cards', '12 cards']);
      appLanguage.value = 'ar';
      expect([for (final n in [1, 2, 3, 10, 11, 12]) reviewCardsLabel(n)],
          ['بطاقة واحدة', 'بطاقتان', '3 بطاقات', '10 بطاقات', '11 بطاقة', '12 بطاقة']);
    });

    testWidgets('next step 1: the next unfinished item of the same subject, on one main button', (tester) async {
      await pumpEnding(tester, 'cv_blood_flow', subject: 'y2-physiology-1');
      expect(find.text('Next step'), findsOneWidget);
      expect(textIn(tester, 'ending-next'), 'Lesson: Cardiac Cycle');
      expect(find.byType(ElevatedButton), findsOneWidget);
      expect(find.byType(OutlinedButton), findsNothing);
      await tap(tester, 'ending-next');
      expect(opened.single.lessonKey, 'cv_cardiac_cycle');

      // الدرس التالي منتهٍ: ما بعده مختبر، بكلمة نوعه
      opened.clear();
      await finish(['cv_cardiac_cycle']);
      await pumpEnding(tester, 'cv_blood_flow', subject: 'y2-physiology-1');
      expect(textIn(tester, 'ending-next'), 'Lab: Lub and dub: what do you hear?');
      await tap(tester, 'ending-next');
      expect(opened.single.lessonId, 'bs.cvs.heart-sounds-lab');
    });

    testWidgets('next step 2: then the next subject of the same year', (tester) async {
      final c = _curriculum();
      await finish([for (final l in c.subject('y2-physiology-1')!.links) l.progressId!]);
      await pumpEnding(tester, 'bs.cvs.ecg-basics-lab', subject: 'y2-physiology-1');
      expect(textIn(tester, 'ending-next'), 'Next subject: Anatomy (Thorax, Abdomen, Pelvis)');
      await tap(tester, 'ending-next');
      expect(find.byType(SpiralSubjectScreen), findsOneWidget);
      expect(find.text('Heart Chambers'), findsOneWidget);
      expect(find.byType(LessonEnding), findsNothing); // مكان الدرس، لا فوقه
    });

    testWidgets('next step 3: then All subjects', (tester) async {
      final c = _curriculum();
      await finish([
        for (final s in c.subjectsOf(c.years[1]))
          for (final l in s.links)
            if (l.progressId != null) l.progressId!,
      ]);
      await pumpEnding(tester, 'bs.cvs.ecg-basics-lab', subject: 'y2-physiology-1');
      expect(textIn(tester, 'ending-next'), 'All subjects');
      await tap(tester, 'ending-next');
      expect(find.byType(SpiralCurriculumScreen), findsOneWidget);
      expect(find.text('By system'), findsOneWidget);
    });

    testWidgets('when the station is the main button of the lesson, the next step is the quiet one', (tester) async {
      await pumpEnding(tester, 'im.cvs.chest-pain', subject: 'y6-osce-cvs', stationIsMain: true);
      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.descendant(of: _k('lesson-ending'), matching: find.byType(OutlinedButton)), findsOneWidget);
      expect(textIn(tester, 'ending-next'), startsWith('OSCE Prep: Aortic stenosis'));
      expect(tester.getSize(_k('ending-next')).height, greaterThanOrEqualTo(48));
    });

    testWidgets('a small link goes back to the subject', (tester) async {
      // فُتح الدرس من Learn مباشرة («المتابعة»): الرابط يفتح مادته مكانه
      await pumpEnding(tester, 'cv_blood_flow', subject: 'y2-physiology-1');
      expect(textIn(tester, 'ending-subject'), 'Back to Physiology (1)');
      expect(tester.getSize(_k('ending-subject')).height, greaterThanOrEqualTo(48));
      await tap(tester, 'ending-subject');
      expect(find.byType(SpiralSubjectScreen), findsOneWidget);
      expect(find.text('Cardiac Cycle'), findsOneWidget);

      // فُتح من شاشة المادة: رجوع إليها، بلا شاشة ثانية
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), navigatorKey: key, home: const Text('the subject screen')));
      key.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => LearnOrigin(
                nav: nav(),
                subjectId: 'y2-physiology-1',
                fromSubject: true,
                child: Scaffold(body: LessonEnding(lessonId: 'cv_blood_flow', title: 'T', store: store)),
              )));
      await tester.pumpAndSettle();
      await tap(tester, 'ending-subject');
      expect(find.text('the subject screen'), findsOneWidget);
      expect(find.byType(SpiralSubjectScreen), findsNothing);
    });

    testWidgets('a lesson opened from another door finds its subject in the curriculum', (tester) async {
      await pumpEnding(tester, 'im.gi.examination'); // بلا LearnOrigin: من OSCE Prep أو خطة الدراسة
      expect(textIn(tester, 'ending-subject'), contains('Back to '));
      expect(textIn(tester, 'ending-next'), startsWith('OSCE Prep: '));
      // درس غير مربوط بأي مادة: «كل المواد» فقط، بلا رابط مادة
      await pumpEnding(tester, 'not.in.the.curriculum');
      expect(textIn(tester, 'ending-next'), 'All subjects');
      expect(_k('ending-subject'), findsNothing);
    });

    testWidgets('Arabic: labels in Arabic, lesson names stay English, right to left', (tester) async {
      appLanguage.value = 'ar';
      final cards = await cardsOf('im.cvs.chest-pain');
      await pumpEnding(tester, 'im.cvs.chest-pain', subject: 'y6-osce-cvs', title: 'Chest pain assessment');
      expect(text(tester, 'ending-done'), 'تم');
      expect(text(tester, 'ending-title'), 'Chest pain assessment');
      expect(textIn(tester, 'ending-cards'), 'أُضيف إلى مراجعتك: ${reviewCardsLabel(cards)}');
      expect(find.text('الخطوة التالية'), findsOneWidget);
      expect(textIn(tester, 'ending-next'), startsWith('تحضير OSCE: Aortic stenosis'));
      expect(textIn(tester, 'ending-subject'), startsWith('العودة إلى '));
      expect(Directionality.of(tester.element(_k('ending-done'))), TextDirection.rtl);
      expect(tester.takeException(), isNull);
    });
  });

  group('the ending inside each kind of lesson', () {
    testWidgets('patient-first lesson: after its own ending, once, and its key points are not repeated',
        (tester) async {
      const id = 'bs.anat.where-is-it';
      final ref = PfCatalog.fromJson(_json(PfRepository.catalogAsset)).byId(id)!;
      final lesson = PfLesson.fromJson(_json(ref.asset!));
      store = MemoryPrepProgressStore(_pfAtLastQuestion(lesson));
      await pump(
          tester,
          PatientFirstLessonScreen(
            lessonRef: ref,
            repository: PfRepository(bundle: _DiskBundle()),
            progressStore: store,
            heartAvailable: false,
          ),
          size: const Size(420, 4000));
      expect(_k('lesson-ending'), findsNothing); // ليس قبل نهاية الدرس
      await tap(tester, 'pf-next');
      expect(find.byType(LessonEnding), findsOneWidget);
      expect(text(tester, 'ending-title'), ref.title);
      // ما يعرضه الدرس في نهايته باقٍ كما هو، والخاتمة بعده
      for (final own in ['pf-result', 'pf-key-points', 'pf-sources']) {
        expect(tester.getRect(_k(own)).top, lessThan(tester.getRect(_k('lesson-ending')).top), reason: own);
      }
      // نقاط الدرس تظهر مرة واحدة (في بطاقته)، فلا تتكرّر في الخاتمة
      expect(_k('ending-learned'), findsNothing);
      for (final point in lesson.keyPoints) {
        expect(find.text(point), findsOneWidget);
      }
      // السنة الأولى: المحطة رابط اختياري صغير، والزر الأساسي هو الخطوة التالية
      expect(find.descendant(of: _k('lesson-ending'), matching: find.byType(ElevatedButton)), findsOneWidget);
      expect(textIn(tester, 'ending-next'), 'Lesson: Bones by shape');
      // زر أساسي واحد على الشاشة: «إنهاء» في شريط الدرس صار ثانويًا
      expect(fill(tester, 'pf-next'), isNot(fill(tester, 'ending-next')));
      final cards = await cardsOf(id);
      if (cards > 0) expect(textIn(tester, 'ending-cards'), 'Added to your review: ${reviewCardsLabel(cards)}');
      expect((await store.load()).peek(id)!.completed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('OSCE Prep lesson: three of its key points word for word; the station stays the main button',
        (tester) async {
      const id = 'im.cvs.chest-pain';
      final ref = PrepCatalog.fromJson(_json('assets/osce_prep/catalog.json')).lessonById(id)!;
      final lesson = PrepLesson.fromJson(_json('assets/osce_prep/lessons/$id.json'));
      expect(lesson.keyPoints, hasLength(5));

      Future<void> open({PrepCaseLoader? cases}) async {
        store = MemoryPrepProgressStore(_prepBeforeResult(lesson));
        await pump(
            tester,
            PrepLessonScreen(
                lessonRef: ref, repository: PrepRepository(bundle: _DiskBundle()), progressStore: store, loadCases: cases),
            size: const Size(420, 4000));
        expect(_k('lesson-ending'), findsNothing);
        await tap(tester, 'prep-next');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
      }

      // بلا محطة على الخادم: زر الخطوة التالية هو الأساسي
      await open();
      expect(find.byType(LessonEnding), findsOneWidget);
      expect(text(tester, 'ending-title'), ref.title.text);
      expect([for (var i = 0; i < 3; i++) text(tester, 'ending-point-$i')], [for (final k in lesson.keyPoints.take(3)) k.text]);
      expect(_k('ending-point-3'), findsNothing);
      expect(_k('prep-practice'), findsNothing);
      expect(find.descendant(of: _k('lesson-ending'), matching: find.byType(ElevatedButton)), findsOneWidget);
      expect(textIn(tester, 'ending-next'), startsWith('OSCE Prep: Aortic stenosis'));
      expect(fill(tester, 'prep-next'), isNot(fill(tester, 'ending-next'))); // «إنهاء» ثانوي
      expect((await store.load()).peek(id)!.completed, isTrue);

      // السنة السادسة والمحطة موجودة: زر المحطة (الذي يعرضه الدرس) أساسي، والخطوة التالية بعده ثانوية
      await open(
          cases: ({caseKey}) async => [
                OsceCase(id: 5, title: 'Chest pain', specialty: 'Cardiology', difficulty: 'medium', caseKey: caseKey),
              ]);
      expect(_k('prep-practice'), findsOneWidget);
      expect(fill(tester, 'prep-practice'), isNot(fill(tester, 'prep-next')));
      expect(tester.getRect(_k('prep-practice')).top, lessThan(tester.getRect(_k('lesson-ending')).top));
      expect(find.descendant(of: _k('lesson-ending'), matching: find.byType(ElevatedButton)), findsNothing);
      expect(find.descendant(of: _k('lesson-ending'), matching: find.byType(OutlinedButton)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    group('server lesson (cv_*)', () {
      late String status;
      late List<String> posted;

      Map<String, dynamic> lessonJson(String key, List<String?> points) => {
            'id': 13,
            'lesson_key': key,
            'title': 'A server lesson',
            'can_open': true,
            'is_available': true,
            'status': status,
            'sections': [
              {
                'key': 'overview',
                'display_order': 1,
                'blocks': [
                  for (final (i, p) in points.indexed)
                    {'block_type': 'text', 'display_order': i, 'title': 'Block $i', 'text': 'Body $i.', 'key_point': p},
                ],
              },
            ],
          };

      Future<void> open(WidgetTester tester, String key, List<String?> points) => pump(
          tester,
          LessonDetailScreen(
            api: ProfileApi(
              baseUrl: 'http://test.invalid',
              readToken: () async => 't',
              clearToken: () async {},
              client: MockClient((req) async {
                final Object body;
                if (req.url.path.endsWith('/progress')) {
                  status = (jsonDecode(req.body) as Map)['status'] as String;
                  posted.add(status);
                  body = {'status': status};
                } else {
                  body = lessonJson(key, points);
                }
                return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
              }),
            ),
            lessonId: 13,
            lessonTitle: 'A server lesson',
            lessonKey: key,
            onSignedOut: () {},
          ),
          size: const Size(420, 4000));

      setUp(() {
        status = 'not_started';
        posted = [];
      });

      testWidgets('opened and finished are recorded in the same store as the other lessons', (tester) async {
        await open(tester, 'cv_heart_chambers', ['Point A.', null, 'Point B.', '  ', 'Point C.', 'Point D.']);
        final atOpen = (await store.load()).peek('cv_heart_chambers')!;
        expect((atOpen.openedAt != null, atOpen.completed), (true, false));
        // الدرس لم يُنهَ: لا خاتمة، وزر الدرس نفسه كما هو
        expect(_k('lesson-ending'), findsNothing);
        expect(find.text('Mark as completed'), findsOneWidget);

        await tester.tap(find.text('Mark as completed'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 5)); // يختفي الـSnackBar
        await tester.pumpAndSettle();
        expect(posted, contains('completed'));
        expect((await store.load()).peek('cv_heart_chambers')!.completed, isTrue);

        // الخاتمة بعد زر الدرس، مرة واحدة، بثلاث نقاط من حقول key_point كما هي
        expect(find.byType(LessonEnding), findsOneWidget);
        expect(find.text('Completed ✓'), findsOneWidget);
        expect(tester.getRect(find.text('Completed ✓')).top, lessThan(tester.getRect(_k('lesson-ending')).top));
        expect(text(tester, 'ending-title'), 'A server lesson');
        expect([for (var i = 0; i < 3; i++) text(tester, 'ending-point-$i')], ['Point A.', 'Point B.', 'Point C.']);
        expect(_k('ending-point-3'), findsNothing);
        expect(textIn(tester, 'ending-next'), 'Lesson: Heart Valves & Great Vessels');
        expect(textIn(tester, 'ending-subject'), 'Back to Anatomy (Thorax, Abdomen, Pelvis)');
        expect(tester.takeException(), isNull);
      });

      testWidgets('a lesson without key points, opened again after it was completed', (tester) async {
        status = 'completed';
        await open(tester, 'cv_blood_flow', [null, null]);
        expect(find.byType(LessonEnding), findsOneWidget);
        expect(_k('ending-learned'), findsNothing);
        expect(textIn(tester, 'ending-next'), 'Lesson: Cardiac Cycle');
        final saved = (await store.load()).peek('cv_blood_flow')!;
        expect((saved.openedAt != null, saved.completed), (true, true)); // الخادم قال «مكتمل»
      });
    });
  });
}
