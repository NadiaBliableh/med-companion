// قسم OSCE Prep: سلامة ملفات المحتوى (السيناريو، الأقسام، المصادر، مفاتيح المحطات)،
// منطق الرحلة والأنشطة الثلاثة والتقدّم، ثم الشاشات (لا شبكة).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/learn_cards.dart';
import 'package:mobile/osce/osce_models.dart';
import 'package:mobile/osce/patient_station_screen.dart';
import 'package:mobile/osce_prep/prep_activities.dart';
import 'package:mobile/osce_prep/prep_activity_widgets.dart';
import 'package:mobile/osce_prep/prep_journey.dart';
import 'package:mobile/osce_prep/prep_lesson_link.dart';
import 'package:mobile/osce_prep/prep_lesson_screen.dart';
import 'package:mobile/osce_prep/prep_models.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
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

OsceCase _case(int id, String title, {String? caseKey}) => OsceCase(
    id: id, title: title, specialty: 'Cardiology', difficulty: 'medium', caseKey: caseKey);

/// مفتاح الحالة الثابت لكل درس له محطة. الباقي: لا زر.
const Map<String, String> _stationKeys = {
  'im.cvs.chest-pain': 'abu_ahmad_stemi',
  'im.cvs.aortic-stenosis': 'abu_salim_as',
  'im.cvs.atrial-fibrillation': 'um_jamil_af',
  'im.resp.copd-exacerbation': 'abu_jihad_copd',
  'im.resp.acute-asthma': 'saja_asthma',
  'im.gi.cirrhosis-ascites': 'abu_yousef_cirrhosis',
  'im.gi.upper-gi-bleed': 'um_omar_ugib',
};

/// دروس الفحص التي فيها نشاط «ترتيب الخطوات».
const Set<String> _orderLessons = {
  'im.cvs.examination',
  'im.cvs.aortic-stenosis',
  'im.resp.examination',
  'im.gi.examination',
  'im.minor.lower-limb-neuro',
  'im.minor.thyroid',
};

Future<void> _pump(WidgetTester tester, Widget home, {Size size = const Size(600, 12000)}) async {
  tester.view.physicalSize = size; // الافتراضي: كل الشاشة ظاهرة بلا تمرير
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: home)); // تطبيق جديد: بلا صفحات سابقة
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f); // داخل شاشة تتمرّر على مقاس الموبايل
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Finder _k(String key) => find.byKey(ValueKey(key));

/// ملفات القرص، مع صور توضيحية مضافة لدرس ألم الصدر (الملفات نفسها لا تحمل صورًا بعد).
class _FigureBundle extends _DiskBundle {
  static const String _svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 20">'
      '<rect width="40" height="20" fill="#2dd4bf"/></svg>';

  @override
  Future<ByteData> load(String key) async {
    if (key == '${prepFigureDir}zones.svg') {
      return ByteData.sublistView(Uint8List.fromList(utf8.encode(_svg)));
    }
    if (key.endsWith('im.cvs.chest-pain.json')) {
      final j = _json(key);
      j['figure'] = {
        'examination': 'zones.svg',
        'history': 'missing.svg',
        'pitfalls': '../catalog.svg', // مسار لا اسم ملف: يُهمل
        'quiz': 'zones.svg', // ليس قسمًا: يُهمل
      };
      return ByteData.sublistView(Uint8List.fromList(utf8.encode(jsonEncode(j))));
    }
    return super.load(key);
  }
}

/// القراءة ثم «التالي»: أطول من مدة إهمال الضغطة الثانية (I-734).
Future<void> _next(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 350));
  await _tap(tester, _k('prep-next'));
}

String? _keyOf(Widget w) => w.key is ValueKey<String> ? (w.key! as ValueKey<String>).value : null;

/// id الخطوة المعروضة الآن.
String _stepId(WidgetTester tester) {
  final w = tester
      .widget(find.byWidgetPredicate((w) => _keyOf(w)?.startsWith('prep-step-') ?? false));
  return _keyOf(w)!.substring('prep-step-'.length);
}

final RegExp _optionKey = RegExp(r'^(prep-pre|check-[a-z]+|quiz-.+)-\d+$');

/// يجيب سؤال الشاشة الحالية إن كان «التالي» مقفلًا: بما في [answers]
/// (المفتاح: `prep-pre` أو `check-history` أو `quiz-q1`)، وإلا بالخيار الأول.
Future<void> _answerIfLocked(WidgetTester tester, Map<String, int> answers) async {
  if (_k('prep-locked-hint').evaluate().isEmpty) return;
  final option = tester
      .widgetList(find.byType(InkWell))
      .map(_keyOf)
      .firstWhere((k) => k != null && _optionKey.hasMatch(k))!;
  final prefix = _optionKey.firstMatch(option)!.group(1)!;
  await _tap(tester, _k('$prefix-${answers[prefix] ?? 0}'));
}

/// يتقدّم حتى الخطوة [id].
Future<void> _goTo(WidgetTester tester, String id, {Map<String, int> answers = const {}}) async {
  for (var guard = 0; guard < 80 && _stepId(tester) != id; guard++) {
    await _answerIfLocked(tester, answers);
    await _next(tester);
  }
  expect(_stepId(tester), id);
}

/// يمشي الدرس من موضعه إلى النتيجة ويرجّع ترتيب الخطوات.
Future<List<String>> _walk(WidgetTester tester, {Future<void> Function(String id)? onStep}) async {
  final seen = [_stepId(tester)];
  while (seen.last != 'result' && seen.length < 80) {
    await onStep?.call(seen.last);
    await _answerIfLocked(tester, const {});
    await _next(tester);
    seen.add(_stepId(tester));
  }
  return seen;
}

PrepLesson _lesson(String id) =>
    PrepLesson.fromJson(_json('assets/osce_prep/lessons/$id.json'));

void main() {
  setUp(() => appLanguage.value = 'en');

  group('lesson content language', () {
    tearDown(() => appLanguage.value = 'en');
    test('lesson text is English in both app languages; Arabic kept in the model', () {
      final t = PrepText.fromJson({'ar': 'ألم الصدر', 'en': 'Chest pain'});
      for (final lang in ['ar', 'en']) {
        appLanguage.value = lang;
        expect(t.text, 'Chest pain', reason: lang);
      }
      expect(t.ar, 'ألم الصدر'); // لا يُحذف من الملف ولا من النموذج
      expect(PrepText.fromJson({'ar': 'عربي فقط'}).text, 'عربي فقط'); // بلا إنجليزي: لا نص فارغ
    });

    test('lesson files still carry their Arabic text (untouched, just not shown)', () {
      final j = _json('assets/osce_prep/lessons/im.cvs.chest-pain.json');
      expect(((j['title'] as Map)['ar'] as String).trim(), isNotEmpty);
    });
  });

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
    final available = catalog.allLessons.where((l) => l.available).toList();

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
        'im.cvs.examination',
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
      expect(available, hasLength(13));
    });

    test('a lesson is available exactly when its content file exists', () {
      for (final l in catalog.allLessons) {
        expect(l.asset, 'assets/osce_prep/lessons/${l.id}.json');
        expect(l.available, File(l.asset!).existsSync(), reason: l.id);
      }
    });

    test('station buttons: the stable case key of each linked lesson, none for the rest', () {
      final linked = <String, String>{};
      for (final ref in available) {
        final raw = _json(ref.asset!);
        final practice = PrepLesson.fromJson(raw).practice;
        expect(practice == null, !raw.containsKey('practice'), reason: ref.id);
        if (practice == null) continue;
        linked[ref.id] = practice.caseKey;
        expect(practice.caseTitle.trim(), isNotEmpty, reason: ref.id);
        expect(practice.stationTitle.isEmpty, isFalse, reason: ref.id);
        // عنوان الحالة (به تُطابق على الخادم) يساوي عنوان ملف الحالة إن كان في هذا الفرع
        final seed = File('../backend/seeds/${practice.caseKey}.json');
        if (seed.existsSync()) {
          final title = ((jsonDecode(seed.readAsStringSync()) as Map)['case'] as Map)['title'];
          expect(practice.caseTitle, title, reason: ref.id);
        }
      }
      expect(linked, _stationKeys);
    });

    test('every available lesson has a complete content file', () {
      for (final ref in available) {
        expect(File(ref.asset!).existsSync(), isTrue, reason: ref.asset);
        final raw = _json(ref.asset!);
        final lesson = PrepLesson.fromJson(raw);
        expect(lesson.id, ref.id);
        expect(raw['version'], 3, reason: ref.id);
        expect(lesson.objectives, isNotEmpty);
        expect(lesson.history, isNotEmpty);
        expect(lesson.examination, isNotEmpty);
        expect(lesson.investigations, isNotEmpty);
        expect(lesson.pitfalls, isNotEmpty);
        expect(lesson.quiz.length, inInclusiveRange(3, 5));
        final qids = lesson.quiz.map((q) => q.id).toList();
        expect(qids.toSet().length, qids.length);
        for (final q in [...lesson.quiz, ...lesson.checkpoints]) {
          expect(q.options.length, greaterThanOrEqualTo(3), reason: '${ref.id} ${q.id}');
          expect(q.answer, inInclusiveRange(0, q.options.length - 1), reason: '${ref.id} ${q.id}');
          expect(q.explanation.isEmpty, isFalse, reason: '${ref.id} ${q.id}');
        }
        // سؤال ما قبل الدرس: اختيار من متعدد واحد مع شرح
        final pre = PrepQuestion.fromJson((raw['pre_question'] as Map).cast<String, dynamic>());
        expect(pre.id, 'pre', reason: ref.id);
        expect(pre.options.length, greaterThanOrEqualTo(3), reason: ref.id);
        expect(pre.answer, inInclusiveRange(0, pre.options.length - 1), reason: ref.id);
        expect(pre.explanation.isEmpty, isFalse, reason: ref.id);
        // أهم خمس نقاط
        expect((raw['key_points'] as List).length, 5, reason: '${ref.id}: key_points');
        expect(lesson.sources, isNotEmpty, reason: ref.id);
        // صورة القسم اختيارية: إن ذُكرت فلقسم معروف وملفها موجود
        final figure = (raw['figure'] as Map?) ?? const {};
        expect(lesson.figures.length, figure.length, reason: '${ref.id}: figure');
        for (final section in lesson.figures.keys) {
          expect(File(lesson.figureAsset(section)!).existsSync(), isTrue,
              reason: '${ref.id}: figure.$section');
        }
        // ids ثابتة وفريدة داخل كل قسم
        for (final section in ['history', 'examination', 'investigations']) {
          final ids = (raw[section] as List).map((e) => (e as Map)['id'] as String).toList();
          expect(ids.every((i) => i.trim().isNotEmpty), isTrue, reason: '${ref.id}.$section');
          expect(ids.toSet().length, ids.length, reason: '${ref.id}.$section');
        }
        // كل نص في الدرس بلغتين، وعلامة المراجعة معها سببها (المصادر لها شكلها الخاص)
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
              node.forEach((k, v) {
                if (!(where == ref.id && k == 'resources')) walk(v, '$where.$k');
              });
            }
          } else if (node is List) {
            for (var i = 0; i < node.length; i++) {
              walk(node[i], '$where[$i]');
            }
          }
        }

        walk(raw, ref.id);
      }
    });

    test('scenario card: a short vignette, the examiner task and the room time', () {
      for (final ref in available) {
        final raw = _json(ref.asset!)['scenario'] as Map;
        final scenario = PrepLesson.fromJson(_json(ref.asset!)).scenario!;
        _bothLanguages(raw['vignette'], '${ref.id} vignette');
        _bothLanguages(raw['task'], '${ref.id} task');
        _bothLanguages(raw['note'], '${ref.id} note');
        expect(scenario.minutes, greaterThan(0), reason: ref.id);
        expect(scenario.source, 'An-Najah past OSCE reports', reason: ref.id);
        expect(raw['needs_review'], isTrue, reason: ref.id);
        // بطاقة قصيرة لا فقرة
        expect(scenario.vignette.en.length, lessThan(200), reason: ref.id);
        expect(scenario.task.en.length, lessThan(320), reason: ref.id);
      }
    });

    test('every question has a section: one checkpoint per section, no orphan questions', () {
      for (final ref in available) {
        final raw = _json(ref.asset!);
        final lesson = PrepLesson.fromJson(raw);
        for (final q in [...raw['checkpoints'] as List, ...raw['quiz'] as List]) {
          expect(prepSectionIds, contains((q as Map)['section']), reason: '${ref.id} ${q['id']}');
        }
        expect(lesson.checkpoints.map((q) => q.section).toList(), prepSectionIds, reason: ref.id);
        expect(lesson.checkpoints.map((q) => q.id).toSet().length, 4, reason: ref.id);
        expect(prepQuestionProblems(lesson), isEmpty, reason: ref.id);
      }
    });

    test('orphan questions and missing checkpoints are reported', () {
      final raw = _json('assets/osce_prep/lessons/im.cvs.chest-pain.json');
      (raw['quiz'] as List).first['section'] = 'viva';
      (raw['checkpoints'] as List).removeLast();
      ((raw['quiz'] as List)[1] as Map).remove('section');
      final problems = prepQuestionProblems(PrepLesson.fromJson(raw));
      expect(problems, contains('q1: unknown section "viva"'));
      expect(problems, contains('q2: unknown section "null"'));
      expect(problems, contains('pitfalls: 0 checkpoint questions'));
    });

    test('section links: every question points back to a screen that comes before it', () {
      for (final ref in available) {
        final lesson = PrepLesson.fromJson(_json(ref.asset!));
        final steps = prepJourney(lesson);
        for (var i = 0; i < steps.length; i++) {
          final s = steps[i];
          if (s.kind != PrepStepKind.checkpoint && s.kind != PrepStepKind.quiz) continue;
          final start = prepSectionStart(steps, s.section);
          expect(start, inInclusiveRange(0, i - 1), reason: '${ref.id} ${s.id}');
          expect(steps[start].kind, PrepStepKind.content, reason: '${ref.id} ${s.id}');
          expect(steps[start].section, s.section, reason: '${ref.id} ${s.id}');
          expect(steps[start].page, 0, reason: '${ref.id} ${s.id}');
          expect(prepSectionNumber(s.section), inInclusiveRange(1, 4));
        }
      }
    });

    test('examiner questions are labelled asked or likely, with answers and a source', () {
      for (final ref in available) {
        final raw = _json(ref.asset!)['examiner'] as Map;
        final examiner = PrepLesson.fromJson(_json(ref.asset!)).examiner!;
        expect(raw['source'], 'An-Najah past OSCE reports', reason: ref.id);
        expect(raw['needs_review'], isTrue, reason: ref.id);
        expect(examiner.seconds, 150, reason: ref.id); // جزء النقاش: دقيقتان ونصف
        expect(examiner.questions.length, inInclusiveRange(5, 10), reason: ref.id);
        expect(examiner.questions.map((q) => q.id).toSet().length, examiner.questions.length);
        for (final q in raw['questions'] as List) {
          expect((q as Map)['asked'], isA<bool>(), reason: '${ref.id} ${q['id']}');
          _bothLanguages(q['question'], '${ref.id} ${q['id']} question');
          _bothLanguages(q['answer'], '${ref.id} ${q['id']} answer');
          expect((q['source'] as String).trim(), isNotEmpty, reason: '${ref.id} ${q['id']}');
        }
        expect(examiner.questions.where((q) => q.asked), isNotEmpty, reason: ref.id);
        expect(examiner.mistakes.length, inInclusiveRange(3, 6), reason: ref.id);
      }
    });

    test('spot the mistake: 3 to 5 mistakes, each explained, among correct sentences', () {
      for (final ref in available) {
        final spot = PrepLesson.fromJson(_json(ref.asset!)).spot!;
        expect(spot.mistakeCount, inInclusiveRange(3, 5), reason: ref.id);
        expect(spot.segments.length - spot.mistakeCount, greaterThanOrEqualTo(2), reason: ref.id);
        expect(spot.segments.map((s) => s.id).toSet().length, spot.segments.length);
        for (final s in spot.segments) {
          expect(s.explanation != null, s.mistake, reason: '${ref.id} ${s.id}');
        }
        expect((_json(ref.asset!)['spot'] as Map)['needs_review'], isTrue, reason: ref.id);
      }
    });

    test('order the steps: only in the examination lessons, in the lesson order', () {
      final withOrder = <String>{};
      for (final ref in available) {
        final lesson = PrepLesson.fromJson(_json(ref.asset!));
        if (lesson.orderSteps.isEmpty) continue;
        withOrder.add(ref.id);
        final examIds = lesson.examination.map((s) => s.id).toList();
        expect(lesson.orderSteps.length, inInclusiveRange(4, 7), reason: ref.id);
        expect(lesson.orderSteps.toSet().length, lesson.orderSteps.length, reason: ref.id);
        final at = lesson.orderSteps.map(examIds.indexOf).toList();
        expect(at.every((i) => i >= 0), isTrue, reason: ref.id);
        expect(at, [...at]..sort(), reason: '${ref.id}: same order as the examination section');
      }
      expect(withOrder, _orderLessons);
    });

    test('resources: fixed shape, https links, under every section', () {
      const keys = {'type', 'title', 'source', 'url', 'lang', 'minutes', 'pages', 'needs_review'};
      final types = LearnResourceType.values.map((t) => t.code).toSet();
      for (final ref in available) {
        final raw = _json(ref.asset!)['resources'] as Map;
        expect(raw.keys.toSet(), prepSectionIds.toSet(), reason: ref.id);
        final lesson = PrepLesson.fromJson(_json(ref.asset!));
        var total = 0;
        for (final section in prepSectionIds) {
          final list = raw[section] as List;
          expect(lesson.resources[section], hasLength(list.length), reason: '${ref.id}.$section');
          expect(list.length, lessThanOrEqualTo(5), reason: '${ref.id}.$section');
          final urls = <String>{};
          for (final r in list) {
            final where = '${ref.id}.$section ${(r as Map)['url']}';
            expect(keys.containsAll(r.keys), isTrue, reason: where);
            expect(types, contains(r['type']), reason: where);
            expect((r['title'] as String).trim(), isNotEmpty, reason: where);
            expect((r['source'] as String).trim(), isNotEmpty, reason: where);
            final url = Uri.parse(r['url'] as String);
            expect(url.scheme, 'https', reason: where);
            expect(url.host, contains('.'), reason: where);
            expect(['ar', 'en'], contains(r['lang']), reason: where);
            expect(r['needs_review'], isTrue, reason: where);
            for (final n in ['minutes', 'pages']) {
              if (r.containsKey(n)) expect(r[n], isA<int>().having((v) => v, n, greaterThan(0)));
            }
            if (r['type'] == 'video') expect(r['minutes'], isNotNull, reason: where);
            expect(urls.add(r['url'] as String), isTrue, reason: '$where: duplicate');
            total++;
          }
        }
        expect(total, greaterThanOrEqualTo(5), reason: ref.id);
      }
    });

    test('a resource that is not https is rejected', () {
      Map<String, dynamic> res(String url) =>
          {'type': 'guideline', 'title': 'x', 'source': 'y', 'url': url, 'lang': 'en'};
      expect(LearnResource.fromJson(res('https://www.nice.org.uk/guidance/cg95')).type,
          LearnResourceType.guideline);
      expect(() => LearnResource.fromJson(res('http://www.nice.org.uk/guidance/cg95')),
          throwsFormatException);
      expect(() => LearnResource.fromJson({...res('https://a.b'), 'type': 'podcast'}),
          throwsFormatException);
    });

    test('content files are shipped with the app (declared in pubspec)', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final repo = PrepRepository(); // rootBundle: ما يُشحن فعلًا مع التطبيق
      final shipped = await repo.catalog();
      for (final ref in shipped.allLessons.where((l) => l.available)) {
        final lesson = await repo.lesson(ref);
        expect(lesson.id, ref.id);
        for (final section in lesson.figures.keys) {
          // يفشل إن لم يُذكر مجلد الصور في pubspec
          expect(await rootBundle.loadString(lesson.figureAsset(section)!), contains('<svg'));
        }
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

  group('journey', () {
    test('screens come in the room-prep order', () {
      expect(prepJourney(_lesson('im.cvs.chest-pain')).map((s) => s.id).toList(), [
        'scenario',
        'pre',
        'objectives',
        'history-socrates',
        'history-socrates-2',
        'history-red_flags',
        'history-risk_factors',
        'history-background',
        'check-history',
        'examination-1',
        'examination-2',
        'check-examination',
        'investigations-1',
        'investigations-2',
        'check-investigations',
        'pitfalls-1',
        'pitfalls-2',
        'check-pitfalls',
        'spot',
        'examiner-1',
        'examiner-2',
        'examiner-mistakes',
        'key-points',
        'quiz-q1',
        'quiz-q2',
        'quiz-q3',
        'quiz-q4',
        'quiz-q5',
        'viva',
        'result',
      ]);
      // درس فحص: «ترتيب الخطوات» بعد سؤال تحقق قسم الفحص مباشرة
      final ids = prepJourney(_lesson('im.resp.examination')).map((s) => s.id).toList();
      expect(ids.indexOf('order'), ids.indexOf('check-examination') + 1);
    });

    test('one idea per screen: at most five bullets or four steps, for every lesson', () {
      for (final file in Directory('assets/osce_prep/lessons').listSync().whereType<File>()) {
        final lesson = PrepLesson.fromJson(_json(file.path));
        final steps = prepJourney(lesson);
        expect(steps.map((s) => s.id).toSet().length, steps.length, reason: lesson.id);
        expect(steps.first.kind, PrepStepKind.scenario);
        expect(steps.last.kind, PrepStepKind.result);
        for (final section in prepSectionIds) {
          final screens =
              steps.where((s) => s.kind == PrepStepKind.content && s.section == section).toList();
          expect(screens, isNotEmpty, reason: '${lesson.id}.$section');
          for (var i = 0; i < screens.length; i++) {
            final s = screens[i];
            expect(s.texts.length, lessThanOrEqualTo(prepMaxBullets), reason: s.id);
            expect(s.steps.length, lessThanOrEqualTo(prepMaxSteps), reason: s.id);
            expect(s.texts.length + s.steps.length, greaterThan(0), reason: s.id);
            expect(s.page, i, reason: s.id);
            expect(s.pages, screens.length, reason: s.id);
            expect(s.lastOfSection, i == screens.length - 1, reason: s.id); // «للتعمق» مرة لكل قسم
          }
          // لا بند ضائع ولا مكرر
          final shown = screens.fold<int>(0, (n, s) => n + s.texts.length + s.steps.length);
          final all = switch (section) {
            'history' => lesson.history.fold<int>(0, (n, g) => n + g.items.length),
            'examination' => lesson.examination.length,
            'investigations' => lesson.investigations.length,
            _ => lesson.pitfalls.length,
          };
          expect(shown, all, reason: '${lesson.id}.$section');
        }
        for (final s in steps.where((s) => s.kind == PrepStepKind.examiner)) {
          expect(s.examiner.length, inInclusiveRange(1, prepMaxBullets), reason: s.id);
        }
        expect(steps.where((s) => s.kind == PrepStepKind.checkpoint), hasLength(4));
        expect(steps.where((s) => s.kind == PrepStepKind.quiz), hasLength(lesson.quiz.length));
        expect(steps.where((s) => s.kind == PrepStepKind.viva), hasLength(1));
        expect(steps.where((s) => s.kind == PrepStepKind.spot), hasLength(1));
        expect(steps.any((s) => s.kind == PrepStepKind.order), _orderLessons.contains(lesson.id));
      }
    });

    test('lists are split into balanced screens', () {
      expect(prepChunks([1, 2, 3, 4, 5, 6, 7, 8], 5), [
        [1, 2, 3, 4],
        [5, 6, 7, 8],
      ]);
      expect(prepChunks([1, 2, 3, 4, 5], 5), [
        [1, 2, 3, 4, 5],
      ]);
      expect(prepChunks([1, 2, 3, 4, 5, 6, 7], 4).map((c) => c.length), [4, 3]);
      expect(prepChunks(<int>[], 5), isEmpty);
    });
  });

  group('activities (state logic)', () {
    test('viva: answer hidden until reveal, then a self-rating moves on', () {
      final s = VivaSession(questionIds: ['e1', 'e2', 'e3']);
      expect(s.phase, VivaPhase.ready);
      expect(s.clock, '2:30');
      expect(s.currentId, isNull);
      s.tick(); // العدّاد لا يعمل قبل البدء
      expect(s.remainingSeconds, 150);

      s.start();
      expect(s.phase, VivaPhase.running);
      expect(s.currentId, 'e1');
      s.rate(VivaRating.knew); // لا تقييم قبل كشف الإجابة
      expect(s.currentId, 'e1');
      expect(s.ratings, isEmpty);

      s.reveal();
      expect(s.revealed, isTrue);
      s.rate(VivaRating.missed);
      expect(s.currentId, 'e2');
      expect(s.revealed, isFalse); // السؤال التالي إجابته مخفية
      s
        ..reveal()
        ..rate(VivaRating.unsure)
        ..reveal()
        ..rate(VivaRating.knew);
      expect(s.phase, VivaPhase.finished);
      expect(s.timeUp, isFalse);
      expect(s.missedIds, ['e1']);
      expect(s.knewIds, ['e3']);
      expect(s.unreachedIds, isEmpty);
      expect(s.count(VivaRating.unsure), 1);
      expect(s.answered, 3);
    });

    test('viva: the countdown ends the session and leaves the rest unreached', () {
      final s = VivaSession(questionIds: ['e1', 'e2'], totalSeconds: 65)..start();
      expect(s.clock, '1:05');
      s
        ..reveal()
        ..rate(VivaRating.missed);
      for (var i = 0; i < 64; i++) {
        s.tick();
      }
      expect(s.clock, '0:01');
      expect(s.phase, VivaPhase.running);
      s.tick();
      expect(s.phase, VivaPhase.finished);
      expect(s.timeUp, isTrue);
      expect(s.unreachedIds, ['e2']);
      s
        ..tick()
        ..reveal()
        ..rate(VivaRating.knew); // بعد الانتهاء: لا شيء يتغيّر
      expect(s.remainingSeconds, 0);
      expect(s.ratings, {'e1': VivaRating.missed});

      s.start(); // جولة جديدة تبدأ من الصفر
      expect(s.clock, '1:05');
      expect(s.ratings, isEmpty);
      expect(s.currentId, 'e1');
      expect((VivaSession(questionIds: const [])..start()).phase, VivaPhase.finished);
    });

    test('spot the mistake: found, missed and false alarms give the score', () {
      final s = SpotSession(segments: {'s1': false, 's2': true, 's3': true, 's4': false, 's5': true});
      expect(s.mistakeCount, 3);
      s
        ..toggle('s2')
        ..toggle('s4')
        ..toggle('s3')
        ..toggle('s3') // إلغاء الاختيار
        ..toggle('zzz'); // جملة غير موجودة
      expect(s.selected, {'s2', 's4'});
      expect(s.perfect, isFalse);
      s.check();
      expect(s.verdict('s2'), SpotVerdict.found);
      expect(s.verdict('s3'), SpotVerdict.missed);
      expect(s.verdict('s4'), SpotVerdict.falseAlarm);
      expect(s.verdict('s1'), SpotVerdict.fine);
      expect([s.found, s.missed, s.falseAlarms, s.score], [1, 2, 1, 0]);
      s.toggle('s5'); // بعد التحقق: لا تغيير
      expect(s.selected, {'s2', 's4'});

      s
        ..reset()
        ..toggle('s2')
        ..toggle('s3')
        ..toggle('s5')
        ..check();
      expect(s.score, 3);
      expect(s.perfect, isTrue);
    });

    test('order the steps: a fixed shuffle that never starts solved', () {
      const correct = ['a', 'b', 'c', 'd', 'e', 'f'];
      for (var seed = 0; seed < 200; seed++) {
        final s = OrderSession(correct: correct, seed: seed);
        expect(s.solved, isFalse, reason: 'seed $seed');
        expect(s.current.toSet(), correct.toSet());
        expect(s.current, OrderSession(correct: correct, seed: seed).current); // نفس الخلط دائمًا
      }
      expect(OrderSession(correct: const ['a', 'b'], seed: 3).current, ['b', 'a']);
      expect(OrderSession.seedOf('im.resp.examination'), OrderSession.seedOf('im.resp.examination'));
      expect(OrderSession.seedOf('im.resp.examination'),
          isNot(OrderSession.seedOf('im.gi.examination')));
      for (final id in _orderLessons) {
        final lesson = _lesson(id);
        expect(OrderSession(correct: lesson.orderSteps, seed: OrderSession.seedOf(id)).solved,
            isFalse, reason: id);
      }
    });

    test('order the steps: moves give immediate feedback and stop when solved', () {
      const correct = ['a', 'b', 'c', 'd'];
      final s = OrderSession(correct: correct, seed: 5);
      // ترتيب معروف للاختبار
      s.current
        ..clear()
        ..addAll(['b', 'a', 'd', 'c']);
      expect(s.inPlaceCount, 0);
      s.nudge(0, -1); // خارج الحدود
      s.nudge(3, 1);
      expect(s.moves, 0);

      s.nudge(1, -1); // a للأعلى
      expect(s.current, ['a', 'b', 'd', 'c']);
      expect([s.inPlace(0), s.inPlace(1), s.inPlace(2), s.inPlace(3)], [true, true, false, false]);
      expect(s.inPlaceCount, 2);
      s.move(3, 2); // سحب c إلى موضعها
      expect(s.solved, isTrue);
      expect(s.moves, 2);
      s
        ..move(0, 3)
        ..nudge(0, 1)
        ..reorder(0, 4); // بعد الحل: ثابت
      expect(s.current, correct);
      expect(s.moves, 2);

      final r = OrderSession(correct: correct, seed: 5);
      r.current
        ..clear()
        ..addAll(['d', 'a', 'b', 'c']);
      r.reorder(0, 4); // بمعنى onReorder القديم: الموضع قبل الحذف
      expect(r.current, correct);
    });
  });

  group('progress', () {
    test('progress and the review-later list survive a save and load', () async {
      final store = MemoryPrepProgressStore();
      final all = await store.load();
      expect(all.peek('im.cvs.chest-pain'), isNull);
      final p = all.of('im.cvs.chest-pain')
        ..furthest = 9
        ..total = 30
        ..lastStep = 'examination-1'
        ..answers['pre'] = 1
        ..checked.add('prepare')
        ..reviewLater.addAll(['e5', 'e2']);
      all.of('im.cvs.atrial-fibrillation').reviewLater.add('e1');
      expect(p.started, isTrue);
      expect(p.fraction, closeTo(9 / 29, 1e-9));
      await store.save(all);

      final back = await store.load();
      final q = back.of('im.cvs.chest-pain');
      expect([q.furthest, q.total, q.lastStep, q.completed], [9, 30, 'examination-1', false]);
      expect(q.answers, {'pre': 1});
      expect(q.checked, {'prepare'});
      // القائمة التي ستستعملها خطة الدراسة: مرتّبة بالدرس ثم السؤال
      expect(back.reviewLater, const [
        PrepReviewItem('im.cvs.atrial-fibrillation', 'e1'),
        PrepReviewItem('im.cvs.chest-pain', 'e2'),
        PrepReviewItem('im.cvs.chest-pain', 'e5'),
      ]);
      expect(back.peek('im.gi.examination'), isNull); // القراءة لا تنشئ سجلًا
    });

    test('a completed lesson stays completed when it is restarted', () {
      final p = PrepLessonProgress(furthest: 29, total: 30, completed: true, lastStep: 'result')
        ..answers['quiz-q1'] = 2
        ..reviewLater.add('e3');
      expect(p.fraction, 1);
      p.restart();
      expect(p.answers, isEmpty);
      expect(p.lastStep, isNull);
      expect(p.completed, isTrue);
      expect(p.fraction, 1);
      expect(p.reviewLater, {'e3'});
      expect(PrepLessonProgress().fraction, 0);
      expect(PrepLessonProgress().started, isFalse);
      expect(PrepProgress.fromJson(const {}).lessons, isEmpty);
    });
  });

  group('screens', () {
    PrepLessonRef chestPain(PrepCatalog c) => c.lessonById('im.cvs.chest-pain')!;

    PrepLessonScreen screen(PrepLessonRef ref, PrepRepository repo,
            {PrepProgressStore? store, PrepCaseLoader? loadCases, LinkOpener? opener}) =>
        PrepLessonScreen(
            key: UniqueKey(),
            lessonRef: ref,
            repository: repo,
            progressStore: store ?? MemoryPrepProgressStore(),
            loadCases: loadCases,
            opener: opener);

    testWidgets('two quick taps on Next move one step only (I-734)', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      await _pump(tester, screen(chestPain(catalog!), repo));
      await _goTo(tester, 'history-socrates', answers: const {'pre': 0});
      // الخطوة الجديدة (أثناء الانتقال تُرسم القديمة معها)
      String shown() => _keyOf(tester
              .widgetList(find.byWidgetPredicate((w) => _keyOf(w)?.startsWith('prep-step-') ?? false))
              .last)!
          .substring('prep-step-'.length);
      final at = shown();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(_k('prep-next'));
      await tester.pump(const Duration(milliseconds: 250)); // ضغطتان بينهما ربع ثانية
      final second = shown();
      expect(second, isNot(at));
      await tester.tap(_k('prep-next'));
      await tester.pump();
      expect(shown(), second); // الثانية أُهملت: الخطوة التالية لم تُتخطَّ

      await tester.pump(const Duration(milliseconds: 100)); // مرّت المدة: الضغطة تعمل
      await tester.tap(_k('prep-next'));
      await tester.pumpAndSettle();
      final third = _stepId(tester);
      expect(third, isNot(second));
      // «السابق» بلا مهلة
      await tester.tap(_k('prep-prev'));
      await tester.pumpAndSettle();
      expect(_stepId(tester), second);
    });

    testWidgets('screen reader: every card is read alone, and a closed card does nothing (I-735)',
        (tester) async {
      final handle = tester.ensureSemantics();
      final repo = PrepRepository(bundle: _DiskBundle());
      await _pump(tester,
          PrepSpecialtiesScreen(repository: repo, progressStore: MemoryPrepProgressStore()));
      final im = tester.getSemantics(_k('prep-card-im'));
      final surgery = tester.getSemantics(_k('prep-card-surgery'));
      final psychiatry = tester.getSemantics(_k('prep-card-psych'));
      expect({im.id, surgery.id, psychiatry.id}.length, 3);
      expect(im.label, contains('Internal Medicine'));
      expect(im.label, isNot(contains('Surgery')));
      expect(surgery.label, allOf(contains('Surgery'), contains('Coming soon')));
      expect(surgery.label, isNot(contains('Psychiatry')));
      expect(im.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(surgery.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      expect(psychiatry.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);

      // صفحة الأنظمة: الصفوف المقفلة كل واحد وحده
      await _tap(tester, _k('prep-card-im'));
      final cvs = tester.getSemantics(_k('prep-card-im.cvs'));
      final neuro = tester.getSemantics(_k('prep-card-im.neuro'));
      expect(cvs.id, isNot(neuro.id));
      expect(neuro.label, isNot(contains('Cardiovascular')));
      expect(neuro.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      handle.dispose();
    });

    testWidgets('specialties -> systems -> lessons -> lesson', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      await _pump(tester,
          PrepSpecialtiesScreen(repository: repo, progressStore: MemoryPrepProgressStore()));

      expect(find.text('Internal Medicine'), findsOneWidget);
      expect(find.text('Surgery'), findsOneWidget);
      expect(find.text('Coming soon'), findsNWidgets(4));

      // تخصص مقفل: لا ينتقل
      await _tap(tester, _k('prep-card-surgery'));
      expect(find.byType(PrepSystemsScreen), findsNothing);

      await _tap(tester, _k('prep-card-im'));
      expect(find.byType(PrepSystemsScreen), findsOneWidget);
      expect(find.text('Cardiovascular · CVS'), findsOneWidget);
      expect(find.text('Respiratory · Resp'), findsOneWidget);
      expect(find.text('Gastrointestinal · GI'), findsOneWidget);

      await _tap(tester, _k('prep-card-im.neuro'));
      expect(find.byType(PrepLessonsScreen), findsNothing);

      await _tap(tester, _k('prep-card-im.cvs'));
      expect(find.byType(PrepLessonsScreen), findsOneWidget);
      expect(find.text('Chest pain assessment'), findsOneWidget);
      expect(find.text('Atrial fibrillation'), findsOneWidget);
      expect(_k('prep-card-progress'), findsNothing); // لا درس مفتوح بعد
      expect(_k('prep-card-completed'), findsNothing);

      await _tap(tester, _k('prep-card-im.cvs.chest-pain'));
      expect(find.byType(PrepLessonScreen), findsOneWidget);
      // الدرس يفتح على بطاقة السيناريو وحدها
      expect(_stepId(tester), 'scenario');
      expect(find.text('Learning objectives'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Resp, GI and Minor open and list their lessons', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final store = MemoryPrepProgressStore();
      final catalog = await tester.runAsync(repo.catalog);
      final im = catalog!.specialties.first;
      await _pump(tester, PrepSystemsScreen(specialty: im, repository: repo, progressStore: store));
      await _tap(tester, _k('prep-card-im.resp'));
      expect(find.byType(PrepLessonsScreen), findsOneWidget);
      expect(find.text('Full chest examination'), findsOneWidget);
      expect(find.text('COPD exacerbation'), findsOneWidget);
      expect(find.text('Acute asthma attack'), findsOneWidget);

      await _pump(tester,
          PrepSystemsScreen(key: UniqueKey(), specialty: im, repository: repo, progressStore: store));
      expect(find.text('Minor cases · Minor'), findsOneWidget);
      await _tap(tester, _k('prep-card-im.minor'));
      expect(find.text('Obstructive sleep apnoea (OSA)'), findsOneWidget);
    });

    testWidgets('scenario card: patient, examiner task and room time', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final lesson = _lesson('im.cvs.chest-pain');
      await _pump(tester, screen(chestPain(catalog!), repo));

      expect(find.text('The exam room'), findsOneWidget);
      expect(find.byKey(const ValueKey('prep-patient-avatar')), findsOneWidget);
      expect(tester.widget<Text>(_k('prep-scenario')).data, lesson.scenario!.vignette.en);
      expect(tester.widget<Text>(_k('prep-scenario-task')).data, lesson.scenario!.task.en);
      expect(find.descendant(of: _k('prep-scenario-time'), matching: find.text('7 min')),
          findsOneWidget);
      expect(find.descendant(of: _k('prep-scenario-note'), matching: find.text('An-Najah past OSCE reports')),
          findsOneWidget);
      expect(find.text('4 sections'), findsOneWidget);
      expect(find.text('10 questions'), findsOneWidget); // 1 افتتاحي + 4 تحقق + 5 كويز
      expect(find.text('2 activities'), findsOneWidget);
      expect(find.text('1/30'), findsOneWidget);
      expect(_k('prep-prev'), findsNothing); // أول شاشة
      expect(find.text('Start the lesson'), findsOneWidget);
    });

    testWidgets('report link: lesson opens by id; unknown or bad id shows a message',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      await tester.runAsync(repo.catalog);
      await _pump(tester, PrepLessonByIdScreen(
          lessonId: 'im.cvs.chest-pain', repository: repo, progressStore: MemoryPrepProgressStore()));
      expect(find.text('The exam room'), findsOneWidget);
      expect(_k('prep-lesson-missing'), findsNothing);
      for (final bad in ['im.cvs.no-such-lesson', '../catalog', 'IM.CVS.CHEST-PAIN']) {
        await _pump(tester, PrepLessonByIdScreen(
            lessonId: bad, repository: repo, progressStore: MemoryPrepProgressStore()));
        expect(_k('prep-lesson-missing'), findsOneWidget, reason: bad);
      }
      expect(isPrepLessonId('im.gi.upper-gi-bleed'), isTrue);
      expect(isPrepLessonId('im.cvs.chest pain'), isFalse);
    });

    testWidgets('one screen at a time, with Next, Previous and a progress counter',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      await _pump(tester, screen(chestPain(catalog!), repo));

      await _goTo(tester, 'history-socrates');
      expect(find.text('4/30'), findsOneWidget);
      expect(find.text('Focused history'), findsOneWidget);
      expect(find.text('Section 1 of 4'), findsOneWidget);
      expect(find.text('The pain (SOCRATES)'), findsOneWidget);
      expect(find.descendant(of: _k('prep-section-page'), matching: find.text('1/5')), findsOneWidget);
      // شاشة واحدة فقط: لا أقسام أخرى ولا أسئلة ولا «للتعمق» قبل آخر شاشة في القسم
      for (final other in ['Learning objectives', 'Examination steps', 'Key points', 'Checkpoint']) {
        expect(find.text(other), findsNothing, reason: other);
      }
      expect(_k('go-deeper'), findsNothing);
      expect(find.byType(Scrollable), findsOneWidget);

      await _tap(tester, _k('prep-prev'));
      expect(_stepId(tester), 'objectives');
      expect(find.text('3/30'), findsOneWidget);
      await _tap(tester, _k('prep-prev'));
      expect(_stepId(tester), 'pre');
      await _next(tester); // السؤال مُجاب: لا قفل عند العودة
      await _next(tester);
      expect(_stepId(tester), 'history-socrates');
      expect(tester.takeException(), isNull);
    });

    testWidgets('every available lesson walks to the end, in both languages', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      for (final lang in ['en', 'ar']) {
        appLanguage.value = lang;
        for (final ref in catalog!.allLessons.where((l) => l.available)) {
          await _pump(tester, screen(ref, repo));
          final expected = prepJourney(_lesson(ref.id)).map((s) => s.id).toList();
          expect(await _walk(tester), expected, reason: '${ref.id} $lang');
          expect(_k('prep-result-score'), findsOneWidget, reason: ref.id);
          expect(tester.takeException(), isNull, reason: '${ref.id} $lang');
        }
      }
    });

    testWidgets('opening question: Next stays locked until it is answered', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final pre = _lesson('im.cvs.chest-pain').preQuestion!;
      await _pump(tester, screen(chestPain(catalog!), repo));
      await _next(tester);
      expect(_stepId(tester), 'pre');
      expect(_k('prep-locked-hint'), findsOneWidget);
      expect(tester.widget<ElevatedButton>(_k('prep-next')).onPressed, isNull);
      expect(_k('prep-pre-explanation'), findsNothing);

      await _tap(tester, _k('prep-pre-${pre.answer}'));
      expect(_k('prep-locked-hint'), findsNothing);
      expect(find.text('Correct'), findsOneWidget);
      expect(find.text(pre.explanation.en), findsOneWidget);
      // الإجابة لا تتغيّر بعد الاختيار
      await _tap(tester, _k('prep-pre-${(pre.answer + 1) % pre.options.length}'));
      expect(find.text('Correct'), findsOneWidget);
      await _next(tester);
      expect(_stepId(tester), 'objectives');
    });

    testWidgets('sections: short screens, then "Go deeper" with links under the last one',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final lesson = _lesson('im.cvs.chest-pain');
      final opened = <Uri>[];
      await _pump(
          tester,
          screen(chestPain(catalog!), repo, opener: (url) async {
            opened.add(url);
            return true;
          }));

      await _goTo(tester, 'history-socrates');
      // ثمانية بنود على شاشتين: أربعة ثم أربعة
      expect(find.text(lesson.history.first.items[3].en), findsOneWidget);
      expect(find.text(lesson.history.first.items[4].en), findsNothing);
      await _next(tester);
      expect(_stepId(tester), 'history-socrates-2');
      expect(find.text(lesson.history.first.items[4].en), findsOneWidget);
      expect(find.descendant(of: _k('prep-section-page'), matching: find.text('2/5')), findsOneWidget);

      await _goTo(tester, 'history-background'); // آخر شاشة في القسم
      expect(_k('go-deeper'), findsOneWidget);
      final resources = lesson.resources['history']!;
      expect(resources, isNotEmpty);
      for (final r in resources) {
        expect(_k('go-deeper-link-${r.url}'), findsOneWidget);
        expect(find.text(r.title), findsOneWidget);
      }
      await _tap(tester, _k('go-deeper-link-${resources.first.url}'));
      expect(opened, [resources.first.url]);
      expect(opened.single.scheme, 'https');

      await _goTo(tester, 'investigations-2');
      expect(_k('go-deeper-group-guideline'), findsOneWidget); // إرشادات NICE/ESC كمجموعة
      expect(find.text('Guideline'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a section with no verified resource says so', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final ref = catalog!.lessonById('im.gi.upper-gi-bleed')!;
      expect(_lesson(ref.id).resources['pitfalls'], isEmpty);
      await _pump(tester, screen(ref, repo));
      await _goTo(tester, 'pitfalls-2');
      expect(_k('go-deeper-empty'), findsOneWidget);
    });

    testWidgets('a wrong checkpoint links back to its section, and back again', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final check = _lesson('im.cvs.chest-pain').checkpointFor('examination')!;
      final wrong = (check.answer + 1) % check.options.length;
      await _pump(tester, screen(chestPain(catalog!), repo));

      await _goTo(tester, 'check-examination');
      expect(find.text('Checkpoint'), findsOneWidget);
      expect(_k('prep-section-tag-examination'), findsOneWidget);
      expect(_k('prep-review-check-examination'), findsNothing); // لا رابط قبل الإجابة
      await _tap(tester, _k('check-examination-$wrong'));
      expect(find.text('Not correct'), findsOneWidget);
      final link = _k('prep-review-check-examination');
      expect(link, findsOneWidget);
      expect(find.descendant(of: link, matching: find.text('Review section')), findsOneWidget);
      expect(find.descendant(of: link, matching: find.text('2')), findsOneWidget); // القسم ②

      await _tap(tester, link);
      expect(_stepId(tester), 'examination-1');
      expect(find.text('Back to the question'), findsOneWidget);
      await _next(tester); // يبقى زر العودة أثناء تصفّح القسم
      expect(_stepId(tester), 'examination-2');
      await _tap(tester, _k('prep-return'));
      expect(_stepId(tester), 'check-examination');
      expect(_k('prep-return'), findsNothing);

      // إجابة صحيحة: لا رابط
      await _goTo(tester, 'check-investigations');
      final right = _lesson('im.cvs.chest-pain').checkpointFor('investigations')!.answer;
      await _tap(tester, _k('check-investigations-$right'));
      expect(find.text('Correct'), findsOneWidget);
      expect(_k('prep-review-check-investigations'), findsNothing);
    });

    testWidgets('final quiz: tagged by section; a wrong answer links to "Review section"',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final lesson = _lesson('im.cvs.chest-pain');
      final q2 = lesson.quiz[1]; // قسم التاريخ المرضي
      expect(q2.section, 'history');
      final store = MemoryPrepProgressStore();
      await _pump(tester, screen(chestPain(catalog!), repo, store: store));

      await _goTo(tester, 'quiz-q2', answers: {'quiz-q1': lesson.quiz[0].answer});
      expect(find.text('Final quiz'), findsOneWidget);
      expect(find.text('2/5'), findsOneWidget);
      expect(find.descendant(of: _k('prep-section-tag-history'), matching: find.text('Focused history')),
          findsOneWidget);
      await _tap(tester, _k('quiz-q2-${(q2.answer + 1) % q2.options.length}'));
      final link = _k('prep-review-quiz-q2');
      expect(find.descendant(of: link, matching: find.text('Review section')), findsOneWidget);
      expect(find.descendant(of: link, matching: find.text('1')), findsOneWidget);
      await _tap(tester, link);
      expect(_stepId(tester), 'history-socrates');
      await _tap(tester, _k('prep-return'));
      expect(_stepId(tester), 'quiz-q2');

      await _goTo(tester, 'result', answers: {
        for (final q in lesson.quiz.skip(2)) 'quiz-${q.id}': q.answer,
      });
      expect(find.text('Final quiz: 4 of 5'), findsOneWidget);
      expect(_k('prep-completed'), findsOneWidget);
      // في النتيجة: رابط مراجعة للسؤال الخاطئ فقط
      expect(_k('prep-result-review-q2'), findsOneWidget);
      expect(_k('prep-result-review-q1'), findsNothing);
      await _tap(tester, _k('prep-result-review-q2'));
      expect(_stepId(tester), 'history-socrates');
      expect(find.text('Back to the result'), findsOneWidget);
      await _tap(tester, _k('prep-return'));
      expect(_stepId(tester), 'result');

      final saved = (await store.load()).of('im.cvs.chest-pain');
      expect([saved.completed, saved.quizCorrect, saved.quizTotal], [true, 4, 5]);
    });

    testWidgets('examiner questions: asked or likely, answer shown on tap', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final examiner = _lesson('im.cvs.chest-pain').examiner!;
      await _pump(tester, screen(chestPain(catalog!), repo));

      await _goTo(tester, 'examiner-1');
      expect(find.text('What examiners ask at An-Najah'), findsOneWidget);
      final first = examiner.questions.first;
      expect(first.asked, isTrue);
      expect(find.descendant(of: _k('prep-asked-${first.id}'), matching: find.text('Asked at An-Najah')),
          findsOneWidget);
      expect(find.text(first.question.en), findsOneWidget);
      expect(_k('prep-examiner-answer-${first.id}'), findsNothing); // مخفية حتى الضغط
      await _tap(tester, _k('prep-examiner-${first.id}'));
      expect(find.descendant(of: _k('prep-examiner-answer-${first.id}'), matching: find.text(first.answer.en)),
          findsOneWidget);
      await _tap(tester, _k('prep-examiner-${first.id}'));
      expect(_k('prep-examiner-answer-${first.id}'), findsNothing);

      await _next(tester);
      expect(_stepId(tester), 'examiner-2');
      final likely = examiner.questions.firstWhere((q) => !q.asked);
      expect(find.descendant(of: _k('prep-likely-${likely.id}'), matching: find.text('Likely question')),
          findsOneWidget);

      await _next(tester);
      expect(_stepId(tester), 'examiner-mistakes');
      expect(find.text('Real mistakes in An-Najah rooms'), findsOneWidget);
      for (final m in examiner.mistakes) {
        expect(find.text(m.en), findsOneWidget);
      }
    });

    testWidgets('order the steps: arrows move a step, feedback at once, solved at the end',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      const id = 'im.resp.examination';
      final lesson = _lesson(id);
      // نسخة من الجلسة بنفس البذرة: تعرف الترتيب المعروض
      final mirror = OrderSession(correct: lesson.orderSteps, seed: OrderSession.seedOf(id));
      await _pump(tester, screen(catalog!.lessonById(id)!, repo));

      await _goTo(tester, 'order');
      expect(find.text('Order the steps'), findsOneWidget);
      final n = lesson.orderSteps.length;
      expect(find.text('In the right place: ${mirror.inPlaceCount} of $n'), findsOneWidget);
      for (final step in lesson.orderSteps) {
        expect(find.text(lesson.examinationStep(step)!.title.en), findsOneWidget);
      }
      // الترتيب المعروض هو المخلوط
      final tops = [
        for (final step in mirror.current) tester.getTopLeft(_k('order-item-$step')).dy
      ];
      expect(tops, [...tops]..sort());

      for (var i = 0; i < n; i++) {
        final step = lesson.orderSteps[i];
        while (mirror.current.indexOf(step) > i) {
          final at = mirror.current.indexOf(step);
          await _tap(tester, _k('order-up-$step'));
          mirror.nudge(at, -1);
          expect(find.text('In the right place: ${mirror.inPlaceCount} of $n'), findsOneWidget);
        }
        if (!mirror.solved) expect(_k('order-ok-$step'), findsOneWidget); // تصحيح فوري
      }
      expect(mirror.solved, isTrue);
      expect(_k('order-solved'), findsOneWidget);
      expect(find.text('Correct order · moves: ${mirror.moves}'), findsOneWidget);
      expect(_k('order-up-${lesson.orderSteps.last}'), findsNothing); // بعد الحل: ثابت

      await _goTo(tester, 'result');
      expect(find.descendant(of: _k('prep-result-order'), matching: find.textContaining('solved')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('order the steps: a step can be dragged by its handle', (tester) async {
      final session = OrderSession(correct: const ['a', 'b', 'c'], seed: 1);
      session.current
        ..clear()
        ..addAll(['b', 'a', 'c']);
      await _pump(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: PrepOrderView(session: session, titleOf: (id) => 'Step $id'),
            ),
          ),
          size: const Size(390, 844));
      final handle = find.descendant(
          of: _k('order-item-a'), matching: find.byIcon(Icons.drag_indicator));
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(session.current, ['a', 'b', 'c']);
      expect(session.moves, 1);
      expect(_k('order-solved'), findsOneWidget);
    });

    testWidgets('spot the mistake: pick sentences, check, explanations and score',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final spot = _lesson('im.cvs.chest-pain').spot!;
      final mistakes = spot.segments.where((s) => s.mistake).toList();
      final fine = spot.segments.firstWhere((s) => !s.mistake);
      await _pump(tester, screen(chestPain(catalog!), repo));

      await _goTo(tester, 'spot');
      expect(find.text('Spot the mistake'), findsOneWidget);
      expect(find.text('Mistakes in the text: ${mistakes.length}'), findsOneWidget);
      expect(tester.widget<ElevatedButton>(_k('spot-check')).onPressed, isNull); // لا اختيار بعد
      expect(find.text(mistakes.first.explanation!.en), findsNothing);

      // كل الأخطاء إلا الأخير، وجملة سليمة
      for (final s in mistakes.take(mistakes.length - 1)) {
        await _tap(tester, _k('spot-seg-${s.id}'));
      }
      await _tap(tester, _k('spot-seg-${fine.id}'));
      await _tap(tester, _k('spot-check'));

      final found = mistakes.length - 1;
      expect(find.text('Score: ${found - 1} of ${mistakes.length}'), findsOneWidget);
      expect(find.text('Found: $found · missed: 1 · correct sentences picked: 1'), findsOneWidget);
      for (final s in mistakes) {
        // شرح لكل خطأ، المكتشف والفائت
        expect(tester.widget<Text>(_k('spot-why-${s.id}')).data, s.explanation!.en);
      }
      expect(tester.widget<Text>(_k('spot-verdict-${mistakes.last.id}')).data, 'Mistake missed');
      expect(tester.widget<Text>(_k('spot-verdict-${fine.id}')).data, 'This sentence is fine');

      await _tap(tester, _k('spot-reset'));
      for (final s in mistakes) {
        await _tap(tester, _k('spot-seg-${s.id}'));
      }
      await _tap(tester, _k('spot-check'));
      expect(find.text('Score: ${mistakes.length} of ${mistakes.length}'), findsOneWidget);

      await _goTo(tester, 'result');
      expect(
          find.descendant(
              of: _k('prep-result-spot'),
              matching: find.text('Spot the mistake: ${mistakes.length} of ${mistakes.length}')),
          findsOneWidget);
    });

    testWidgets('examiner viva: reveal, self-rate, and missed questions are saved for later',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final questions = _lesson('im.cvs.chest-pain').examiner!.questions;
      final store = MemoryPrepProgressStore();
      await _pump(tester, screen(chestPain(catalog!), repo, store: store));

      await _goTo(tester, 'viva');
      expect(find.text('Examiner viva'), findsOneWidget);
      expect(tester.widget<Text>(_k('viva-clock')).data, '2:30');
      expect(_k('viva-reveal'), findsNothing); // لا سؤال قبل البدء
      await _tap(tester, _k('viva-start'));

      for (var i = 0; i < questions.length; i++) {
        final q = questions[i];
        expect(find.text(q.question.en), findsOneWidget);
        expect(tester.widget<Text>(_k('viva-position')).data, '${i + 1}/${questions.length}');
        expect(find.text(q.answer.en), findsNothing); // مخفية حتى الكشف
        expect(_k('viva-rate-knew'), findsNothing);
        await _tap(tester, _k('viva-reveal'));
        expect(find.text(q.answer.en), findsOneWidget);
        await _tap(tester, _k(i == 0 ? 'viva-rate-missed' : (i == 1 ? 'viva-rate-unsure' : 'viva-rate-knew')));
      }

      expect(find.text('All questions done'), findsOneWidget);
      expect(tester.widget<Text>(_k('viva-count-missed')).data, '1');
      expect(tester.widget<Text>(_k('viva-count-unsure')).data, '1');
      expect(tester.widget<Text>(_k('viva-count-knew')).data, '${questions.length - 2}');
      expect(_k('viva-missed-${questions.first.id}'), findsOneWidget);
      expect((await store.load()).reviewLater,
          [PrepReviewItem('im.cvs.chest-pain', questions.first.id)]);

      await _next(tester);
      expect(_stepId(tester), 'result');
      expect(find.descendant(of: _k('prep-review-later'), matching: find.text('Review later: 1')),
          findsOneWidget);
      expect(
          find.descendant(
              of: _k('prep-result-viva'),
              matching: find.text('Examiner viva: ${questions.length - 2} of ${questions.length} known')),
          findsOneWidget);

      // جولة ثانية: ما عُرف يُشطب من القائمة
      await _tap(tester, _k('prep-prev'));
      await _tap(tester, _k('viva-again'));
      for (var i = 0; i < questions.length; i++) {
        await _tap(tester, _k('viva-reveal'));
        await _tap(tester, _k('viva-rate-knew'));
      }
      expect((await store.load()).reviewLater, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('examiner viva: the 2:30 countdown runs after Start and ends the round',
        (tester) async {
      final questions = _lesson('im.cvs.chest-pain').examiner!.questions;
      final session = VivaSession(questionIds: [for (final q in questions) q.id]);
      var finished = 0;
      await _pump(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: PrepVivaView(
                  session: session, questions: questions, onFinished: () => finished++),
            ),
          ),
          size: const Size(390, 844));

      await tester.pump(const Duration(seconds: 5)); // قبل البدء: العدّاد واقف
      expect(tester.widget<Text>(_k('viva-clock')).data, '2:30');
      await tester.tap(_k('viva-start'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<Text>(_k('viva-clock')).data, '2:29');
      await tester.tap(_k('viva-reveal'));
      await tester.pump();
      await tester.tap(_k('viva-rate-missed'));
      await tester.pump();
      for (var i = 0; i < 148; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(tester.widget<Text>(_k('viva-clock')).data, '0:01');
      expect(finished, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Time is up'), findsOneWidget);
      expect(finished, 1);
      expect(find.text('Questions not reached in time: ${questions.length - 1}'), findsOneWidget);
      expect(session.missedIds, [questions.first.id]);
      await tester.pump(const Duration(seconds: 10)); // العدّاد توقف
      expect(finished, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('progress: saved per lesson, resumed, and shown on the lesson list',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final store = MemoryPrepProgressStore();
      final catalog = await tester.runAsync(repo.catalog);
      final cvs = catalog!.specialties.first.systems.firstWhere((s) => s.id == 'im.cvs');
      await _pump(tester, PrepLessonsScreen(system: cvs, repository: repo, progressStore: store));
      await _tap(tester, _k('prep-card-im.cvs.chest-pain'));
      await _goTo(tester, 'history-red_flags');
      expect(_k('prep-progress-done'), findsNothing);

      await _tap(tester, find.byTooltip('Back'));
      expect(find.byType(PrepLessonScreen), findsNothing);
      // شريط تقدّم على درس واحد، ولا «مكتمل» بعد
      final bar = find.descendant(
          of: _k('prep-card-im.cvs.chest-pain'), matching: _k('prep-card-progress'));
      expect(bar, findsOneWidget);
      expect(tester.widget<LinearProgressIndicator>(bar).value, closeTo(5 / 29, 1e-9));
      expect(_k('prep-card-progress'), findsOneWidget);
      expect(_k('prep-card-completed'), findsNothing);

      // يُستأنف من حيث توقف، والسؤال المُجاب يبقى مُجابًا
      await _tap(tester, _k('prep-card-im.cvs.chest-pain'));
      expect(_stepId(tester), 'history-red_flags');
      expect(find.text('6/30'), findsOneWidget);

      await _goTo(tester, 'result');
      expect(_k('prep-progress-done'), findsOneWidget);
      await _next(tester); // «إنهاء» يغلق الدرس
      expect(find.byType(PrepLessonScreen), findsNothing);
      expect(find.byType(PrepLessonsScreen), findsOneWidget);
      expect(
          find.descendant(of: _k('prep-card-im.cvs.chest-pain'), matching: find.text('Completed')),
          findsOneWidget);
      expect(_k('prep-card-completed'), findsOneWidget);
      expect(_k('prep-card-progress'), findsNothing);

      // درس مكتمل يُفتح من أوله، وإعادته تمسح الإجابات وتبقيه مكتملًا
      await _tap(tester, _k('prep-card-im.cvs.chest-pain'));
      expect(_stepId(tester), 'scenario');
      await _next(tester);
      expect(_k('prep-locked-hint'), findsNothing); // الإجابة محفوظة
      await _goTo(tester, 'result');
      await _tap(tester, _k('prep-restart'));
      expect(_stepId(tester), 'scenario');
      await _next(tester);
      expect(_k('prep-locked-hint'), findsOneWidget);
      final saved = (await store.load()).of('im.cvs.chest-pain');
      expect(saved.completed, isTrue);
      expect(saved.answers, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('practice button appears on the result only when the linked case exists',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);

      await _pump(
          tester,
          screen(chestPain(catalog!), repo,
              loadCases: ({caseKey}) async => [_case(9, 'Breathlessness – COPD')]));
      await _goTo(tester, 'result');
      expect(_k('prep-practice'), findsNothing);

      await _pump(tester,
          screen(chestPain(catalog), repo, loadCases: ({caseKey}) async => throw Exception('offline')));
      await _goTo(tester, 'result'); // الدرس يعمل بلا خادم
      expect(find.text('Final result'), findsOneWidget);
      expect(_k('prep-practice'), findsNothing);

      // درس بلا محطة: لا زر حتى لو وُجدت حالات
      await _pump(
          tester,
          screen(catalog.lessonById('im.resp.examination')!, repo,
              loadCases: ({caseKey}) async => [_case(7, 'Chest pain – Anterior STEMI')]));
      await _goTo(tester, 'result');
      expect(_k('prep-practice'), findsNothing);

      await _pump(
          tester,
          screen(chestPain(catalog), repo,
              loadCases: ({caseKey}) async =>
                  [_case(9, 'Breathlessness – COPD'), _case(7, 'Chest pain – Anterior STEMI')]));
      await _goTo(tester, 'result');
      expect(_k('prep-practice'), findsOneWidget);
      expect(find.text('Practise in the station'), findsOneWidget);

      await tester.tap(_k('prep-practice'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final station = tester.widget<PatientStationScreen>(find.byType(PatientStationScreen));
      expect(station.caseId, 7);
      expect(station.caseTitle, 'Practice station: chest pain'); // بلا ذكر التشخيص
    });

    testWidgets('practice case: found by its stable case_key, not by its (neutral) title',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final asked = <String?>[];

      // الخادم الجديد: العنوان = الشكوى فقط ("Chest pain")، والمفتاح يصل عند البحث به.
      await _pump(
          tester,
          screen(chestPain(catalog!), repo, loadCases: ({caseKey}) async {
            asked.add(caseKey);
            return [_case(12, 'Chest pain', caseKey: caseKey == 'abu_ahmad_stemi' ? caseKey : null)];
          }));
      await _goTo(tester, 'result');
      expect(asked, ['abu_ahmad_stemi']);
      expect(_k('prep-practice'), findsOneWidget);
      await tester.tap(_k('prep-practice'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<PatientStationScreen>(find.byType(PatientStationScreen)).caseId, 12);

      // مفتاح حالة أخرى لا يُقبَل حتى لو تطابق العنوان القديم
      await _pump(
          tester,
          screen(chestPain(catalog), repo,
              loadCases: ({caseKey}) async =>
                  [_case(5, 'Chest pain – Anterior STEMI', caseKey: 'um_jamil_af')]));
      await _goTo(tester, 'result');
      expect(_k('prep-practice'), findsNothing);
    });

    testWidgets('investigations: small ECG / ABG practice links where the lesson has that step',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      expect(_lesson('im.cvs.chest-pain').trainers, ['ecg']);
      expect(_lesson('im.cvs.atrial-fibrillation').trainers, ['ecg']);
      expect(_lesson('im.resp.acute-asthma').trainers, ['abg']);
      expect(_lesson('im.resp.copd-exacerbation').trainers, ['ecg', 'abg']);
      expect(_lesson('im.gi.upper-gi-bleed').trainers, isEmpty);

      await _pump(tester, screen(chestPain(catalog!), repo));
      final journey = prepJourney(_lesson('im.cvs.chest-pain'));
      final last = journey.lastWhere((s) => s.section == 'investigations' && s.lastOfSection);
      await _goTo(tester, last.id);
      await tester.scrollUntilVisible(_k('prep-trainer-ecg'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Practice ECG'), findsOneWidget);
      expect(_k('prep-trainer-abg'), findsNothing);
      expect(_k('go-deeper'), findsOneWidget); // «للتعمق» باقٍ كما هو
    });

    testWidgets('Arabic: right-to-left chrome; lesson content stays in English (left-to-right)',
        (tester) async {
      appLanguage.value = 'ar';
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final lesson = _lesson('im.cvs.chest-pain');
      await _pump(tester, screen(chestPain(catalog!), repo));
      TextDirection dirOf(Finder f) => Directionality.of(tester.element(f.first));

      // المحتوى الطبي لا يُترجم: العنوان والسيناريو بالإنجليزي، والعربي في الملف لا يُعرض.
      expect(find.text(lesson.title.en), findsWidgets);
      expect(find.text(lesson.title.ar), findsNothing);
      expect(find.text(lesson.scenario!.vignette.en), findsOneWidget);
      expect(find.text(lesson.scenario!.vignette.ar), findsNothing);
      expect(tester.widget<Text>(_k('prep-scenario')).textDirection, TextDirection.ltr);
      // الواجهة (أزرار، عناوين ثابتة) بالعربي ومن اليمين.
      expect(find.text('غرفة الامتحان'), findsOneWidget);
      expect(find.text('بدء الدرس'), findsOneWidget);
      expect(dirOf(_k('prep-next')), TextDirection.rtl);

      await _goTo(tester, 'history-socrates');
      expect(find.text('التاريخ المرضي المركّز'), findsOneWidget);
      expect(find.text('القسم 1 من 4'), findsOneWidget);
      // «التالي» على اليسار و«السابق» على اليمين
      expect(tester.getCenter(_k('prep-next')).dx, lessThan(tester.getCenter(_k('prep-prev')).dx));
      // العدّاد يبقى مقروءًا من اليسار
      expect(tester.widget<Text>(find.descendant(of: _k('prep-progress'), matching: find.byType(Text))).textDirection,
          TextDirection.ltr);

      final check = lesson.checkpointFor('history')!;
      await _goTo(tester, 'check-history');
      expect(find.text('سؤال تحقق'), findsOneWidget);
      await _tap(tester, _k('check-history-${(check.answer + 1) % check.options.length}'));
      expect(find.descendant(of: _k('prep-review-check-history'), matching: find.text('مراجعة القسم')),
          findsOneWidget);

      await _goTo(tester, 'examiner-1');
      expect(find.text('ماذا يسأل الممتحنون في النجاح'), findsOneWidget);
      expect(find.text('سُئل في النجاح'), findsWidgets);
      await _goTo(tester, 'viva');
      expect(find.text('أسئلة الممتحن'), findsOneWidget);
      expect(tester.widget<Text>(_k('viva-clock')).textDirection, TextDirection.ltr);
      expect(tester.takeException(), isNull);
    });

    testWidgets('examination steps are a checklist with a saved progress counter',
        (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final store = MemoryPrepProgressStore();
      final exam = _lesson('im.cvs.chest-pain').examination;
      await _pump(tester, screen(chestPain(catalog!), repo, store: store));

      await _goTo(tester, 'examination-1');
      expect(find.text('Examination steps'), findsOneWidget);
      expect(find.descendant(of: _k('prep-exam-progress'), matching: find.text('0/${exam.length}')),
          findsOneWidget);
      expect(_k('prep-check-${exam[0].id}'), findsOneWidget);
      expect(_k('prep-check-${exam[4].id}'), findsNothing); // الشاشة التالية

      await _tap(tester, _k('prep-check-${exam[0].id}'));
      await _tap(tester, _k('prep-check-${exam[1].id}'));
      expect(find.descendant(of: _k('prep-exam-progress'), matching: find.text('2/${exam.length}')),
          findsOneWidget);
      await _tap(tester, _k('prep-check-${exam[1].id}')); // إلغاء التعليم
      expect(find.descendant(of: _k('prep-exam-progress'), matching: find.text('1/${exam.length}')),
          findsOneWidget);
      await _next(tester);
      expect(find.descendant(of: _k('prep-exam-progress'), matching: find.text('1/${exam.length}')),
          findsOneWidget); // العدّاد للقسم كله
      expect((await store.load()).of('im.cvs.chest-pain').checked, {exam[0].id});
    });

    testWidgets('numeric values with a source stand out as chips', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final ecg = _lesson('im.cvs.chest-pain').investigations.firstWhere((s) => s.id == 'ecg');
      expect(ecg.source, isNotNull);
      await _pump(tester, screen(chestPain(catalog!), repo));
      await _goTo(tester, 'investigations-1');
      expect(_k('prep-value-10 minutes'), findsOneWidget);
      expect(find.text(ecg.source!), findsWidgets);
    });

    testWidgets('fits a phone screen (390×844 and 320×568) in both languages', (tester) async {
      final repo = PrepRepository(bundle: _DiskBundle());
      final catalog = await tester.runAsync(repo.catalog);
      const id = 'im.cvs.aortic-stenosis'; // فيه الأنشطة الثلاثة ومحطة
      final lesson = _lesson(id);
      final expected = prepJourney(lesson).map((s) => s.id).toList();
      for (final size in const [Size(390, 844), Size(320, 568)]) {
        for (final lang in ['ar', 'en']) {
          appLanguage.value = lang;
          await _pump(
              tester,
              screen(catalog!.lessonById(id)!, repo,
                  loadCases: ({caseKey}) async => [_case(4, lesson.practice!.caseTitle)]),
              size: size);
          // الأنشطة تُفتح في الطريق حتى تُرسم كل حالاتها على الشاشة الصغيرة
          final seen = await _walk(tester, onStep: (step) async {
            if (step == 'spot') {
              await _tap(tester, _k('spot-seg-${lesson.spot!.segments[1].id}'));
              await _tap(tester, _k('spot-check'));
            } else if (step == 'examiner-1') {
              await _tap(tester, _k('prep-examiner-${lesson.examiner!.questions.first.id}'));
            } else if (step == 'viva') {
              await _tap(tester, _k('viva-start'));
              await _tap(tester, _k('viva-reveal'));
              await _tap(tester, _k('viva-rate-missed'));
              for (var i = 1; i < lesson.examiner!.questions.length; i++) {
                await _tap(tester, _k('viva-reveal'));
                await _tap(tester, _k('viva-rate-unsure'));
              }
            } else if (step == 'quiz-q1') {
              // إجابة خاطئة: يظهر رابط المراجعة
              final q = lesson.quiz.first;
              await _tap(tester, _k('quiz-q1-${(q.answer + 1) % q.options.length}'));
            }
          });
          expect(seen, expected, reason: '$lang $size');
          expect(_k('prep-practice'), findsOneWidget);
          // الأزرار تبقى ظاهرة أسفل الشاشة والمحتوى يتمرّر فوقها
          expect(tester.getRect(_k('prep-next')).bottom, lessThanOrEqualTo(size.height));
          expect(tester.takeException(), isNull, reason: '$lang $size'); // لا overflow
        }
      }
    });

    testWidgets('a section figure shows above the section text; a missing file is skipped',
        (tester) async {
      final repo = PrepRepository(bundle: _FigureBundle());
      final catalog = await tester.runAsync(repo.catalog);
      final ref = chestPain(catalog!);
      // نسخة مستقلة للقراءة: الشاشة تحمّل الدرس بنفسها داخل ساعة الاختبار
      final raw = await tester.runAsync(() => _FigureBundle().loadString(ref.asset!));
      final lesson = PrepLesson.fromJson(jsonDecode(raw!) as Map<String, dynamic>);
      // أسماء ملفات فقط ولأقسام معروفة
      expect(lesson.figures, {'examination': 'zones.svg', 'history': 'missing.svg'});
      expect(lesson.figureAsset('examination'), 'assets/osce_prep/figures/zones.svg');
      expect(lesson.figureAsset('objectives'), isNull);

      await _pump(tester, screen(ref, repo));
      await _goTo(tester, 'objectives');
      expect(find.byType(SvgPicture), findsNothing); // قسم بلا صورة

      await _goTo(tester, 'history-socrates'); // ملف غائب: القسم يُعرض كما هو
      expect(find.byType(SvgPicture), findsNothing);
      expect(find.text(lesson.history.first.title.text), findsOneWidget);

      await _goTo(tester, 'examination-1');
      expect(find.byType(SvgPicture), findsOneWidget);
      final figure = tester.getRect(find.byType(SvgPicture));
      final header = tester.getRect(find.text('Examination steps'));
      final firstStep = tester.getRect(_k('prep-check-prepare'));
      expect(figure.top, greaterThan(header.bottom));
      expect(figure.bottom, lessThan(firstStep.top));
      await _next(tester);
      expect(find.byType(SvgPicture), findsNothing); // الصورة على أول شاشة في القسم فقط
      expect(tester.takeException(), isNull);
    });
  });
}
