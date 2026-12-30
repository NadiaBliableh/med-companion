import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/profile/local_lessons.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/profile/profile_screen.dart';
import 'package:mobile/profile/profile_theme.dart' show formatDuration;

/// خادم وهمي للملف الشخصي: streak يومان، ويوم أمس "studied" بلا وقت تركيز (نشاط ECG مثلًا).
ProfileApi _api(String lang) => ProfileApi(
      baseUrl: 'http://fake',
      readToken: () async => 'test-token-0123456789abcdef',
      clearToken: () async {},
      client: MockClient((req) async {
        final body = req.url.path.endsWith('/profile-overview')
            ? {
                'profile': {'full_name': 'Test Student', 'study_year': 'year_3', 'preferred_language': lang},
                'stats': {'current_streak_days': 2, 'total_study_seconds': 600, 'overall_progress_percentage': 20, 'completed_lessons': 4, 'published_lessons': 20},
                'continue_learning': null,
                'weekly_activity': [
                  for (var i = 14; i <= 20; i++)
                    {
                      'date': '2026-12-${i.toString().padLeft(2, '0')}',
                      'study_seconds': i == 20 ? 600 : 0,
                      'studied': i >= 19,
                    }
                ],
                'saved_lessons_count': 0,
              }
            : {
                'id': 1,
                'full_name': 'Test Student',
                'email': 'student@test.local',
                'university': 'U',
                'study_year': 'year_3',
                'preferred_language': lang,
              };
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
      }),
    );

/// [local]: دروس الجهاز («المريض أولًا» والمختبرات). الافتراضي هنا صفر ليبقى رقم الخادم وحده.
Future<void> _pump(WidgetTester tester, String lang, {LocalLessonCount local = const LocalLessonCount(0, 0)}) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: ProfileScreen(api: _api(lang), onSignedOut: () {}, localLessons: () async => local)));
  await tester.pumpAndSettle();
}

int _dots(WidgetTester tester) => tester
    .widgetList<Container>(find.byType(Container))
    .where((c) =>
        c.decoration is BoxDecoration &&
        (c.decoration as BoxDecoration).shape == BoxShape.circle &&
        (c.decoration as BoxDecoration).color != Colors.transparent &&
        c.constraints?.maxWidth == 6)
    .length;

void main() {
  tearDown(() => changeAppLanguage('en'));

  testWidgets('tapping a number explains it in one sentence (English)', (tester) async {
    await _pump(tester, 'en');
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('streak-info')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Days in a row with any study activity'), findsOneWidget);
    expect(_dots(tester), 2); // أمس (نشاط بلا تركيز) واليوم
    await tester.pump(const Duration(seconds: 6));
    for (final (key, text) in const [
      ('study-info', 'The total time of all focus sessions'),
      ('lessons-info', 'Lessons completed out of all the lessons'),
      ('week-info', 'in the last 7 days'),
    ]) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining(text), findsOneWidget, reason: key);
      await tester.pump(const Duration(seconds: 6));
    }
  });

  testWidgets('lessons are shown as a count, in both languages', (tester) async {
    await _pump(tester, 'en');
    expect(find.text('4 of 20'), findsOneWidget);
    expect(find.text('Lessons completed'), findsOneWidget);
    await _pump(tester, 'ar');
    expect(find.text('4 من 20'), findsOneWidget);
  });

  testWidgets('patient-first lessons and labs finished on this device are counted too', (tester) async {
    await _pump(tester, 'en', local: const LocalLessonCount(3, 9));
    expect(find.text('7 of 29'), findsOneWidget); // 4 + 3 of 20 + 9
    await tester.tap(find.byKey(const ValueKey('lessons-info')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('patient-first lessons and interactive labs finished on this device'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await _pump(tester, 'ar', local: const LocalLessonCount(3, 9));
    expect(find.text('7 من 29'), findsOneWidget);
  });

  test('the device counter: every available patient-first lesson and lab, finished ones from the progress store', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final store = MemoryPrepProgressStore();
    final none = await countLocalLessons(store: store);
    expect(none.done, 0);
    expect(none.total, greaterThanOrEqualTo(9)); // 7 patient-first lessons + 2 labs tonight
    final progress = PrepProgress();
    progress.of('bs.anat.where-is-it').completed = true; // finished
    progress.of('bs.cvs.conduction-lab').completed = true; // a finished lab
    progress.of('bs.anat.joints').furthest = 3; // started only: not counted
    progress.of('im.cvs.chest-pain').completed = true; // an OSCE Prep lesson: not one of these
    await store.save(progress);
    final some = await countLocalLessons(store: store);
    expect(some.done, 2);
    expect(some.total, none.total);
  });

  test('study time in clear words', () {
    final cases = {
      0: ('0 min', '0 دقيقة'),
      59: ('0 min', '0 دقيقة'),
      45 * 60: ('45 min', '45 دقيقة'),
      2 * 3600: ('2 h', 'ساعتان'),
      2 * 3600 + 600: ('2 h 10 min', 'ساعتان و10 دقائق'),
      11 * 3600 + 60: ('11 h 1 min', '11 ساعة ودقيقة واحدة'),
    };
    for (final e in cases.entries) {
      appLanguage.value = 'en';
      expect(formatDuration(e.key), e.value.$1);
      appLanguage.value = 'ar';
      expect(formatDuration(e.key), e.value.$2);
    }
  });

  testWidgets('streak tooltip in Arabic, RTL', (tester) async {
    await _pump(tester, 'ar');
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('streak-info')))),
        TextDirection.rtl);
    await tester.tap(find.byKey(const ValueKey('streak-info')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('أيام متتالية فيها أيّ نشاط دراسي'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });
}
