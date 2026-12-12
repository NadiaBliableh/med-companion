// اختبار «ربط نظارة أو محطة» مع خادم وهمي.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/profile/account_security_screen.dart';
import 'package:mobile/profile/pair_device_screen.dart';
import 'package:mobile/profile/profile_api.dart';

const _json = {'content-type': 'application/json; charset=utf-8'};

http.Response _ok(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: _json);

http.Response _refusal(int status, String detail, String code,
        {String? retryAfter}) =>
    http.Response.bytes(utf8.encode(jsonEncode({'detail': detail})), status,
        headers: {
          ..._json,
          'x-error-code': code,
          'retry-after': ?retryAfter,
        });

Map<String, dynamic> _request({String status = ''}) => {
      if (status.isNotEmpty) 'status': status,
      'user_code': 'BCDF-GHJK',
      'device_label': 'Quest Browser',
      'requested_at': DateTime(2026, 12, 11, 19, 5).toUtc().toIso8601String(),
      'expires_in': 560,
    };

class _Server {
  final requests = <http.Request>[];
  final answers = <String, http.Response Function()>{};
  var signedOut = 0;
  var tokenCleared = 0;

  late final api = ProfileApi(
    baseUrl: 'http://server.test',
    readToken: () async => 't' * 43,
    clearToken: () async => tokenCleared++,
    client: MockClient((request) async {
      requests.add(request);
      final path = request.url.path;
      final answer = answers[path];
      if (answer != null) return answer();
      if (path == '/auth/account') {
        return _ok({
          'email': 'sara@example.com',
          'email_verified': true,
          'phone': '+970599123456',
          'phone_verified': true,
        });
      }
      if (path == '/auth/device/lookup') return _ok(_request());
      if (path == '/auth/device/approve') return _ok(_request(status: 'approved'));
      if (path == '/auth/device/deny') return _ok(_request(status: 'denied'));
      return http.Response('not found', 404);
    }),
  );

  int count(String path) => requests.where((r) => r.url.path == path).length;

  Map<String, dynamic> body(String path) =>
      jsonDecode(requests.lastWhere((r) => r.url.path == path).body)
          as Map<String, dynamic>;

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

Future<_Server> _open(WidgetTester tester, {String row = 'ربط نظارة أو محطة'}) async {
  final server = _Server();
  await tester.pumpWidget(server.app());
  await tester.pumpAndSettle();
  await _tap(tester, find.text(row));
  return server;
}

Future<void> _typeCode(WidgetTester tester, String code,
    {String button = 'متابعة'}) async {
  await tester.enterText(find.byType(TextFormField), code);
  await _tap(tester, find.text(button));
}

void main() {
  setUp(() => appLanguage.value = 'ar');

  testWidgets('fifth row opens the screen; a short code is not sent',
      (tester) async {
    final server = await _open(tester);

    expect(find.byType(PairDeviceScreen), findsOneWidget);
    expect(find.text('كود الربط'), findsOneWidget);

    await _typeCode(tester, 'bcdf');
    expect(find.text('الكود 8 أحرف'), findsOneWidget);
    expect(server.count('/auth/device/lookup'), 0);
  });

  testWidgets('code is upper-cased; digits are not accepted by the field',
      (tester) async {
    await _open(tester);
    await tester.enterText(find.byType(TextFormField), 'bcdf-ghjk');
    await tester.pump();
    expect(find.text('BCDF-GHJK'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'bc1f-gh2k');
    await tester.pump();
    expect(find.text('BCDF-GHJK'), findsNothing);
  });

  testWidgets('enter code -> device name and time -> approve -> success',
      (tester) async {
    final server = await _open(tester);

    await _typeCode(tester, 'bcdf ghjk');
    expect(server.body('/auth/device/lookup'), {'user_code': 'BCDF GHJK'});
    // الخطوة 2: اسم الجهاز ووقت الطلب قبل أي موافقة.
    expect(find.text('Quest Browser'), findsOneWidget);
    expect(find.text('19:05'), findsOneWidget);
    expect(find.text('BCDF-GHJK'), findsOneWidget);
    expect(find.text('موافق'), findsOneWidget);
    expect(find.text('رفض'), findsOneWidget);
    expect(server.count('/auth/device/approve'), 0);

    await _tap(tester, find.text('موافق'));
    expect(server.count('/auth/device/approve'), 1);
    expect(server.count('/auth/device/deny'), 0);
    expect(server.body('/auth/device/approve'), {'user_code': 'BCDF GHJK'});
    expect(find.text('تم الربط'), findsOneWidget);

    await _tap(tester, find.text('تم'));
    expect(find.byType(PairDeviceScreen), findsNothing);
    expect(find.text('الحساب والأمان'), findsOneWidget);
    // الرجوع لا يعرض «تم حفظ التغيير» (لم يتغيّر شيء في بيانات الحساب).
    expect(find.text('تم حفظ التغيير'), findsNothing);
  });

  testWidgets('deny: the device is refused and nothing is approved',
      (tester) async {
    final server = await _open(tester);

    await _typeCode(tester, 'BCDF-GHJK');
    await _tap(tester, find.text('رفض'));

    expect(server.count('/auth/device/deny'), 1);
    expect(server.count('/auth/device/approve'), 0);
    expect(find.text('تم رفض الطلب'), findsOneWidget);
    expect(find.text('تم الربط'), findsNothing);
  });

  testWidgets('wrong code: the server message is shown, still on step 1',
      (tester) async {
    final server = await _open(tester);
    server.answers['/auth/device/lookup'] = () => _refusal(
        400, 'الكود غير صحيح أو انتهت صلاحيته.', 'pairing_code_invalid');

    await _typeCode(tester, 'ZZZZ-ZZZZ');

    expect(find.text('الكود غير صحيح أو انتهت صلاحيته.'), findsOneWidget);
    expect(find.text('كود الربط'), findsOneWidget);
    expect(find.text('موافق'), findsNothing);
  });

  testWidgets('too many wrong codes: the 429 message is shown', (tester) async {
    final server = await _open(tester);
    server.answers['/auth/device/lookup'] = () => _refusal(
        429, 'محاولات كثيرة. يرجى المحاولة مرة أخرى بعد قليل.',
        'pairing_rate_limited',
        retryAfter: '840');

    await _typeCode(tester, 'BCDF-GHJK');

    expect(find.text('محاولات كثيرة. يرجى المحاولة مرة أخرى بعد قليل.'),
        findsOneWidget);
    expect(find.text('موافق'), findsNothing);
  });

  testWidgets('code expired between the two steps: back to entering a code',
      (tester) async {
    final server = await _open(tester);
    await _typeCode(tester, 'BCDF-GHJK');
    server.answers['/auth/device/approve'] = () => _refusal(
        400, 'الكود غير صحيح أو انتهت صلاحيته.', 'pairing_code_invalid');

    await _tap(tester, find.text('موافق'));

    expect(find.text('الكود غير صحيح أو انتهت صلاحيته.'), findsOneWidget);
    expect(find.text('كود الربط'), findsOneWidget);
    expect(find.text('تم الربط'), findsNothing);
  });

  testWidgets('expired session: back to the start and the app is told',
      (tester) async {
    final server = await _open(tester);
    server.answers['/auth/device/lookup'] =
        () => http.Response('{"detail":"x"}', 401, headers: _json);

    await _typeCode(tester, 'BCDF-GHJK');

    expect(server.tokenCleared, 1);
    expect(server.signedOut, 1);
    expect(find.byType(PairDeviceScreen), findsNothing);
  });

  testWidgets('English: labels follow the app language', (tester) async {
    appLanguage.value = 'en';
    final server =
        await _open(tester, row: 'Link a device');

    expect(find.text('Pairing code'), findsOneWidget);
    await _typeCode(tester, 'BCDF-GHJK', button: 'Continue');
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Deny'), findsOneWidget);
    await _tap(tester, find.text('Approve'));
    expect(find.text('Device linked'), findsOneWidget);
    expect(server.count('/auth/device/approve'), 1);
  });
}
