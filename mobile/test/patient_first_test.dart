// دروس «المريض أولًا»: مخطّط ملف الدرس، قفل الخطوات، بديل الـ3D، العربية (RTL)، الشاشة
// الصغيرة، بطاقات خطة الدراسة، ودرس ثانٍ (fixture) يعمل بلا تعديل كود. لا شبكة.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/curriculum/spiral_destinations.dart';
import 'package:mobile/curriculum/spiral_models.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/anatomy/heart_structure_catalog.dart';
import 'package:mobile/learn/heart_bridge.dart' show HeartPartTapped;
import 'package:mobile/learn/heart_url.dart' show heartViewerQuery;
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/patient_first/pf_journey.dart';
import 'package:mobile/patient_first/pf_lesson_screen.dart';
import 'package:mobile/patient_first/pf_models.dart';
import 'package:mobile/study/card_bank.dart';

const String _id = 'bs.cvs.coronary-circulation';
const String _asset = 'assets/patient_first/lessons/$_id.json';
const String _fixtureDir = 'test/patient_first/fixtures/';
const String _fixtureId = 'bs.test.fixture-lesson';

/// يقرأ ملفات assets الحقيقية من القرص: الاختبار يفحص ما يُشحن مع التطبيق.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

/// نفس الملفات، لكن فهرس «المريض أولًا» يأتي من مجلد fixtures (درس ثانٍ بلا تعديل كود).
class _FixtureBundle extends _DiskBundle {
  @override
  Future<ByteData> load(String key) =>
      super.load(key == PfRepository.catalogAsset ? '${_fixtureDir}catalog.json' : key);
}

Map<String, dynamic> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

PfLesson _lesson() => PfLesson.fromJson(_json(_asset));

/// نسخة من ملف الدرس بعد تعديل واحد (لاختبار الرفض).
Map<String, dynamic> _changed(void Function(Map<String, dynamic> j) change) {
  final j = _json(_asset);
  change(j);
  return j;
}

/// ملف الدرس نفسه بعد تعديل واحد (لاختبار الشاشة بحقل مختلف).
class _EditedBundle extends _DiskBundle {
  _EditedBundle(this.change);
  final void Function(Map<String, dynamic> j) change;

  @override
  Future<ByteData> load(String key) async => key == _asset
      ? ByteData.sublistView(utf8.encode(jsonEncode(_changed(change))))
      : await super.load(key);
}

Map<String, dynamic> _m(Object? v) => (v as Map).cast<String, dynamic>();
List<dynamic> _l(Object? v) => v as List<dynamic>;

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _pump(WidgetTester tester, Widget home, {Size size = const Size(600, 12000)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: home));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

String _stepId(WidgetTester tester) {
  final key = tester
      .widget<SingleChildScrollView>(find.byWidgetPredicate((w) =>
          w is SingleChildScrollView && w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('pf-step-')))
      .key as ValueKey<String>;
  return key.value.substring('pf-step-'.length);
}

bool _nextEnabled(WidgetTester tester) => tester.widget<ElevatedButton>(_k('pf-next')).onPressed != null;

Future<void> _next(WidgetTester tester) => _tap(tester, _k('pf-next'));

const String _whyText = 'Each artery feeds its own region and the links between them are tiny.';

/// يكمل الخطوة الحالية بما تطلبه (كما يفعل الطالب) دون الانتقال.
Future<void> _complete(WidgetTester tester, PfLesson lesson, PfStep step, {int puzzle = 0}) async {
  switch (step.kind) {
    case PfStepKind.puzzle:
      await _tap(tester, _k('pf-puzzle-$puzzle'));
      await _tap(tester, _k('pf-puzzle-commit'));
    case PfStepKind.explore:
      // بلا نموذج 3D: مهمة واحدة في كل مرة من الرسم المعنون.
      for (var n = lesson.explore.structures.length; n > 0; n--) {
        if (_k('pf-figure-found').evaluate().isEmpty) break; // وُجد بعضها قبل الآن
        await _tap(tester, _k('pf-figure-found'));
        if (_k('pf-explore-next').evaluate().isNotEmpty) await _tap(tester, _k('pf-explore-next'));
      }
    case PfStepKind.why:
      await tester.ensureVisible(_k('pf-why-input'));
      await tester.enterText(_k('pf-why-input'), _whyText);
      await tester.pumpAndSettle();
      await _tap(tester, _k('pf-why-reveal'));
      await _tap(tester, _k('viva-rate-unsure'));
    case PfStepKind.compare:
      for (final row in lesson.compare.fillRows) {
        for (final column in lesson.compare.columns) {
          await _tap(tester, _k('pf-cell-${row.id}-${column.id}'));
          await _tap(tester, _k('pf-choice-${row.answerFor(column.id)}'));
        }
      }
      await _tap(tester, _k('pf-compare-check'));
    case PfStepKind.quiz:
      await _tap(tester, _k('pf-${step.id}-${lesson.quiz[step.index].answer}'));
    case PfStepKind.card:
    case PfStepKind.finish:
      break;
  }
}

/// يمشي الدرس من أوله إلى الخاتمة ويرجع ids الشاشات. كل خطوة مقفلة قبل إكمالها.
Future<List<String>> _walk(WidgetTester tester, PfLesson lesson) async {
  final steps = pfJourney(lesson);
  final seen = <String>[];
  for (final step in steps) {
    seen.add(_stepId(tester));
    expect(_stepId(tester), step.id);
    final gated = step.kind != PfStepKind.card && step.kind != PfStepKind.finish;
    if (gated) {
      expect(_nextEnabled(tester), isFalse, reason: '${step.id} must be locked first');
      expect(_k('pf-locked-hint'), findsOneWidget, reason: step.id);
    }
    await _complete(tester, lesson, step);
    expect(_nextEnabled(tester), isTrue, reason: '${step.id} must unlock');
    if (step.kind != PfStepKind.finish) await _next(tester);
  }
  return seen;
}

Widget _screen(
  PfRepository repo,
  PfLessonRef ref, {
  PrepProgressStore? store,
  PfHeartBuilder? heartBuilder,
  bool? heartAvailable,
  WidgetBuilder? library,
  List<Uri>? opened,
}) =>
    PatientFirstLessonScreen(
      lessonRef: ref,
      repository: repo,
      progressStore: store ?? MemoryPrepProgressStore(),
      heartBuilder: heartBuilder,
      heartAvailable: heartAvailable,
      stationLibraryBuilder: library,
      opener: (url) async {
        opened?.add(url);
        return true;
      },
    );

/// بديل عارض القلب في الاختبار: يحفظ ما وصله ليحاكي الضغط على النموذج أو فشل تحميله.
class _FakeHeart {
  Map<String, Object?>? state;
  HeartPartTapped? tap;
  VoidCallback? fail;
  bool? visible;
  int builds = 0;
  int loads = 0; // كم مرة حُمّل النموذج فعلًا (initState)

  Widget build({
    required Map<String, Object?> simulationState,
    required HeartPartTapped onPartTapped,
    required VoidCallback onLoadFailed,
    required bool visible,
  }) {
    builds++;
    state = simulationState;
    tap = onPartTapped;
    fail = onLoadFailed;
    this.visible = visible;
    return _FakeHeartView(onLoad: () => loads++);
  }
}

class _FakeHeartView extends StatefulWidget {
  const _FakeHeartView({required this.onLoad});
  final VoidCallback onLoad;

  @override
  State<_FakeHeartView> createState() => _FakeHeartViewState();
}

class _FakeHeartViewState extends State<_FakeHeartView> {
  @override
  void initState() {
    super.initState();
    widget.onLoad();
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(key: ValueKey('fake-heart'), color: Color(0xFF000000), child: SizedBox.expand());
}

/// نص عنصر بمفتاح على Text نفسه.
String _text(WidgetTester tester, String key) => tester.widget<Text>(_k(key)).data!;

void main() {
  setUp(() => appLanguage.value = 'en');
  tearDown(() => appLanguage.value = 'en');

  // مستودع جديد لكل اختبار: الـbundle يخزّن Future مرتبطًا بساعة الاختبار الذي أنشأه.
  PfRepository newRepo() => PfRepository(bundle: _DiskBundle());
  final ref = PfCatalog.fromJson(_json(PfRepository.catalogAsset)).byId(_id)!;

  group('lesson file (schema)', () {
    test('the catalog lists the lesson and its file parses', () {
      expect(ref.available, isTrue);
      expect(ref.asset, _asset);
      final lesson = _lesson();
      expect(lesson.id, _id);
      expect(lesson.title, ref.title);
      expect(lesson.needsReview, isTrue);
    });

    test('six steps with the agreed shape', () {
      final lesson = _lesson();
      expect(lesson.puzzle.options.length, 4);
      expect(lesson.explore.heart, isTrue);
      expect([for (final s in lesson.explore.structures) s.id], [
        'left_coronary_artery',
        'anterior_interventricular_artery',
        'circumflex_artery',
        'right_coronary_artery',
      ]);
      expect(lesson.cards.length, inInclusiveRange(pfMinCards, pfMaxCards));
      expect(lesson.cards.where((c) => c.returnsToPuzzle).length, 1);
      expect(lesson.why.keyPoints.length, greaterThanOrEqualTo(2));
      expect(lesson.compare.columns.length, 2);
      expect(lesson.compare.fillRows, isNotEmpty);
      expect(lesson.quiz.length, 5);
      expect(lesson.keyPoints.length, 3);
      expect(lesson.stationLibrary, isNotNull);
      expect(pfJourney(lesson).length, 1 + 1 + lesson.cards.length + 1 + 1 + lesson.quiz.length + 1);
    });

    test('every medical block is marked needs_review: true', () {
      final j = _json(_asset);
      expect(j['needs_review'], isTrue);
      for (final step in ['puzzle', 'explore', 'explain', 'why', 'compare', 'finish']) {
        expect(_m(j[step])['needs_review'], isTrue, reason: step);
      }
    });

    test('the puzzle has no answer key and the station link names no case', () {
      final j = _json(_asset);
      final puzzle = _m(j['puzzle']);
      expect(puzzle.containsKey('answer'), isFalse);
      for (final o in _l(puzzle['options'])) {
        expect(_m(o).keys, isNot(anyOf(contains('answer'), contains('correct'))));
      }
      final finish = _m(j['finish']);
      expect(finish.containsKey('related_station'), isFalse);
      expect(jsonEncode(finish['station_library']), isNot(contains('case_key')));
      // لا مفتاح حالة ولا اسم ملف حالة في أي مكان من الدرس.
      expect(File(_asset).readAsStringSync(), isNot(contains('abu_ahmad')));
    });

    test('sources: https, every evidence quote points to a source, OpenStax licence shown', () {
      final j = _json(_asset);
      final sources = {for (final s in _l(j['sources'])) _m(s)['id'] as String: _m(s)};
      for (final s in sources.values) {
        expect(Uri.parse(s['url'] as String).scheme, 'https', reason: '${s['id']}');
      }
      final used = <String>{};
      for (final e in _l(j['evidence'])) {
        final ev = _m(e);
        expect(sources.keys, contains(ev['source']), reason: '${ev['id']}');
        expect((ev['quote'] as String).trim(), isNotEmpty);
        used.add(ev['source'] as String);
      }
      expect(used, sources.keys.toSet(), reason: 'no source without an opened quote');
      final lesson = _lesson();
      final openstax = lesson.sources.where((s) => s.url.host == 'openstax.org').toList();
      expect(openstax, isNotEmpty);
      for (final s in openstax) {
        expect(s.licence, 'CC BY-NC-SA 4.0');
        expect(s.attribution, contains('Access for free at https://openstax.org/'));
      }
      expect(lesson.sources.any((s) => s.url.host.contains('nice.org.uk')), isFalse);
    });

    test('plain text only: no em or en dashes in the lesson', () {
      final raw = File(_asset).readAsStringSync();
      expect(raw.contains('\u2014') || raw.contains('\u2013'), isFalse);
    });

    test('figures exist, are SVG, and are declared in pubspec.yaml', () {
      final lesson = _lesson();
      expect(lesson.figures.toSet().length, 3);
      for (final f in lesson.figures) {
        final file = File('$pfFigureDir$f');
        expect(file.existsSync(), isTrue, reason: f);
        final svg = file.readAsStringSync();
        expect(svg, contains('<svg'));
        expect(svg.contains('<style') || svg.contains('class='), isFalse, reason: '$f: inline attributes only');
      }
      final pubspec = File('pubspec.yaml').readAsStringSync();
      for (final dir in ['assets/patient_first/', 'assets/patient_first/lessons/', pfFigureDir]) {
        expect(pubspec, contains(RegExp('- ${RegExp.escape(dir)}\\r?\\n')), reason: dir);
      }
    });

    test('3D ids: in the Dart catalog and in the page, switched on only by coronary:true', () {
      final page = File('web/heart_explorer/heart-natural-separated.html').readAsStringSync();
      final block = RegExp(r'const CORONARY_NODES=\{([\s\S]*?)\};').firstMatch(page)!.group(1)!;
      final base = RegExp(r'const STRUCTURE_NODES=\{([\s\S]*?)\};').firstMatch(page)!.group(1)!;
      for (final s in _lesson().explore.structures) {
        expect(HeartStructureCatalog.supports(s.id), isTrue, reason: s.id);
        expect(block, contains('${s.id}:['), reason: s.id);
        expect(base, isNot(contains('${s.id}:[')), reason: '${s.id} must stay off for other lessons');
        // أسماء الصفحة (أحرف صغيرة) = أسماء القاموس المتحقَّق منها في الـGLB.
        final term = RegExp("${s.id}:\\['([^']+)'\\]").firstMatch(block)!.group(1)!;
        expect(HeartStructureCatalog.glbNodeNames[s.id]!.first.toLowerCase(), term);
      }
      expect(page, contains("p.coronary===true&&!Object.hasOwn(STRUCTURE_NODES,'left_coronary_artery')"));
    });

    test('the 3D page: lesson mode, no info card in lessons, highlights and see-through parts', () {
      final page = File('web/heart_explorer/heart-natural-separated.html').readAsStringSync();
      expect(page, contains('body.embed-mode #info{display:none!important}'));
      expect(page, contains('<div id="info">')); // المستكشف العادي يبقيها
      expect(page, contains("LESSON_MODE=viewerQuery.get('lesson')==='1'"));
      for (final field in ['structureIds', 'markedNode', 'seeThrough', 'viewer.active']) {
        expect(page, contains(field), reason: field);
      }
      expect(heartViewerQuery(lesson: true, attempt: 1)['lesson'], '1');
      expect(heartViewerQuery(attempt: 1).containsKey('lesson'), isFalse);
    });

    test('bad files are rejected with a clear error', () {
      final bad = <String, void Function(Map<String, dynamic>)>{
        'format': (j) => j['format'] = 'osce_prep',
        'version': (j) => j['version'] = 2,
        'lesson id': (j) => j['id'] = 'Bad Id',
        'lesson needs_review missing': (j) => j.remove('needs_review'),
        'step needs_review missing': (j) => _m(j['why']).remove('needs_review'),
        'step needs_review not a bool': (j) => _m(j['compare'])['needs_review'] = 'yes',
        'graded puzzle option': (j) => _m(_l(_m(j['puzzle'])['options'])[0])['correct'] = true,
        'puzzle answer key': (j) => _m(j['puzzle'])['answer'] = 2,
        'one puzzle option': (j) => _m(j['puzzle'])['options'] = [_l(_m(j['puzzle'])['options'])[0]],
        'structure not in the 3D catalog': (j) => _m(_l(_m(j['explore'])['structures'])[0])['id'] = 'sa_node',
        'unknown 3D model': (j) => _m(j['explore'])['model'] = 'brain',
        'fallback figure with a path': (j) => _m(_m(j['explore'])['fallback'])['figure'] = '../catalog.svg',
        'eight cards': (j) {
          final cards = _l(_m(j['explain'])['cards']);
          cards.add({'id': 'extra', 'title': 'Extra', 'body': 'Extra.'});
        },
        'three cards': (j) => _m(j['explain'])['cards'] = _l(_m(j['explain'])['cards']).sublist(4),
        'no card returns to the puzzle': (j) {
          for (final c in _l(_m(j['explain'])['cards'])) {
            _m(c).remove('returns_to_puzzle');
          }
        },
        'two cards return to the puzzle': (j) => _m(_l(_m(j['explain'])['cards'])[0])['returns_to_puzzle'] = true,
        'duplicate card id': (j) {
          final cards = _l(_m(j['explain'])['cards']);
          _m(cards[1])['id'] = _m(cards[0])['id'];
        },
        'one why key point': (j) => _m(j['why'])['key_points'] = [_l(_m(j['why'])['key_points'])[0]],
        'three compare columns': (j) =>
            _l(_m(j['compare'])['columns']).add({'id': 'lcx', 'title': 'T', 'figure': 'x.svg', 'alt': 'A'}),
        'no fill row': (j) {
          for (final r in _l(_m(j['compare'])['rows'])) {
            _m(r)['fill'] = false;
          }
        },
        'fill cell missing': (j) => _m(_m(_l(_m(j['compare'])['rows'])[2])['cells']).remove('rca'),
        'distractor equals an answer': (j) {
          final row = _m(_l(_m(j['compare'])['rows'])[2]);
          row['distractors'] = [_m(row['cells'])['lad']];
        },
        'quiz answer out of range': (j) => _m(_l(_m(j['finish'])['quiz'])[0])['answer'] = 4,
        'quiz without explanation': (j) => _m(_l(_m(j['finish'])['quiz'])[0]).remove('explanation'),
        'two quiz questions': (j) => _m(j['finish'])['quiz'] = _l(_m(j['finish'])['quiz']).sublist(0, 2),
        'two key points': (j) => _m(j['finish'])['key_points'] = ['a', 'b'],
        'station link to one case': (j) => _m(_m(j['finish'])['station_library'])['case_key'] = 'some_case',
        'year missing': (j) => j.remove('year'),
        'year out of range': (j) => j['year'] = 7,
        'highlight not in the 3D catalog': (j) =>
            _m(_l(_m(j['explain'])['cards'])[0])['highlight'] = ['left_coronary_artery', 'sa_node'],
        'see_through not in the 3D catalog': (j) =>
            _m(_l(_m(j['explore'])['structures'])[0])['see_through'] = ['left_atrium', 'nose'],
        'see_through hides the structure itself': (j) =>
            _m(_l(_m(j['explore'])['structures'])[0])['see_through'] = ['left_coronary_artery'],
        'empty highlight': (j) => _m(_l(_m(j['explain'])['cards'])[0])['highlight'] = <dynamic>[],
        'highlight twice the same': (j) =>
            _m(_l(_m(j['explain'])['cards'])[0])['highlight'] = ['aorta', 'aorta'],
        'highlight without the 3D heart': (j) => _m(j['explore'])['model'] = 'figure',
        'no puzzle review': (j) => _m(j['finish']).remove('puzzle_review'),
        'puzzle review with an unknown option': (j) =>
            _m(_m(j['finish'])['puzzle_review'])['best_option'] = 'nope',
        'puzzle review without a reason': (j) => _m(_m(j['finish'])['puzzle_review']).remove('why'),
        'related_station': (j) => _m(j['finish'])['related_station'] = {'case_key': 'some_case'},
        'http source': (j) => _m(_l(j['sources'])[0])['url'] = 'http://openstax.org/x',
        'no sources': (j) => j['sources'] = <dynamic>[],
        'evidence with an unknown source': (j) => _m(_l(j['evidence'])[0])['source'] = 'nowhere',
        'unknown evidence reference': (j) => _m(_l(_m(j['explain'])['cards'])[0])['evidence'] = ['ev-nope'],
      };
      for (final e in bad.entries) {
        expect(() => PfLesson.fromJson(_changed(e.value)), throwsFormatException, reason: e.key);
      }
      expect(() => PfLesson.fromJson(_json(_asset)), returnsNormally);
    });

    test('highlight is optional, and one id or a list of ids', () {
      List<String> of(Object? v) => PfLesson.fromJson(_changed((j) {
            final card = _m(_l(_m(j['explain'])['cards'])[0]);
            v == null ? card.remove('highlight') : card['highlight'] = v;
          })).cards.first.highlight;
      expect(of(null), isEmpty);
      expect(of('aorta'), ['aorta']);
      expect(of(['aorta', 'coronary_sinus']), ['aorta', 'coronary_sinus']);
    });

    test('the lesson year matches the curriculum year that links to it', () {
      final spiral = SpiralCurriculum.fromJson(_json(SpiralRepository.asset));
      final link = spiral.subject('y2-anatomy-thorax-abdomen-pelvis')!;
      expect(link.links.any((l) => l.lessonId == _id), isTrue);
      expect(link.year.id, 'y${_lesson().year}');
    });

    test('patient lines do not place the blocked artery before the last card', () {
      final cards = _lesson().cards;
      expect(cards.first.patientLink,
          'The blocked vessel gets its blood from one of these two arteries. Which one? Keep going.');
      for (final c in cards.where((c) => !c.returnsToPuzzle && c.patientLink != null)) {
        expect(c.patientLink, isNot(contains(RegExp('LAD|circumflex|right coronary|aorta', caseSensitive: false))),
            reason: c.id);
      }
    });

    test('compare choices do not give the columns away', () {
      for (final row in _lesson().compare.fillRows) {
        expect(row.choices.length, 2 + row.distractors.length);
        expect(row.choices, [...row.choices]..sort());
        expect(row.choices[row.answerFor('lad')], row.cells['lad']);
        expect(row.choices[row.answerFor('rca')], row.cells['rca']);
      }
    });
  });

  group('step gating (pure)', () {
    test('each step opens the next only when it is done; no skipping', () {
      final lesson = _lesson();
      final steps = pfJourney(lesson);
      final p = PrepLessonProgress();
      PfStep step(PfStepKind k) => steps.firstWhere((s) => s.kind == k);
      expect(pfReachable(lesson, steps, p), 0);

      expect(pfStepDone(lesson, step(PfStepKind.puzzle), p), isFalse);
      p.answers[pfPuzzleKey] = 3;
      expect(pfStepDone(lesson, step(PfStepKind.puzzle), p), isTrue);
      expect(pfReachable(lesson, steps, p), 1);

      final structures = lesson.explore.structures;
      for (final s in structures.take(structures.length - 1)) {
        p.checked.add(pfExploreKey(s.id));
      }
      expect(pfStepDone(lesson, step(PfStepKind.explore), p), isFalse);
      p.checked.add(pfExploreKey(structures.last.id));
      expect(pfStepDone(lesson, step(PfStepKind.explore), p), isTrue);
      // بطاقات الشرح مفتوحة ⇒ أول خطوة مقفلة هي «لماذا؟».
      expect(steps[pfReachable(lesson, steps, p)].kind, PfStepKind.why);

      p.texts[pfWhyTextKey] = 'typed';
      expect(pfStepDone(lesson, step(PfStepKind.why), p), isFalse); // كتابة بلا كشف
      p.answers[pfWhyRevealedKey] = 1;
      expect(pfStepDone(lesson, step(PfStepKind.why), p), isFalse); // كشف بلا تقييم
      p.answers[pfWhyRatingKey] = 1;
      expect(pfStepDone(lesson, step(PfStepKind.why), p), isTrue);

      final fill = lesson.compare.fillRows.toList();
      p.answers[pfCompareKey(fill.first.id, 'lad')] = 0;
      expect(pfCompareFilled(lesson, p), isFalse);
      for (final r in fill) {
        for (final c in lesson.compare.columns) {
          p.answers[pfCompareKey(r.id, c.id)] = 0; // خطأ أو صواب: الملء يكفي لفتح «تحقق»
        }
      }
      expect(pfCompareFilled(lesson, p), isTrue);
      expect(pfStepDone(lesson, step(PfStepKind.compare), p), isFalse);
      p.answers[pfCompareCheckedKey] = 1;
      expect(pfStepDone(lesson, step(PfStepKind.compare), p), isTrue);

      final quiz = steps.where((s) => s.kind == PfStepKind.quiz).toList();
      expect(steps[pfReachable(lesson, steps, p)].id, quiz.first.id);
      for (var i = 0; i < quiz.length; i++) {
        p.answers[quiz[i].id] = i == 0 ? lesson.quiz[i].answer : (lesson.quiz[i].answer + 1) % 4;
      }
      expect(pfReachable(lesson, steps, p), steps.length - 1);
      expect(pfQuizCorrect(lesson, p), 1);
    });

    test('progress: the typed answer is saved, old files still load, restart clears it', () {
      final p = PrepLessonProgress()
        ..answers[pfPuzzleKey] = 1
        ..texts[pfWhyTextKey] = 'my words';
      final again = PrepLessonProgress.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
      expect(again.texts, {pfWhyTextKey: 'my words'});
      expect(again.answers[pfPuzzleKey], 1);
      // ملف تقدّم قديم (دروس OSCE Prep) بلا "texts": يُقرأ، ولا يُكتب المفتاح فارغًا.
      final old = PrepLessonProgress.fromJson({'furthest': 2, 'answers': {'pre': 1}});
      expect(old.texts, isEmpty);
      expect(old.toJson().containsKey('texts'), isFalse);
      again.restart();
      expect(again.texts, isEmpty);
      expect(again.answers, isEmpty);
    });
  });

  group('screen', () {
    testWidgets('walks all steps with gating, then shows result, key points, library and sources', (tester) async {
      final lesson = _lesson();
      final store = MemoryPrepProgressStore();
      final opened = <Uri>[];
      await _pump(
          tester,
          _screen(newRepo(), ref,
              store: store,
              opened: opened,
              library: (_) => const Scaffold(body: Text('library-screen', key: ValueKey('library-screen')))));

      expect(find.text(lesson.puzzle.vignette), findsOneWidget);
      expect(await _walk(tester, lesson), [for (final s in pfJourney(lesson)) s.id]);

      expect(tester.widget<Text>(_k('pf-result-score')).data, 'Final quiz: 5 of 5');
      expect(find.descendant(of: _k('pf-key-points'), matching: find.text(lesson.keyPoints.first)), findsOneWidget);

      // المصادر: الرخصة وسطر النسبة لـOpenStax، والضغط يفتح الرابط.
      for (final s in lesson.sources) {
        expect(_k('pf-source-${s.id}'), findsOneWidget);
        expect(_k('pf-licence-${s.id}'), s.licence == null ? findsNothing : findsOneWidget);
      }
      final openstax = lesson.sources.firstWhere((s) => s.attribution != null);
      expect(tester.widget<Text>(_k('pf-licence-${openstax.id}')).data, 'Licence: CC BY-NC-SA 4.0');
      expect(tester.widget<Text>(_k('pf-attribution-${openstax.id}')).data, openstax.attribution);
      await _tap(tester, _k('pf-source-${openstax.id}'));
      expect(opened, [openstax.url]);
      expect(_k('pf-needs-review'), findsOneWidget);

      // التقدّم المحفوظ: مكتمل، وإجابات الكويز بمفاتيح بطاقات خطة الدراسة.
      final saved = (await store.load()).peek(_id)!;
      expect(saved.completed, isTrue);
      expect(saved.started, isTrue);
      expect((saved.quizCorrect, saved.quizTotal), (5, 5));
      expect(saved.texts[pfWhyTextKey], _whyText);
      expect(saved.answers[pfWhyRatingKey], 1);
      for (final q in lesson.quiz) {
        expect(saved.answers['quiz-${q.id}'], q.answer, reason: q.id);
      }

      // العودة إلى اللغز: الإجابة الأولى بجانب الصحيحة وجملة واحدة.
      expect(find.descendant(of: _k('pf-review-first'), matching: find.text(lesson.puzzle.options[0].text)),
          findsOneWidget);
      expect(
          find.descendant(
              of: _k('pf-review-best'),
              matching: find.text(lesson.puzzle.options[lesson.puzzleReview.bestOption].text)),
          findsOneWidget);
      expect(_text(tester, 'pf-review-why'), lesson.puzzleReview.why);

      // السنة 2: «إنهاء» هو الأساسي، ومكتبة المحطات رابط صغير محايد (لا حالة بعينها).
      expect(_k('pf-station-card'), findsNothing);
      expect(_k('pf-station-library'), findsNothing);
      expect(find.text('Optional: meet a patient (practice mode)'), findsOneWidget);
      expect(find.descendant(of: _k('pf-next'), matching: find.text('Finish')), findsOneWidget);
      await _tap(tester, _k('pf-station-optional'));
      expect(_k('library-screen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('puzzle: one choice is locked in, never marked right or wrong, and comes back later', (tester) async {
      final lesson = _lesson();
      final store = MemoryPrepProgressStore();
      await _pump(tester, _screen(newRepo(), ref, store: store));

      expect(tester.widget<ElevatedButton>(_k('pf-puzzle-commit')).onPressed, isNull);
      await _tap(tester, _k('pf-puzzle-1'));
      await _tap(tester, _k('pf-puzzle-0')); // يمكن تغيير الاختيار قبل التثبيت
      expect(_nextEnabled(tester), isFalse);
      await _tap(tester, _k('pf-puzzle-commit'));
      expect(_k('pf-puzzle-committed'), findsOneWidget);
      expect(_k('pf-puzzle-commit'), findsNothing);
      expect(find.byIcon(Icons.check_circle), findsNothing); // لا تصحيح
      expect(find.byIcon(Icons.cancel), findsNothing);
      expect(find.text(lesson.puzzle.options[0].feedback), findsNothing); // التعليق لاحقًا

      await _tap(tester, _k('pf-puzzle-2')); // مقفل بعد التثبيت
      expect((await store.load()).peek(_id)!.answers[pfPuzzleKey], 0);

      // بطاقة «العودة إلى اللغز» تعرض الجواب الأول وتعليقه.
      await _next(tester);
      await _complete(tester, lesson, const PfStep(PfStepKind.explore, 'explore'));
      await _next(tester);
      for (final card in lesson.cards) {
        expect(_stepId(tester), 'card-${card.id}');
        expect(_k('pf-first-answer'), card.returnsToPuzzle ? findsOneWidget : findsNothing);
        if (card.returnsToPuzzle) {
          expect(
              find.descendant(of: _k('pf-first-answer'), matching: find.text(lesson.puzzle.options[0].feedback)),
              findsOneWidget);
        }
        await _next(tester);
      }
      expect(_stepId(tester), 'why');
      expect(tester.takeException(), isNull);
    });

    testWidgets('why: needs real typing, then key points, then a self-rating (no automatic marking)',
        (tester) async {
      final lesson = _lesson();
      final progress = PrepProgress();
      final p = progress.of(_id)
        ..answers[pfPuzzleKey] = 0
        ..lastStep = 'why'
        ..furthest = 9;
      for (final s in lesson.explore.structures) {
        p.checked.add(pfExploreKey(s.id));
      }
      final store = MemoryPrepProgressStore(progress);
      await _pump(tester, _screen(newRepo(), ref, store: store));
      expect(_stepId(tester), 'why'); // استئناف من آخر شاشة

      expect(find.text(lesson.why.keyPoints.first.text), findsNothing);
      await tester.enterText(_k('pf-why-input'), 'too short');
      await tester.pumpAndSettle();
      expect(tester.widget<ElevatedButton>(_k('pf-why-reveal')).onPressed, isNull);
      await tester.enterText(_k('pf-why-input'), _whyText);
      await tester.pumpAndSettle();
      await _tap(tester, _k('pf-why-reveal'));

      for (final k in lesson.why.keyPoints) {
        expect(find.descendant(of: _k('pf-why-points'), matching: find.text(k.text)), findsOneWidget);
      }
      expect(tester.widget<TextField>(_k('pf-why-input')).readOnly, isTrue);
      expect(_nextEnabled(tester), isFalse); // لا يكفي الكشف: التقييم الذاتي مطلوب
      await _tap(tester, _k('viva-rate-knew'));
      expect(_k('pf-why-rated'), findsOneWidget);
      expect(_nextEnabled(tester), isTrue);
      final saved = (await store.load()).peek(_id)!;
      expect(saved.texts[pfWhyTextKey], _whyText);
      expect(saved.answers[pfWhyRatingKey], 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('compare: two figures side by side; cells are filled first, then checked', (tester) async {
      final lesson = _lesson();
      final progress = PrepProgress();
      final p = progress.of(_id)
        ..answers[pfPuzzleKey] = 0
        ..answers[pfWhyRevealedKey] = 1
        ..answers[pfWhyRatingKey] = 2
        ..lastStep = 'compare';
      for (final s in lesson.explore.structures) {
        p.checked.add(pfExploreKey(s.id));
      }
      await _pump(tester, _screen(newRepo(), ref, store: MemoryPrepProgressStore(progress)));
      expect(_stepId(tester), 'compare');

      final lad = tester.getTopLeft(_k('pf-compare-figure-lad'));
      final rca = tester.getTopLeft(_k('pf-compare-figure-rca'));
      expect(lad.dy, rca.dy); // جنبًا إلى جنب
      expect(lad.dx, lessThan(rca.dx));

      final fill = lesson.compare.fillRows.toList();
      expect(find.text(fill.first.cells['lad']!), findsNothing); // لا يظهر الجواب قبل الاختيار
      expect(tester.widget<ElevatedButton>(_k('pf-compare-check')).onPressed, isNull);

      // صف صحيح وصف معكوس.
      for (var r = 0; r < fill.length; r++) {
        final right = r == 0;
        await _tap(tester, _k('pf-cell-${fill[r].id}-lad'));
        await _tap(tester, _k('pf-choice-${fill[r].answerFor(right ? 'lad' : 'rca')}'));
        if (r == fill.length - 1) expect(tester.widget<ElevatedButton>(_k('pf-compare-check')).onPressed, isNull);
        await _tap(tester, _k('pf-cell-${fill[r].id}-rca'));
        await _tap(tester, _k('pf-choice-${fill[r].answerFor(right ? 'rca' : 'lad')}'));
      }
      expect(_nextEnabled(tester), isFalse);
      await _tap(tester, _k('pf-compare-check'));
      expect(tester.widget<Text>(find.descendant(of: _k('pf-compare-score'), matching: find.byType(Text))).data,
          'Cells correct: 2 of ${fill.length * 2}');
      expect(_k('pf-cell-answer-${fill[0].id}-lad'), findsNothing);
      expect(tester.widget<Text>(_k('pf-cell-answer-${fill[1].id}-lad')).data, fill[1].cells['lad']);
      for (final row in fill.where((r) => r.note != null)) {
        expect(_k('pf-compare-note-${row.id}'), findsOneWidget); // «عادةً، ليس دائمًا»
      }
      expect(_nextEnabled(tester), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('restart clears the answers but keeps "completed"', (tester) async {
      final lesson = _lesson();
      final store = MemoryPrepProgressStore();
      await _pump(tester, _screen(newRepo(), ref, store: store));
      await _walk(tester, lesson);
      await _tap(tester, _k('pf-restart'));
      expect(_stepId(tester), 'puzzle');
      expect(_k('pf-puzzle-commit'), findsOneWidget);
      expect(_k('pf-progress-done'), findsOneWidget);
      final saved = (await store.load()).peek(_id)!;
      expect(saved.completed, isTrue);
      expect(saved.answers.keys, [pfOptionSeedKey]); // الإجابات مُسحت؛ بقيت بذرة ترتيب المحاولة الجديدة
      expect(saved.texts, isEmpty);
      expect(tester.takeException(), isNull);
    });

    // ── ترتيب خيارات الكويز: مرة لكل محاولة، والتصحيح بالفهرس الأصلي ──
    /// تقدّم يقف عند أول سؤال في الكويز، ببذرة ترتيب معروفة.
    PrepProgress atFirstQuestion(PfLesson lesson, int seed) {
      final progress = PrepProgress();
      final p = progress.of(_id)
        ..answers[pfPuzzleKey] = 0
        ..answers[pfWhyRevealedKey] = 1
        ..answers[pfWhyRatingKey] = 1
        ..answers[pfCompareCheckedKey] = 1
        ..answers[pfOptionSeedKey] = seed
        ..lastStep = pfQuizKey(lesson.quiz.first.id);
      for (final s in lesson.explore.structures) {
        p.checked.add(pfExploreKey(s.id));
      }
      return progress;
    }

    /// الخيارات كما تظهر من أعلى إلى أسفل (فهارسها الأصلية).
    List<int> shownOrder(WidgetTester tester, PfLesson lesson, int question) {
      final q = lesson.quiz[question];
      final at = {
        for (var o = 0; o < q.options.length; o++) o: tester.getTopLeft(_k('pf-${pfQuizKey(q.id)}-$o')).dy,
      };
      return at.keys.toList()..sort((x, y) => at[x]!.compareTo(at[y]!));
    }

    /// بذرة تجعل ترتيب السؤال الأول مختلفًا عن ترتيب الملف والجواب الصحيح ليس في مكانه الأصلي.
    int movingSeed(PfLesson lesson) {
      final q = lesson.quiz.first;
      for (var seed = 1; seed < 200; seed++) {
        if (pfOptionOrder(q, seed).indexOf(q.answer) != q.answer) return seed;
      }
      fail('no seed moves the right answer');
    }

    testWidgets('quiz options are shown in the order of the attempt and stay there on rotation and reopening',
        (tester) async {
      final lesson = _lesson();
      final seed = movingSeed(lesson);
      final want = pfOptionOrder(lesson.quiz.first, seed);
      final store = MemoryPrepProgressStore(atFirstQuestion(lesson, seed));
      await _pump(tester, _screen(newRepo(), ref, store: store));
      expect(_stepId(tester), pfQuizKey(lesson.quiz.first.id));
      expect(shownOrder(tester, lesson, 0), want);

      // دوران الشاشة: نفس الشاشة، نفس الترتيب
      tester.view.physicalSize = const Size(1400, 700);
      await tester.pumpAndSettle();
      expect(shownOrder(tester, lesson, 0), want);
      tester.view.physicalSize = const Size(600, 12000);
      await tester.pumpAndSettle();
      expect(shownOrder(tester, lesson, 0), want);

      // الدرس يُغلق ويُفتح من جديد: نفس المخزن، نفس الترتيب
      await _pump(tester, _screen(newRepo(), ref, store: store));
      expect(shownOrder(tester, lesson, 0), want);
      expect((await store.load()).peek(_id)!.answers[pfOptionSeedKey], seed);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the answer is saved and scored by the option itself, wherever it is shown', (tester) async {
      final lesson = _lesson();
      final seed = movingSeed(lesson);
      final store = MemoryPrepProgressStore(atFirstQuestion(lesson, seed));
      await _pump(tester, _screen(newRepo(), ref, store: store));
      final first = lesson.quiz.first;
      // أول خيار ظاهر ليس الجواب الصحيح في هذا الترتيب؟ نضغط الصحيح بمفتاحه الأصلي أينما ظهر.
      await _tap(tester, _k('pf-${pfQuizKey(first.id)}-${first.answer}'));
      expect(find.text('Correct'), findsOneWidget);
      await _next(tester);
      // السؤال الثاني: خيار خاطئ
      final second = lesson.quiz[1];
      final wrong = (second.answer + 1) % second.options.length;
      await _tap(tester, _k('pf-${pfQuizKey(second.id)}-$wrong'));
      expect(find.text('Not correct'), findsOneWidget);
      final saved = (await store.load()).peek(_id)!;
      expect(saved.answers[pfQuizKey(first.id)], first.answer);
      expect(saved.answers[pfQuizKey(second.id)], wrong);
      expect(pfQuizCorrect(lesson, saved), 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new attempt gets a new order seed; an attempt begun before this change gets one and keeps it',
        (tester) async {
      final lesson = _lesson();
      final progress = atFirstQuestion(lesson, 7);
      progress.of(_id).answers.remove(pfOptionSeedKey); // محاولة قديمة بلا بذرة
      final store = MemoryPrepProgressStore(progress);
      await _pump(tester, _screen(newRepo(), ref, store: store));
      final given = (await store.load()).peek(_id)!.answers[pfOptionSeedKey];
      expect(given, isNotNull);
      expect(shownOrder(tester, lesson, 0), pfOptionOrder(lesson.quiz.first, given));
      await _pump(tester, _screen(newRepo(), ref, store: store));
      expect((await store.load()).peek(_id)!.answers[pfOptionSeedKey], given);

      // درس جديد فُتح الآن: يُحفظ وقت الفتح (لبطاقة «المتابعة» في Learn) مع بذرة الترتيب، بلا أي إجابة
      final fresh = MemoryPrepProgressStore();
      await _pump(tester, _screen(newRepo(), ref, store: fresh));
      final justOpened = (await fresh.load()).peek(_id)!;
      expect(justOpened.openedAt, isNotNull);
      expect((justOpened.started, justOpened.furthest), (false, 0));
      expect(justOpened.answers.keys, [pfOptionSeedKey]);
      await _walk(tester, lesson);
      final firstSeed = (await fresh.load()).peek(_id)!.answers[pfOptionSeedKey];
      expect(firstSeed, isNotNull);
      await _tap(tester, _k('pf-restart'));
      final secondSeed = (await fresh.load()).peek(_id)!.answers[pfOptionSeedKey];
      expect(secondSeed, isNotNull);
      expect(secondSeed, isNot(firstSeed));
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unknown or unavailable lesson id shows a message, not a crash', (tester) async {
      for (final id in ['bs.cvs.nope', 'Bad Id', 'bs.test.not-ready']) {
        await _pump(
            tester,
            PatientFirstLessonByIdScreen(
                lessonId: id,
                repository: PfRepository(bundle: _FixtureBundle()),
                progressStore: MemoryPrepProgressStore()));
        expect(_k('pf-lesson-missing'), findsOneWidget, reason: id);
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('3D explore and its fallback', () {
    Future<void> openExplore(WidgetTester tester, Widget screen) async {
      await _pump(tester, screen);
      await _complete(tester, _lesson(), const PfStep(PfStepKind.puzzle, 'puzzle'));
      await _next(tester);
      expect(_stepId(tester), 'explore');
    }

    testWidgets('no 3D on this platform: labelled figure, and the step still completes', (tester) async {
      final lesson = _lesson();
      final semantics = tester.ensureSemantics();
      await openExplore(tester, _screen(newRepo(), ref)); // flutter test: لا WebView ولا ويب
      expect(_k('pf-fallback-figure'), findsOneWidget);
      expect(find.descendant(of: _k('pf-fallback-figure'), matching: find.byType(SvgPicture)), findsOneWidget);
      expect(find.bySemanticsLabel(lesson.explore.fallbackAlt!), findsOneWidget);
      semantics.dispose();
      expect(find.text(lesson.explore.fallbackNote), findsOneWidget);
      expect(_k('pf-heart-retry'), findsNothing); // لا نموذج لإعادة محاولته
      // مهمة واحدة: التالية لا تظهر قبل إكمال الحالية.
      expect(find.text('Find the left coronary artery (1 of 4)'), findsOneWidget);
      expect(find.text(lesson.explore.structures.first.hint), findsOneWidget);
      expect(find.text(lesson.explore.structures[1].hint), findsNothing);
      for (final s in lesson.explore.structures) {
        expect(_k('pf-fact-${s.id}'), findsNothing);
      }
      await _complete(tester, lesson, const PfStep(PfStepKind.explore, 'explore'));
      expect(tester.widget<Text>(find.descendant(of: _k('pf-explore-count'), matching: find.byType(Text))).data, '4/4');
      expect(_nextEnabled(tester), isTrue);
      expect(tester.takeException(), isNull);
    });

    Future<_FakeHeart> openWithHeart(WidgetTester tester,
        {PrepProgressStore? store, Size size = const Size(600, 12000)}) async {
      final heart = _FakeHeart();
      await _pump(tester, _screen(newRepo(), ref, store: store, heartBuilder: heart.build, heartAvailable: true),
          size: size);
      expect(heart.loads, 0); // لا يُحمَّل قبل الحاجة إليه
      await _complete(tester, _lesson(), const PfStep(PfStepKind.puzzle, 'puzzle'));
      await _next(tester);
      expect(_stepId(tester), 'explore');
      return heart;
    }

    testWidgets('explore: one task at a time; right shows the fact, wrong names the part', (tester) async {
      final lesson = _lesson();
      final structures = lesson.explore.structures;
      final heart = await openWithHeart(tester);
      expect(_k('pf-fallback-figure'), findsNothing);
      expect(heart.state,
          {'coronary': true, 'structureId': null, 'seeThrough': structures[0].seeThrough}); // لا شيء مظلَّل قبل الإيجاد
      expect(find.text('Find the left coronary artery (1 of 4)'), findsOneWidget);

      // جزء ليس في الدرس ولا معرّف له: يُذكر اسمه، بلا تقدّم.
      heart.tap!(null, 'anterior papillary muscle');
      await tester.pumpAndSettle();
      expect(_text(tester, 'pf-wrong-name'), 'Anterior papillary muscle');
      expect(heart.state!['markedNode'], 'anterior papillary muscle');
      expect(_k('pf-show-me'), findsNothing);
      expect(_k('pf-explore-next'), findsNothing);

      heart.tap!(structures[0].id, 'Left coronary artery');
      await tester.pumpAndSettle();
      expect(_k('pf-explore-wrong'), findsNothing);
      expect(_text(tester, 'pf-fact-${structures[0].id}'), structures[0].fact);
      expect(heart.state, {'coronary': true, 'structureId': structures[0].id});
      // بين مهمتين: ضغطة أخرى لا تغيّر شيئًا.
      heart.tap!(structures[1].id, 'x');
      await tester.pumpAndSettle();
      expect(heart.state!['structureId'], structures[0].id);

      await _tap(tester, _k('pf-explore-next'));
      expect(find.text('Find the anterior interventricular artery (LAD) (2 of 4)'), findsOneWidget);
      expect(heart.state!['structureId'], isNull);
      // بنية من الدرس لكنها ليست المطلوبة: تُسمّى باسمها في الدرس.
      heart.tap!(structures[3].id, 'Right coronary artery');
      await tester.pumpAndSettle();
      expect(_text(tester, 'pf-wrong-name'), structures[3].label);

      for (final s in structures.skip(1)) {
        expect(_nextEnabled(tester), isFalse);
        heart.tap!(s.id, s.label);
        await tester.pumpAndSettle();
        if (s != structures.last) await _tap(tester, _k('pf-explore-next'));
      }
      expect(find.text('All 4 found. Tap a name to see it again.'), findsOneWidget);
      expect(_nextEnabled(tester), isTrue);
      await _tap(tester, _k('pf-structure-${structures[1].id}'));
      expect(heart.state!['structureId'], structures[1].id);
      expect(tester.takeException(), isNull);
    });

    testWidgets('explore: what covers a structure is see-through only while it is the task', (tester) async {
      // جذع الشريان الأيسر مغطّى من كل الجهات في النموذج: بلا هذا لا يمكن إيجاده.
      final heart = await openWithHeart(tester);
      final first = _lesson().explore.structures.first;
      expect(first.id, 'left_coronary_artery');
      expect(heart.state!['seeThrough'], ['pulmonary_arteries', 'left_atrium']);
      expect(_k('pf-see-through'), findsOneWidget);
      heart.tap!(first.id, first.label);
      await tester.pumpAndSettle();
      expect(heart.state!.containsKey('seeThrough'), isFalse); // وُجد: تظليل عادي
      await _tap(tester, _k('pf-explore-next'));
      expect(heart.state!.containsKey('seeThrough'), isFalse); // المهمة التالية ظاهرة أصلًا
      expect(_k('pf-see-through'), findsNothing);
    });

    testWidgets('explore: "Show me" after two tries; ungraded, and the count starts again', (tester) async {
      final structures = _lesson().explore.structures;
      final heart = await openWithHeart(tester);
      heart.tap!('left_ventricle', 'Left ventricle');
      await tester.pumpAndSettle();
      expect(_k('pf-show-me'), findsNothing);
      heart.tap!('aorta', 'Ascending aorta');
      await tester.pumpAndSettle();
      await _tap(tester, _k('pf-show-me'));
      expect(heart.state!['structureId'], structures[0].id);
      expect(find.text('Here it is'), findsOneWidget);
      expect(_k('pf-fact-${structures[0].id}'), findsOneWidget);
      await _tap(tester, _k('pf-explore-next'));
      heart.tap!('aorta', 'Ascending aorta');
      await tester.pumpAndSettle();
      expect(_k('pf-show-me'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the model loads once: highlighted on cards, hidden on the other steps', (tester) async {
      final lesson = _lesson();
      final heart = await openWithHeart(tester);
      for (final s in lesson.explore.structures) {
        heart.tap!(s.id, s.label);
        await tester.pumpAndSettle();
        if (_k('pf-explore-next').evaluate().isNotEmpty) await _tap(tester, _k('pf-explore-next'));
      }
      await _next(tester);
      for (final card in lesson.cards) {
        expect(_stepId(tester), 'card-${card.id}');
        expect(heart.visible, card.highlight.isNotEmpty, reason: card.id);
        expect(heart.state!['structureId'], card.highlight.firstOrNull, reason: card.id);
        expect(heart.state!['structureIds'], card.highlight.length > 1 ? card.highlight : null, reason: card.id);
        heart.tap!('aorta', 'Ascending aorta'); // ضغطة أثناء القراءة: بلا أثر
        await tester.pumpAndSettle();
        await _next(tester);
      }
      expect(_stepId(tester), 'why');
      expect(heart.visible, isFalse);
      // المخفي لا يعترض اللمس: حقل الكتابة فوق مكانه يعمل.
      await _complete(tester, lesson, const PfStep(PfStepKind.why, 'why'));
      await _tap(tester, _k('pf-prev'));
      expect(heart.visible, isTrue);
      expect(heart.loads, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a card without "highlight" is text only', (tester) async {
      final heart = _FakeHeart();
      final progress = PrepProgress();
      final p = progress.of(_id)
        ..answers[pfPuzzleKey] = 0
        ..lastStep = 'card-first-branches';
      for (final s in _lesson().explore.structures) {
        p.checked.add(pfExploreKey(s.id));
      }
      final bundle = _EditedBundle((j) => _m(_l(_m(j['explain'])['cards'])[0]).remove('highlight'));
      await _pump(
          tester,
          _screen(PfRepository(bundle: bundle), ref,
              store: MemoryPrepProgressStore(progress), heartBuilder: heart.build, heartAvailable: true));
      expect(_stepId(tester), 'card-first-branches');
      expect(heart.loads, 0);
      await _next(tester);
      expect(heart.loads, 1); // أول بطاقة تحتاجه بعد الاستئناف
      expect(tester.takeException(), isNull);
    });

    testWidgets('3D fails to load: falls back to the labelled figure, keeps progress, can retry', (tester) async {
      final lesson = _lesson();
      final heart = await openWithHeart(tester);
      heart.tap!('left_coronary_artery', 'Left coronary artery');
      await tester.pumpAndSettle();
      await _tap(tester, _k('pf-explore-next'));

      heart.fail!(); // timeout / model_load_failed / network
      await tester.pumpAndSettle();
      expect(_k('fake-heart'), findsNothing);
      expect(_k('pf-fallback-figure'), findsOneWidget);
      expect(find.text(lesson.explore.fallbackNote), findsOneWidget);
      expect(find.text('Find the anterior interventricular artery (LAD) (2 of 4)'), findsOneWidget); // ما وُجد يبقى

      await _tap(tester, _k('pf-heart-retry'));
      expect(_k('fake-heart'), findsOneWidget);
      expect(heart.loads, 2);

      // من لا يستطيع استعمال النموذج يكمل من الرسم.
      await _tap(tester, _k('pf-use-figure'));
      expect(_k('fake-heart'), findsNothing);
      await _complete(tester, lesson, const PfStep(PfStepKind.explore, 'explore'));
      expect(_nextEnabled(tester), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('stages and lesson end', () {
    testWidgets('the stage and one line of guidance show on every step', (tester) async {
      final lesson = _lesson();
      await _pump(tester, _screen(newRepo(), ref));
      final seen = <String>[];
      for (final step in pfJourney(lesson)) {
        final stage = _text(tester, 'pf-stage');
        if (seen.isEmpty || seen.last != stage) seen.add(stage);
        expect(_text(tester, 'pf-stage-hint'), isNotEmpty);
        await _complete(tester, lesson, step);
        if (step.kind != PfStepKind.finish) await _next(tester);
      }
      expect(seen, ['Puzzle', 'Explore', 'Learn', 'Explain', 'Compare', 'Practice', 'Summary']);
      expect(find.text('Back to the patient'), findsNothing);
    });

    /// يفتح الخاتمة مباشرة بتقدّم مكتمل (الإجابة الأولى = [first]).
    Future<void> openFinish(WidgetTester tester, {required int year, required int first, bool session = true}) async {
      final lesson = _lesson();
      final progress = PrepProgress();
      final p = progress.of(_id)
        ..answers[pfPuzzleKey] = first
        ..answers[pfWhyRevealedKey] = 1
        ..answers[pfWhyRatingKey] = 1
        ..answers[pfCompareCheckedKey] = 1
        ..lastStep = pfQuizKey(lesson.quiz.last.id);
      for (final s in lesson.explore.structures) {
        p.checked.add(pfExploreKey(s.id));
      }
      for (final q in lesson.quiz) {
        p.answers[pfQuizKey(q.id)] = q.answer;
      }
      await _pump(
          tester,
          _screen(PfRepository(bundle: _EditedBundle((j) => j['year'] = year)), ref,
              store: MemoryPrepProgressStore(progress),
              library: session ? (_) => const Scaffold(key: ValueKey('library-screen')) : null));
      await _next(tester);
      expect(_stepId(tester), 'finish');
    }

    testWidgets('a right first answer is shown once, not twice', (tester) async {
      await openFinish(tester, year: 3, first: _lesson().puzzleReview.bestOption);
      expect(_k('pf-review-first'), findsNothing);
      expect(find.text('Your first answer was the correct one'), findsOneWidget);
      expect(_k('pf-station-optional'), findsOneWidget); // السنة 3 كالسنة 2
      expect(_k('pf-station-card'), findsNothing);
    });

    testWidgets('year 4 and above: the station library is the main next step', (tester) async {
      await openFinish(tester, year: 4, first: 0);
      expect(_k('pf-station-optional'), findsNothing);
      Color? fill(String key) =>
          tester.widget<ElevatedButton>(_k(key)).style!.backgroundColor!.resolve(<WidgetState>{});
      expect(fill('pf-station-library'), isNot(fill('pf-next')));
      await _tap(tester, _k('pf-station-library'));
      expect(_k('library-screen'), findsOneWidget);
    });
  });

  group('quiz option order (pure)', () {
    final lessons = [
      for (final f in Directory('assets/patient_first/lessons').listSync().whereType<File>())
        if (f.path.endsWith('.json')) PfLesson.fromJson(_json(f.path)),
    ];

    test('no seed keeps the file order; a seed gives a permutation that is the same every time', () {
      for (final lesson in lessons) {
        for (final q in lesson.quiz) {
          final n = q.options.length;
          expect(pfOptionOrder(q, null), [for (var i = 0; i < n; i++) i]);
          for (final seed in [0, 1, 99, 123456789, (1 << 30) - 1]) {
            final order = pfOptionOrder(q, seed);
            expect(order.toSet(), {for (var i = 0; i < n; i++) i}, reason: '${lesson.id} ${q.id}');
            expect(order, hasLength(n));
            expect(pfOptionOrder(q, seed), order);
          }
        }
      }
    });

    test('over many attempts the right answer is shown in every position about equally often', () {
      const attempts = 400;
      for (final lesson in lessons) {
        final at = <int, int>{};
        var questions = 0;
        for (final q in lesson.quiz.where((q) => q.options.length == 4)) {
          questions++;
          for (var seed = 0; seed < attempts; seed++) {
            final shown = pfOptionOrder(q, seed * 7919 + 13).indexOf(q.answer);
            at[shown] = (at[shown] ?? 0) + 1;
          }
        }
        final total = questions * attempts;
        for (var position = 0; position < 4; position++) {
          final share = (at[position] ?? 0) / total;
          expect(share, inInclusiveRange(0.20, 0.30), reason: '${lesson.id}: position ${position + 1}');
        }
      }
    });

    test('questions of one attempt do not all share one order', () {
      for (final lesson in lessons) {
        final orders = {for (final q in lesson.quiz.where((q) => q.options.length == 4)) pfOptionOrder(q, 42).join()};
        expect(orders.length, greaterThan(1), reason: lesson.id);
      }
    });

    test('no option of a quiz depends on its place in the list', () {
      final placed = RegExp(r'\b(the above|both a|a and b|all of these|none of these|options?\s+[a-d1-4])\b',
          caseSensitive: false);
      for (final lesson in lessons) {
        for (final q in lesson.quiz) {
          for (final o in q.options) {
            expect(placed.hasMatch(o.text), isFalse, reason: '${lesson.id} ${q.id}: "${o.text}"');
          }
        }
      }
    });

    test('Year 1 lessons: the right answer is never clearly the longest option', () {
      for (final lesson in lessons.where((l) => l.id.startsWith('bs.anat.'))) {
        for (final q in lesson.quiz) {
          final right = q.options[q.answer].text.length;
          final longestOther = [
            for (var i = 0; i < q.options.length; i++)
              if (i != q.answer) q.options[i].text.length,
          ].reduce((a, b) => a > b ? a : b);
          expect(right - longestOther, lessThanOrEqualTo(12), reason: '${lesson.id} ${q.id}');
        }
      }
    });
  });

  group('Arabic and small screens', () {
    testWidgets('Arabic: RTL layout and Arabic labels; lesson content stays English and LTR', (tester) async {
      appLanguage.value = 'ar';
      final lesson = _lesson();
      await _pump(tester, _screen(newRepo(), ref));
      expect(Directionality.of(tester.element(_k('pf-puzzle'))), TextDirection.rtl);
      expect(find.text('لغز المريض'), findsOneWidget);
      expect(find.text('تثبيت الإجابة'), findsOneWidget);
      expect(find.text('التالي'), findsOneWidget);
      expect(find.text('Patient puzzle'), findsNothing);
      final vignette = tester.widget<Text>(_k('pf-vignette'));
      expect(vignette.data, lesson.puzzle.vignette); // لا ترجمة للمحتوى
      expect(vignette.textDirection, TextDirection.ltr);
      // الأيقونة قبل العنوان في RTL = على يمينه.
      final card = tester.getRect(_k('pf-puzzle'));
      expect(tester.getCenter(find.text('لغز المريض')).dx, greaterThan(card.center.dx));

      expect(await _walk(tester, lesson), [for (final s in pfJourney(lesson)) s.id]);
      expect(tester.widget<Text>(_k('pf-result-score')).data, 'الكويز النهائي: 5 من 5');
      expect(find.text('المصادر'), findsOneWidget);
      expect(find.text(lesson.keyPoints.first), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('small phone (320x480): every step lays out with no overflow, in both languages', (tester) async {
      final lesson = _lesson();
      for (final lang in ['en', 'ar']) {
        appLanguage.value = lang;
        await _pump(tester, _screen(newRepo(), ref), size: const Size(320, 480));
        expect(await _walk(tester, lesson), [for (final s in pfJourney(lesson)) s.id], reason: lang);
        expect(_k('pf-result-score'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: lang); // overflow = استثناء
      }
    });

    testWidgets('small phone with the 3D view shown: no overflow', (tester) async {
      final heart = _FakeHeart();
      await _pump(tester, _screen(newRepo(), ref, heartBuilder: heart.build, heartAvailable: true),
          size: const Size(320, 480));
      await _complete(tester, _lesson(), const PfStep(PfStepKind.puzzle, 'puzzle'));
      await _next(tester);
      expect(_k('fake-heart'), findsOneWidget);
      // النموذج فوق النص، ويبقى للنص مكان يُمرَّر فيه.
      final model = tester.getRect(_k('fake-heart'));
      final text = tester.getRect(_k('pf-text'));
      expect(model.height, greaterThanOrEqualTo(100));
      expect(text.top, greaterThanOrEqualTo(model.bottom));
      expect(text.height, greaterThanOrEqualTo(100));
      expect(tester.takeException(), isNull);
    });
  });

  group('study cards (provider registry)', () {
    late CardBankLoader loader;
    late CardBank bank;

    setUpAll(() async {
      loader = CardBankLoader(bundle: _DiskBundle());
      bank = await loader.load();
    });

    test('the five finish MCQs become cards with stable ids, system, year and subject', () {
      final lesson = _lesson();
      final cards = bank.cards.where((c) => c.lessonId == _id).toList();
      expect([for (final c in cards) c.id], [for (final q in lesson.quiz) 'prep:$_id:${q.id}']);
      for (final c in cards) {
        expect(c.source, CardSource.prep);
        expect(c.systems, ['cardiovascular']);
        expect(c.years, {'y2'});
        expect(c.subjects, {'y2-anatomy-thorax-abdomen-pelvis'});
        expect(c.screenId, 'quiz-${c.question!.id}'); // نفس مفتاح الإجابة الذي تحفظه شاشة الدرس
        expect(c.question!.explanation.text, isNotEmpty);
      }
      expect(bank.problems, isEmpty);
      expect(loader.pfCatalog!.byId(_id), isNotNull);
    });

    test('only quiz questions become cards: the ungraded puzzle and the typed answer do not', () {
      final ids = [for (final c in bank.cards) if (c.lessonId == _id) c.id];
      expect(ids.length, 5);
      expect(ids.any((i) => i.contains('puzzle') || i.contains('why')), isFalse);
      expect(bank.cards.where((c) => c.lessonId == _id && c.source != CardSource.prep), isEmpty);
    });
  });

  group('spiral curriculum link', () {
    final spiral = SpiralCurriculum.fromJson(_json(SpiralRepository.asset));

    test('Year 2 anatomy links to the lesson; ✓ follows saved progress', () async {
      final subject = spiral.subject('y2-anatomy-thorax-abdomen-pelvis')!;
      final link = subject.links.singleWhere((l) => l.kind == SpiralLinkKind.patientFirstLesson && l.lessonId == _id);
      expect(link.lessonId, _id);
      expect(link.title!.en, ref.title);
      expect(subject.year.id, 'y2');
      expect(SpiralLinkKind.fromCode('patient_first_lesson'), SpiralLinkKind.patientFirstLesson);

      expect(const SpiralLocalProgress().hasLink(link), isFalse);
      final progress = PrepProgress();
      progress.of(_id).furthest = 2;
      final local = await SpiralLocalProgress.load(
          ecgStore: MemoryEcgProgressStore(),
          abgStore: MemoryAbgProgressStore(),
          prepStore: MemoryPrepProgressStore(progress));
      expect(local.hasLink(link), isTrue);
      expect(local.hasSubject(subject), isTrue);
    });

    test('the link opens the lesson screen, with or without a session', () {
      final link = spiral
          .subject('y2-anatomy-thorax-abdomen-pelvis')!
          .links
          .singleWhere((l) => l.kind == SpiralLinkKind.patientFirstLesson && l.lessonId == _id);
      final screen = spiralDestination(link, title: 'x');
      expect(screen, isA<PatientFirstLessonByIdScreen>());
      expect((screen as PatientFirstLessonByIdScreen).lessonId, _id);
      expect(screen.stationLibraryBuilder, isNull); // بلا جلسة: لا مكتبة محطات
    });

    test('a link without a valid lesson id is rejected', () {
      for (final bad in [null, 'Bad Id']) {
        expect(
            () => SpiralLink.fromJson({
                  'kind': 'patient_first_lesson',
                  'lesson_id': ?bad,
                  'title': {'ar': 'T', 'en': 'T'},
                }, 'test'),
            throwsFormatException);
      }
    });
  });

  group('a second lesson needs only a JSON file', () {
    PfRepository newFixtureRepo() => PfRepository(bundle: _FixtureBundle());
    final fixture = PfLesson.fromJson(_json('${_fixtureDir}bs.test.fixture-lesson.json'));

    test('the fixture differs from the pilot in every count', () {
      final pilot = _lesson();
      expect(fixture.explore.heart, isFalse);
      expect(fixture.puzzle.options.length, isNot(pilot.puzzle.options.length));
      expect(fixture.explore.structures.length, isNot(pilot.explore.structures.length));
      expect(fixture.cards.length, isNot(pilot.cards.length));
      expect(fixture.why.keyPoints.length, isNot(pilot.why.keyPoints.length));
      expect(fixture.compare.fillRows.length, isNot(pilot.compare.fillRows.length));
      expect(fixture.quiz.length, isNot(pilot.quiz.length));
    });

    testWidgets('it opens by id and walks to the end with the same screen', (tester) async {
      final store = MemoryPrepProgressStore();
      await _pump(
          tester,
          PatientFirstLessonByIdScreen(lessonId: _fixtureId, repository: newFixtureRepo(), progressStore: store),
          size: const Size(360, 640));
      expect(find.text('Fixture vignette: a test patient with a test complaint.'), findsOneWidget);
      expect(await _walk(tester, fixture), [for (final s in pfJourney(fixture)) s.id]);
      expect(tester.widget<Text>(_k('pf-result-score')).data, 'Final quiz: 3 of 3');
      expect(tester.widget<Text>(_k('pf-licence-fx-source')).data, 'Licence: CC BY 4.0');
      // بلا جلسة: زر المكتبة معطَّل، لا تعطّل.
      expect(tester.widget<ElevatedButton>(_k('pf-station-library')).onPressed, isNull);
      expect((await store.load()).peek(_fixtureId)!.completed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('model "figure": no 3D view even where 3D is available; a missing figure shows its alt text',
        (tester) async {
      final heart = _FakeHeart();
      final fixtureRef = PfCatalog.fromJson(_json('${_fixtureDir}catalog.json')).byId(_fixtureId)!;
      await _pump(tester, _screen(newFixtureRepo(), fixtureRef, heartBuilder: heart.build, heartAvailable: true));
      await _complete(tester, fixture, const PfStep(PfStepKind.puzzle, 'puzzle'));
      await _next(tester);
      expect(heart.builds, 0);
      expect(_k('pf-fallback-figure'), findsOneWidget);
      expect(find.text('Fixture diagram alt text.'), findsOneWidget); // الملف غير موجود
      expect(tester.takeException(), isNull);
    });

    test('its quiz becomes study cards through the same providers', () async {
      final loader = CardBankLoader(bundle: _FixtureBundle());
      final bank = await loader.load();
      final ids = [for (final c in bank.cards) if (c.lessonId == _fixtureId) c.id];
      expect(ids, ['prep:$_fixtureId:q-one', 'prep:$_fixtureId:q-two', 'prep:$_fixtureId:q-three']);
      expect(bank.byId(ids.first)!.systems, [studyGeneralSystem]); // لا وسم في topic_map ⇒ «عام»
      expect(bank.cards.any((c) => c.lessonId == _id), isFalse); // الفهرس البديل لا يحمل الدرس الأول
      expect(bank.problems, isEmpty);
    });
  });
}
