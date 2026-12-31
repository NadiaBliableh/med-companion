// App lock, release check: the cases a phone meets that app_lock_test.dart does not walk
// through end to end. Fake local_auth and an in-memory store that records every write.
//  - nothing but the lock switch and the session token is ever stored (no password);
//  - a second account on the same phone never meets the first account's token;
//  - the password is a way in from every state of the lock screen, also after a lockout
//    and after an error the app does not know.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:mobile/auth/app_lock_screen.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/services/app_lock.dart';
import 'package:mobile/services/auth_service.dart';

import 'flutter_test_config.dart';

const _flag = 'mc_app_lock_enabled';
const _tokenKey = 'mc_app_lock_token';
const _password = 'mango river window lamp 42';
final _tokenA = 'a' * 43;
final _tokenB = 'b' * 43;

class _RecordingStore extends MemoryAppLockStore {
  final writes = <MapEntry<String, String>>[];

  @override
  Future<void> write(String key, String value) {
    writes.add(MapEntry(key, value));
    return super.write(key, value);
  }
}

/// Answers each prompt with the next item of [answers]: true, false, or something to throw.
class _FakeLocalAuth extends LocalAuthPlatform {
  final answers = <Object>[];
  int prompts = 0;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required Iterable<AuthMessages> authMessages,
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    prompts++;
    final answer = answers.isEmpty ? false : answers.removeAt(0);
    if (answer is bool) return answer;
    throw answer;
  }

  @override
  Future<bool> deviceSupportsBiometrics() async => true;

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<List<BiometricType>> getEnrolledBiometrics() async => [BiometricType.strong];

  @override
  Future<bool> stopAuthentication() async => true;
}

Future<void> _login(String token) => http.runWithClient(
    () => AuthService.login(identifier: 'student@example.com', password: _password),
    () => MockClient((request) async => http.Response(
        jsonEncode({'access_token': token, 'token_type': 'bearer'}), 200,
        headers: {'content-type': 'application/json'})));

void main() {
  late _FakeLocalAuth biometrics;
  late _RecordingStore store;

  setUp(() {
    appLanguage.value = 'en';
    AuthService.accessToken = null;
    biometrics = _FakeLocalAuth();
    LocalAuthPlatform.instance = biometrics;
    store = _RecordingStore();
    AppLock.store = store;
    AppLock.now = DateTime.now;
    AppLock.reset();
  });

  Widget start() => MaterialApp(
        home: AppStartScreen(
          loginBuilder: (_) => const Scaffold(body: Text('LOGIN')),
          homeBuilder: (_) => const Scaffold(body: Text('HOME')),
        ),
      );

  group('what is stored', () {
    test('lock on: only the switch and the session token, never the password', () async {
      expect(await AppLock.enable(_tokenA), isTrue);
      await _login(_tokenB);
      await AppLock.onSignedOut();
      await _login(_tokenA);

      expect(store.writes.map((w) => w.key).toSet(), {_flag, _tokenKey});
      for (final write in store.writes) {
        expect(write.value, isNot(contains(_password)), reason: write.key);
        expect(write.value, anyOf('1', _tokenA, _tokenB), reason: write.key);
      }
    });

    test('lock off: a sign-in writes nothing at all', () async {
      await _login(_tokenA);
      expect(store.writes, isEmpty);
      expect(store.values, isEmpty);
    });
  });

  group('a second account on the same phone', () {
    test('sign-out removes the first token before the second account signs in', () async {
      expect(await AppLock.enable(_tokenA), isTrue);
      await AppLock.onSignedOut(); // account A signs out
      expect(store.values, {_flag: '1'});

      await _login(_tokenB); // account B signs in on the same phone
      expect(store.values, {_flag: '1', _tokenKey: _tokenB});
      expect(store.values.values, isNot(contains(_tokenA)));
    });

    testWidgets('the next start unlocks into the account that signed in last', (tester) async {
      await tester.runAsync(() async {
        expect(await AppLock.enable(_tokenA), isTrue);
        await AppLock.onSignedOut();
        await _login(_tokenB);
      });
      AuthService.accessToken = null; // the app was closed
      AppLock.reset();
      biometrics.answers.add(true);

      await tester.pumpWidget(start());
      await tester.pumpAndSettle();

      expect(find.text('HOME'), findsOneWidget);
      expect(AuthService.accessToken, _tokenB);
    });
  });

  group('the password is always a way in', () {
    void lockIsOn() {
      store.values[_flag] = '1';
      store.values[_tokenKey] = _tokenA;
    }

    Future<void> expectPasswordOpensLogin(WidgetTester tester) async {
      final password = find.byKey(const ValueKey('app-lock-password'));
      expect(password, findsOneWidget);
      expect(tester.widget<TextButton>(password).onPressed, isNotNull);
      await tester.tap(password);
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(find.byType(AppLockScreen), findsNothing);
      // The saved token is gone, the switch stays for the next session.
      expect(store.values, {_flag: '1'});
      expect(AuthService.accessToken, isNull);
    }

    testWidgets('while the system prompt is still open', (tester) async {
      lockIsOn();
      await tester.pumpWidget(start());
      await tester.pump(); // first frame: the prompt has been asked for, no answer yet
      expect(find.byKey(const ValueKey('app-lock-password')), findsOneWidget);
      await tester.pumpAndSettle();
      await expectPasswordOpensLogin(tester);
    });

    testWidgets('after too many failed attempts (short and long lockout)', (tester) async {
      lockIsOn();
      biometrics.answers.addAll(const [
        LocalAuthException(code: LocalAuthExceptionCode.temporaryLockout),
        LocalAuthException(code: LocalAuthExceptionCode.biometricLockout),
      ]);
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      expect(find.textContaining('Too many attempts'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('app-lock-unlock')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Too many attempts'), findsOneWidget);
      expect(find.text('HOME'), findsNothing);

      await expectPasswordOpensLogin(tester);
    });

    testWidgets('after cancel, a system cancel and a timeout', (tester) async {
      lockIsOn();
      biometrics.answers.addAll(const [
        LocalAuthException(code: LocalAuthExceptionCode.userCanceled),
        LocalAuthException(code: LocalAuthExceptionCode.systemCanceled),
        LocalAuthException(code: LocalAuthExceptionCode.timeout),
      ]);
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        expect(find.text('Not verified. You can try again.'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('app-lock-unlock')));
        await tester.pumpAndSettle();
      }
      expect(biometrics.prompts, 3);
      expect(find.text('HOME'), findsNothing);
      expect(AuthService.accessToken, isNull);
      await expectPasswordOpensLogin(tester);
    });

    testWidgets('after an error the app does not know (device error, plugin failure)',
        (tester) async {
      lockIsOn();
      biometrics.answers.addAll([
        const LocalAuthException(code: LocalAuthExceptionCode.deviceError),
        const LocalAuthException(code: LocalAuthExceptionCode.unknownError),
        StateError('plugin not attached'),
      ]);
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('app-lock-unlock')));
        await tester.pumpAndSettle();
      }
      // Still locked, nothing read into memory, and both buttons work.
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(AuthService.accessToken, isNull);
      expect(
          tester.widget<ElevatedButton>(find.byKey(const ValueKey('app-lock-unlock'))).onPressed,
          isNotNull);
      await expectPasswordOpensLogin(tester);
    });

    testWidgets('hardware busy for a moment does not switch the lock off', (tester) async {
      lockIsOn();
      biometrics.answers.add(const LocalAuthException(
          code: LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable));
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(store.values, {_flag: '1', _tokenKey: _tokenA});
    });
  });
}
