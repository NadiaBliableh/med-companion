// اختبار شاشتَي إنشاء الحساب وتأكيد الرمز مع خادم وهمي (لا شبكة).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/auth/verify_code_screen.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/main.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/services/auth_service.dart';

const _password = 'mango river window lamp 42';

Widget _app(Widget home) => MaterialApp(home: home);

Future<void> _fillForm(WidgetTester tester) async {
  final fields = find.byType(TextFormField);
  // الترتيب على الشاشة: الاسم، الإيميل، الجوال، [السنة: قائمة]، الجامعة، كلمة السر، تأكيدها
  await tester.enterText(fields.at(0), 'Sara Khalil');
  await tester.enterText(fields.at(1), 'sara@example.com');
  await tester.enterText(fields.at(2), '0599123456');
  await tester.enterText(fields.at(4), _password);
  await tester.enterText(fields.at(5), _password);
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    appLanguage.value = 'en';
    AuthService.accessToken = null;
  });

  testWidgets('sign-up form has the new fields and keeps the old ones',
      (tester) async {
    await tester.pumpWidget(_app(const CreateAccountScreen()));
    expect(find.text('Full name'), findsOneWidget);
    expect(find.text('University email'), findsOneWidget);
    expect(find.text('Mobile number (e.g. 0599123456)'), findsOneWidget);
    expect(find.text('Study year'), findsOneWidget);
    expect(find.text('An-Najah National University'), findsOneWidget);
    expect(find.textContaining('phrase you can remember'), findsOneWidget);
    expect(find.textContaining('research (optional)'), findsOneWidget);
    expect(find.text('Sign up'), findsOneWidget);
  });

  testWidgets('nothing is sent without study year or terms', (tester) async {
    var calls = 0;
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const CreateAccountScreen()));
      await _fillForm(tester);
      await _tapVisible(tester, find.text('Sign up'));
      expect(find.text('Please choose your study year'), findsOneWidget);
      expect(calls, 0);
    }, () => MockClient((request) async {
          calls++;
          return http.Response('{}', 500);
        }));
  });

  testWidgets('valid form posts the new fields and opens the code screen',
      (tester) async {
    Map<String, dynamic>? sent;
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const CreateAccountScreen()));
      await _fillForm(tester);

      await _tapVisible(tester, find.byType(DropdownButtonFormField<String>));
      await tester.tap(find.text('Intern').last);
      await tester.pumpAndSettle();

      final boxes = find.byType(Checkbox);
      await _tapVisible(tester, boxes.at(0)); // terms
      await _tapVisible(tester, boxes.at(1)); // research consent
      await _tapVisible(tester, find.text('Sign up'));

      expect(sent, isNotNull);
      expect(sent!['full_name'], 'Sara Khalil');
      expect(sent!['email'], 'sara@example.com');
      expect(sent!['phone'], '0599123456');
      expect(sent!['study_year'], 'intern');
      expect(sent!['university'], 'An-Najah National University');
      expect(sent!['accept_terms'], true);
      expect(sent!['research_consent'], true);
      expect(sent!['preferred_language'], 'en');

      expect(find.byType(VerifyCodeScreen), findsOneWidget);
      expect(find.text('sara@example.com'), findsOneWidget);
      expect(find.textContaining('Resend in 1:00'), findsOneWidget);
      // لا توكن قبل تأكيد الرمز
      expect(AuthService.accessToken, isNull);
      await tester.pumpWidget(const SizedBox()); // يوقف العدّاد
    }, () => MockClient((request) async {
          expect(request.url.path, '/auth/signup');
          expect(request.headers['Accept-Language'], 'en');
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode({
                'status': 'pending_verification',
                'email': 'sara@example.com',
                'code_ttl_seconds': 600,
                'resend_after_seconds': 60,
              }),
              202,
              headers: {'content-type': 'application/json'});
        }));
  });

  testWidgets('server refusal is shown as the server wrote it', (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const CreateAccountScreen()));
      await _fillForm(tester);
      await _tapVisible(tester, find.byType(DropdownButtonFormField<String>));
      await tester.tap(find.text('Year 4').last);
      await tester.pumpAndSettle();
      await _tapVisible(tester, find.byType(Checkbox).at(0));
      await _tapVisible(tester, find.text('Sign up'));

      expect(find.text('The account could not be created with these details.'),
          findsOneWidget);
      expect(find.byType(VerifyCodeScreen), findsNothing);
    }, () => MockClient((request) async => http.Response(
            jsonEncode({
              'detail': 'The account could not be created with these details.'
            }),
            409,
            headers: {
              'content-type': 'application/json',
              'x-error-code': 'signup_failed'
            })));
  });

  testWidgets('code screen: wrong code message, countdown, resend',
      (tester) async {
    final paths = <String>[];
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const VerifyCodeScreen(
          email: 'sara@example.com', resendAfterSeconds: 3)));

      // أقل من 6 أرقام: لا طلب
      await tester.enterText(find.byType(TextFormField), '123');
      await _tapVisible(tester, find.text('Confirm and create account'));
      expect(find.text('Enter the 6-digit code'), findsOneWidget);
      expect(paths, isEmpty);

      // الحقل يقبل الأرقام فقط وبحد 6
      await tester.enterText(find.byType(TextFormField), '12ab34567');
      expect(
          tester.widget<TextFormField>(find.byType(TextFormField)).controller!.text,
          '123456');

      await _tapVisible(tester, find.text('Confirm and create account'));
      expect(paths, ['/auth/signup/verify']);
      expect(find.text('The code is not correct.'), findsOneWidget);
      expect(AuthService.accessToken, isNull);

      // إعادة الإرسال مقفلة حتى ينتهي العدّاد
      expect(find.textContaining('Resend in 0:0'), findsOneWidget);
      await tester.tap(find.textContaining('Resend in'));
      await tester.pump();
      expect(paths, ['/auth/signup/verify']);

      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Resend code'), findsOneWidget);
      await tester.tap(find.text('Resend code'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(paths.last, '/auth/signup/resend');
      expect(find.textContaining('Resend in 1:00'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }, () => MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path == '/auth/signup/verify') {
            return http.Response(
                jsonEncode({'detail': 'The code is not correct.'}), 400,
                headers: {
                  'content-type': 'application/json',
                  'x-error-code': 'code_invalid'
                });
          }
          return http.Response(
              jsonEncode({
                'status': 'pending_verification',
                'email': 'sara@example.com',
                'code_ttl_seconds': 600,
                'resend_after_seconds': 60,
              }),
              200,
              headers: {'content-type': 'application/json'});
        }));
  });

  testWidgets('Arabic: new labels are translated and study years say امتياز',
      (tester) async {
    appLanguage.value = 'ar';
    await tester.pumpWidget(_app(const Directionality(
        textDirection: TextDirection.rtl, child: CreateAccountScreen())));
    expect(find.text('السنة الدراسية'), findsOneWidget);
    expect(find.textContaining('رقم الجوال'), findsOneWidget);
    await _tapVisible(tester, find.byType(DropdownButtonFormField<String>));
    expect(find.text('امتياز'), findsWidgets);
    expect(find.text('السنة الأولى'), findsWidgets);
  });

  test('every request carries Accept-Language = the current app language',
      () async {
    final seen = <String, String?>{};
    final bodies = <String, Map<String, dynamic>>{};
    final client = MockClient((request) async {
      seen[request.url.path] = request.headers['Accept-Language'];
      if (request.method == 'POST' && request.body.isNotEmpty) {
        bodies[request.url.path] =
            jsonDecode(request.body) as Map<String, dynamic>;
      }
      const json = {'content-type': 'application/json'};
      switch (request.url.path) {
        case '/auth/signup/verify':
          return http.Response(jsonEncode({'access_token': 't' * 43}), 201,
              headers: json);
        case '/auth/login':
          return http.Response(jsonEncode({'access_token': 't' * 43}), 200,
              headers: json);
        case '/auth/signup/resend':
          return http.Response(jsonEncode({'resend_after_seconds': 60}), 200,
              headers: json);
        default:
          return http.Response(jsonEncode({'cases': []}), 200, headers: json);
      }
    });

    appLanguage.value = 'ar';
    await http.runWithClient(() async {
      await AuthService.verifySignup(email: 'sara@example.com', code: '123456');
      await AuthService.resendSignupCode(email: 'sara@example.com');
    }, () => client);
    final api = ProfileApi(
        baseUrl: 'http://server.test',
        readToken: () async => 't' * 43,
        clearToken: () async {},
        client: client);
    await api.getJson('/osce/cases');
    expect(seen['/auth/signup/verify'], 'ar');
    expect(seen['/auth/signup/resend'], 'ar');
    expect(seen['/osce/cases'], 'ar');
    // اللغة في الترويسة فقط، لا في جسم الطلب
    expect(bodies['/auth/signup/verify']!.containsKey('lang'), isFalse);
    expect(bodies['/auth/signup/resend']!.containsKey('lang'), isFalse);

    // تغيير لغة التطبيق يغيّر الترويسة في الطلب التالي مباشرة
    appLanguage.value = 'en';
    await http.runWithClient(
        () => AuthService.login(
            identifier: 'sara@example.com', password: _password),
        () => client);
    await api.postJson('/learning/lessons/1/progress',
        body: const {'status': 'completed'});
    expect(seen['/auth/login'], 'en');
    expect(seen['/learning/lessons/1/progress'], 'en');
  });

  test('server address: production unless API_BASE_URL is given', () {
    expect(AuthService.baseUrl,
        'https://medcompanion-najah.austriaeast.cloudapp.azure.com');
  });
}
