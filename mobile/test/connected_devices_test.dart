// اختبار «الأجهزة المتصلة» ومعرّف الجهاز مع خادم وهمي.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/profile/account_security_screen.dart';
import 'package:mobile/profile/connected_devices_screen.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/device_identity.dart';

const _json = {'content-type': 'application/json; charset=utf-8'};

http.Response _ok(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: _json);

Map<String, dynamic> _device(int id, String label,
        {String client = 'app', bool current = false, DateTime? seen}) =>
    {
      'id': id,
      'device_label': label,
      'client': client,
      'created_at': '2026-12-01T08:00:00Z',
      'last_seen_at': (seen ?? DateTime.now()).toUtc().toIso8601String(),
      'current': current,
    };

/// خادم وهمي يحتفظ بقائمة الأجهزة وينفّذ عليها التطليع.
class _Server {
  final requests = <http.Request>[];
  var signedOut = 0;
  var tokenCleared = 0;
  http.Response? Function(http.Request request)? override;

  List<Map<String, dynamic>> devices = [
    _device(7, 'Android app', current: true),
    _device(9, 'Chrome on Windows',
        client: 'station',
        seen: DateTime.now().subtract(const Duration(days: 1))),
    _device(4, 'iPhone app', seen: DateTime.utc(2026, 11, 20, 10)),
  ];

  late final api = ProfileApi(
    baseUrl: 'http://server.test',
    readToken: () async => 't' * 43,
    clearToken: () async => tokenCleared++,
    client: MockClient((request) async {
      requests.add(request);
      final forced = override?.call(request);
      if (forced != null) return forced;
      final path = request.url.path;
      if (path == '/auth/account') {
        return _ok({
          'email': 'sara@example.com',
          'email_verified': true,
          'phone': '+970599123456',
          'phone_verified': true,
        });
      }
      if (path == '/auth/sessions' && request.method == 'GET') {
        return _ok({'sessions': devices});
      }
      if (path == '/auth/sessions/revoke-others' && request.method == 'POST') {
        final before = devices.length;
        devices = devices.where((d) => d['current'] == true).toList();
        return _ok({'revoked': before - devices.length});
      }
      if (path.startsWith('/auth/sessions/') && request.method == 'DELETE') {
        final id = int.parse(path.split('/').last);
        devices = devices.where((d) => d['id'] != id).toList();
        return http.Response('', 204);
      }
      return http.Response('not found', 404);
    }),
  );

  int count(String method, String path) => requests
      .where((r) => r.method == method && r.url.path == path)
      .length;

  Widget app() => MaterialApp(
        home: AccountSecurityScreen(
            api: api, onSessionExpired: () => signedOut++),
      );
}

class _MemoryStore implements DeviceIdStore {
  String? value;
  var writes = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String v) async {
    value = v;
    writes++;
  }
}

class _BrokenStore implements DeviceIdStore {
  @override
  Future<String?> read() async => throw StateError('no storage');

  @override
  Future<void> write(String v) async => throw StateError('no storage');
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<_Server> _openDevices(WidgetTester tester) async {
  final server = _Server();
  await tester.pumpWidget(server.app());
  await tester.pumpAndSettle();
  await _tap(tester, find.text('الأجهزة المتصلة'));
  return server;
}

final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

void main() {
  setUp(() {
    appLanguage.value = 'ar';
    DeviceIdentity.store = _MemoryStore();
    DeviceIdentity.reset();
  });

  group('device id', () {
    test('a random UUID is created once, saved, and reused', () async {
      final store = _MemoryStore();
      DeviceIdentity.store = store;
      final first = await DeviceIdentity.id();
      expect(_uuid.hasMatch(first), isTrue, reason: first);
      expect(store.value, first);
      expect(await DeviceIdentity.id(), first);

      // تشغيل جديد للتطبيق: يُقرأ المحفوظ ولا يُولَّد غيره.
      DeviceIdentity.reset();
      expect(await DeviceIdentity.id(), first);
      expect(store.writes, 1);
    });

    test('two installs get different ids', () async {
      final first = await DeviceIdentity.id();
      DeviceIdentity.store = _MemoryStore();
      DeviceIdentity.reset();
      expect(await DeviceIdentity.id(), isNot(first));
    });

    test('a damaged saved value is replaced', () async {
      final store = _MemoryStore()..value = 'not a valid id!';
      DeviceIdentity.store = store;
      final id = await DeviceIdentity.id();
      expect(_uuid.hasMatch(id), isTrue);
      expect(store.value, id);
    });

    test('if storage fails, an id is still sent (kept for this run)', () async {
      DeviceIdentity.store = _BrokenStore();
      final id = await DeviceIdentity.id();
      expect(_uuid.hasMatch(id), isTrue);
      expect(await DeviceIdentity.id(), id);
    });

    test('headers carry the id and a device name', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final android = await DeviceIdentity.headers();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final ios = await DeviceIdentity.headers();
      debugDefaultTargetPlatformOverride = null;
      expect(android['X-Device-Name'], 'Android app');
      expect(ios['X-Device-Name'], 'iPhone app');
      expect(android['X-Device-Id'], await DeviceIdentity.id());
      expect(ios['X-Device-Id'], android['X-Device-Id']);
    });

    test('login, sign-up and its verification send the device headers',
        () async {
      final seen = <String, Map<String, String>>{};
      final client = MockClient((request) async {
        seen[request.url.path] = request.headers;
        final status = request.url.path == '/auth/signup'
            ? 202
            : request.url.path == '/auth/signup/verify'
                ? 201
                : 200;
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'access_token': 'a' * 43,
              'email': 'sara@example.com',
              'code_ttl_seconds': 600,
              'resend_after_seconds': 60,
            })),
            status,
            headers: _json);
      });
      await http.runWithClient(() async {
        await AuthService.login(identifier: 'sara@example.com', password: 'x');
        await AuthService.signup(
            fullName: 'Sara',
            email: 'sara@example.com',
            phone: '0599123456',
            password: 'x',
            studyYear: 'year_4',
            language: 'ar');
        await AuthService.verifySignup(
            email: 'sara@example.com', code: '123456');
        await AuthService.requestPasswordReset(email: 'sara@example.com');
      }, () => client);

      final id = await DeviceIdentity.id();
      for (final path in ['/auth/login', '/auth/signup', '/auth/signup/verify']) {
        expect(seen[path]!['X-Device-Id'], id, reason: path);
        expect(seen[path]!.containsKey('X-Device-Name'), isTrue, reason: path);
        expect(seen[path]!['Accept-Language'], 'ar', reason: path);
      }
      expect(seen['/auth/password/forgot']!.containsKey('X-Device-Id'), isFalse);
      AuthService.accessToken = null;
    });
  });

  group('connected devices screen', () {
    testWidgets('fourth row opens the list; this device is marked, others can be signed out',
        (tester) async {
      final server = await _openDevices(tester);

      expect(find.byType(ConnectedDevicesScreen), findsOneWidget);
      expect(find.text('Android app'), findsOneWidget);
      expect(find.text('Chrome on Windows'), findsOneWidget);
      expect(find.text('iPhone app'), findsOneWidget);
      expect(find.text('هذا الجهاز'), findsOneWidget);
      // زر تطليع لكل جهاز غير الحالي فقط.
      expect(find.widgetWithText(TextButton, 'تسجيل الخروج'), findsNWidgets(2));
      expect(find.text('تسجيل الخروج من كل الأجهزة الأخرى'), findsOneWidget);
      // النوع وآخر استخدام.
      expect(find.textContaining('التطبيق · آخر استخدام: اليوم'), findsOneWidget);
      expect(find.textContaining('صفحة المحطة · آخر استخدام: أمس'), findsOneWidget);
      expect(find.textContaining('آخر استخدام: 2026-11-20'), findsOneWidget);
      expect(server.count('GET', '/auth/sessions'), 1);
    });

    testWidgets('sign out one device: DELETE for that id, list refreshed',
        (tester) async {
      final server = await _openDevices(tester);

      await _tap(tester, find.widgetWithText(TextButton, 'تسجيل الخروج').first);

      expect(server.count('DELETE', '/auth/sessions/9'), 1);
      expect(find.text('Chrome on Windows'), findsNothing);
      expect(find.text('iPhone app'), findsOneWidget);
      expect(find.text('Android app'), findsOneWidget);
      expect(find.text('تم تسجيل الخروج من الجهاز'), findsOneWidget);
      expect(server.count('GET', '/auth/sessions'), 2);
    });

    testWidgets('sign out all others asks first; cancel does nothing',
        (tester) async {
      final server = await _openDevices(tester);

      await _tap(tester, find.text('تسجيل الخروج من كل الأجهزة الأخرى'));
      expect(find.text('تسجيل الخروج من كل الأجهزة الأخرى؟'), findsOneWidget);
      await _tap(tester, find.text('إلغاء'));

      expect(server.count('POST', '/auth/sessions/revoke-others'), 0);
      expect(find.text('iPhone app'), findsOneWidget);
    });

    testWidgets('sign out all others: only this device remains, no buttons left',
        (tester) async {
      final server = await _openDevices(tester);

      await _tap(tester, find.text('تسجيل الخروج من كل الأجهزة الأخرى'));
      await _tap(tester, find.widgetWithText(TextButton, 'تسجيل الخروج').last);

      expect(server.count('POST', '/auth/sessions/revoke-others'), 1);
      expect(find.text('Android app'), findsOneWidget);
      expect(find.text('Chrome on Windows'), findsNothing);
      expect(find.text('iPhone app'), findsNothing);
      expect(find.text('هذا الجهاز'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'تسجيل الخروج'), findsNothing);
      expect(find.text('تسجيل الخروج من كل الأجهزة الأخرى'), findsNothing);
      expect(find.text('تم تسجيل الخروج من الأجهزة الأخرى'), findsOneWidget);
    });

    testWidgets('a device already signed out elsewhere: server message, list refreshed',
        (tester) async {
      final server = await _openDevices(tester);
      server.override = (request) {
        if (request.method != 'DELETE') return null;
        server.devices =
            server.devices.where((d) => d['id'] != 9).toList();
        return http.Response.bytes(
            utf8.encode(jsonEncode(
                {'detail': 'هذا الجهاز غير موجود أو سُجّل خروجه من قبل.'})),
            404,
            headers: {..._json, 'x-error-code': 'session_not_found'});
      };

      await _tap(tester, find.widgetWithText(TextButton, 'تسجيل الخروج').first);

      expect(find.text('هذا الجهاز غير موجود أو سُجّل خروجه من قبل.'),
          findsOneWidget);
      expect(find.text('Chrome on Windows'), findsNothing);
      expect(find.text('iPhone app'), findsOneWidget);
    });

    testWidgets('expired session: back to the start and the app is told',
        (tester) async {
      final server = _Server();
      server.override = (request) => request.url.path == '/auth/sessions'
          ? http.Response('{"detail":"x"}', 401, headers: _json)
          : null;
      await tester.pumpWidget(server.app());
      await tester.pumpAndSettle();
      await _tap(tester, find.text('الأجهزة المتصلة'));

      expect(server.tokenCleared, 1);
      expect(server.signedOut, 1);
      expect(find.byType(ConnectedDevicesScreen), findsNothing);
    });

    testWidgets('English: labels follow the app language', (tester) async {
      appLanguage.value = 'en';
      final server = _Server();
      await tester.pumpWidget(server.app());
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Connected devices'));

      expect(find.text('This device'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Sign out'), findsNWidgets(2));
      expect(find.text('Sign out of all other devices'), findsOneWidget);
      expect(find.textContaining('Station page · Last used: Yesterday'),
          findsOneWidget);
    });
  });
}
