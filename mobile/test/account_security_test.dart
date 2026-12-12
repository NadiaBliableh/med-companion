// اختبار «الحساب والأمان» (كلمة السر، الإيميل برمز، الجوال) مع خادم وهمي.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/profile/account_forms.dart';
import 'package:mobile/profile/account_security_screen.dart';
import 'package:mobile/profile/profile_api.dart';

const _old = 'mango river window lamp 42';
const _new = 'purple candle seven forest 81';
const _json = {'content-type': 'application/json; charset=utf-8'};

http.Response _ok(Map<String, dynamic> body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: _json);

http.Response _refusal(int status, String detail, String code,
        {String? retryAfter}) =>
    http.Response.bytes(utf8.encode(jsonEncode({'detail': detail})), status,
        headers: {
          ..._json,
          'x-error-code': code,
          'retry-after': ?retryAfter,
        });

Map<String, dynamic> _account({
  String email = 'sara@example.com',
  String? phone = '+970599123456',
  bool phoneVerified = true,
}) =>
    {
      'email': email,
      'email_verified': true,
      'phone': phone,
      'phone_verified': phoneVerified,
    };

/// خادم وهمي: يسجّل الطلبات ويردّ بما في [answers] حسب المسار.
class _Server {
  final requests = <http.Request>[];
  final answers = <String, http.Response Function(Map<String, dynamic> body)>{};
  var signedOut = 0;
  var tokenCleared = 0;

  late final api = ProfileApi(
    baseUrl: 'http://server.test',
    readToken: () async => 't' * 43,
    clearToken: () async => tokenCleared++,
    client: MockClient((request) async {
      requests.add(request);
      final body = request.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(request.body) as Map<String, dynamic>;
      final answer = answers[request.url.path];
      return answer == null ? _ok(_account()) : answer(body);
    }),
  );

  Map<String, dynamic> body(String path) => jsonDecode(
          requests.lastWhere((r) => r.url.path == path).body)
      as Map<String, dynamic>;

  int count(String path) => requests.where((r) => r.url.path == path).length;

  Widget app() => MaterialApp(
        home: AccountSecurityScreen(
            api: api, onSessionExpired: () => signedOut++),
      );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _field(Type screen, int i) => find
    .descendant(of: find.byType(screen), matching: find.byType(TextFormField))
    .at(i);

void main() {
  setUp(() => appLanguage.value = 'en');

  testWidgets('list: five rows with the current e-mail and phone',
      (tester) async {
    final server = _Server();
    await tester.pumpWidget(server.app());
    await tester.pumpAndSettle();

    expect(find.text('Account & security'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Phone number'), findsOneWidget);
    expect(find.text('Connected devices'), findsOneWidget);
    expect(find.text('Link a device'), findsOneWidget);
    expect(find.text('sara@example.com'), findsOneWidget);
    expect(find.text('+970599123456'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(5));
    // رقم مؤكَّد: بلا شارة
    expect(find.text('Not verified'), findsNothing);
    final request = server.requests.single;
    expect(request.url.path, '/auth/account');
    expect(request.headers['Authorization'], 'Bearer ${'t' * 43}');
    expect(request.headers['Accept-Language'], 'en');
  });

  testWidgets('an old account without a phone shows "Not added"',
      (tester) async {
    final server = _Server()
      ..answers['/auth/account'] = (_) => _ok(_account(phone: null));
    await tester.pumpWidget(server.app());
    await tester.pumpAndSettle();
    expect(find.text('Not added'), findsOneWidget);
    expect(find.text('Not verified'), findsNothing); // لا رقم، لا شارة
  });

  testWidgets('change password: local checks, wrong current, success',
      (tester) async {
    final server = _Server();
    const path = '/auth/account/password';
    server.answers[path] = (_) => _refusal(
        400, 'The current password is not correct.', 'current_password_wrong');
    await tester.pumpWidget(server.app());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Password'));
    expect(find.byType(ChangePasswordScreen), findsOneWidget);

    // فحوص محلية: لا طلب
    await _tap(tester, find.text('Save password'));
    expect(find.text('Enter your current password'), findsOneWidget);
    expect(find.text('Password must be between 15 and 128 characters'),
        findsOneWidget);
    await tester.enterText(_field(ChangePasswordScreen, 0), _old);
    await tester.enterText(_field(ChangePasswordScreen, 1), _old);
    await tester.enterText(_field(ChangePasswordScreen, 2), _old);
    await _tap(tester, find.text('Save password'));
    expect(
        find.text('The new password must be different from the current one'),
        findsOneWidget);
    await tester.enterText(_field(ChangePasswordScreen, 1), _new);
    await _tap(tester, find.text('Save password'));
    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(server.count(path), 0);

    // كلمة السر الحالية خاطئة: رسالة الخادم، والشاشة تبقى
    await tester.enterText(_field(ChangePasswordScreen, 2), _new);
    await _tap(tester, find.text('Save password'));
    expect(server.body(path), {'current_password': _old, 'new_password': _new});
    expect(find.text('The current password is not correct.'), findsOneWidget);
    expect(find.byType(ChangePasswordScreen), findsOneWidget);

    // محاولات كثيرة
    server.answers[path] = (_) => _refusal(
        429, 'Too many sign-in attempts.', 'login_rate_limited',
        retryAfter: '600');
    await _tap(tester, find.text('Save password'));
    expect(find.text('Too many sign-in attempts.'), findsOneWidget);

    // نجاح: رجوع للقائمة مع رسالة
    server.answers[path] = (_) => _ok({'status': 'password_changed'});
    await _tap(tester, find.text('Save password'));
    expect(find.byType(ChangePasswordScreen), findsNothing);
    expect(find.text('Change saved'), findsOneWidget);
    expect(server.signedOut, 0);
  });

  testWidgets('change e-mail: password + new e-mail, then the code',
      (tester) async {
    final server = _Server();
    server.answers['/auth/account/email'] = (body) => _ok({
          'status': 'pending_verification',
          'email': 'new@example.com',
          'code_ttl_seconds': 600,
          'resend_after_seconds': 3,
        });
    server.answers['/auth/account/email/verify'] =
        (_) => _refusal(400, 'The code is not correct.', 'code_invalid');
    server.answers['/auth/account/email/resend'] =
        (_) => _ok({'resend_after_seconds': 60});

    await tester.pumpWidget(server.app());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Email'));
    expect(find.byType(ChangeEmailScreen), findsOneWidget);
    expect(find.text('sara@example.com'), findsWidgets);

    // فحوص محلية
    await tester.enterText(_field(ChangeEmailScreen, 0), 'Sara@Example.com');
    await _tap(tester, find.text('Send code'));
    expect(find.text('This is already the e-mail of your account'),
        findsOneWidget);
    expect(find.text('Enter your current password'), findsOneWidget);
    expect(server.count('/auth/account/email'), 0);

    await tester.enterText(_field(ChangeEmailScreen, 0), ' New@Example.com ');
    await tester.enterText(_field(ChangeEmailScreen, 1), _old);
    await _tap(tester, find.text('Send code'));
    expect(server.body('/auth/account/email'),
        {'current_password': _old, 'new_email': 'New@Example.com'});

    // الخطوة 2: الرمز
    expect(find.text('We sent a 6-digit code to'), findsOneWidget);
    expect(find.text('new@example.com'), findsOneWidget);
    expect(find.textContaining('Resend in 0:0'), findsOneWidget);
    await _tap(tester, find.text('Confirm and change e-mail'));
    expect(find.text('Enter the 6-digit code'), findsOneWidget);
    await tester.enterText(_field(ChangeEmailScreen, 0), '12ab34567');
    await _tap(tester, find.text('Confirm and change e-mail'));
    expect(server.body('/auth/account/email/verify'), {'code': '123456'});
    expect(find.text('The code is not correct.'), findsOneWidget);
    expect(find.byType(ChangeEmailScreen), findsOneWidget);

    // إعادة الإرسال بعد العدّاد (بلا كلمة سر)
    await tester.pump(const Duration(seconds: 4));
    await _tap(tester, find.text('Resend code'));
    expect(server.requests.last.url.path, '/auth/account/email/resend');
    expect(server.requests.last.body, isEmpty);
    expect(find.textContaining('Resend in 1:00'), findsOneWidget);

    // رمز صحيح: القائمة تعرض الإيميل الجديد
    server.answers['/auth/account/email/verify'] =
        (_) => _ok(_account(email: 'new@example.com'));
    await tester.enterText(_field(ChangeEmailScreen, 0), '654321');
    await _tap(tester, find.text('Confirm and change e-mail'));
    expect(find.byType(ChangeEmailScreen), findsNothing);
    expect(find.text('new@example.com'), findsOneWidget);
    expect(find.text('sara@example.com'), findsNothing);
    expect(find.text('Change saved'), findsOneWidget);
  });

  testWidgets('change e-mail: server refusals stay on step 1', (tester) async {
    final server = _Server();
    server.answers['/auth/account/email'] =
        (_) => _refusal(409, 'This e-mail cannot be used.', 'email_change_failed');
    await tester.pumpWidget(server.app());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Email'));
    await tester.enterText(_field(ChangeEmailScreen, 0), 'taken@example.com');
    await tester.enterText(_field(ChangeEmailScreen, 1), _old);
    await _tap(tester, find.text('Send code'));
    expect(find.text('This e-mail cannot be used.'), findsOneWidget);
    expect(find.text('Send code'), findsOneWidget);
    expect(find.text('We sent a 6-digit code to'), findsNothing);
  });

  testWidgets('change phone: validation, refusal, success', (tester) async {
    final server = _Server();
    const path = '/auth/account/phone';
    server.answers[path] = (_) => _refusal(
        409, 'This phone number cannot be used.', 'phone_change_failed');
    await tester.pumpWidget(server.app());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Phone number'));
    expect(find.byType(ChangePhoneScreen), findsOneWidget);
    expect(find.text('+970599123456'), findsWidgets);

    await tester.enterText(_field(ChangePhoneScreen, 0), '0599');
    await _tap(tester, find.text('Save number'));
    expect(find.text('Enter a valid phone number'), findsOneWidget);
    expect(find.text('Enter your current password'), findsOneWidget);
    expect(server.count(path), 0);

    await tester.enterText(_field(ChangePhoneScreen, 0), ' 0599 700 499 ');
    await tester.enterText(_field(ChangePhoneScreen, 1), _old);
    await _tap(tester, find.text('Save number'));
    expect(server.body(path),
        {'current_password': _old, 'phone': '0599 700 499'});
    expect(find.text('This phone number cannot be used.'), findsOneWidget);

    server.answers[path] =
        (_) => _ok(_account(phone: '+970599700499', phoneVerified: false));
    await _tap(tester, find.text('Save number'));
    expect(find.byType(ChangePhoneScreen), findsNothing);
    expect(find.text('+970599700499'), findsOneWidget);
    expect(find.text('Change saved'), findsOneWidget);
    // الرقم الجديد غير مؤكَّد: شارة صغيرة بجانبه، بلا زر تحقق
    expect(find.text('Not verified'), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'Verify'), findsNothing);
  });

  testWidgets('expired session: token cleared and the app signs out',
      (tester) async {
    final server = _Server();
    server.answers['/auth/account/phone'] =
        (_) => http.Response('{"detail":"Invalid or expired session."}', 401);
    await tester.pumpWidget(server.app());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Phone number'));
    await tester.enterText(_field(ChangePhoneScreen, 0), '0599700499');
    await tester.enterText(_field(ChangePhoneScreen, 1), _old);
    await _tap(tester, find.text('Save number'));
    expect(server.tokenCleared, 1);
    expect(server.signedOut, 1);
    expect(find.byType(ChangePhoneScreen), findsNothing);
  });

  testWidgets('Arabic: titles and rows are translated', (tester) async {
    appLanguage.value = 'ar';
    final server = _Server();
    await tester.pumpWidget(server.app());
    await tester.pumpAndSettle();
    expect(find.text('الحساب والأمان'), findsOneWidget);
    expect(find.text('كلمة السر'), findsOneWidget);
    expect(find.text('البريد الإلكتروني'), findsOneWidget);
    expect(find.text('رقم الجوال'), findsOneWidget);
    expect(server.requests.single.headers['Accept-Language'], 'ar');
    expect(find.text('غير متحقق'), findsNothing);
    await _tap(tester, find.text('كلمة السر'));
    expect(find.text('تغيير كلمة السر'), findsOneWidget);
    expect(find.text('كلمة السر الحالية'), findsOneWidget);
  });
}
