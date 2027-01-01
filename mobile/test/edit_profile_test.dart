// I-765: اسم أطول من 150 حرفًا لا يصل الخادم، فلا يظهر نص خطئه الخام بالإنجليزية.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/profile/edit_profile_screen.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/profile/student_profile.dart';

void main() {
  late List<Map<String, dynamic>> sent;

  setUp(() {
    appLanguage.value = 'ar';
    sent = [];
  });
  tearDown(() => appLanguage.value = 'en');

  ProfileApi api() => ProfileApi(
        baseUrl: 'http://server.test',
        readToken: () async => 't',
        clearToken: () async {},
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          sent.add(body);
          return http.Response.bytes(
              utf8.encode(jsonEncode({
                'full_name': body['full_name'] ?? 'سارة',
                'email': 's@example.com',
                'preferred_language': 'ar',
              })),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );

  Widget screen() => MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: EditProfileScreen(
            api: api(),
            profile: const StudentProfile(fullName: 'سارة', email: 's@example.com', preferredLanguage: 'ar'),
            onSessionExpired: () {},
          ),
        ),
      );

  final fields = find.byType(TextFormField);

  testWidgets('typing or pasting a very long name stops at 150 letters, and it is saved', (tester) async {
    await tester.pumpWidget(screen());
    await tester.enterText(fields.at(0), 'س' * 400);
    await tester.pump();
    expect(tester.widget<TextFormField>(fields.at(0)).controller!.text.length, profileNameMax);

    await tester.tap(find.byType(ElevatedButton).first);
    await tester.pumpAndSettle();
    expect(sent.single['full_name'], 'س' * 150);
    expect(find.textContaining('full_name'), findsNothing);
    expect(find.textContaining('Value error'), findsNothing);
  });

  testWidgets('a name set longer than the limit is refused in the app language, with no request', (tester) async {
    await tester.pumpWidget(screen());
    tester.widget<TextFormField>(fields.at(0)).controller!.text = 'س' * 151; // بلا لوحة مفاتيح
    await tester.tap(find.byType(ElevatedButton).first);
    await tester.pumpAndSettle();
    expect(find.text('الاسم طويل: 150 حرفًا على الأكثر'), findsOneWidget);
    expect(sent, isEmpty);

    appLanguage.value = 'en';
    await tester.pumpWidget(screen());
    await tester.pump();
    tester.widget<TextFormField>(fields.at(0)).controller!.text = 'a' * 151;
    await tester.tap(find.byType(ElevatedButton).first);
    await tester.pumpAndSettle();
    expect(find.text('The name is too long: 150 characters at most'), findsOneWidget);
  });

  testWidgets('the university field stops at 200 letters', (tester) async {
    await tester.pumpWidget(screen());
    await tester.enterText(fields.at(1), 'ج' * 500);
    await tester.pump();
    expect(tester.widget<TextFormField>(fields.at(1)).controller!.text.length, profileUniversityMax);
  });
}
