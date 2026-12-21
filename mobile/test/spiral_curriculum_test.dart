// المنهج الحلزوني: سلامة spiral.json (كل رابط يصل لوجهة موجودة فعلًا: درس، مدرّب، درس
// OSCE Prep، تخصّص له حالات)، ثم الشاشة: العرضان، ورقة «قريبًا»، علامة التقدّم، والعربية.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/abg_trainer/abg_models.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/abg_trainer/abg_scoring.dart';
import 'package:mobile/abg_trainer/abg_screens.dart';
import 'package:mobile/curriculum/spiral_destinations.dart';
import 'package:mobile/curriculum/spiral_models.dart';
import 'package:mobile/curriculum/spiral_screens.dart';
import 'package:mobile/ecg_trainer/ecg_models.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/ecg_trainer/ecg_scoring.dart';
import 'package:mobile/ecg_trainer/ecg_screens.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/learn_home_screen.dart';
import 'package:mobile/learn/lesson_detail_screen.dart';
import 'package:mobile/osce/osce_specialty.dart';
import 'package:mobile/osce_prep/prep_lesson_link.dart';
import 'package:mobile/osce_prep/prep_models.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/osce_prep/prep_repository.dart';
import 'package:mobile/profile/profile_api.dart';

/// يقرأ ملفات assets الحقيقية من القرص.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

Map<String, dynamic> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _raw() => _json(SpiralRepository.asset);
SpiralCurriculum _curriculum() => SpiralCurriculum.fromJson(_raw());
PrepCatalog _catalog() => PrepCatalog.fromJson(_json(PrepRepository.catalogAsset));

/// حالات OSCE في backend/seeds: (case_key, العنوان الكامل بالتشخيص، التخصّص بأحرف صغيرة).
List<(String key, String title, String specialty)> _seedCases() => [
      for (final f in Directory('../backend/seeds').listSync().whereType<File>())
        if (f.path.endsWith('.json'))
          () {
            final c = _json(f.path)['case'] as Map;
            return (c['case_key'] as String, c['title'] as String, (c['specialty'] as String).trim().toLowerCase());
          }(),
    ];

/// مفاتيح الدروس الثابتة كما يزرعها الخادم (migration 015).
final String _lessonKeySql = File('../backend/sql/015_ai_tutor_advanced.sql').readAsStringSync();

/// الخلايا المتاحة الآن. أي خلية تُفتح أو تُغلق تُعدَّل هنا عن قصد.
const Set<String> _availableCells = {
  'y2-cardiovascular',
  'y5-cardiovascular',
  'y6-cardiovascular',
  'y5-respiratory',
  'y6-respiratory',
  'y6-gastrointestinal',
  'y5-renal',
  'y6-neurology',
  'y6-endocrine',
};

ProfileApi _api([http.Client? client]) => ProfileApi(
      baseUrl: 'http://test.invalid',
      readToken: () async => 't',
      clearToken: () async {},
      client: client ?? MockClient((_) async => http.Response('{}', 200)),
    );

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  setUp(() => appLanguage.value = 'en');

  group('spiral.json', () {
    final c = _curriculum();
    final catalog = _catalog();

    test('Y1–Y6 × 7 systems, one cell each, Arabic + English everywhere', () {
      expect([for (final y in c.years) y.id], ['y1', 'y2', 'y3', 'y4', 'y5', 'y6']);
      expect([for (final y in c.years) y.short], ['Y1', 'Y2', 'Y3', 'Y4', 'Y5', 'Y6']);
      expect([for (final s in c.systems) s.id],
          ['cardiovascular', 'respiratory', 'gastrointestinal', 'renal', 'neurology', 'endocrine', 'haematology']);
      expect(c.cells, hasLength(42));
      expect(_raw()['needs_review'], isTrue);
      expect([for (final y in c.years) y.level.en].sublist(1), [
        'Anatomy & physiology',
        'Pathology & pharmacology',
        'Clinical medicine (junior)',
        'Data interpretation',
        'OSCE & clinical skills',
      ]);
      for (final t in [
        c.legend,
        for (final y in c.years) ...[y.label, y.level],
        for (final s in c.systems) s.title,
        for (final cell in c.cells) ...[cell.title, ?cell.plan],
      ]) {
        expect(t.ar, isNot(t.en), reason: 'Arabic text missing: ${t.en}');
        expect(t.ar, matches(RegExp('[\u0600-\u06FF]')), reason: t.en);
      }
    });

    test('status is honest: the available cells are exactly the ones with real content', () {
      expect({for (final cell in c.cells) if (cell.available) cell.id}, _availableCells);
      for (final cell in c.cells) {
        if (cell.available) {
          expect(cell.links, isNotEmpty, reason: cell.id);
          expect(cell.plan, isNull, reason: cell.id);
        } else {
          expect(cell.links, isEmpty, reason: cell.id);
          expect(cell.plan!.en.trim(), isNotEmpty, reason: cell.id);
          expect(cell.plan!.en, isNot(contains('\n')), reason: '${cell.id}: one line');
        }
      }
    });

    test('every link resolves to a known lesson, trainer, OSCE Prep lesson or OSCE specialty', () {
      final seedSpecialties = {for (final s in _seedCases()) s.$3};
      final api = _api();
      for (final cell in c.cells) {
        for (final link in cell.links) {
          final where = '${cell.id} ${link.kind.code}';
          final screen = spiralDestination(link, title: 'T', api: api);
          switch (link.kind) {
            case SpiralLinkKind.lesson:
              // the server seeds this key, and the app knows the lesson (1 = plain, 2–5 = interactive)
              expect(_lessonKeySql, contains("'${link.lessonKey}'"), reason: where);
              expect(['cv_heart_chambers', ...interactiveLessonNumbers.keys], contains(link.lessonKey),
                  reason: where);
              expect(screen, isA<SpiralLessonByKeyScreen>());
            case SpiralLinkKind.heartExplorer:
              expect(screen, isA<SpiralHeartExplorerScreen>());
            case SpiralLinkKind.ecgTrainer:
              expect(File(EcgRepository.exercisesAsset).existsSync(), isTrue);
              expect(screen, isA<EcgExerciseListScreen>());
            case SpiralLinkKind.abgTrainer:
              expect(File(AbgRepository.guideAsset).existsSync(), isTrue);
              expect(screen, isA<AbgHomeScreen>());
            case SpiralLinkKind.prepLesson:
              final ref = catalog.lessonById(link.lessonId!);
              expect(ref, isNotNull, reason: where);
              expect(ref!.available, isTrue, reason: '$where ${link.lessonId}');
              expect(File(ref.asset!).existsSync(), isTrue, reason: ref.asset);
              expect(spiralLinkTitle(link, catalog), ref.title.text);
              expect(screen, isA<PrepLessonByIdScreen>());
            case SpiralLinkKind.osceCases:
              for (final s in link.specialties) {
                expect(specialtyMeta(s).order, lessThan(99), reason: '$where: "$s" unknown to the OSCE library');
              }
              expect(link.specialties.any(seedSpecialties.contains), isTrue,
                  reason: '$where: no seeded case for ${link.specialties}');
              expect(screen, isA<SpiralOsceCasesScreen>());
          }
          if (link.kind != SpiralLinkKind.prepLesson) expect(link.title, isNotNull, reason: where);
        }
      }
    });

    test('existing content is all mapped: 5 lessons, both trainers, every OSCE Prep lesson once', () {
      final links = [for (final cell in c.cells) ...cell.links];
      expect([for (final l in c.cell(c.years[1], c.systems[0]).links) ?l.lessonKey], [
        'cv_heart_chambers',
        'cv_valves_great_vessels',
        'cv_blood_flow',
        'cv_cardiac_cycle',
        'cv_conduction_system',
      ]);
      expect(links.where((l) => l.kind == SpiralLinkKind.heartExplorer), hasLength(1));
      expect(links.where((l) => l.kind == SpiralLinkKind.ecgTrainer), hasLength(1));
      expect(links.where((l) => l.kind == SpiralLinkKind.abgTrainer), hasLength(2)); // respiratory + renal
      final prep = [for (final l in links) ?l.lessonId]..sort();
      final all = [for (final l in catalog.allLessons) if (l.available) l.id]..sort();
      expect(prep, all);
      // each OSCE Prep lesson sits in Year 6 of its own system
      for (final cell in c.cells) {
        for (final l in cell.links.where((l) => l.kind == SpiralLinkKind.prepLesson)) {
          expect(cell.year.id, 'y6', reason: l.lessonId);
          final prefix = switch (cell.system.id) {
            'cardiovascular' => 'im.cvs.',
            'gastrointestinal' => 'im.gi.',
            'respiratory' => l.lessonId == 'im.minor.osa' ? 'im.minor.' : 'im.resp.',
            _ => 'im.minor.',
          };
          expect(l.lessonId, startsWith(prefix), reason: cell.id);
        }
      }
    });

    test('no diagnosis leaks: OSCE cases are linked by specialty only', () {
      final text = File(SpiralRepository.asset).readAsStringSync();
      expect(text, isNot(contains('case_key')));
      for (final (key, title, _) in _seedCases()) {
        expect(text, isNot(contains(key)), reason: key);
        expect(text, isNot(contains(title)), reason: title);
      }
    });

    test('bad files are rejected', () {
      Map<String, dynamic> edit(void Function(List<dynamic> cells) f) {
        final j = _raw();
        f(j['cells'] as List);
        return j;
      }

      Map<String, dynamic> cell(List<dynamic> cells, String year, String system) =>
          cells.firstWhere((x) => x['year'] == year && x['system'] == system) as Map<String, dynamic>;

      expect(() => SpiralCurriculum.fromJson(edit((cs) => cs.removeLast())), throwsFormatException);
      expect(() => SpiralCurriculum.fromJson(edit((cs) => cs.add(cs.first))), throwsFormatException);
      expect(() => SpiralCurriculum.fromJson(edit((cs) => cell(cs, 'y5', 'cardiovascular')['links'] = [])),
          throwsFormatException);
      expect(() => SpiralCurriculum.fromJson(edit((cs) => cell(cs, 'y1', 'renal').remove('plan'))),
          throwsFormatException);
      expect(() => SpiralCurriculum.fromJson(edit((cs) => cell(cs, 'y1', 'renal')['status'] = 'done')),
          throwsFormatException);
      expect(
          () => SpiralCurriculum.fromJson(edit((cs) => cell(cs, 'y1', 'renal')['links'] = [
                {'kind': 'ecg_trainer', 'title': {'ar': 'ا', 'en': 'a'}}
              ])),
          throwsFormatException);
      for (final bad in [
        {'kind': 'web_page', 'title': {'ar': 'ا', 'en': 'a'}},
        {'kind': 'ecg_trainer'},
        {'kind': 'lesson', 'lesson_key': 'Bad Key', 'title': {'ar': 'ا', 'en': 'a'}},
        {'kind': 'osce_prep_lesson', 'lesson_id': '../x'},
        {'kind': 'osce_cases', 'specialties': [], 'title': {'ar': 'ا', 'en': 'a'}},
      ]) {
        expect(() => SpiralCurriculum.fromJson(edit((cs) => cell(cs, 'y5', 'cardiovascular')['links'] = [bad])),
            throwsFormatException,
            reason: '$bad');
      }
    });

    test('the asset folder is declared in pubspec.yaml', () {
      expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/curriculum/'));
    });
  });

  group('local progress', () {
    test('✓ only where a local store has progress', () async {
      final c = _curriculum();
      SpiralCell cell(String id) => c.cells.firstWhere((x) => x.id == id);
      final none = await SpiralLocalProgress.load(
          ecgStore: MemoryEcgProgressStore(), abgStore: MemoryAbgProgressStore(), prepStore: MemoryPrepProgressStore());
      expect(c.cells.where(none.hasCell), isEmpty);

      final abg = AbgProgress()..levels[AbgLevel.simple]!.cases = 1;
      final prep = PrepProgress()
        ..of('im.gi.examination').furthest = 2
        ..of('im.cvs.chest-pain'); // opened record, never started
      final some = await SpiralLocalProgress.load(
        ecgStore: MemoryEcgProgressStore({
          'x': EcgAttempt(
              exerciseId: 'x', hrAnswer: 60, rhythmAnswer: EcgRhythm.values.first, hrCorrect: true, rhythmCorrect: true),
        }),
        abgStore: MemoryAbgProgressStore(abg),
        prepStore: MemoryPrepProgressStore(prep),
      );
      expect({for (final x in c.cells) if (some.hasCell(x)) x.id},
          {'y5-cardiovascular', 'y5-respiratory', 'y5-renal', 'y6-gastrointestinal'});
      expect(some.hasCell(cell('y6-cardiovascular')), isFalse);
      expect(some.hasCell(cell('y2-cardiovascular')), isFalse); // server lessons are not read here
    });
  });

  group('screen', () {
    final opened = <SpiralLink>[];

    Future<void> pump(WidgetTester tester,
        {EcgProgressStore? ecg, AbgProgressStore? abg, PrepProgressStore? prep}) async {
      opened.clear();
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: SpiralCurriculumScreen(
          repository: SpiralRepository(bundle: _DiskBundle()),
          prepRepository: PrepRepository(bundle: _DiskBundle()),
          ecgStore: ecg ?? MemoryEcgProgressStore(),
          abgStore: abg ?? MemoryAbgProgressStore(),
          prepStore: prep ?? MemoryPrepProgressStore(),
          openLink: (_, link, _) async => opened.add(link),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.tap(_k(key));
      await tester.pumpAndSettle();
    }

    testWidgets('by system: one system across Y1–Y6; available cells open their destination', (tester) async {
      await pump(tester);
      expect(find.text('Spiral curriculum'), findsOneWidget);
      expect(
          find.descendant(
              of: _k('spiral-legend'),
              matching: find.text('Spiral curriculum: the same system is revisited each year at greater depth.')),
          findsOneWidget);
      // starts on the first system, six year cells
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Cardiovascular');
      for (final y in ['y1', 'y2', 'y3', 'y4', 'y5', 'y6']) {
        expect(_k('spiral-cell-$y-cardiovascular'), findsOneWidget);
      }
      expect(_k('spiral-cell-y2-respiratory'), findsNothing);
      expect(find.text('Year 2 · Anatomy & physiology'), findsOneWidget);
      expect(_k('spiral-soon-y1-cardiovascular'), findsOneWidget);
      expect(_k('spiral-soon-y5-cardiovascular'), findsNothing);
      expect(find.byIcon(Icons.check_circle), findsNothing);

      // one destination: opens it directly
      await tap(tester, 'spiral-cell-y5-cardiovascular');
      expect(opened.single.kind, SpiralLinkKind.ecgTrainer);

      // several destinations: a list, each opens its own
      await tap(tester, 'spiral-cell-y2-cardiovascular');
      expect(find.text('The heart: anatomy & physiology'), findsOneWidget);
      expect(find.text('Heart Chambers'), findsOneWidget);
      expect(find.text('3D heart explorer'), findsOneWidget);
      expect(_k('spiral-link-5'), findsOneWidget);
      expect(_k('spiral-link-6'), findsNothing);
      await tap(tester, 'spiral-link-3');
      expect(opened.last.lessonKey, 'cv_cardiac_cycle');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      // another system
      await tap(tester, 'spiral-pick-renal');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Renal');
      await tap(tester, 'spiral-cell-y5-renal');
      expect(opened.last.kind, SpiralLinkKind.abgTrainer);

      // OSCE Prep titles come from the catalog; stations show the specialty, never a diagnosis
      await tap(tester, 'spiral-pick-gastrointestinal');
      await tap(tester, 'spiral-cell-y6-gastrointestinal');
      expect(find.text('Full abdominal examination'), findsOneWidget);
      expect(find.text('OSCE stations: gastrointestinal'), findsOneWidget);
      await tap(tester, 'spiral-link-3');
      expect(opened.last.specialties, ['gastroenterology']);
    });

    testWidgets('by year: one year across the seven systems', (tester) async {
      await pump(tester);
      await tap(tester, 'spiral-mode-year');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Year 1');
      expect(find.text('Foundations of medical science'), findsOneWidget);
      expect(find.byType(SpiralSoonBadge), findsNWidgets(7)); // Year 1: nothing yet

      await tap(tester, 'spiral-pick-y6');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Year 6');
      expect(find.text('OSCE & clinical skills'), findsOneWidget);
      for (final s in _curriculum().systems) {
        expect(_k('spiral-cell-y6-${s.id}'), findsOneWidget);
      }
      expect(_k('spiral-cell-y5-cardiovascular'), findsNothing);
      expect(find.byType(SpiralSoonBadge), findsNWidgets(2)); // renal + haematology
      expect(_k('spiral-soon-y6-renal'), findsOneWidget);
      expect(_k('spiral-soon-y6-haematology'), findsOneWidget);

      await tap(tester, 'spiral-cell-y6-neurology');
      expect(find.text('Lower limb neurological examination (UMNL)'), findsOneWidget);

      // back, then to the system view: the choice is kept
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tap(tester, 'spiral-mode-system');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Cardiovascular');
    });

    testWidgets('coming soon: badge on the cell, sheet with the plan, nothing opens', (tester) async {
      await pump(tester);
      await tap(tester, 'spiral-pick-haematology');
      expect(find.byType(SpiralSoonBadge), findsNWidgets(6));
      await tap(tester, 'spiral-cell-y3-haematology');
      expect(_k('spiral-soon-sheet'), findsOneWidget);
      expect(find.descendant(of: _k('spiral-soon-sheet'), matching: find.text('Coming soon')), findsOneWidget);
      expect(find.text('Planned content'), findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-soon-plan')).data,
          'Pathology of common blood disorders and the related pharmacology.');
      expect(find.textContaining('not available yet'), findsOneWidget);
      expect(opened, isEmpty);
      await tap(tester, 'spiral-soon-close');
      expect(_k('spiral-soon-sheet'), findsNothing);
      expect(opened, isEmpty);
    });

    testWidgets('✓ on cells with local progress, refreshed after coming back', (tester) async {
      final prep = MemoryPrepProgressStore();
      await pump(tester, prep: prep);
      await tap(tester, 'spiral-mode-year');
      await tap(tester, 'spiral-pick-y6');
      expect(_k('spiral-done-y6-respiratory'), findsNothing);

      // progress saved while the destination was open
      await prep.save(PrepProgress()..of('im.resp.acute-asthma').completed = true);
      await tap(tester, 'spiral-cell-y6-respiratory');
      expect(find.textContaining('started'), findsOneWidget);
      await tap(tester, 'spiral-link-0');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(_k('spiral-done-y6-respiratory'), findsOneWidget);
      expect(_k('spiral-done-y6-cardiovascular'), findsNothing);
    });

    testWidgets('Arabic: RTL, Arabic labels, lesson titles stay English', (tester) async {
      appLanguage.value = 'ar';
      await pump(tester);
      expect(find.text('المنهج الحلزوني'), findsOneWidget);
      expect(find.text('حسب السنة'), findsOneWidget);
      expect(find.text('حسب النظام'), findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'القلب والأوعية');
      expect(Directionality.of(tester.element(_k('spiral-legend'))), TextDirection.rtl);
      expect(find.descendant(of: _k('spiral-soon-y1-cardiovascular'), matching: find.text('قريبًا')), findsOneWidget);

      await tap(tester, 'spiral-cell-y3-cardiovascular');
      expect(find.text('المحتوى المخطَّط'), findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-soon-plan')).data, 'أمراض القلب الشائعة وأدوية القلب والأوعية.');
      await tap(tester, 'spiral-soon-close');

      await tap(tester, 'spiral-cell-y6-cardiovascular');
      expect(find.text('Chest pain assessment'), findsOneWidget); // medical lesson content stays English
      expect(find.text('محطات OSCE: القلب'), findsOneWidget);
    });
  });

  group('Learn home', () {
    testWidgets('the Spiral curriculum card sits with the other entries', (tester) async {
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _api(MockClient((_) async => http.Response('{"subjects": []}', 200)));
      await tester.pumpWidget(MaterialApp(home: LearnHomeScreen(api: api, onSignedOut: () {})));
      await tester.pumpAndSettle();
      expect(_k('osce-prep-entry'), findsOneWidget);
      expect(_k('interpretation-entry'), findsOneWidget);
      expect(_k('spiral-entry'), findsOneWidget);
      expect(find.descendant(of: _k('spiral-entry'), matching: find.text('Spiral curriculum')), findsOneWidget);
      expect(tester.getTopLeft(_k('spiral-entry')).dy, greaterThan(tester.getTopLeft(_k('interpretation-entry')).dy));
    });
  });
}
