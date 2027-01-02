// صفحة Learn من سنة الطالب (مهمة learn1): كل سنة والامتياز، سنة غير معروفة، بلا إنترنت، طالب جديد،
// سنة منتهية، الوصول إلى الدروس بالضغطات، «كل المواد» بفلترَيها، وحسابان على جهاز واحد.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/curriculum/learn_nav.dart';
import 'package:mobile/curriculum/learn_path.dart';
import 'package:mobile/curriculum/spiral_models.dart';
import 'package:mobile/curriculum/spiral_screens.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/learn_home_screen.dart';
import 'package:mobile/learn/learn_year_store.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/profile/edit_profile_screen.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/profile/student_profile.dart';
import 'package:mobile/services/account_scope.dart';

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

/// مفاتيح البطاقات الظاهرة التي تبدأ بـ[prefix]، بترتيب القراءة (من الأعلى، ثم من بداية السطر).
List<String> _shown(WidgetTester tester, String prefix, {String? not}) {
  final found = <(Offset, String)>[];
  for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String>).evaluate()) {
    final key = (e.widget.key! as ValueKey<String>).value;
    if (!key.startsWith(prefix) || (not != null && key.startsWith(not))) continue;
    found.add(((e.renderObject! as RenderBox).localToGlobal(Offset.zero), key.substring(prefix.length)));
  }
  found.sort((a, b) => a.$1.dy != b.$1.dy ? a.$1.dy.compareTo(b.$1.dy) : a.$1.dx.compareTo(b.$1.dx));
  return [for (final f in found) f.$2];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<SpiralLink> opened;
  late MemoryPrepProgressStore prep;
  late MemoryLearnYearStore years;
  late bool online;
  late String? serverYear;
  late int asked; // كم مرة سُئل الخادم عن الملف الشخصي

  ProfileApi api() => ProfileApi(
        baseUrl: 'http://test.invalid',
        readToken: () async => 't',
        clearToken: () async {},
        client: MockClient((req) async {
          final path = req.url.path;
          if (!online) throw http.ClientException('offline');
          final Object body;
          if (path.endsWith('/students/me')) {
            asked++;
            body = {
              'id': 1,
              'full_name': 'Test Student',
              'email': 'student@test.local',
              'study_year': serverYear,
              'preferred_language': appLanguage.value,
            };
          } else if (path.endsWith('/weak-areas')) {
            body = {'days': 30, 'items': <Object>[], 'truncated': false};
          } else {
            body = <String, Object>{};
          }
          return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
        }),
      );

  Future<void> pump(WidgetTester tester, {Size size = const Size(420, 5000)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size; // طويلة: القائمة تبني ما يظهر فقط
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: LearnHomeScreen(
        api: api(),
        onSignedOut: () {},
        yearStore: years,
        nav: LearnNav(
          bundle: _DiskBundle(),
          prepStore: prep,
          ecgStore: MemoryEcgProgressStore(),
          abgStore: MemoryAbgProgressStore(),
          openLink: (_, link, _) async => opened.add(link),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(_k(key));
    await tester.pumpAndSettle();
    await tester.tap(_k(key));
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
  }

  String text(WidgetTester tester, String key) => tester.widget<Text>(_k(key)).data!;

  String textIn(WidgetTester tester, String key) => tester
      .widgetList<Text>(find.descendant(of: _k(key), matching: find.byType(Text)))
      .map((t) => t.data ?? '')
      .join(' | ');

  Future<void> save(void Function(PrepProgress all) change) async {
    final all = await prep.load();
    change(all);
    await prep.save(all);
  }

  setUp(() {
    appLanguage.value = 'en';
    opened = [];
    prep = MemoryPrepProgressStore();
    years = MemoryLearnYearStore();
    online = true;
    serverYear = 'year_2';
    asked = 0;
  });
  tearDown(() => appLanguage.value = 'en');

  group('the page of each year', () {
    const titles = {
      'year_1': ('Year 1', 'السنة الأولى'),
      'year_2': ('Year 2', 'السنة الثانية'),
      'year_3': ('Year 3', 'السنة الثالثة'),
      'year_4': ('Year 4', 'السنة الرابعة'),
      'year_5': ('Year 5', 'السنة الخامسة'),
      'year_6': ('Year 6', 'السنة السادسة'),
      'intern': ('Intern', 'امتياز'), // يرى محتوى السنة السادسة
    };

    for (final year in titles.keys) {
      for (final lang in ['en', 'ar']) {
        testWidgets('$year in $lang: title, line, subjects of the year, then the fixed order', (tester) async {
          appLanguage.value = lang;
          serverYear = year;
          await pump(tester);
          expect(tester.takeException(), isNull);
          final c = _curriculum();
          final y = learnYearFor(c, year)!;
          expect(y.id, year == 'intern' ? 'y6' : 'y${year.substring(5)}');

          // ① العنوان: السنة وسطرها من ملف المنهج
          expect(text(tester, 'learn-title'), lang == 'en' ? titles[year]!.$1 : titles[year]!.$2);
          expect(text(tester, 'learn-aim'), lang == 'en' ? y.aim!.en : y.aim!.ar);
          expect(_k('learn-choose-year'), findsNothing);

          // ④ مواد السنة بطاقات بترتيب الملف، والباقي سطر واحد برقمه
          expect(find.text(lang == 'en' ? 'Subjects of your year' : 'مواد سنتك'), findsOneWidget);
          expect(_shown(tester, 'learn-subject-', not: 'learn-subject-state-'),
              lang == 'en' ? [for (final s in learnOpenSubjects(c, y)) s.id] : isNotEmpty);
          expect(_shown(tester, 'learn-subject-', not: 'learn-subject-state-').toSet(),
              {for (final s in learnOpenSubjects(c, y)) s.id});
          final soon = learnSoonCount(c, y);
          expect(textIn(tester, 'learn-soon'), contains(soon == 2 && lang == 'ar' ? 'مادتان' : '$soon'));
          expect(textIn(tester, 'learn-soon'), startsWith(lang == 'en' ? 'Coming soon: ' : 'قريبًا: '));

          // الترتيب من الأعلى: العنوان، التركيز، المتابعة، مواد السنة، التدريب، مراجعة اليوم، كل المواد
          final order = [
            'learn-title', 'learn-aim', 'focus-entry', 'learn-continue',
            'learn-subject-${learnOpenSubjects(c, y).first.id}', 'learn-soon', 'practise-ecg', 'practise-abg',
            'osce-prep-entry', 'study-plan-entry', 'spiral-entry', //
          ];
          for (var i = 1; i < order.length; i++) {
            expect(tester.getRect(_k(order[i])).top, greaterThan(tester.getRect(_k(order[i - 1])).top),
                reason: '${order[i]} after ${order[i - 1]}');
          }
          expect(Directionality.of(tester.element(_k('learn-title'))),
              lang == 'ar' ? TextDirection.rtl : TextDirection.ltr);

          // كلمات لا يقرؤها الطالب
          for (final word in ['Spiral', 'spiral', 'الحلزوني', 'locked', 'Locked', 'مقفل', 'مغلق']) {
            expect(find.textContaining(word), findsNothing, reason: word);
          }
        });
      }
    }

    testWidgets('every card says its kind with one word, and its state', (tester) async {
      await save((all) => all
        ..of('cv_heart_chambers').completed = true
        ..of('cv_blood_flow').markOpened());
      await pump(tester);
      // مادة التشريح: درس ونموذج 3D، درس واحد من أربعة منتهٍ
      expect(textIn(tester, 'learn-subject-y2-anatomy-thorax-abdomen-pelvis'),
          allOf(contains('Lesson'), contains('3D model'), contains('Started'), contains('1 of 4')));
      expect(textIn(tester, 'learn-subject-state-y2-anatomy-thorax-abdomen-pelvis'), 'Started');
      // وظائف الأعضاء: دروس ومختبرات
      expect(textIn(tester, 'learn-subject-y2-physiology-1'), allOf(contains('Lesson'), contains('Lab'), contains('0 of 6')));
      expect(textIn(tester, 'practise-ecg'), allOf(contains('ECG'), contains('Practice'), contains('New')));
      expect(textIn(tester, 'practise-abg'), allOf(contains('ABG'), contains('Practice'), contains('New')));
      expect(textIn(tester, 'osce-prep-entry'), allOf(contains('OSCE Prep'), contains('New')));
      expect(textIn(tester, 'spiral-entry'), 'All subjects | By year or by system');

      appLanguage.value = 'ar';
      await tester.pumpAndSettle();
      expect(textIn(tester, 'learn-subject-y2-anatomy-thorax-abdomen-pelvis'),
          allOf(contains('درس'), contains('نموذج 3D'), contains('تم البدء'), contains('1 من 4')));
      expect(textIn(tester, 'practise-ecg'), allOf(contains('تدريب'), contains('جديد')));
      expect(textIn(tester, 'spiral-entry'), 'كل المواد | حسب السنة أو حسب النظام');
    });
  });

  group('the year is not known', () {
    testWidgets('a small row asks for the year; everything else works', (tester) async {
      serverYear = null;
      await pump(tester);
      expect(text(tester, 'learn-title'), 'Learn');
      expect(_k('learn-choose-year'), findsOneWidget);
      expect(find.text('Subjects of your year'), findsNothing);
      expect(_k('learn-continue'), findsNothing); // طالب جديد بلا سنة: لا اقتراح
      for (final key in ['focus-entry', 'practise-ecg', 'practise-abg', 'osce-prep-entry', 'study-plan-entry', 'spiral-entry']) {
        expect(_k(key), findsOneWidget, reason: key);
      }
      expect(tester.getSize(_k('learn-choose-year')).height, greaterThanOrEqualTo(48));

      // «كل المواد» تعمل بلا سنة
      await tap(tester, 'spiral-entry');
      expect(find.byType(SpiralCurriculumScreen), findsOneWidget);
      await back(tester);

      // الصف يفتح تعديل الملف الشخصي؛ بعد الحفظ تظهر السنة وتُحفظ على الجهاز
      await tap(tester, 'learn-choose-year');
      expect(find.byType(EditProfileScreen), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop(const StudentProfile(
          fullName: 'Test Student', email: 'student@test.local', preferredLanguage: 'en', studyYear: 'year_3'));
      await tester.pumpAndSettle();
      expect(text(tester, 'learn-title'), 'Year 3');
      expect(_k('learn-choose-year'), findsNothing);
      expect(_k('learn-subject-y3-pathology-1'), findsOneWidget);
      expect(await years.load(), 'year_3');
    });

    testWidgets('Arabic: the row suits any student', (tester) async {
      appLanguage.value = 'ar';
      serverYear = null;
      await pump(tester);
      expect(text(tester, 'learn-title'), 'تعلّم');
      expect(textIn(tester, 'learn-choose-year'), 'اختيار السنة الدراسية، لتظهر مواد سنتك هنا');
    });

    testWidgets('an opened lesson is still offered without a year', (tester) async {
      serverYear = null;
      await save((all) => all.of('bs.cvs.conduction-lab').markOpened());
      await pump(tester);
      expect(find.text('Continue where you stopped'), findsOneWidget);
      await tap(tester, 'learn-continue-button');
      expect(opened.single.lessonId, 'bs.cvs.conduction-lab');
    });
  });

  group('no internet', () {
    testWidgets('the page opens on the last known year, kept on the device', (tester) async {
      online = false;
      years = MemoryLearnYearStore('year_2');
      await pump(tester);
      expect(text(tester, 'learn-title'), 'Year 2');
      expect(text(tester, 'learn-aim'), 'Understand how it works');
      expect(_k('learn-choose-year'), findsNothing);
      expect(_k('learn-subject-y2-physiology-1'), findsOneWidget);
      expect(text(tester, 'learn-continue-title'), 'Heart Chambers');
      expect(await years.load(), 'year_2'); // فشل الاتصال لا يمسح المحفوظ
      expect(tester.takeException(), isNull);
    });

    testWidgets('no internet and no saved year: the row, and the rest of the page', (tester) async {
      online = false;
      await pump(tester);
      expect(text(tester, 'learn-title'), 'Learn');
      expect(_k('learn-choose-year'), findsOneWidget);
      expect(_k('practise-ecg'), findsOneWidget);
      expect(_k('spiral-entry'), findsOneWidget);
      await tap(tester, 'learn-choose-year');
      expect(find.byType(EditProfileScreen), findsNothing);
      expect(find.text('Choosing your year needs a connection.'), findsOneWidget);
    });

    testWidgets('with internet the profile decides, and the device copy follows it', (tester) async {
      years = MemoryLearnYearStore('year_2');
      serverYear = 'year_5';
      await pump(tester);
      expect(asked, greaterThan(0)); // الصفحة سألت الخادم (وزر التركيز يسأل عن الحساب أيضًا)
      expect(text(tester, 'learn-title'), 'Year 5');
      expect(await years.load(), 'year_5');
      expect(_k('learn-subject-y2-physiology-1'), findsNothing);
      expect(_k('learn-subject-y5-anesthesia'), findsOneWidget);
    });
  });

  group('continue where you stopped', () {
    testWidgets('a new student starts at the first lesson of the year, with one main button', (tester) async {
      await pump(tester);
      expect(find.text('Start here'), findsOneWidget);
      expect(text(tester, 'learn-continue-title'), 'Heart Chambers');
      expect(textIn(tester, 'learn-continue'), allOf(contains('Lesson'), contains('New'), contains('Year 2')));
      expect(find.descendant(of: _k('learn-continue'), matching: find.byType(ElevatedButton)), findsOneWidget);
      expect(find.descendant(of: _k('learn-continue-button'), matching: find.text('Start')), findsOneWidget);
      for (final s in ['y2-anatomy-thorax-abdomen-pelvis', 'y2-physiology-1']) {
        expect(textIn(tester, 'learn-subject-state-$s'), 'New');
      }
      await tap(tester, 'learn-continue-button');
      expect(opened.single.lessonKey, 'cv_heart_chambers');
    });

    testWidgets('the last opened unfinished lesson, and the page follows the progress', (tester) async {
      await save((all) => all
        ..of('cv_blood_flow').markOpened(DateTime(2026, 12, 1))
        ..of('bs.cvs.ecg-basics-lab').markOpened(DateTime(2026, 12, 2)));
      await pump(tester);
      expect(find.text('Continue where you stopped'), findsOneWidget);
      expect(text(tester, 'learn-continue-title'), 'Read the line');
      expect(textIn(tester, 'learn-continue'), allOf(contains('Lab'), contains('Started')));
      expect(find.descendant(of: _k('learn-continue-button'), matching: find.text('Continue')), findsOneWidget);

      // أُنهي المختبر أثناء فتحه: البطاقة تنتقل إلى الدرس المفتوح قبله
      opened.clear();
      await save((all) => all.of('bs.cvs.ecg-basics-lab').completed = true);
      await tap(tester, 'learn-continue-button');
      expect(opened.single.lessonId, 'bs.cvs.ecg-basics-lab');
      expect(text(tester, 'learn-continue-title'), 'Blood Flow Through the Heart');
    });

    testWidgets('nothing open and some lessons done: the next lesson of the year', (tester) async {
      await save((all) => all.of('cv_heart_chambers').completed = true);
      await pump(tester);
      expect(find.text('Next in your year'), findsOneWidget);
      expect(find.text('Start here'), findsNothing);
      expect(text(tester, 'learn-continue-title'), 'Heart Valves & Great Vessels');
    });

    testWidgets('a finished year suggests the next year, opened on that year', (tester) async {
      serverYear = 'year_1';
      final c = _curriculum();
      await save((all) {
        for (final l in c.subject('y1-intro-anatomy')!.links) {
          all.of(l.lessonId!).completed = true;
        }
      });
      await pump(tester);
      expect(find.text('Your year is done'), findsOneWidget);
      expect(text(tester, 'learn-continue-title'), 'You finished the lessons of Year 1.');
      expect(textIn(tester, 'learn-continue'), contains('Next: Year 2, Understand how it works.'));
      expect(textIn(tester, 'learn-subject-state-y1-intro-anatomy'), 'Finished');
      expect(textIn(tester, 'learn-subject-y1-intro-anatomy'), contains('8 of 8'));
      expect(find.descendant(of: _k('learn-continue-button'), matching: find.text('See Year 2')), findsOneWidget);
      await tap(tester, 'learn-continue-button');
      expect(find.byType(SpiralCurriculumScreen), findsOneWidget);
      expect(text(tester, 'spiral-heading'), 'Year 2');
      expect(_k('spiral-subject-y2-physiology-1'), findsOneWidget);
    });

    testWidgets('Year 6 and the intern year finished: All subjects', (tester) async {
      for (final year in ['year_6', 'intern']) {
        serverYear = year;
        final c = _curriculum();
        await save((all) {
          for (final s in learnOpenSubjects(c, c.years.last)) {
            for (final l in s.links.where((l) => l.finishable)) {
              all.of(l.progressId!).completed = true;
            }
          }
        });
        await pump(tester);
        expect(find.text('Your year is done'), findsOneWidget, reason: year);
        expect(find.descendant(of: _k('learn-continue-button'), matching: find.text('All subjects')), findsOneWidget);
        await tap(tester, 'learn-continue-button');
        expect(find.byType(SpiralCurriculumScreen), findsOneWidget);
        expect(text(tester, 'spiral-heading'), 'Cardiovascular'); // كما تُفتح دائمًا: حسب النظام
      }
    });

    testWidgets('Arabic headings and buttons', (tester) async {
      appLanguage.value = 'ar';
      await pump(tester);
      expect(find.text('البداية من هنا'), findsOneWidget);
      expect(find.descendant(of: _k('learn-continue-button'), matching: find.text('بدء')), findsOneWidget);
      expect(text(tester, 'learn-continue-title'), 'Heart Chambers'); // اسم الدرس محتوى: يبقى إنجليزيًا
      await save((all) => all.of('cv_blood_flow').markOpened());
      await tap(tester, 'learn-continue-button');
      expect(find.text('المتابعة من حيث توقفت'), findsOneWidget);
      expect(find.descendant(of: _k('learn-continue-button'), matching: find.text('متابعة')), findsOneWidget);
    });
  });

  group('a lesson in at most three taps', () {
    testWidgets('subject card, then the lesson: two taps; the five old server lessons are there', (tester) async {
      await pump(tester);
      final c = _curriculum();
      for (final s in learnOpenSubjects(c, learnYearFor(c, 'year_2')!)) {
        for (var i = 0; i < s.links.length; i++) {
          opened.clear();
          await tap(tester, 'learn-subject-${s.id}'); // 1
          expect(find.byType(SpiralSubjectScreen), findsOneWidget);
          await tap(tester, 'spiral-link-$i'); // 2
          expect(opened.single.sameTarget(s.links[i]), isTrue, reason: '${s.id} $i');
          await back(tester);
          expect(find.byType(LearnHomeScreen), findsOneWidget);
        }
      }
    });

    testWidgets('a subject with one lesson opens it at once: one tap', (tester) async {
      serverYear = 'year_3';
      await pump(tester);
      await tap(tester, 'learn-subject-y3-pathology-1');
      expect(opened.single.lessonId, 'bs.cvs.broken-valve-lab');
      expect(find.byType(SpiralSubjectScreen), findsNothing);
    });

    testWidgets('every lesson of every year, from the page of its year', (tester) async {
      final c = _curriculum();
      final reached = <String>{};
      for (var n = 1; n <= 6; n++) {
        serverYear = 'year_$n';
        await pump(tester);
        for (final s in learnOpenSubjects(c, c.years[n - 1])) {
          for (var i = 0; i < s.links.length; i++) {
            opened.clear();
            var taps = 1;
            await tap(tester, 'learn-subject-${s.id}');
            if (s.links.length > 1) {
              taps++;
              await tap(tester, 'spiral-link-$i');
              await back(tester);
            }
            expect(taps, lessThanOrEqualTo(3));
            expect(opened.single.sameTarget(s.links[i]), isTrue, reason: '${s.id} $i');
            if (s.links[i].finishable) reached.add(s.links[i].progressId!);
          }
        }
      }
      expect(reached, hasLength(32)); // 5 دروس خادم + 13 OSCE Prep + 10 «المريض أولًا» + 4 مختبرات
    });

    testWidgets('a model or stations opened from a card are marked started', (tester) async {
      serverYear = 'year_4';
      await pump(tester);
      expect(textIn(tester, 'learn-subject-state-y4-surgery'), 'New');
      await tap(tester, 'learn-subject-y4-surgery'); // محطات الجراحة: وجهة واحدة
      expect(opened.single.specialties, ['general surgery']);
      expect(textIn(tester, 'learn-subject-state-y4-surgery'), 'Started');
      expect((await prep.load()).peek('open.stations.general-surgery')!.openedAt, isNotNull);
    });
  });

  group('All subjects', () {
    testWidgets('opens the curriculum screen with its two filters, showing what they showed before', (tester) async {
      final before = _json('test/fixtures/all_subjects_before_learn1.json');
      final c = _curriculum();
      await pump(tester, size: const Size(600, 9000));
      await tap(tester, 'spiral-entry'); // ضغطة واحدة من Learn
      expect(find.byType(SpiralCurriculumScreen), findsOneWidget);
      expect(find.text('All subjects'), findsOneWidget);
      expect(find.textContaining('Spiral'), findsNothing);
      expect(find.text('By year'), findsOneWidget);
      expect(find.text('By system'), findsOneWidget);

      // حسب النظام (كما تُفتح الشاشة)
      expect(text(tester, 'spiral-heading'), 'Cardiovascular');
      for (final s in c.systems) {
        await tap(tester, 'spiral-pick-${s.id}');
        expect(_shown(tester, 'spiral-subject-'), before['by_system'][s.id], reason: s.id);
      }
      // حسب السنة
      await tap(tester, 'spiral-mode-year');
      for (final y in c.years) {
        await tap(tester, 'spiral-pick-${y.id}');
        expect(_shown(tester, 'spiral-subject-'), before['by_year'][y.id], reason: y.id);
      }
      // «قريبًا» ما زالت تفتح ورقتها ولا تفتح درسًا
      await tap(tester, 'spiral-pick-y1');
      await tap(tester, 'spiral-subject-y1-first-aid');
      expect(_k('spiral-soon-sheet'), findsOneWidget);
      expect(opened, isEmpty);
    });
  });

  group('two accounts on one device', () {
    const storage = FlutterSecureStorage();
    String? token;
    late AccountScope previous;

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      token = null;
      previous = AccountScope.instance;
      AccountScope.instance = AccountScope(
        storage: storage,
        readToken: () => token,
        ask: (t) async => const {'token-A': 11, 'token-B': 22}[t],
      );
    });
    tearDown(() => AccountScope.instance = previous);

    test('each account keeps its own year and its own last opened lesson', () async {
      final yearStore = SecureLearnYearStore(storage: storage);
      final prepStore = SecurePrepProgressStore(storage: storage);
      final c = _curriculum();

      token = 'token-A';
      await yearStore.save('year_2');
      await prepStore.save(PrepProgress()..of('cv_blood_flow').markOpened());

      token = 'token-B';
      expect(await yearStore.load(), isNull); // حساب جديد على الجهاز: لا يرى سنة الأول
      expect((await prepStore.load()).lessons, isEmpty);
      await yearStore.save('intern');
      await prepStore.save(PrepProgress()..of('im.cvs.chest-pain').markOpened());

      Future<(String?, String?)> page() async {
        final year = await yearStore.load();
        final progress = await SpiralLocalProgress.load(
            prepStore: prepStore, ecgStore: MemoryEcgProgressStore(), abgStore: MemoryAbgProgressStore());
        return (year, learnContinue(c, learnYearFor(c, year), progress).item?.link.progressId);
      }

      token = 'token-A';
      expect(await page(), ('year_2', 'cv_blood_flow'));
      token = 'token-B';
      expect(await page(), ('intern', 'im.cvs.chest-pain'));

      final keys = (await storage.readAll()).keys.toSet();
      expect(keys, containsAll(['${SecureLearnYearStore.key}_a11', '${SecureLearnYearStore.key}_a22']));
      expect(keys, isNot(contains(SecureLearnYearStore.key)));

      // مسح السنة في حساب لا يمسّ الآخر
      await yearStore.save(null);
      expect(await yearStore.load(), isNull);
      token = 'token-A';
      expect(await yearStore.load(), 'year_2');
    });

    test('a value that is not a year is not a year', () async {
      token = 'token-A';
      await storage.write(key: '${SecureLearnYearStore.key}_a11', value: 'year_9');
      expect(await SecureLearnYearStore(storage: storage).load(), isNull);
    });
  });
}
