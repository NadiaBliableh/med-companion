// دروس «المريض أولًا» على نموذج الجسم ثلاثي الأبعاد (explore.model = "body"): مخطّط الملف، كل معرّف من
// body-index.json، مصدر كل خطوة (محاضرة وشرائح وصفحة مفتوحة)، المهمة بأكثر من جواب صحيح، «إظهار المكان» بعد
// محاولتين، بقاء التقدّم عند الدوران، فشل التحميل، والعروض 375 و744 و1133. لا شبكة ولا WebView.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/body_explorer/body_bridge.dart';
import 'package:mobile/body_explorer/body_surface.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/heart_bridge.dart' show HeartPartTapped;
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/patient_first/pf_body_view.dart';
import 'package:mobile/patient_first/pf_journey.dart';
import 'package:mobile/patient_first/pf_lesson_screen.dart';
import 'package:mobile/patient_first/pf_models.dart';

const String _firstId = 'bs.anat.where-is-it';
const String _buildId = 'bs.anat.build-the-skeleton';
const String _airId = 'bs.anat.follow-the-air';
const int _maxSteps = 14;

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

Map<String, dynamic> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
Map<String, dynamic> _m(Object? v) => (v as Map).cast<String, dynamic>();

/// سجلّات نموذج الجسم كما تُشحن مع التطبيق.
final Map<String, Map<String, dynamic>> _index = {
  for (final x in jsonDecode(File('web/body_explorer/body-index.json').readAsStringSync()) as List)
    (x as Map)['id'] as String: x.cast<String, dynamic>(),
};

/// دروس الفهرس الحقيقي التي تستعمل نموذج الجسم.
final List<PfLessonRef> _bodyRefs = [
  for (final r in PfCatalog.fromJson(_json(PfRepository.catalogAsset)).lessons)
    if (r.available && _m(_json(r.asset!)['explore'])['model'] == 'body') r,
];

PfLesson _parse(PfLessonRef ref) => PfLesson.fromJson(_json(ref.asset!), bodyIds: _index.keys.toSet());

Map<String, dynamic> _changed(void Function(Map<String, dynamic> j) change) {
  final j = _json(_bodyRefs.firstWhere((r) => r.id == _firstId).asset!);
  change(j);
  return j;
}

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
String _text(WidgetTester tester, String key) => tester.widget<Text>(_k(key)).data!;

/// نص شارة العدّاد (الشارة ودجت يحوي Text).
String _count(WidgetTester tester) =>
    tester.widget<Text>(find.descendant(of: _k('pf-explore-count'), matching: find.byType(Text))).data!;

/// بديل عارض الجسم: يحفظ ما وصله ليحاكي الضغط على النموذج أو فشل تحميله.
class _FakeBody {
  Map<String, Object?>? state;
  HeartPartTapped? tap;
  VoidCallback? fail;
  bool? visible;
  int loads = 0;

  Widget build({
    required Map<String, Object?> simulationState,
    required HeartPartTapped onPartTapped,
    required VoidCallback onLoadFailed,
    required bool visible,
  }) {
    state = simulationState;
    tap = onPartTapped;
    fail = onLoadFailed;
    this.visible = visible;
    return _FakeBodyView(onLoad: () => loads++);
  }
}

class _FakeBodyView extends StatefulWidget {
  const _FakeBodyView({required this.onLoad});
  final VoidCallback onLoad;

  @override
  State<_FakeBodyView> createState() => _FakeBodyViewState();
}

class _FakeBodyViewState extends State<_FakeBodyView> {
  @override
  void initState() {
    super.initState();
    widget.onLoad();
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(key: ValueKey('fake-body'), color: Color(0xFF000000), child: SizedBox.expand());
}

Widget _screen(PfLessonRef ref, _FakeBody body, {PrepProgressStore? store, bool available = true}) =>
    PatientFirstLessonScreen(
      lessonRef: ref,
      repository: PfRepository(bundle: _DiskBundle()),
      progressStore: store ?? MemoryPrepProgressStore(),
      heartBuilder: body.build,
      heartAvailable: available,
      opener: (_) async => true,
    );

/// جواب خاطئ أكيد لهذه المهمة: بنية من الهيكل ليست في قائمة المقبول.
String _wrongFor(PfStructure s) => _index.keys.firstWhere((id) => _index[id]!['sys'] == 'skeleton' && !s.accept.contains(id));

String _nameOf(String id) => pfBodyName(_index[id]!);

Future<void> _tapModel(WidgetTester tester, _FakeBody body, String id) async {
  body.tap!(id, _nameOf(id));
  await tester.pumpAndSettle();
}

/// يكمل الخطوة الحالية كما يفعل الطالب، دون الانتقال. [pick]: أي جواب مقبول يُضغط في كل مهمة.
Future<void> _complete(WidgetTester tester, PfLesson lesson, PfStep step, _FakeBody body,
    {String Function(PfStructure s)? pick}) async {
  switch (step.kind) {
    case PfStepKind.puzzle:
      await _tap(tester, _k('pf-puzzle-0'));
      await _tap(tester, _k('pf-puzzle-commit'));
    case PfStepKind.explore:
      for (final s in lesson.explore.structures) {
        expect(_text(tester, 'pf-task-hint'), s.hint);
        final id = (pick ?? (s) => s.accept.last)(s);
        await _tapModel(tester, body, id);
        expect(_k('pf-found'), findsOneWidget, reason: '${s.id}: $id must be accepted');
        expect(body.state!['structureId'], id, reason: 'the tapped structure stays selected');
        if (_k('pf-explore-next').evaluate().isNotEmpty) await _tap(tester, _k('pf-explore-next'));
      }
    case PfStepKind.why:
      await tester.ensureVisible(_k('pf-why-input'));
      await tester.enterText(_k('pf-why-input'), 'Every term is defined on one reference position.');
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

Future<void> _walk(WidgetTester tester, PfLesson lesson, _FakeBody body, {String Function(PfStructure s)? pick}) async {
  for (final step in pfJourney(lesson)) {
    expect(_stepId(tester), step.id);
    final gated = step.kind != PfStepKind.card && step.kind != PfStepKind.finish;
    if (gated) expect(_nextEnabled(tester), isFalse, reason: '${step.id} must be locked first');
    await _complete(tester, lesson, step, body, pick: pick);
    expect(_nextEnabled(tester), isTrue, reason: '${step.id} must unlock');
    expect(tester.takeException(), isNull, reason: step.id);
    if (step.kind != PfStepKind.finish) await _tap(tester, _k('pf-next'));
  }
}

Future<void> _toExplore(WidgetTester tester) async {
  await _tap(tester, _k('pf-puzzle-0'));
  await _tap(tester, _k('pf-puzzle-commit'));
  await _tap(tester, _k('pf-next'));
  expect(_stepId(tester), 'explore');
}

/// سطح عارض وهمي لاختبار [PfBodyView]: يسجّل ما أُرسل ويمرّر رسائل الصفحة.
class _FakeSurface implements BodySurface {
  _FakeSurface(this.onMessage, this.onLoadError);
  final ValueChanged<BodyMessage> onMessage;
  final VoidCallback onLoadError;
  final List<Map<String, String>> loads = [];
  final List<String> sent = []; // "type {payload}"
  final List<String> styles = [];
  bool? shown;
  bool disposed = false;

  void page(String type, [Map<String, Object?> payload = const {}]) => onMessage(BodyMessage(type, payload));

  @override
  void load(Map<String, String> query) => loads.add(query);
  @override
  void send(String type, Map<String, Object?> payload) => sent.add('$type ${jsonEncode(payload)}');
  @override
  void addStyle(String css) => styles.add(css);
  @override
  void setState({required bool shown, required bool interactive}) => this.shown = shown;
  @override
  Widget build() => const SizedBox.expand(key: ValueKey('fake-surface'));
  @override
  void dispose() => disposed = true;
}

void main() {
  setUp(() => appLanguage.value = 'en');
  tearDown(() => appLanguage.value = 'en');

  test('the catalog has at least the first body lesson', () {
    expect(_bodyRefs.map((r) => r.id), contains(_firstId));
  });

  group('lesson files', () {
    for (final ref in _bodyRefs) {
      test('${ref.id}: parses, and every model id is in body-index.json', () {
        final lesson = _parse(ref);
        final raw = _json(ref.asset!);
        expect(lesson.id, ref.id);
        expect(lesson.year, ref.id == 'bs.anat.follow-the-air' ? 2 : 1); // the one Year 2 lesson on the body
        expect(lesson.explore.body, isNotNull);
        // 14 خطوة على الأكثر دون أسئلة الكويز (قرار 2026-12-30)
        expect(pfJourney(lesson).length - lesson.quiz.length, lessThanOrEqualTo(_maxSteps));
        expect(lesson.quiz, hasLength(5));
        expect(lesson.cards.length, lessThanOrEqualTo(7));
        expect(lesson.needsReview, isTrue);
        for (final part in ['puzzle', 'explore', 'explain', 'why', 'compare', 'finish']) {
          expect(_m(raw[part])['needs_review'], isTrue, reason: part);
        }
        final body = lesson.explore.body!;
        for (final s in lesson.explore.structures) {
          expect(s.accept, isNotEmpty, reason: s.id);
          expect(s.accept, contains(s.show), reason: s.id);
          for (final id in s.accept) {
            final item = _index[id]!;
            expect(body.systems, contains(item['sys']), reason: '${s.id}: $id is in a system that is not shown');
            expect(item['body'] ?? 'm', body.sex, reason: '${s.id}: $id belongs to the other body');
            expect(s.accepts(id), isTrue);
          }
          expect(s.accepts(_wrongFor(s)), isFalse);
          expect(s.accepts(null), isFalse);
        }
        for (final c in lesson.cards) {
          for (final id in c.highlight) {
            expect(body.systems, contains(_index[id]!['sys']), reason: 'card ${c.id}');
          }
        }
      });

      test('${ref.id}: every step names its lecture, slides and an opened source', () {
        final raw = _json(ref.asset!);
        final sources = {for (final s in raw['sources'] as List) _m(s)['id']: _m(s)};
        for (final s in sources.values) {
          expect(s['status'], 'opened', reason: '${s['id']}');
          expect(s['opened'], isNotNull);
        }
        final steps = <String, Map<String, dynamic>>{
          'puzzle': _m(raw['puzzle']),
          for (final s in _m(raw['explore'])['structures'] as List) 'explore ${_m(s)['id']}': _m(s),
          for (final c in _m(raw['explain'])['cards'] as List) 'card ${_m(c)['id']}': _m(c),
          'why': _m(raw['why']),
          for (final r in _m(raw['compare'])['rows'] as List) 'compare ${_m(r)['id']}': _m(r),
          for (final q in _m(raw['finish'])['quiz'] as List) 'quiz ${_m(q)['id']}': _m(q),
          'puzzle_review': _m(_m(raw['finish'])['puzzle_review']),
        };
        for (final e in steps.entries) {
          final p = e.value['provenance'];
          expect(p, isA<Map>(), reason: '${e.key} has no provenance');
          final prov = _m(p);
          expect(prov['lecture'], isA<int>(), reason: e.key);
          expect(prov['slides'], isA<List>(), reason: e.key);
          expect(prov['slides'] as List, isNotEmpty, reason: e.key);
          expect((prov['slides'] as List).every((s) => s is int && s > 0), isTrue, reason: e.key);
          final open = prov['open_source'] as List;
          expect(open, isNotEmpty, reason: e.key);
          for (final id in open) {
            expect(sources.keys, contains(id), reason: e.key);
          }
        }
        for (final ev in raw['evidence'] as List) {
          expect((_m(ev)['quote'] as String).length, lessThanOrEqualTo(125), reason: '${_m(ev)['id']}');
        }
      });

      test('${ref.id}: English only, no real names field, review list present', () {
        final text = File(ref.asset!).readAsStringSync();
        expect(RegExp(r'[\u0600-\u06FF]').hasMatch(text), isFalse, reason: 'lesson content is English only');
        final raw = _json(ref.asset!);
        expect(_m(raw['review'])['needs_review'], isTrue);
        expect(_m(raw['review'])['items'] as List, isNotEmpty);
        expect((raw['summary'] as String).length, lessThanOrEqualTo(240));
      });
    }

    test('schema: body fields are checked', () {
      Matcher bad(String part) => throwsA(isA<FormatException>().having((e) => e.message, 'message', contains(part)));
      final ids = _index.keys.toSet();
      List<dynamic> structures(Map<String, dynamic> j) => _m(j['explore'])['structures'] as List;

      expect(() => PfLesson.fromJson(_changed((j) => _m(structures(j)[0])['accept'] = ['no-such-bone']), bodyIds: ids),
          bad('not in body-index.json'));
      // بلا قائمة المعرّفات (التطبيق): الشكل فقط
      expect(
          PfLesson.fromJson(_changed((j) => _m(structures(j)[0])
            ..['accept'] = ['no-such-bone']
            ..remove('show'))).id,
          _firstId);
      expect(() => PfLesson.fromJson(_changed((j) => _m(structures(j)[0])['accept'] = ['Bad Id'])), bad('bad id'));
      expect(() => PfLesson.fromJson(_changed((j) => _m(structures(j)[0]).remove('accept'))), bad('accept'));
      expect(() => PfLesson.fromJson(_changed((j) => _m(structures(j)[0])['accept'] = <String>[])), bad('accept'));
      expect(() => PfLesson.fromJson(_changed((j) => _m(structures(j)[1])['show'] = 'tibia-r'), bodyIds: ids),
          bad('"show" must be one of "accept"'));
      expect(() => PfLesson.fromJson(_changed((j) => _m(_m(j['explore'])['body'])['systems'] = ['bones'])),
          bad('systems'));
      expect(() => PfLesson.fromJson(_changed((j) => _m(_m(j['explore'])['body'])['sex'] = 'x')), bad('sex'));
      expect(
          () => PfLesson.fromJson(
              _changed((j) => _m((_m(j['explain'])['cards'] as List)[1])['highlight'] = ['radius-r', 'ulna-r'])),
          bad('highlight'));
      // حقول الجسم لا تُقبل مع نموذج القلب، والرسم يبقى إلزاميًا هناك
      expect(() => PfLesson.fromJson(_changed((j) => _m(j['explore'])['model'] = 'figure')), bad('needs model "body"'));
      expect(() => PfLesson.fromJson(_changed((j) => _m(j['explore'])['model'] = 'skeleton')), bad('model must be'));
    });

    test('a task with several correct answers accepts each of them and only them', () {
      final lesson = _parse(_bodyRefs.firstWhere((r) => r.id == _firstId));
      final s = lesson.explore.structures.firstWhere((s) => s.id == 'distal-to-humerus');
      expect(s.accept.length, greaterThan(50));
      for (final id in ['radius-l', 'radius-r', 'ulna-l', 'scaphoid-bone-r', 'distal-phalanx-of-fifth-finger-of-hand-l']) {
        expect(s.accepts(id), isTrue, reason: id);
      }
      for (final id in ['humerus-r', 'humerus-l', 'scapula-r', 'clavicle-l', 'femur-r']) {
        expect(s.accepts(id), isFalse, reason: id);
      }
      final side = lesson.explore.structures.firstWhere((s) => s.id == 'ipsilateral-to-right-humerus');
      expect(side.accept.every((id) => _index[id]!['side'] == 'right'), isTrue);
      expect(side.accepts('humerus-r'), isFalse);
      final mid = lesson.explore.structures.firstWhere((s) => s.id == 'on-median-plane');
      expect(mid.accept.every((id) => (_index[id]!['c'] as List)[0].abs() < 0.02), isTrue,
          reason: 'midline structures sit on x = 0 in the model');
    });

    test('"Follow the air" has a stage: airways alone for stops 1 to 4, close on the fork for 2 to 4, lobes at stop 5', () {
      final lesson = _parse(_bodyRefs.firstWhere((r) => r.id == _airId));
      final stage = lesson.explore.body!.stage!;
      expect(stage.look, 'heart');
      bool lobe(String id) => id.contains('-lobe-of-');
      final stops = lesson.explore.structures;
      expect(stops, hasLength(5));
      for (final s in stops) {
        expect(s.stage, isNotNull, reason: s.id);
        expect(s.accept.every(s.stage!.show.contains), isTrue, reason: '${s.id}: every accepted part is on show');
        for (final id in [...s.stage!.show, ...s.stage!.frame]) {
          expect(_index[id]!['sys'], 'respiratory', reason: id);
          expect(stage.colors, contains(id), reason: '$id has a colour');
        }
      }
      for (final s in stops.take(4)) {
        expect(s.stage!.show.any(lobe), isFalse, reason: '${s.id}: no lungs around the airways');
        expect(s.stage!.show, contains('trachea'));
      }
      expect(stops[0].stage!.frame, isEmpty, reason: 'stop 1 frames the whole tree');
      for (final s in stops.sublist(1, 4)) {
        expect(s.stage!.frame, contains('right-main-bronchus'), reason: s.id);
        expect(s.stage!.frame, contains('left-inferior-lobar-bronchus'), reason: s.id);
        expect(s.stage!.frame.contains('trachea') || s.stage!.frame.any((id) => id.contains('segmental')), isFalse,
            reason: '${s.id}: close up on the fork');
      }
      expect(stops[4].stage!.show.where(lobe), hasLength(5));
      expect(stops[4].stage!.frame.every(lobe), isTrue);
      // one colour per kind of part
      String kind(String id) => id == 'trachea'
          ? 'trachea'
          : lobe(id)
              ? 'lobe'
              : id.contains('segmental')
                  ? 'segmental'
                  : id.contains('lobar')
                      ? 'lobar'
                      : 'main';
      final byKind = <String, Set<String>>{};
      stage.colors.forEach((id, c) => byKind.putIfAbsent(kind(id), () => {}).add(c));
      expect(byKind.keys.toSet(), {'trachea', 'main', 'lobar', 'segmental', 'lobe'});
      expect(byKind.values.every((c) => c.length == 1), isTrue, reason: '$byKind');
      expect(byKind.values.map((c) => c.single).toSet(), hasLength(5), reason: 'no two kinds share a colour');
      // the message for a stop, and the default one
      expect(stage.payload(stops[1].stage)['frame'], stops[1].stage!.frame);
      expect(stage.payload()['show'], stage.view.show);
      expect(stage.payload(stops[0].stage).containsKey('frame'), isFalse);
      // hints no longer speak of lungs that are not on show
      final raw = File(_bodyRefs.firstWhere((r) => r.id == _airId).asset!).readAsStringSync();
      for (final old in ['gap between', 'hidden inside the lungs', 'small on the whole body']) {
        expect(raw.contains(old), isFalse, reason: old);
      }
    });

    test('lessons without a stage stay as they were', () {
      for (final ref in _bodyRefs.where((r) => r.id != _airId)) {
        final lesson = _parse(ref);
        expect(lesson.explore.body!.stage, isNull, reason: ref.id);
        expect(lesson.explore.structures.every((s) => s.stage == null), isTrue, reason: ref.id);
      }
    });

    test('schema: stage fields are checked', () {
      Matcher bad(String part) => throwsA(isA<FormatException>().having((e) => e.message, 'message', contains(part)));
      final ids = _index.keys.toSet();
      Map<String, dynamic> air(void Function(Map<String, dynamic> stage, List<dynamic> stops) change) {
        final j = _json(_bodyRefs.firstWhere((r) => r.id == _airId).asset!);
        final ex = _m(j['explore']);
        change(_m(_m(ex['body'])['stage']), ex['structures'] as List);
        return j;
      }

      expect(PfLesson.fromJson(air((st, stops) {}), bodyIds: ids).id, _airId);
      expect(() => PfLesson.fromJson(air((st, stops) => st['look'] = 'neon')), bad('look'));
      expect(() => PfLesson.fromJson(air((st, stops) => _m(st['groups'])['main'] = ['no-such-part']), bodyIds: ids),
          bad('not in body-index.json'));
      expect(() => PfLesson.fromJson(air((st, stops) => st['show'] = ['bones'])), bad('unknown group'));
      expect(() => PfLesson.fromJson(air((st, stops) => _m((st['colors'] as List)[0])['color'] = 'red')),
          bad('bad colour'));
      expect(
          () => PfLesson.fromJson(
              air((st, stops) => _m((st['colors'] as List)[1])['color'] = _m((st['colors'] as List)[0])['color'])),
          bad('two kinds'));
      expect(() => PfLesson.fromJson(air((st, stops) => (st['colors'] as List).removeLast())), bad('no colour'));
      expect(() => PfLesson.fromJson(air((st, stops) => _m(_m(stops[1])['stage'])['frame'] = ['lobes'])),
          bad('is not shown'));
      expect(() => PfLesson.fromJson(air((st, stops) => _m(stops[4])['stage'] = {
                'show': ['trachea']
              })),
          bad('no accepted structure is shown'));
      // a stop may not carry a stage in a lesson that has none
      expect(() => PfLesson.fromJson(_changed((j) => _m((_m(j['explore'])['structures'] as List)[0])['stage'] = {'show': ['x']})),
          bad('needs "explore.body.stage"'));
    });
  });

  group('player on the 3D body', () {
    for (final ref in _bodyRefs) {
      testWidgets('${ref.id}: start to finish, the viewer loads once', (tester) async {
        final lesson = _parse(ref);
        final body = _FakeBody();
        final store = MemoryPrepProgressStore();
        await _pump(tester, _screen(ref, body, store: store));
        await _walk(tester, lesson, body);
        expect(body.loads, 1, reason: 'one viewer for the whole lesson');
        final saved = (await store.load()).of(lesson.id);
        expect(saved.completed, isTrue);
        expect(saved.quizCorrect, 5);
      });

      for (final size in const [Size(375, 812), Size(744, 1133), Size(1133, 744)]) {
        testWidgets('${ref.id}: ${size.width.toInt()} wide, start to finish without overflow', (tester) async {
          final lesson = _parse(ref);
          final body = _FakeBody();
          await _pump(tester, _screen(ref, body), size: size);
          await _walk(tester, lesson, body, pick: (s) => s.accept.first);
          expect(body.loads, 1);
        });
      }
    }

    testWidgets('"Follow the air": every stop and card sends its own stage; a stop keeps its view while its fact shows',
        (tester) async {
      final ref = _bodyRefs.firstWhere((r) => r.id == _airId);
      final lesson = _parse(ref);
      final stage = lesson.explore.body!.stage!;
      final stops = lesson.explore.structures;
      final body = _FakeBody();
      await _pump(tester, _screen(ref, body));
      await _toExplore(tester);
      for (final s in stops) {
        expect(body.state!['stage'], stage.payload(s.stage), reason: 'task ${s.id}');
        await _tapModel(tester, body, s.accept.first);
        expect(_k('pf-found'), findsOneWidget);
        expect(body.state!['stage'], stage.payload(s.stage), reason: '${s.id}: the view stays while the fact shows');
        if (_k('pf-explore-next').evaluate().isNotEmpty) await _tap(tester, _k('pf-explore-next'));
      }
      // cards: the view of the stop that owns the lit part
      final seen = <String>[];
      while (_stepId(tester) != 'why') {
        await _tap(tester, _k('pf-next'));
        final now = _stepId(tester);
        final step = pfJourney(lesson).firstWhere((s) => s.id == now,
            orElse: () => fail('step "$now" is not one of ${pfJourney(lesson).map((s) => s.id).toList()}'));
        if (step.kind != PfStepKind.card) continue;
        final card = lesson.cards[step.index];
        if (card.highlight.isEmpty) {
          expect(body.visible, isFalse, reason: card.id);
          continue;
        }
        final owner = stops.where((s) => s.accepts(card.highlight.first)).firstOrNull;
        expect(body.state!['stage'], stage.payload(owner?.stage), reason: 'card ${card.id}');
        seen.add(owner?.id ?? 'default');
      }
      // the pleura is no stop: its card gets the default view (the whole tree with the lobes)
      expect(seen, containsAll(['trachea', 'right-main-bronchus', 'middle-lobe', 'default']));
      expect(body.loads, 1);
    });

    testWidgets('a lesson without a stage sends none', (tester) async {
      final ref = _bodyRefs.firstWhere((r) => r.id == _firstId);
      final body = _FakeBody();
      await _pump(tester, _screen(ref, body));
      await _toExplore(tester);
      expect(body.state!.containsKey('stage'), isFalse);
    });

    final first = _bodyRefs.firstWhere((r) => r.id == _firstId);

    testWidgets('wrong taps name what was tapped; "Show me" comes after two tries and shows one answer', (tester) async {
      final lesson = _parse(first);
      final task = lesson.explore.structures.first;
      final body = _FakeBody();
      await _pump(tester, _screen(first, body));
      await _toExplore(tester);
      expect(find.text('Task 1 of ${lesson.explore.structures.length}'), findsOneWidget);
      expect(find.text(task.label), findsOneWidget);
      expect(body.visible, isTrue);
      expect(body.state!['structureId'], isNull);
      expect(_k('pf-show-me'), findsNothing);

      await _tapModel(tester, body, 'humerus-r');
      expect(_k('pf-explore-wrong'), findsOneWidget);
      expect(_text(tester, 'pf-wrong-name'), 'Humerus (right)');
      expect(_k('pf-show-me'), findsNothing);
      expect(_k('pf-found'), findsNothing);
      await _tapModel(tester, body, 'scapula-l');
      expect(_text(tester, 'pf-wrong-name'), 'Scapula (left)');
      expect(_k('pf-show-me'), findsOneWidget);
      expect(_count(tester), '0/${lesson.explore.structures.length}');

      await _tap(tester, _k('pf-show-me'));
      expect(_k('pf-found'), findsOneWidget);
      expect(find.text('Here it is'), findsOneWidget);
      expect(body.state!['structureId'], task.show);
      expect(_k('pf-fact-${task.id}'), findsOneWidget);
      // بين مهمتين: ضغطة على النموذج لا تغيّر شيئًا
      await _tapModel(tester, body, 'femur-r');
      expect(_k('pf-found'), findsOneWidget);
      expect(_count(tester), '1/${lesson.explore.structures.length}');
    });

    testWidgets('either side counts: the left ulna and the right ulna are both right answers', (tester) async {
      final lesson = _parse(first);
      for (final answer in ['ulna-l', 'ulna-r']) {
        final body = _FakeBody();
        await _pump(tester, _screen(first, body));
        await _toExplore(tester);
        for (final s in lesson.explore.structures) {
          if (s.id == 'medial-forearm') break;
          await _tapModel(tester, body, s.accept.first);
          await _tap(tester, _k('pf-explore-next'));
        }
        await _tapModel(tester, body, 'radius-r'); // العظم الآخر في الساعد: خطأ
        expect(_k('pf-explore-wrong'), findsOneWidget);
        await _tapModel(tester, body, answer);
        expect(_k('pf-found'), findsOneWidget, reason: answer);
        expect(find.text('That is it'), findsOneWidget);
        expect(body.state!['structureId'], answer);
      }
    });

    testWidgets('turning the device keeps the task, the count and the loaded viewer', (tester) async {
      final lesson = _parse(first);
      final body = _FakeBody();
      await _pump(tester, _screen(first, body), size: const Size(375, 812));
      await _toExplore(tester);
      await _tapModel(tester, body, lesson.explore.structures[0].accept.first);
      await _tap(tester, _k('pf-explore-next'));
      await _tapModel(tester, body, 'humerus-l'); // محاولة خاطئة في المهمة الثانية
      expect(_count(tester), '1/${lesson.explore.structures.length}');

      tester.view.physicalSize = const Size(812, 375);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_stepId(tester), 'explore');
      expect(_count(tester), '1/${lesson.explore.structures.length}');
      expect(_text(tester, 'pf-task-hint'), lesson.explore.structures[1].hint);
      expect(_text(tester, 'pf-wrong-name'), 'Humerus (left)');
      expect(body.loads, 1, reason: 'rotation must not reload the viewer');

      tester.view.physicalSize = const Size(375, 812);
      await tester.pumpAndSettle();
      await _tapModel(tester, body, 'femur-l');
      expect(_k('pf-found'), findsOneWidget);
      expect(body.loads, 1);
    });

    testWidgets('viewer fails to load: tasks go on as text, and the viewer can be tried again', (tester) async {
      final lesson = _parse(first);
      final body = _FakeBody();
      await _pump(tester, _screen(first, body));
      await _toExplore(tester);
      body.fail!();
      await tester.pumpAndSettle();
      expect(_k('fake-body'), findsNothing);
      expect(_k('pf-fallback-figure'), findsNothing, reason: 'this lesson has no diagram');
      expect(_text(tester, 'pf-task-hint'), lesson.explore.structures.first.hint);
      expect(find.text(lesson.explore.fallbackNote), findsOneWidget);
      expect(find.text('Show the answer'), findsOneWidget);
      await _tap(tester, _k('pf-figure-found'));
      expect(_k('pf-found'), findsOneWidget);
      expect(find.text('Here it is'), findsOneWidget);
      await _tap(tester, _k('pf-explore-next'));
      expect(_count(tester), '1/${lesson.explore.structures.length}');

      await _tap(tester, _k('pf-heart-retry'));
      expect(_k('fake-body'), findsOneWidget);
      expect(body.loads, 2);
      expect(_count(tester), '1/${lesson.explore.structures.length}', reason: 'progress is kept');
    });

    testWidgets('no 3D on this device: the lesson still runs from start to finish', (tester) async {
      final lesson = _parse(first);
      final body = _FakeBody();
      await _pump(tester, _screen(first, body, available: false));
      for (final step in pfJourney(lesson)) {
        expect(_stepId(tester), step.id);
        if (step.kind == PfStepKind.explore) {
          for (var n = lesson.explore.structures.length; n > 0; n--) {
            await _tap(tester, _k('pf-figure-found'));
            if (_k('pf-explore-next').evaluate().isNotEmpty) await _tap(tester, _k('pf-explore-next'));
          }
        } else {
          await _complete(tester, lesson, step, body);
        }
        expect(_nextEnabled(tester), isTrue, reason: step.id);
        if (step.kind != PfStepKind.finish) await _tap(tester, _k('pf-next'));
      }
      expect(body.loads, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a card with a highlight shows the viewer with that structure; other cards hide it', (tester) async {
      final lesson = _parse(first);
      final body = _FakeBody();
      await _pump(tester, _screen(first, body));
      final steps = pfJourney(lesson);
      for (final step in steps) {
        if (step.kind == PfStepKind.why) break;
        if (step.kind == PfStepKind.card) {
          final card = lesson.cards[step.index];
          if (card.highlight.isEmpty) {
            expect(body.visible, isFalse, reason: 'card ${card.id}');
          } else {
            expect(body.visible, isTrue, reason: 'card ${card.id}');
            expect(body.state!['structureId'], card.highlight.single);
            // ضغطة على النموذج في بطاقة شرح لا تفعل شيئًا
            await _tapModel(tester, body, 'femur-r');
            expect(_k('pf-explore-wrong'), findsNothing);
          }
        }
        await _complete(tester, lesson, step, body);
        await _tap(tester, _k('pf-next'));
      }
      expect(lesson.cards.any((c) => c.highlight.isNotEmpty), isTrue);
      expect(body.loads, 1);
    });

    testWidgets('Arabic interface: labels in Arabic, lesson content stays English', (tester) async {
      appLanguage.value = 'ar';
      final lesson = _parse(first);
      final body = _FakeBody();
      await _pump(tester, _screen(first, body));
      await _toExplore(tester);
      expect(find.text('المهمة 1 من ${lesson.explore.structures.length}'), findsOneWidget);
      expect(find.text(lesson.explore.structures.first.label), findsOneWidget);
      await _tapModel(tester, body, 'humerus-r');
      await _tapModel(tester, body, 'humerus-l');
      expect(find.text('إظهار المكان'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('"Build the skeleton": the skeleton gains colour region by region', () {
    final ref = _bodyRefs.firstWhere((r) => r.id == _buildId);
    const names = ['braincase', 'mandible', 'lumbar-vertebra', 'thoracic-cage', 'pectoral-girdle', 'hip-bone'];

    test('regions: six, all skeleton ids, no bone in two, every accepted answer inside its own region', () {
      final lesson = _parse(ref);
      expect(lesson.explore.builds, isTrue);
      expect(lesson.explore.structures.map((s) => s.id), names);
      final seen = <String>{};
      for (final s in lesson.explore.structures) {
        expect(s.region, isNotEmpty, reason: s.id);
        expect(s.region.toSet(), containsAll(s.accept), reason: s.id);
        for (final id in s.region) {
          expect(_index[id]!['sys'], 'skeleton', reason: id);
          expect(_index[id]!['body'] ?? 'm', 'm', reason: id);
          expect(seen.add(id), isTrue, reason: '$id is in two regions');
        }
      }
      List<String> region(String id) => lesson.explore.structures.firstWhere((s) => s.id == id).region;
      expect(region('braincase'), containsAll(['frontal-bone', 'occipital-bone', 'parietal-bone-l', 'temporal-bone-r']));
      expect(region('mandible'), containsAll(['mandible', 'maxilla-l', 'zygomatic-bone-r', 'vomer']));
      expect(region('lumbar-vertebra'), hasLength(26));
      expect(region('lumbar-vertebra'), containsAll(['vertebra-l3', 'sacrum', 'coccyx']));
      expect(region('thoracic-cage'), contains('body-of-sternum'));
      expect(region('pectoral-girdle'), unorderedEquals(['clavicle-l', 'clavicle-r', 'scapula-l', 'scapula-r']));
      expect(region('hip-bone'), unorderedEquals(['hip-bone-l', 'hip-bone-r']));
      // the limbs are in no region: they get their colour at the end
      for (final limb in ['femur-r', 'humerus-l', 'tibia-r', 'radius-l']) {
        expect(seen.contains(limb), isFalse, reason: limb);
      }
    });

    test('what is built comes from the saved progress: pale at the start, region by region, normal at the end', () {
      final lesson = _parse(ref);
      final p = PrepLessonProgress();
      expect(pfBuildDone(lesson, p), isEmpty);
      final built = <String>[];
      for (final s in lesson.explore.structures) {
        p.checked.add(pfExploreKey(s.id));
        built.addAll(s.region);
        if (s != lesson.explore.structures.last) expect(pfBuildDone(lesson, p), built, reason: s.id);
      }
      expect(pfBuildDone(lesson, p), isNull, reason: 'all six done: the limbs get their colour too');
      // the other body lessons do not build
      for (final other in _bodyRefs.where((r) => r.id != _buildId)) {
        expect(_parse(other).explore.builds, isFalse, reason: other.id);
        expect(pfBuildDone(_parse(other), PrepLessonProgress()), isNull, reason: other.id);
      }
    });

    test('schema: "region" needs the body model and known ids', () {
      Matcher bad(String part) => throwsA(isA<FormatException>().having((e) => e.message, 'message', contains(part)));
      Map<String, dynamic> changed(void Function(Map<String, dynamic> j) change) {
        final j = _json(ref.asset!);
        change(j);
        return j;
      }

      List<dynamic> structures(Map<String, dynamic> j) => _m(j['explore'])['structures'] as List;
      expect(
          () => PfLesson.fromJson(changed((j) => _m(structures(j)[0])['region'] = ['no-such-bone']),
              bodyIds: _index.keys.toSet()),
          bad('not in body-index.json'));
      expect(
          () => PfLesson.fromJson(changed((j) => _m(j['explore'])
            ..['model'] = 'figure'
            ..remove('body'))),
          bad('"region" need model "body"'));
    });

    testWidgets('each right answer colours its region and it stays through a new task, a rotation and a reopened lesson',
        (tester) async {
      final lesson = _parse(ref);
      final tasks = lesson.explore.structures;
      final store = MemoryPrepProgressStore();
      var body = _FakeBody();
      await _pump(tester, _screen(ref, body, store: store), size: const Size(375, 812));
      await _toExplore(tester);
      expect(body.state!['doneIds'], isEmpty, reason: 'the skeleton starts all pale');

      // a wrong tap colours nothing
      await _tapModel(tester, body, 'femur-r');
      expect(body.state!['doneIds'], isEmpty);

      await _tapModel(tester, body, 'occipital-bone');
      expect(body.state!['doneIds'], tasks[0].region);
      expect(body.state!['structureId'], 'occipital-bone');
      await _tap(tester, _k('pf-explore-next')); // new task
      expect(body.state!['structureId'], isNull);
      expect(body.state!['doneIds'], tasks[0].region, reason: 'a new task keeps what is built');

      await _tapModel(tester, body, 'mandible');
      expect(body.state!['doneIds'], [...tasks[0].region, ...tasks[1].region]);

      tester.view.physicalSize = const Size(812, 375); // rotation
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(body.state!['doneIds'], [...tasks[0].region, ...tasks[1].region]);
      expect(body.loads, 1);
      tester.view.physicalSize = const Size(375, 812);
      await tester.pumpAndSettle();

      // the lesson is closed and opened again: same store, a new viewer
      body = _FakeBody();
      await _pump(tester, _screen(ref, body, store: store), size: const Size(375, 812));
      expect(_stepId(tester), 'explore');
      expect(_count(tester), '2/6');
      expect(body.state!['doneIds'], [...tasks[0].region, ...tasks[1].region], reason: 'kept after a reload');

      // the 3D model fails and is tried again: a new viewer gets the same list
      body.fail!();
      await tester.pumpAndSettle();
      await _tap(tester, _k('pf-heart-retry'));
      expect(body.loads, 2);
      expect(body.state!['doneIds'], [...tasks[0].region, ...tasks[1].region]);

      for (final s in tasks.skip(2)) {
        await _tapModel(tester, body, s.accept.first);
        if (s != tasks.last) {
          expect((body.state!['doneIds'] as List).toSet(), containsAll(s.region), reason: s.id);
          await _tap(tester, _k('pf-explore-next'));
        }
      }
      expect(body.state!.containsKey('doneIds'), isFalse, reason: 'all six done: normal colours, the limbs too');
      expect(_k('pf-explore-done'), findsOneWidget);

      // a card after it shows the whole skeleton in colour, with its bone selected
      await _tap(tester, _k('pf-next'));
      await _tap(tester, _k('pf-next'));
      expect(body.state!['structureId'], 'sacrum');
      expect(body.state!.containsKey('doneIds'), isFalse);
    });

    testWidgets('a lesson reopened half-way shows the regions built before', (tester) async {
      final lesson = _parse(ref);
      final store = MemoryPrepProgressStore();
      final all = await store.load();
      final p = all.of(lesson.id);
      for (final s in lesson.explore.structures.take(3)) {
        p.checked.add(pfExploreKey(s.id));
      }
      p.answers[pfPuzzleKey] = 1;
      p.lastStep = 'explore';
      await store.save(all);
      final body = _FakeBody();
      await _pump(tester, _screen(ref, body, store: store));
      expect(_stepId(tester), 'explore');
      expect((body.state!['doneIds'] as List).length,
          lesson.explore.structures.take(3).fold<int>(0, (n, s) => n + s.region.length));
    });
  });

  group('PfBodyView (messages to and from the viewer page)', () {
    late _FakeSurface surface;
    late List<(String?, String)> taps;
    late int failures;

    Widget view({
      String? highlight,
      bool visible = true,
      List<String> systems = const ['skeleton'],
      bool none = false,
      List<String>? done,
      Map<String, Object?>? stage,
    }) =>
        MaterialApp(
          home: PfBodyView(
            sex: 'm',
            systems: systems,
            highlight: highlight,
            done: done,
            stage: stage,
            visible: visible,
            onPartTapped: (id, name) => taps.add((id, name)),
            onLoadFailed: () => failures++,
            surfaceFactory: ({required onMessage, required onLoadError, required background}) =>
                none ? null : surface = _FakeSurface(onMessage, onLoadError),
          ),
        );

    setUp(() {
      taps = [];
      failures = 0;
    });

    testWidgets('loads the case layout once, then shows the systems and hides the info card', (tester) async {
      await tester.pumpWidget(view());
      expect(surface.loads, hasLength(1));
      expect(surface.loads.single['mode'], 'case');
      expect(surface.loads.single['lang'], 'en');
      expect(surface.loads.single['body'], 'm');
      expect(surface.loads.single.containsKey('case'), isFalse, reason: 'never a case key');
      expect(surface.sent, isEmpty, reason: 'nothing before viewer.ready');

      surface.page('viewer.ready', {'structures': 3997});
      await tester.pump();
      expect(surface.sent, ['systems.show {"ids":["skeleton"]}']);
      expect(surface.styles, [pfBodyLessonCss]);
      surface.page('viewer.ready');
      await tester.pump();
      expect(surface.sent, hasLength(1), reason: 'a second ready message changes nothing');

      await tester.pumpWidget(view(visible: false));
      await tester.pumpWidget(view());
      expect(surface.loads, hasLength(1), reason: 'hidden and shown again without a reload');
      expect(failures, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(PfBodyView.loadTimeout);
      expect(surface.disposed, isTrue);
    });

    testWidgets('highlight is sent once per change; its echo is not a tap; a real tap is', (tester) async {
      await tester.pumpWidget(view(highlight: 'radius-r'));
      expect(surface.sent, isEmpty);
      surface.page('viewer.ready');
      await tester.pump();
      expect(surface.sent.last, 'structure.highlight {"id":"radius-r"}');
      surface.page('anatomy.selected', {'id': 'radius-r', 'name': 'Radius', 'side': 'right', 'system': 'skeleton'});
      expect(taps, isEmpty, reason: 'the page answers a highlight with anatomy.selected');

      await tester.pumpWidget(view(highlight: 'radius-r'));
      expect(surface.sent.where((m) => m.startsWith('structure.highlight')), hasLength(1));

      surface.page('anatomy.selected', {'id': 'ulna-l', 'name': 'Ulna', 'side': 'left', 'system': 'skeleton'});
      expect(taps, [('ulna-l', 'Ulna (left)')]);
      // الصفحة ظلّلتها بنفسها: لا رسالة ثانية حين يطلب الدرس تظليل ما ضُغط
      await tester.pumpWidget(view(highlight: 'ulna-l'));
      expect(surface.sent.where((m) => m.startsWith('structure.highlight')), hasLength(1));

      surface.page('anatomy.selected', {'id': 'sacrum', 'name': 'Sacrum', 'side': ''});
      expect(taps.last, ('sacrum', 'Sacrum'));
      surface.page('anatomy.selected', {'name': 'no id'});
      expect(taps, hasLength(2));
      await tester.pumpWidget(view(highlight: 'femur-r'));
      expect(surface.sent.last, 'structure.highlight {"id":"femur-r"}');

      // مهمة جديدة: يزول التظليل فيعود الجسم كله. ضغطة خاطئة بعدها لا تعيد الكاميرا.
      await tester.pumpWidget(view());
      expect(surface.sent.last, 'view.reset {}');
      final before = surface.sent.length;
      surface.page('anatomy.selected', {'id': 'scapula-l', 'name': 'Scapula', 'side': 'left'});
      await tester.pumpWidget(view());
      expect(surface.sent, hasLength(before));
      await tester.pumpWidget(view(highlight: 'femur-r'));
      expect(surface.sent.last, 'structure.highlight {"id":"femur-r"}', reason: 'the same id again after a reset');
    });

    testWidgets('a build lesson: what is built is sent after loading, on each change, after a reset and after a page reload',
        (tester) async {
      List<String> done() => surface.sent.where((m) => m.startsWith('structures.done')).toList();
      await tester.pumpWidget(view(done: const []));
      expect(surface.sent, isEmpty);
      surface.page('viewer.ready');
      await tester.pump();
      expect(surface.sent, ['systems.show {"ids":["skeleton"]}', 'structures.done {"ids":[]}'],
          reason: 'the skeleton starts all pale');

      await tester.pumpWidget(view(done: const []));
      expect(done(), hasLength(1), reason: 'no change, no message');

      // right answer: the region gains colour and the tapped bone is selected
      await tester.pumpWidget(view(done: const ['frontal-bone', 'occipital-bone'], highlight: 'frontal-bone'));
      expect(done().last, 'structures.done {"ids":["frontal-bone","occipital-bone"]}');
      expect(surface.sent.last, 'structure.highlight {"id":"frontal-bone"}');

      // new task: the whole body again, and the colours are sent again after the reset
      await tester.pumpWidget(view(done: const ['frontal-bone', 'occipital-bone']));
      expect(surface.sent.sublist(surface.sent.length - 2),
          ['view.reset {}', 'structures.done {"ids":["frontal-bone","occipital-bone"]}']);

      // the page was reloaded under the widget: everything is sent again
      final before = surface.sent.length;
      surface.page('viewer.ready');
      await tester.pump();
      expect(surface.sent.sublist(before),
          ['systems.show {"ids":["skeleton"]}', 'structures.done {"ids":["frontal-bone","occipital-bone"]}']);
      expect(surface.styles, hasLength(2));

      // last task done while a bone is selected, then the selection goes: normal colours for everything
      await tester.pumpWidget(view(done: const ['frontal-bone', 'occipital-bone'], highlight: 'hip-bone-r'));
      await tester.pumpWidget(view());
      expect(surface.sent.sublist(surface.sent.length - 2), ['view.reset {}', 'structures.done {}']);
      await tester.pumpWidget(view(highlight: 'sacrum'));
      expect(done().last, 'structures.done {}', reason: 'nothing more once it is back to normal');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(PfBodyView.loadTimeout);
    });

    testWidgets('a stage is sent after loading, once per change, before the reset of a new task, and after a page reload',
        (tester) async {
      Map<String, Object?> st(List<String> frame) => {
            'look': 'heart',
            'colors': {'trachea': '#1266a4'},
            'show': ['trachea'],
            if (frame.isNotEmpty) 'frame': frame,
          };
      List<String> staged() => surface.sent.where((m) => m.startsWith('lesson.stage')).toList();
      const sys = ['respiratory'];
      await tester.pumpWidget(view(systems: sys, stage: st([])));
      expect(surface.sent, isEmpty, reason: 'nothing before viewer.ready');
      surface.page('viewer.ready');
      await tester.pump();
      expect(surface.sent, ['systems.show {"ids":["respiratory"]}', 'lesson.stage ${jsonEncode(st([]))}']);
      // the same stage again (a rebuild, a highlight): not sent twice
      await tester.pumpWidget(view(systems: sys, stage: st([]), highlight: 'trachea'));
      await tester.pump();
      expect(staged(), hasLength(1));
      expect(surface.sent.last, 'structure.highlight {"id":"trachea"}');
      // new task: the new stage first, then the reset, which returns to the staged frame in the page
      await tester.pumpWidget(view(systems: sys, stage: st(['trachea'])));
      await tester.pump();
      expect(surface.sent.sublist(surface.sent.length - 2), ['lesson.stage ${jsonEncode(st(['trachea']))}', 'view.reset {}']);
      // the page was reloaded under the widget
      final before = surface.sent.length;
      surface.page('viewer.ready');
      await tester.pump();
      expect(surface.sent.sublist(before),
          ['systems.show {"ids":["respiratory"]}', 'lesson.stage ${jsonEncode(st(['trachea']))}']);
      expect(surface.sent.where((m) => m.startsWith('structures.done')), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(PfBodyView.loadTimeout);
    });

    testWidgets('a lesson without a stage never sends lesson.stage', (tester) async {
      await tester.pumpWidget(view(highlight: 'radius-r'));
      surface.page('viewer.ready');
      await tester.pump();
      await tester.pumpWidget(view());
      await tester.pump();
      expect(surface.sent.where((m) => m.startsWith('lesson.stage')), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(PfBodyView.loadTimeout);
    });

    testWidgets('a lesson that does not build never sends structures.done', (tester) async {
      await tester.pumpWidget(view(highlight: 'radius-r'));
      surface.page('viewer.ready');
      await tester.pump();
      await tester.pumpWidget(view());
      await tester.pumpWidget(view(highlight: 'femur-r'));
      expect(surface.sent.where((m) => m.startsWith('structures.')), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(PfBodyView.loadTimeout);
    });

    testWidgets('a viewer error, a network error and a timeout each report one failure', (tester) async {
      await tester.pumpWidget(view());
      surface.page('viewer.error', {'message': 'x'});
      surface.page('viewer.error', {'message': 'x'});
      expect(failures, 1);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view());
      surface.onLoadError();
      expect(failures, 2);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view());
      await tester.pump(PfBodyView.loadTimeout + const Duration(seconds: 1));
      expect(failures, 3);
      surface.page('anatomy.selected', {'id': 'femur-r', 'name': 'Femur', 'side': 'right'});
      expect(taps, isEmpty, reason: 'nothing after a failure');
    });

    testWidgets('a platform without a viewer reports a failure instead of an empty box', (tester) async {
      await tester.pumpWidget(view(none: true));
      await tester.pump();
      expect(failures, 1);
    });
  });
}
