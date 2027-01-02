// التكيّف مع عرض النافذة (آيباد عموديًا وأفقيًا، split view، هاتف): فئات Material، الشبكة،
// الشاشات الأساسية بلا overflow بالعربية والإنجليزية وبخط كبير، أزرار 44 على الأقل،
// والدوران يُبقي الشاشة والإجابات والتقدّم والنموذج المحمَّل. لا شبكة.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/abg_trainer/abg_screens.dart';
import 'package:mobile/city/city_screen.dart';
import 'package:mobile/curriculum/spiral_destinations.dart';
import 'package:mobile/ecg_trainer/ecg_exercise_screen.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/ecg_trainer/ecg_screens.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/heart_bridge.dart' show HeartPartTapped;
import 'package:mobile/learn/learn_cards.dart';
import 'package:mobile/curriculum/learn_nav.dart';
import 'package:mobile/learn/learn_home_screen.dart';
import 'package:mobile/learn/learn_year_store.dart';
import 'package:mobile/learn/lesson_ending.dart';
import 'package:mobile/learn/subject_outline_screen.dart';
import 'package:mobile/main.dart' show LoginScreen;
import 'package:mobile/osce/osce_library_screen.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/lab/lab_models.dart';
import 'package:mobile/lab/lab_screen.dart';
import 'package:mobile/patient_first/pf_lesson_screen.dart';
import 'package:mobile/patient_first/pf_models.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/profile/profile_screen.dart';
import 'package:mobile/study/study_screens.dart';
import 'package:mobile/study/study_store.dart';
import 'package:mobile/ui/adaptive.dart';

/// ملفات التطبيق من القرص، وما يولّده البناء (AssetManifest) من حزمة الاختبار.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => File(key).existsSync()
      ? ByteData.sublistView(File(key).readAsBytesSync())
      : await rootBundle.load(key);

  @override
  Future<String> loadString(String key, {bool cache = true}) async => File(key).readAsStringSync();
}

/// العرض 375 هاتف، 600 نصف آيباد (split view)، ثم iPad mini وiPad Pro 13 بالاتجاهين.
const sizes = [
  Size(375, 812),
  Size(600, 1024),
  Size(744, 1133),
  Size(1133, 744),
  Size(1032, 1376),
  Size(1376, 1032),
];

const _phone = Size(375, 812);
const _portrait = Size(1032, 1376);
const _landscape = Size(1376, 1032);

Finder _k(String key) => find.byKey(ValueKey(key));

/// خادم وهمي: مواد، فهرس مادة، حالات OSCE، والملف الشخصي.
ProfileApi _api({String studyYear = 'year_3'}) => ProfileApi(
      baseUrl: 'http://test.invalid',
      readToken: () async => 't',
      clearToken: () async {},
      client: MockClient((req) async {
        final path = req.url.path;
        final Object body;
        if (path.endsWith('/learning/subjects')) {
          body = {
            'subjects': [
              for (var i = 1; i <= 4; i++)
                {
                  'id': i,
                  'title': 'Cardiovascular system $i',
                  'description': 'Structure and function of the heart and the great vessels.',
                  'topics_count': 3,
                  'lessons_count': 12,
                  'available_lessons_count': 5,
                }
            ]
          };
        } else if (path.contains('/outline')) {
          body = {
            'id': 1,
            'title': 'Cardiovascular system',
            'description': 'Structure and function of the heart and the great vessels.',
            'topics': [
              for (var t = 1; t <= 3; t++)
                {
                  'id': t,
                  'title': 'Heart anatomy $t',
                  'description': 'Chambers, valves and vessels.',
                  'display_order': t,
                  'lessons_count': 3,
                  'available_lessons_count': 2,
                  'completed_lessons': 1,
                  'progress_percentage': 33.3,
                  'lessons': [
                    for (var l = 1; l <= 3; l++)
                      {
                        'id': t * 10 + l,
                        'title': 'Heart chambers part $l',
                        'description': null,
                        'display_order': l,
                        'status': l == 1 ? 'completed' : 'not_started',
                        'is_available': l < 3,
                      }
                  ],
                }
            ],
          };
        } else if (path.endsWith('/osce/cases')) {
          body = {
            'cases': [
              for (final (i, s) in ['Cardiology', 'Respiratory', 'General Surgery', 'Neurology'].indexed)
                {
                  'id': i + 1,
                  'title': 'Breathlessness for two days',
                  'specialty': s,
                  'difficulty': 'medium',
                  'chief_complaint': 'I cannot catch my breath',
                }
            ]
          };
        } else if (path.endsWith('/me/journey')) {
          body = {
            'total_study_seconds': 5400,
            'hours': 1.5,
            'current_city': {'id': 'nablus', 'name_ar': 'نابلس', 'name_en': 'Nablus'},
            'open_cities': ['nablus'],
            'next_city': {'id': 'jenin', 'name_ar': 'جنين', 'name_en': 'Jenin', 'seconds_left': 138600},
            'next_item': {'id': 'bench', 'name_ar': 'مقعد', 'name_en': 'Bench', 'seconds_left': 1800},
            'cities': {'nablus': []},
          };
        } else if (path.endsWith('/profile-overview')) {
          body = {
            'profile': {
              'full_name': 'Test Student',
              'study_year': 'year_3',
              'preferred_language': appLanguage.value,
            },
            'stats': {'current_streak_days': 2, 'total_study_seconds': 5400, 'overall_progress_percentage': 40},
            'continue_learning': null,
            'weekly_activity': [
              for (var i = 14; i <= 20; i++) {'date': '2026-12-$i', 'study_seconds': i * 60, 'studied': true}
            ],
            'saved_lessons_count': 3,
          };
        } else {
          body = {
            'id': 1,
            'full_name': 'Test Student',
            'email': 'student@test.local',
            'university': 'U',
            'study_year': studyYear,
            'preferred_language': appLanguage.value,
          };
        }
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
      }),
    );

StudyServices _study() => StudyServices(
      bundle: _DiskBundle(),
      store: MemoryStudyStore(),
      prepStore: MemoryPrepProgressStore(),
      ecgStore: MemoryEcgProgressStore(),
      abgStore: MemoryAbgProgressStore(),
      clock: () => DateTime(2026, 12, 28, 10),
      fetchWeak: (_) async => [
        for (final (key, label) in [
          ('h_onset', 'Asks about the onset of the pain'),
          ('h_radiation', 'Asks about radiation'),
        ])
          {
            'source': 'osce_rubric',
            'session_id': 11,
            'case_key': 'abu_ahmad_stemi',
            'prep_lesson_id': 'im.cvs.chest-pain',
            'specialty': 'Cardiology',
            'section': 'history',
            'key': key,
            'label': label,
            'critical': key == 'h_radiation',
            'flagged': false,
            'occurred_at': '2026-12-27T09:00:00Z',
          },
      ],
      recordActivity: (_, _) {},
    );

/// قلب وهمي يعدّ مرات التحميل: الدوران يجب ألا يعيد التحميل.
class _FakeHeart extends StatefulWidget {
  const _FakeHeart(this.onLoad);
  final VoidCallback onLoad;

  @override
  State<_FakeHeart> createState() => _FakeHeartState();
}

class _FakeHeartState extends State<_FakeHeart> {
  @override
  void initState() {
    super.initState();
    widget.onLoad();
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(key: ValueKey('fake-heart'), color: Color(0xFF000000), child: SizedBox.expand());
}

class _Heart {
  int loads = 0;
  late HeartPartTapped tap;

  Widget build({
    required Map<String, Object?> simulationState,
    required HeartPartTapped onPartTapped,
    required VoidCallback onLoadFailed,
    required bool visible,
  }) {
    tap = onPartTapped;
    return _FakeHeart(() => loads++);
  }
}

const _lessonId = 'bs.cvs.coronary-circulation';

PatientFirstLessonScreen _lesson([_Heart? heart]) {
  final catalog = PfCatalog.fromJson(
      jsonDecode(File(PfRepository.catalogAsset).readAsStringSync()) as Map<String, dynamic>);
  return PatientFirstLessonScreen(
    lessonRef: catalog.byId(_lessonId)!,
    repository: PfRepository(bundle: _DiskBundle()),
    progressStore: MemoryPrepProgressStore(),
    heartBuilder: heart?.build,
    heartAvailable: heart != null,
  );
}

final Map<String, Widget Function()> screens = {
  'Learn home': () => LearnHomeScreen(api: _api(), onSignedOut: () {}),
  // سنة فيها دروس: بطاقة «المتابعة» وبطاقات المواد بأنواعها وحالتها.
  'Learn home, Year 2': () => LearnHomeScreen(
        api: _api(studyYear: 'year_2'),
        onSignedOut: () {},
        yearStore: MemoryLearnYearStore('year_2'),
        nav: LearnNav(
          bundle: _DiskBundle(),
          prepStore: MemoryPrepProgressStore(),
          ecgStore: MemoryEcgProgressStore(),
          abgStore: MemoryAbgProgressStore(),
        ),
      ),
  // الخاتمة المشتركة بعد الدرس: ثلاث نقاط طويلة، بطاقات المراجعة، الخطوة التالية.
  'lesson ending': () => Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ReadingWidth(
              child: LessonEnding(
                lessonId: 'im.cvs.chest-pain',
                title: 'Chest pain assessment',
                keyPoints: const [
                  'A long first point that has to wrap on a phone without cutting a word or leaving the card.',
                  'A second point, also long enough to need two lines on the narrowest screen in the list.',
                  'A third point.',
                ],
                store: MemoryPrepProgressStore(),
                bundle: _DiskBundle(),
              ),
            ),
          ),
        ),
      ),
  'subject outline': () =>
      SubjectOutlineScreen(api: _api(), subjectId: 1, subjectTitle: 'Cardiovascular system', onSignedOut: () {}),
  'lesson player': () => _lesson(_Heart()),
  'study plan': () => StudyPlanScreen(services: _study()),
  'interpretation hub': () => const InterpretationHubScreen(),
  'ECG list': () =>
      EcgExerciseListScreen(repository: EcgRepository(bundle: _DiskBundle()), store: MemoryEcgProgressStore()),
  'ABG home': () =>
      AbgHomeScreen(repository: AbgRepository(bundle: _DiskBundle()), store: MemoryAbgProgressStore()),
  'Learn cards': () => LearnCardsScreen(
        title: 'Reading an ECG',
        finishLabel: 'Start level 1',
        onFinish: () {},
        pages: const [
          LearnCardPage(id: 'a', title: 'The grid', lines: ['One small square is 40 ms.', 'One large square is 200 ms.']),
          LearnCardPage(id: 'b', title: 'The rate', lines: ['Count the squares between two R waves.']),
        ],
      ),
  'OSCE library': () => OsceLibraryScreen(api: _api()),
  'profile': () => ProfileScreen(api: _api(), onSignedOut: () {}),
  'interactive lab': () => LabLessonScreen(
        lessonId: 'bs.cvs.ecg-basics-lab',
        repository: LabRepository(bundle: _DiskBundle()),
        progressStore: MemoryPrepProgressStore(),
      ),
  'my city': () => CityScreen(api: _api(), onSignedOut: () {}),
  'login': () => const LoginScreen(),
  '3D heart': () => const SpiralHeartExplorerScreen(title: '3D heart explorer'),
};

void _resize(WidgetTester tester, Size size) => tester.view.physicalSize = size;

Future<void> _pump(WidgetTester tester, Widget home, Size size, {double textScale = 1}) async {
  tester.view.devicePixelRatio = 1;
  _resize(tester, size);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(DefaultAssetBundle(
    bundle: _DiskBundle(),
    child: MaterialApp(
      key: UniqueKey(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  ));
  await tester.pumpAndSettle();
}

/// يمرّ على القائمة الرئيسية حتى نهايتها: overflow في بطاقة أسفل الشاشة يُكتشف أيضًا.
Future<void> _scrollThrough(WidgetTester tester) async {
  final scrollables = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
  if (scrollables.evaluate().isEmpty) return;
  for (var i = 0; i < 12; i++) {
    final position = tester.state<ScrollableState>(scrollables.first).position;
    if (position.pixels >= position.maxScrollExtent) return;
    position.jumpTo((position.pixels + position.viewportDimension * .8).clamp(0, position.maxScrollExtent));
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_k(key));
  await tester.pumpAndSettle();
  await tester.tap(_k(key));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => appLanguage.value = 'en');
  tearDown(() => appLanguage.value = 'en');

  group('helper', () {
    test('Material window classes by width', () {
      expect([for (final w in [320.0, 599.9, 600.0, 839.9, 840.0, 1376.0]) WindowSize.forWidth(w)], [
        WindowSize.compact,
        WindowSize.compact,
        WindowSize.medium,
        WindowSize.medium,
        WindowSize.expanded,
        WindowSize.expanded,
      ]);
    });

    test('columns: one on a phone, more with width, fewer with large text or few cards', () {
      int at(double window, {int count = 9, double scale = 1}) =>
          gridColumns(window - 2 * pageMargin, count: count, textScale: scale);
      expect([for (final w in [375.0, 599.0, 600.0, 744.0, 1032.0, 1376.0]) at(w)], [1, 1, 2, 2, 3, 3]);
      expect(at(1032, count: 2), 2);
      expect(at(1032, count: 1), 1);
      expect(at(600, scale: 1.5), 1);
      expect(at(1032, scale: 1.5), 2);
      expect(at(375, scale: .5), 1);
    });

    Widget grid(TextDirection direction, {List<Widget>? children}) => Directionality(
          textDirection: direction,
          child: Align(
            alignment: Alignment.topCenter,
            child: AdaptiveGrid(
              children: children ??
                  [
                    for (var i = 0; i < 3; i++) SizedBox(key: ValueKey('c$i'), height: 40 + 30.0 * i),
                  ],
            ),
          ),
        );

    testWidgets('grid: equal heights in a row, reading order in both directions', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      _resize(tester, const Size(700, 800)); // عمودان
      await tester.pumpWidget(grid(TextDirection.ltr));
      Rect r(int i) => tester.getRect(_k('c$i'));
      expect(r(0).height, r(1).height);
      expect(r(0).left, lessThan(r(1).left));
      expect(r(2).top, r(0).bottom + 12);
      expect(r(2).left, r(0).left);

      await tester.pumpWidget(grid(TextDirection.rtl));
      expect(r(0).left, greaterThan(r(1).left));
      expect(r(0).right, 700);
      expect(r(2).right, 700);
    });

    testWidgets('grid: a card keeps its state when the number of columns changes', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var loads = 0;
      final children = [
        for (var i = 0; i < 3; i++) SizedBox(height: 50, child: _FakeHeart(() => loads++)),
      ];
      for (final width in [375.0, 700.0, 1100.0, 375.0]) {
        _resize(tester, Size(width, 800));
        await tester.pumpWidget(grid(TextDirection.ltr, children: children));
      }
      expect(loads, 3);
    });
  });

  group('no overflow, English and Arabic', () {
    for (final entry in screens.entries) {
      testWidgets(entry.key, (tester) async {
        for (final lang in ['en', 'ar']) {
          appLanguage.value = lang;
          for (final size in sizes) {
            await _pump(tester, entry.value(), size);
            await _scrollThrough(tester);
            expect(tester.takeException(), isNull, reason: '${entry.key} $lang $size');
          }
        }
      });
    }
  });

  group('large text (1.5×)', () {
    for (final entry in screens.entries) {
      testWidgets(entry.key, (tester) async {
        for (final size in [_phone, const Size(744, 1133), _portrait, _landscape]) {
          await _pump(tester, entry.value(), size, textScale: 1.5);
          await _scrollThrough(tester);
          expect(tester.takeException(), isNull, reason: '${entry.key} $size');
        }
      });
    }
  });

  group('touch targets of at least 44', () {
    for (final entry in screens.entries) {
      testWidgets(entry.key, (tester) async {
        final semantics = tester.ensureSemantics();
        for (final size in [_phone, _portrait]) {
          await _pump(tester, entry.value(), size);
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline), reason: '${entry.key} $size');
        }
        semantics.dispose();
      });
    }
  });

  group('the width is used', () {
    testWidgets('Learn home: a column on a phone, a grid on iPad', (tester) async {
      Set<double> lefts() => {
            for (final key in ['practise-ecg', 'practise-abg', 'osce-prep-entry', 'study-plan-entry', 'spiral-entry'])
              tester.getRect(_k(key)).left,
          };
      // شاشة طويلة: القائمة تبني ما يظهر فقط، والبطاقات المقيسة في آخر الصفحة.
      await _pump(tester, screens['Learn home']!(), Size(_phone.width, 3000));
      expect(lefts(), hasLength(1));
      await _pump(tester, screens['Learn home']!(), Size(_portrait.width, 3000));
      // التدريب ثلاثة أعمدة، والمراجعة عمودان يبدآن من نفس الحافة.
      expect({for (final key in ['practise-ecg', 'practise-abg', 'osce-prep-entry']) tester.getRect(_k(key)).left},
          hasLength(3));
      expect(tester.getRect(_k('study-plan-entry')).left, tester.getRect(_k('practise-ecg')).left);
      expect(tester.getRect(_k('spiral-entry')).left, greaterThan(tester.getRect(_k('study-plan-entry')).right));
      final a = tester.getRect(_k('practise-ecg'));
      final b = tester.getRect(_k('osce-prep-entry'));
      expect(a.top, b.top);
      final left = a.left < b.left ? a.left : b.left;
      final right = a.right > b.right ? a.right : b.right;
      expect(right - left, greaterThan(_portrait.width * .85));
    });

    testWidgets('login stays narrow and centred', (tester) async {
      await _pump(tester, const LoginScreen(), _landscape);
      final field = tester.getRect(find.byType(TextFormField).first);
      expect(field.width, lessThanOrEqualTo(PageWidth.form));
      expect(field.center.dx, moreOrLessEquals(_landscape.width / 2, epsilon: 2));
    });

    testWidgets('study plan: two columns when expanded, one below that', (tester) async {
      await _pump(tester, StudyPlanScreen(services: _study()), const Size(744, 1133));
      expect(_k('study-two-columns'), findsNothing);
      await _pump(tester, StudyPlanScreen(services: _study()), _portrait);
      expect(_k('study-two-columns'), findsOneWidget);
    });

    testWidgets('lesson card: the 3D heart is above the text, and next to it when expanded (RTL mirrored)',
        (tester) async {
      for (final lang in ['en', 'ar']) {
        appLanguage.value = lang;
        await _pump(tester, _lesson(_Heart()), const Size(744, 1133));
        await _tap(tester, 'pf-puzzle-0');
        await _tap(tester, 'pf-puzzle-commit');
        await _tap(tester, 'pf-next');
        Rect heart() => tester.getRect(_k('fake-heart'));
        Rect text() => tester.getRect(_k('pf-text'));
        expect(text().top, greaterThanOrEqualTo(heart().bottom));
        for (final size in [_portrait, _landscape, const Size(1133, 744)]) {
          _resize(tester, size);
          await tester.pumpAndSettle();
          expect(heart().overlaps(text()), isFalse, reason: '$lang $size');
          expect(lang == 'en' ? heart().left >= text().right : heart().right <= text().left, isTrue,
              reason: '$lang $size');
          expect(heart().height, greaterThan(size.height * .5));
        }
      }
    });
  });

  group('rotation and split view keep the work', () {
    testWidgets('lesson: same step, same answers, and the model is not loaded again', (tester) async {
      final heart = _Heart();
      await _pump(tester, _lesson(heart), _portrait);
      await _tap(tester, 'pf-puzzle-1');
      _resize(tester, _landscape); // اختيار لم يُثبَّت بعد
      await tester.pumpAndSettle();
      await _tap(tester, 'pf-puzzle-commit');
      await _tap(tester, 'pf-next');
      heart.tap('left_coronary_artery', 'Left coronary artery');
      await tester.pumpAndSettle();
      expect(_k('pf-found'), findsOneWidget);

      for (final size in [_portrait, const Size(600, 1024), _phone, _landscape]) {
        _resize(tester, size);
        await tester.pumpAndSettle();
        expect(_k('pf-found'), findsOneWidget, reason: '$size');
        expect(_k('pf-explore-next'), findsOneWidget, reason: '$size');
        expect(heart.loads, 1, reason: '$size');
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });

    testWidgets('lesson: a picked answer that is not locked in yet stays', (tester) async {
      await _pump(tester, _lesson(), _portrait);
      await _tap(tester, 'pf-puzzle-1');
      _resize(tester, _phone);
      await tester.pumpAndSettle();
      _resize(tester, _portrait);
      await tester.pumpAndSettle();
      await _tap(tester, 'pf-puzzle-commit'); // الاختيار بقي، فالتثبيت متاح
      expect(tester.widget<ElevatedButton>(_k('pf-next')).onPressed, isNotNull);
    });

    testWidgets('study plan: "why" stays open', (tester) async {
      await _pump(tester, StudyPlanScreen(services: _study()), const Size(744, 1133));
      await _tap(tester, 'study-weak-why');
      expect(find.text('Asks about the onset of the pain'), findsOneWidget);
      for (final size in [const Size(1133, 744), const Size(744, 1133)]) {
        _resize(tester, size);
        await tester.pumpAndSettle();
        expect(find.text('Asks about the onset of the pain'), findsOneWidget, reason: '$size');
      }
    });

    testWidgets('quiz: the same question stays answered, at every size', (tester) async {
      const notOptions = {'study-ecg-strip', 'study-ecg-reason', 'study-abg-values'};
      final options = find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> &&
            !notOptions.contains(k.value) &&
            ['study-mcq-', 'study-ecg-', 'study-abg-', 'study-spot-'].any(k.value.startsWith);
      });
      for (final lang in ['en', 'ar']) {
        appLanguage.value = lang;
        await _pump(tester, StudyPlanScreen(services: _study()), _portrait);
        await _tap(tester, 'study-start');
        expect(find.text('1 / 10'), findsOneWidget);
        // سؤال شفوي: كشف الجواب ثم التقييم. غيره: اختيار إجابة. ثم يظهر «التالي».
        final viva = _k('viva-reveal').evaluate().isNotEmpty;
        final act = viva ? _k('viva-reveal') : options.first;
        await tester.ensureVisible(act);
        await tester.pumpAndSettle();
        await tester.tap(act);
        await tester.pumpAndSettle();
        if (viva) await _tap(tester, 'viva-rate-missed');
        final list = find
            .descendant(
                of: find.byType(StudyQuizScreen),
                matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down))
            .first;
        for (final size in [...sizes, _portrait]) {
          _resize(tester, size);
          await tester.pumpAndSettle();
          expect(find.text('1 / 10'), findsOneWidget, reason: '$lang $size');
          await tester.scrollUntilVisible(_k('study-next'), 200, scrollable: list);
          expect(tester.widget<ElevatedButton>(_k('study-next')).onPressed, isNotNull, reason: '$lang $size');
          expect(tester.takeException(), isNull, reason: '$lang $size');
        }
      }
    });

    testWidgets('Learn cards: the same card stays open', (tester) async {
      await _pump(tester, screens['Learn cards']!(), _portrait);
      await _tap(tester, 'learn-next');
      expect(find.text('The rate'), findsOneWidget);
      _resize(tester, _landscape);
      await tester.pumpAndSettle();
      expect(find.text('The rate'), findsOneWidget);
    });

    testWidgets('ECG exercise: the typed rate stays', (tester) async {
      final repo = EcgRepository(bundle: _DiskBundle());
      final session = EcgSession(await repo.exercises(), await repo.guide(), MemoryEcgProgressStore(), {});
      await _pump(tester, EcgExerciseScreen(session: session, index: 0), _portrait);
      await tester.ensureVisible(_k('ecg-hr-input'));
      await tester.enterText(_k('ecg-hr-input'), '72');
      for (final size in [_landscape, const Size(600, 1024), _phone]) {
        _resize(tester, size);
        await tester.pumpAndSettle();
        expect(find.text('72'), findsOneWidget, reason: '$size');
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });
  });
}
