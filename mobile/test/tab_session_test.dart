// I-002: على الويب، إعادة تحميل الصفحة تُبقي جلسة هذا التبويب. على الجوال لا شيء يتغيّر.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/auth/app_lock_screen.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/services/account_scope.dart';
import 'package:mobile/services/app_lock.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/tab_session.dart';

import 'flutter_test_config.dart';

final _token = 's' * 43;

void main() {
  final platformDefault = TabSession.store; // الاختبار يعمل على غير الويب: مخزن الجوال
  late MemoryTabSessionStore tab;
  late List<http.Request> requests;
  late int status;
  late Map<int, Object?> remembered;

  setUp(() {
    appLanguage.value = 'en';
    tab = MemoryTabSessionStore();
    TabSession.store = tab;
    AuthService.accessToken = null;
    AppLock.store = MemoryAppLockStore();
    AppLock.reset();
    requests = [];
    status = 200;
    remembered = {};
    AccountScope.instance = _Recording(remembered);
  });

  tearDown(() {
    AuthService.accessToken = null;
    TabSession.store = MemoryTabSessionStore();
    AccountScope.instance = AccountScope();
  });

  MockClient client() => MockClient((request) async {
        requests.add(request);
        if (status == 0) throw http.ClientException('offline');
        return http.Response(jsonEncode(status == 200 ? {'id': 7} : {'detail': 'x'}), status);
      });

  Widget start() => MaterialApp(
        home: AppStartScreen(
          loginBuilder: (_) => const Scaffold(body: Text('LOGIN')),
          homeBuilder: (_) => const Scaffold(body: Text('HOME')),
        ),
      );

  Future<void> open(WidgetTester tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
    }, client);
  }

  test('the token is kept for the tab on sign-in and removed on sign-out', () {
    AuthService.accessToken = _token;
    expect(tab.token, _token);
    AuthService.accessToken = null; // خروج، جلسة منتهية، أو تغيير كلمة المرور
    expect(tab.token, isNull);
  });

  test('a phone keeps nothing here: the default store reads nothing back', () {
    TabSession.store = platformDefault;
    AuthService.accessToken = _token;
    expect(AuthService.accessToken, _token);
    expect(TabSession.read(), isNull);
  });

  testWidgets('reload with a saved tab session: straight to the app, no login screen', (tester) async {
    tab.token = _token;
    await open(tester);
    expect(find.text('HOME'), findsOneWidget);
    expect(find.text('LOGIN'), findsNothing);
    expect(AuthService.accessToken, _token);
    expect(requests.single.url.path, '/students/me');
    expect(requests.single.headers['Authorization'], 'Bearer $_token');
    expect(remembered, {7: _token}); // التقدّم المحفوظ يعرف صاحبه بلا سؤال ثانٍ
  });

  testWidgets('no saved session: the login screen as before, and no request', (tester) async {
    await open(tester);
    expect(find.text('LOGIN'), findsOneWidget);
    expect(requests, isEmpty);
  });

  testWidgets('a session the server refuses is removed and the login screen shows', (tester) async {
    tab.token = _token;
    status = 401;
    await open(tester);
    expect(find.text('LOGIN'), findsOneWidget);
    expect(tab.token, isNull);
    expect(AuthService.accessToken, isNull);
  });

  testWidgets('no network on reload: the session is kept', (tester) async {
    tab.token = _token;
    status = 0;
    await open(tester);
    expect(find.text('HOME'), findsOneWidget);
    expect(tab.token, _token);
  });
}

class _Recording extends AccountScope {
  _Recording(this.seen);
  final Map<int, Object?> seen;

  @override
  Future<void> remember(String? token, Object? accountId) async {
    if (accountId is int) seen[accountId] = token;
  }
}
