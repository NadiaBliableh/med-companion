import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/learn/interactive_cardiovascular_lesson.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/main.dart';
import 'package:mobile/services/auth_service.dart';

void main() {
  Finder lessonScrollable() {
    final lessonLists = find.byType(ListView);
    expect(lessonLists, findsOneWidget);
    final scrollables = find.descendant(
      of: lessonLists,
      matching: find.byType(Scrollable),
    );
    expect(scrollables, findsOneWidget);
    return scrollables;
  }

  Future<void> scrollLessonTargetIntoView(
    WidgetTester tester,
    Finder target,
  ) async {
    // ListView's SliverChildListDelegate mounts off-screen children lazily.
    // Keep scrolling within this lesson's Scrollable until the target exists.
    final scrollable = lessonScrollable();
    await tester.scrollUntilVisible(
      target,
      360,
      scrollable: scrollable,
      maxScrolls: 200,
    );
    await tester.pumpAndSettle();
    expect(target, findsOneWidget);
    expect(find.descendant(of: scrollable, matching: target), findsOneWidget);
    expect(target.hitTestable(), findsOneWidget);
  }

  testWidgets('login fits mobile, tablet, and desktop in English and Arabic', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final width in const [187.0, 320.0, 375.0, 430.0, 768.0, 1024.0, 1366.0, 1920.0]) {
      for (final language in const ['en', 'ar']) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        changeAppLanguage(language);
        await tester.pumpWidget(const MedCompanionApp());
        await tester.pumpAndSettle();
        expect(find.text(language == 'ar' ? 'نسيت كلمة المرور؟' : 'Forgot password?'), findsOneWidget);
        expect(find.text('Remember me'), findsNothing);
        expect(
          Directionality.of(tester.element(find.byType(Scaffold))),
          language == 'en' ? TextDirection.ltr : TextDirection.rtl,
        );
        expect(tester.takeException(), isNull, reason: 'width=$width language=$language');
      }
    }
    changeAppLanguage('en');
  });

  testWidgets('login sends identifier and displays invalid credentials', (
    tester,
  ) async {
    AuthService.accessToken = null;
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await http.runWithClient(() async {
      changeAppLanguage('en');
      await tester.pumpWidget(const MedCompanionApp());
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'student@example.com');
      await tester.enterText(find.byType(TextFormField).at(1), 'wrong-password');
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid email or password.'), findsOneWidget);
      expect(AuthService.accessToken, isNull);
    }, () => MockClient((request) async {
      expect(request.url.path, '/auth/login');
      expect(request.headers['content-type'], contains('application/json'));
      expect(jsonDecode(request.body), {
        'identifier': 'student@example.com',
        'password': 'wrong-password',
        'client': 'app',
      });
      return http.Response(
        '{"detail":"Invalid email or password."}',
        401,
        headers: {'content-type': 'application/json'},
      );
    }));
  });
  testWidgets(
    'four cardiovascular lesson flows expose ordered interactive steps',
    (tester) async {
      tester.view.physicalSize = const Size(375, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      changeAppLanguage('en');
      for (final lesson in const [
        (2, 'Heart Valves & Great Vessels'),
        (3, 'Blood Flow Through the Heart'),
        (4, 'Cardiac Cycle'),
        (5, 'Cardiac Conduction System'),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('lesson-flow-${lesson.$1}'),
            home: InteractiveCardiovascularLesson(
              lessonId: lesson.$1,
              title: lesson.$2,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(lesson.$2), findsOneWidget);
        await tester.tap(find.text('Interactive content'));
        await tester.pumpAndSettle();
        await scrollLessonTargetIntoView(
          tester,
          find.byKey(const ValueKey('lesson-next')),
        );
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('lesson-step-indicator')))
              .data,
          startsWith('1 / '),
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('lesson-next')))
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(const ValueKey('lesson-next')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('lesson-step-indicator')))
              .data,
          startsWith('2 / '),
        );
        expect(find.textContaining('%'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'recall answers start hidden, glossary closes, and open lesson follows language changes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      changeAppLanguage('en');
      await tester.pumpWidget(
        const MaterialApp(
          home: InteractiveCardiovascularLesson(
            lessonId: 4,
            title: 'Cardiac Cycle',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Interactive content'));
      await tester.pumpAndSettle();
      await scrollLessonTargetIntoView(
        tester,
        find.byKey(const ValueKey('glossary-SA node')),
      );
      await tester.tap(find.byKey(const ValueKey('glossary-SA node')));
      await tester.pumpAndSettle();
      expect(
        find.text('The normal primary pacemaker region in the right atrium.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await scrollLessonTargetIntoView(
        tester,
        find.byKey(const ValueKey('recall-toggle-1')),
      );
      expect(
        find.text('The pulmonary and aortic semilunar valves.'),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('recall-toggle-1')));
      await tester.pumpAndSettle();
      expect(
        find.text('The pulmonary and aortic semilunar valves.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('recall-toggle-1')));
      await tester.pumpAndSettle();
      expect(
        find.text('The pulmonary and aortic semilunar valves.'),
        findsNothing,
      );
      changeAppLanguage('ar');
      await tester.pumpAndSettle();
      expect(find.text('الدورة القلبية'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.byType(Scaffold))),
        TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
      changeAppLanguage('en');
    },
  );

  testWidgets(
    'cardiovascular lesson remains responsive at mobile, tablet, and desktop widths in both languages',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const lessons = [
        (2, 'Heart Valves & Great Vessels', 'صمامات القلب والأوعية الكبرى'),
        (3, 'Blood Flow Through the Heart', 'تدفق الدم عبر القلب'),
        (4, 'Cardiac Cycle', 'الدورة القلبية'),
        (5, 'Cardiac Conduction System', 'جهاز التوصيل القلبي'),
      ];
      for (final width in const [
        320.0,
        375.0,
        390.0,
        430.0,
        768.0,
        1024.0,
        1366.0,
        1920.0,
      ]) {
        for (final lesson in lessons) {
          for (final language in const ['en', 'ar']) {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;
            changeAppLanguage(language);
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('responsive-${lesson.$1}-$language-$width'),
                home: InteractiveCardiovascularLesson(
                  lessonId: lesson.$1,
                  title: language == 'en' ? lesson.$2 : lesson.$3,
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.text(
                language == 'en' ? 'Interactive content' : 'المحتوى التفاعلي',
              ),
            );
            await tester.pumpAndSettle();
            await scrollLessonTargetIntoView(
              tester,
              find.byKey(const ValueKey('lesson-next')),
            );
            expect(
              tester
                  .widget<FilledButton>(
                    find.byKey(const ValueKey('lesson-next')),
                  )
                  .onPressed,
              isNotNull,
            );
            await tester.tap(find.byKey(const ValueKey('lesson-next')));
            await tester.pumpAndSettle();
            expect(
              tester
                  .widget<Text>(
                    find.byKey(const ValueKey('lesson-step-indicator')),
                  )
                  .data,
              startsWith('2 / '),
            );
            await scrollLessonTargetIntoView(
              tester,
              find.byKey(const ValueKey('recall-toggle-0')),
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'lesson=${lesson.$1} width=$width language=$language',
            );
          }
        }
      }
      changeAppLanguage('en');
    },
  );
}
