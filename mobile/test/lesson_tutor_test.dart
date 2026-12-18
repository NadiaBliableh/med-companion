import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/ai_tutor/ai_tutor.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/circulation_lesson_review.dart';
import 'package:mobile/learn/lesson_detail_screen.dart';
import 'package:mobile/profile/profile_api.dart';

void main() {
  testWidgets('blood flow review and tutor share the lesson key', (tester) async {
    changeAppLanguage('en');
    const key = 'cv_blood_flow';
    await http.runWithClient(() async {
      final api = ProfileApi(
        baseUrl: 'https://example.invalid',
        readToken: () async => 'fixture',
        clearToken: () async {},
      );
      await tester.pumpWidget(MaterialApp(
        home: LessonDetailScreen(
          api: api,
          lessonId: 72,
          lessonTitle: 'Blood Flow Through the Heart',
          lessonKey: key,
          interactiveLessonNumber: interactiveLessonNumbers[key],
          onSignedOut: () => fail('Unexpected sign out'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(AiTutorLauncher), findsOneWidget);
      expect(find.byKey(const ValueKey('open-interactive-cardiovascular-lesson')),
          findsOneWidget);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.byType(FlowReview), findsOneWidget);
      expect(aiTutorContext.value['lesson_key'], key);
      expect(aiTutorContext.value['tab'], 'review');
      await tester.tap(find.byTooltip('AI Tutor'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Send'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(aiTutorContext.value, isEmpty);
    }, () => MockClient((request) async {
      expect(request.url.path, '/learning/lessons/72');
      return http.Response(jsonEncode({
        'id': 72,
        'lesson_key': key,
        'title': 'Blood Flow Through the Heart',
        'can_open': true,
        'is_available': true,
        'sections': [{'key': 'overview'}],
      }), 200, headers: {'content-type': 'application/json'});
    }));
  });
}
