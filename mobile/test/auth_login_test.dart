// اختبار شاشة الدخول مع خادم وهمي (لا شبكة).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/main.dart';
import 'package:mobile/services/auth_service.dart';

const _password = 'mango river window lamp 42';

Widget _app(Widget home) => MaterialApp(home: home);

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

http.Response _refusal(int status, String detail, String code,
        {String? retryAfter}) =>
    http.Response.bytes(utf8.encode(jsonEncode({'detail': detail})), status,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'x-error-code': code,
          'retry-after': ?retryAfter,
        });

void main() {
  setUp(() {
    appLanguage.value = 'en';
    AuthService.accessToken = null;
  });

  testWidgets('one field for e-mail or phone, autofill, no Remember me',
      (tester) async {
    await tester.pumpWidget(_app(const LoginScreen()));

    expect(find.text('Email or phone number'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Remember me'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    // الباقي كما كان
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('Log in'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    expect(
        find.ancestor(of: fields.at(0), matching: find.byType(AutofillGroup)),
        findsOneWidget);
    expect(
        find.ancestor(of: fields.at(1), matching: find.byType(AutofillGroup)),
        findsOneWidget);
    expect(
        tester.widget<TextField>(fields.at(0)).autofillHints,
        containsAll(<String>[
          AutofillHints.username,
          AutofillHints.email,
          AutofillHints.telephoneNumber
        ]));
    expect(tester.widget<TextField>(fields.at(1)).autofillHints,
        [AutofillHints.password]);
  });

  testWidgets('nothing is sent for an empty or malformed identifier',
      (tester) async {
    var requests = 0;
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const LoginScreen()));
      final fields = find.byType(TextFormField);

      await _tapVisible(tester, find.text('Log in'));
      expect(find.text('Please enter your email or phone number'),
          findsOneWidget);
      expect(find.text('Please enter your password'), findsOneWidget);

      await tester.enterText(fields.at(1), _password);
      for (final bad in ['sara', 'sara@', '12345', 'a b@c.d']) {
        await tester.enterText(fields.at(0), bad);
        await _tapVisible(tester, find.text('Log in'));
        expect(find.text('Enter a valid email or phone number'), findsOneWidget,
            reason: bad);
      }
      expect(requests, 0);
    }, () => MockClient((request) async {
          requests++;
          return http.Response('{}', 500);
        }));
  });

  testWidgets('e-mail or phone is sent as identifier with client=app',
      (tester) async {
    final sent = <Map<String, dynamic>>[];
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const LoginScreen()));
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(1), _password);

      for (final typed in [
        ' sara@example.com ',
        '0599123456',
        '+970 599 123 456'
      ]) {
        await tester.enterText(fields.at(0), typed);
        await _tapVisible(tester, find.text('Log in'));
        expect(sent.last['identifier'], typed.trim());
        expect(sent.last['password'], _password);
        expect(sent.last['client'], 'app');
        expect(sent.last.containsKey('email'), isFalse);
        // رسالة الخادم العامة تظهر كما هي
        expect(find.text('The details are not correct.'), findsOneWidget);
        expect(AuthService.accessToken, isNull);
        ScaffoldMessenger.of(tester.element(find.byType(LoginScreen)))
            .clearSnackBars();
        await tester.pumpAndSettle();
      }
      expect(sent.length, 3);
    }, () => MockClient((request) async {
          expect(request.url.path, '/auth/login');
          expect(request.headers['Accept-Language'], 'en');
          sent.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _refusal(
              401, 'The details are not correct.', 'invalid_credentials');
        }));
  });

  testWidgets('too many attempts: the server message is shown', (tester) async {
    appLanguage.value = 'ar';
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const Directionality(
          textDirection: TextDirection.rtl, child: LoginScreen())));
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'sara@example.com');
      await tester.enterText(fields.at(1), _password);
      // الواجهة بالعربي: الزر مترجم.
      await _tapVisible(tester, find.text('تسجيل الدخول'));
      expect(find.text('محاولات دخول كثيرة. حاول مرة أخرى بعد قليل.'),
          findsOneWidget);
    }, () => MockClient((request) async {
          expect(request.headers['Accept-Language'], 'ar');
          return _refusal(429, 'محاولات دخول كثيرة. حاول مرة أخرى بعد قليل.',
              'login_rate_limited',
              retryAfter: '600');
        }));
  });

  test('AuthService.login: token kept on success, code and Retry-After on 429',
      () async {
    await http.runWithClient(() async {
      final data = await AuthService.login(
          identifier: '0599123456', password: _password);
      expect(data['access_token'], 't' * 43);
      expect(AuthService.accessToken, 't' * 43);
    },
        () => MockClient((request) async => http.Response(
            jsonEncode({'access_token': 't' * 43, 'token_type': 'bearer'}),
            200,
            headers: {'content-type': 'application/json'})));

    AuthService.accessToken = null;
    await http.runWithClient(() async {
      try {
        await AuthService.login(identifier: 'a@b.co', password: 'x');
        fail('should throw');
      } on AuthException catch (e) {
        expect(e.code, 'login_rate_limited');
        expect(e.retryAfterSeconds, 600);
        expect(e.toString(), 'Too many sign-in attempts.');
      }
      expect(AuthService.accessToken, isNull);
    },
        () => MockClient((request) async => _refusal(
            429, 'Too many sign-in attempts.', 'login_rate_limited',
            retryAfter: '600')));
  });

  testWidgets('Continue with Google says "Coming soon" in the app language',
      (tester) async {
    await tester.pumpWidget(_app(const LoginScreen()));
    await _tapVisible(tester, find.text('Continue with Google'));
    expect(find.text('Coming soon'), findsOneWidget);
    expect(find.text('Google sign-in will be connected later.'), findsNothing);

    appLanguage.value = 'ar';
    await tester.pumpWidget(_app(const Directionality(
        key: ValueKey('ar'),
        textDirection: TextDirection.rtl,
        child: LoginScreen())));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await _tapVisible(tester, find.text('المتابعة باستخدام Google'));
    expect(find.text('قريباً'), findsOneWidget);

    // نفس الزر في شاشة إنشاء الحساب
    appLanguage.value = 'en';
    await tester.pumpWidget(_app(const CreateAccountScreen()));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await _tapVisible(tester, find.text('Continue with Google'));
    expect(find.text('Coming soon'), findsOneWidget);
  });
}
