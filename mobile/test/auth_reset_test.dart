// اختبار «نسيت كلمة السر» (الإيميل ثم الرمز + كلمة سر جديدة) مع خادم وهمي.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/auth/forgot_password_screen.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/main.dart';
import 'package:mobile/services/auth_service.dart';

const _newPassword = 'purple candle seven forest 81';
const _json = {'content-type': 'application/json; charset=utf-8'};

Widget _app(Widget home) => MaterialApp(home: home);

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

http.Response _ok(Map<String, dynamic> body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: _json);

http.Response _refusal(int status, String detail, String code) =>
    http.Response.bytes(utf8.encode(jsonEncode({'detail': detail})), status,
        headers: {..._json, 'x-error-code': code});

final _sent = _ok({
  'status': 'code_sent_if_registered',
  'code_ttl_seconds': 600,
  'resend_after_seconds': 3,
});

void main() {
  setUp(() {
    appLanguage.value = 'en';
    AuthService.accessToken = null;
  });

  testWidgets('login screen: Forgot password opens the screen with the e-mail',
      (tester) async {
    await tester.pumpWidget(_app(const LoginScreen()));
    await tester.enterText(
        find.byType(TextFormField).at(0), 'sara@example.com');
    await _tapVisible(tester, find.text('Forgot password?'));

    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
    expect(find.text('Forgot password'), findsOneWidget);
    expect(find.text('Send code'), findsOneWidget);
    expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField))
            .controller!
            .text,
        'sara@example.com');
    expect(find.text('Password recovery will be added later.'), findsNothing);
  });

  testWidgets('a phone number typed on the login screen is not carried over',
      (tester) async {
    await tester.pumpWidget(
        _app(const ForgotPasswordScreen(initialEmail: '0599123456')));
    expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField))
            .controller!
            .text,
        '');
  });

  testWidgets('step 1: e-mail is validated, then the code screen opens',
      (tester) async {
    final requests = <http.Request>[];
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const ForgotPasswordScreen()));

      await _tapVisible(tester, find.text('Send code'));
      expect(find.text('Please enter your email'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'sara@');
      await _tapVisible(tester, find.text('Send code'));
      expect(find.text('Enter a valid email address'), findsOneWidget);
      expect(requests, isEmpty);

      await tester.enterText(find.byType(TextFormField), ' sara@example.com ');
      await _tapVisible(tester, find.text('Send code'));

      expect(requests.single.url.path, '/auth/password/forgot');
      expect(requests.single.headers['Accept-Language'], 'en');
      expect(jsonDecode(requests.single.body), {'email': 'sara@example.com'});
      expect(find.byType(ResetPasswordScreen), findsOneWidget);
      expect(find.text('sara@example.com'), findsOneWidget);
      // لا تأكيد أن للإيميل حسابًا
      expect(find.textContaining('If this e-mail has an account'),
          findsOneWidget);
      expect(find.textContaining('Resend in 0:0'), findsOneWidget);
      await tester.pumpWidget(const SizedBox()); // يوقف العدّاد
    }, () => MockClient((request) async {
          requests.add(request);
          return _sent;
        }));
  });

  testWidgets('step 1: too many requests shows the server message',
      (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(
          _app(const ForgotPasswordScreen(initialEmail: 'sara@example.com')));
      await _tapVisible(tester, find.text('Send code'));
      expect(find.text('Too many requests from this connection.'),
          findsOneWidget);
      expect(find.byType(ResetPasswordScreen), findsNothing);
    },
        () => MockClient((request) async => _refusal(
            429, 'Too many requests from this connection.',
            'reset_rate_limited')));
  });

  testWidgets('step 2: local checks, server refusals, resend, success',
      (tester) async {
    final bodies = <String, List<Map<String, dynamic>>>{};
    var answer = _refusal(400, 'The code is not correct.', 'code_invalid');

    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const LoginScreen()));
      await tester.enterText(
          find.byType(TextFormField).at(0), 'sara@example.com');
      await _tapVisible(tester, find.text('Forgot password?'));
      await _tapVisible(tester, find.text('Send code'));
      expect(find.byType(ResetPasswordScreen), findsOneWidget);

      Finder field(int i) => find.descendant(
          of: find.byType(ResetPasswordScreen),
          matching: find.byType(TextFormField)).at(i);

      // فحوص محلية: لا طلب
      await _tapVisible(tester, find.text('Change password'));
      expect(find.text('Enter the 6-digit code'), findsOneWidget);
      expect(find.text('Password must be between 15 and 128 characters'),
          findsOneWidget);
      await tester.enterText(field(0), '12ab34567');
      expect(tester.widget<TextFormField>(field(0)).controller!.text, '123456');
      await tester.enterText(field(1), _newPassword);
      await tester.enterText(field(2), 'something else entirely');
      await _tapVisible(tester, find.text('Change password'));
      expect(find.text('Passwords do not match'), findsOneWidget);
      expect(bodies['/auth/password/reset'], isNull);

      // رمز خاطئ: رسالة الخادم
      await tester.enterText(field(2), _newPassword);
      await _tapVisible(tester, find.text('Change password'));
      expect(bodies['/auth/password/reset']!.last, {
        'email': 'sara@example.com',
        'code': '123456',
        'new_password': _newPassword,
      });
      expect(find.text('The code is not correct.'), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(ResetPasswordScreen)))
          .clearSnackBars();
      await tester.pumpAndSettle();

      // كلمة سر مرفوضة من الخادم (مسرّبة): تظهر رسالته
      answer = _refusal(
          422, 'This password appeared in a data breach.', 'password_pwned');
      await _tapVisible(tester, find.text('Change password'));
      expect(find.text('This password appeared in a data breach.'),
          findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(ResetPasswordScreen)))
          .clearSnackBars();
      await tester.pumpAndSettle();

      // إعادة الإرسال بعد انتهاء العدّاد
      await tester.pump(const Duration(seconds: 4));
      await _tapVisible(tester, find.text('Resend code'));
      expect(bodies['/auth/password/forgot']!.length, 2);
      expect(find.text('We sent a new code to your e-mail.'), findsOneWidget);
      expect(tester.widget<TextFormField>(field(0)).controller!.text, '');
      ScaffoldMessenger.of(tester.element(find.byType(ResetPasswordScreen)))
          .clearSnackBars();
      await tester.pumpAndSettle();

      // نجاح: رجوع لشاشة الدخول مع رسالة، بلا توكن
      answer = _ok({'status': 'password_changed'});
      await tester.enterText(field(0), '654321');
      await _tapVisible(tester, find.text('Change password'));
      expect(find.byType(ResetPasswordScreen), findsNothing);
      expect(find.byType(ForgotPasswordScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(
          find.text('Your password was changed. Log in with the new password.'),
          findsOneWidget);
      expect(AuthService.accessToken, isNull);
    }, () => MockClient((request) async {
          bodies.putIfAbsent(request.url.path, () => []).add(
              jsonDecode(request.body) as Map<String, dynamic>);
          return request.url.path == '/auth/password/forgot' ? _sent : answer;
        }));
  });

  testWidgets('Arabic: screens are translated and the request says ar',
      (tester) async {
    appLanguage.value = 'ar';
    String? language;
    await http.runWithClient(() async {
      await tester.pumpWidget(_app(const Directionality(
          textDirection: TextDirection.rtl,
          child: ForgotPasswordScreen(initialEmail: 'sara@example.com'))));
      expect(find.text('نسيت كلمة السر'), findsOneWidget);
      await _tapVisible(tester, find.text('إرسال الرمز'));
      expect(language, 'ar');
      expect(find.text('كلمة سر جديدة'), findsOneWidget);
      expect(find.text('تغيير كلمة السر'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }, () => MockClient((request) async {
          language = request.headers['Accept-Language'];
          return _sent;
        }));
  });
}
