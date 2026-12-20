import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/profile/profile_screen.dart';

/// خادم وهمي للملف الشخصي: streak يومان، ويوم أمس "studied" بلا وقت تركيز (نشاط ECG مثلًا).
ProfileApi _api(String lang) => ProfileApi(
      baseUrl: 'http://fake',
      readToken: () async => 'test-token-0123456789abcdef',
      clearToken: () async {},
      client: MockClient((req) async {
        final body = req.url.path.endsWith('/profile-overview')
            ? {
                'profile': {'full_name': 'Test Student', 'study_year': 'year_3', 'preferred_language': lang},
                'stats': {'current_streak_days': 2, 'total_study_seconds': 600, 'overall_progress_percentage': 0},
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

Future<void> _pump(WidgetTester tester, String lang) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: ProfileScreen(api: _api(lang), onSignedOut: () {})));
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

  testWidgets('streak tooltip explains it counts any study activity (English)', (tester) async {
    await _pump(tester, 'en');
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('streak-info')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Counts any study activity'), findsOneWidget);
    expect(_dots(tester), 2); // أمس (نشاط بلا تركيز) واليوم
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('streak tooltip in Arabic, RTL', (tester) async {
    await _pump(tester, 'ar');
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('streak-info')))),
        TextDirection.rtl);
    await tester.tap(find.byKey(const ValueKey('streak-info')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('يُحتسب أيّ نشاط دراسي'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });
}
