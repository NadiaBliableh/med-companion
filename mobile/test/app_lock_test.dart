// اختبار قفل التطبيق بالبصمة / Face ID مع local_auth وهمي (لا عتاد، لا شبكة).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:mobile/auth/app_lock_screen.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/main.dart';
import 'package:mobile/profile/account_security_screen.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/services/app_lock.dart';
import 'package:mobile/services/auth_service.dart';

import 'flutter_test_config.dart';

const _flag = 'mc_app_lock_enabled';
const _tokenKey = 'mc_app_lock_token';
final _token = 't' * 43;

/// local_auth وهمي: يردّ على كل طلب بصمة بالعنصر التالي من [answers]
/// (true / false / LocalAuthException)، و false إن فرغت.
class _FakeLocalAuth extends LocalAuthPlatform {
  bool hardware = true;
  bool supported = true;
  List<BiometricType> enrolled = [BiometricType.strong];
  final answers = <Object>[];
  final options = <AuthenticationOptions>[];

  int get prompts => options.length;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required Iterable<AuthMessages> authMessages,
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    this.options.add(options);
    final answer = answers.isEmpty ? false : answers.removeAt(0);
    if (answer is LocalAuthException) throw answer;
    return answer as bool;
  }

  @override
  Future<bool> deviceSupportsBiometrics() async => hardware;

  @override
  Future<bool> isDeviceSupported() async => supported;

  @override
  Future<List<BiometricType>> getEnrolledBiometrics() async => enrolled;

  @override
  Future<bool> stopAuthentication() async => true;
}

void main() {
  late _FakeLocalAuth biometrics;
  late MemoryAppLockStore store;

  setUp(() {
    appLanguage.value = 'en';
    AuthService.accessToken = null;
    biometrics = _FakeLocalAuth();
    LocalAuthPlatform.instance = biometrics;
    store = MemoryAppLockStore();
    AppLock.store = store;
    AppLock.now = DateTime.now;
    AppLock.reset();
  });

  void lockIsOn() {
    store.values[_flag] = '1';
    store.values[_tokenKey] = _token;
  }

  Widget start() => MaterialApp(
        home: AppStartScreen(
          loginBuilder: (_) => const Scaffold(body: Text('LOGIN')),
          homeBuilder: (_) => const Scaffold(body: Text('HOME')),
        ),
      );

  group('settings row', () {
    Widget settings({String? token}) => MaterialApp(
          home: AccountSecurityScreen(
            api: ProfileApi(
              baseUrl: 'http://server.test',
              readToken: () async => token ?? _token,
              clearToken: () async {},
              client: MockClient((request) async => http.Response(
                  jsonEncode({
                    'email': 'sara@example.com',
                    'email_verified': true,
                    'phone': '+970599123456',
                    'phone_verified': true,
                  }),
                  200,
                  headers: {'content-type': 'application/json'})),
            ),
            onSessionExpired: () {},
          ),
        );

    testWidgets('hidden when the device has no biometrics support',
        (tester) async {
      for (final setup in [
        () => biometrics.hardware = false,
        () => biometrics.supported = false,
      ]) {
        biometrics
          ..hardware = true
          ..supported = true;
        setup();
        await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: settings()));
        await tester.pumpAndSettle();
        expect(find.text('Password'), findsOneWidget);
        expect(find.byKey(const ValueKey('app-lock-switch')), findsNothing);
        expect(find.textContaining('Face ID'), findsNothing);
      }
    });

    testWidgets('shown when supported; turning on needs one successful check',
        (tester) async {
      await tester.pumpWidget(settings());
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('app-lock-switch'));
      expect(find.text('App lock with fingerprint / Face ID'), findsOneWidget);
      expect(tester.widget<Switch>(toggle).value, isFalse);

      // فشل أو إلغاء: يبقى معطّلًا ولا يُحفَظ شيء
      biometrics.answers.add(false);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(biometrics.prompts, 1);
      expect(biometrics.options.single.biometricOnly, isTrue);
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(store.values, isEmpty);
      expect(find.text('Not verified, so the lock was not turned on.'),
          findsOneWidget);

      // لا بصمة مسجَّلة
      biometrics.answers.add(const LocalAuthException(
          code: LocalAuthExceptionCode.noBiometricsEnrolled));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(store.values, isEmpty);
      expect(find.textContaining('No fingerprint or face is set up'),
          findsOneWidget);

      // نجاح: العلم والتوكن في التخزين الآمن، ولا شيء غيرهما
      biometrics.answers.add(true);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).value, isTrue);
      expect(store.values, {_flag: '1', _tokenKey: _token});
      expect(find.text('App lock turned on'), findsOneWidget);

      // إيقاف: بلا بصمة، والتوكن المحفوظ يُمسَح
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(biometrics.prompts, 3);
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(store.values, isEmpty);
    });

    testWidgets('Arabic title, and the saved state is shown', (tester) async {
      appLanguage.value = 'ar';
      lockIsOn();
      await tester.pumpWidget(settings());
      await tester.pumpAndSettle();
      expect(find.text('قفل التطبيق بالبصمة / Face ID'), findsOneWidget);
      expect(
          tester
              .widget<Switch>(find.byKey(const ValueKey('app-lock-switch')))
              .value,
          isTrue);
    });
  });

  group('lock on start', () {
    testWidgets('lock off: the login screen as before, no prompt',
        (tester) async {
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(find.byType(AppLockScreen), findsNothing);
      expect(biometrics.prompts, 0);
    });

    testWidgets('lock on without a saved token: the login screen',
        (tester) async {
      store.values[_flag] = '1';
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(biometrics.prompts, 0);
    });

    testWidgets('the real app starts locked: no login form, no request',
        (tester) async {
      lockIsOn();
      var requests = 0;
      await http.runWithClient(() async {
        await tester.pumpWidget(const MedCompanionApp());
        await tester.pumpAndSettle();
        expect(find.byType(AppLockScreen), findsOneWidget);
        expect(find.byType(LoginScreen), findsNothing);
        expect(find.text('Med Companion'), findsOneWidget);
        expect(find.text('Unlock with fingerprint / Face ID'), findsOneWidget);
        expect(find.text('Log in with password'), findsOneWidget);
        // التوكن لا يدخل الذاكرة قبل نجاح البصمة
        expect(AuthService.accessToken, isNull);
        expect(biometrics.prompts, 1); // طُلبت البصمة تلقائيًا
        expect(requests, 0);
      }, () => MockClient((request) async {
            requests++;
            return http.Response('{}', 500);
          }));
    });

    testWidgets('unlock: failure or cancel stays locked, retry opens the app',
        (tester) async {
      lockIsOn();
      biometrics.answers.addAll([
        false,
        const LocalAuthException(code: LocalAuthExceptionCode.userCanceled),
        const LocalAuthException(code: LocalAuthExceptionCode.temporaryLockout),
        true,
      ]);
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      final unlock = find.byKey(const ValueKey('app-lock-unlock'));

      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(find.text('Not verified. You can try again.'), findsOneWidget);
      expect(AuthService.accessToken, isNull);

      await tester.tap(unlock);
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(find.text('HOME'), findsNothing);

      await tester.tap(unlock);
      await tester.pumpAndSettle();
      expect(find.textContaining('Too many attempts'), findsOneWidget);
      expect(AuthService.accessToken, isNull);

      await tester.tap(unlock);
      await tester.pumpAndSettle();
      expect(biometrics.prompts, 4);
      expect(find.text('HOME'), findsOneWidget);
      expect(find.byType(AppLockScreen), findsNothing);
      expect(AuthService.accessToken, _token);
      // التوكن والعلم باقيان كما هما
      expect(store.values, {_flag: '1', _tokenKey: _token});
    });

    testWidgets('"Log in with password" clears the saved token', (tester) async {
      appLanguage.value = 'ar';
      lockIsOn();
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      expect(find.text('فتح بالبصمة'), findsOneWidget);
      await tester.tap(find.text('تسجيل الدخول بكلمة المرور'));
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(find.byType(AppLockScreen), findsNothing);
      expect(AuthService.accessToken, isNull);
      // التوكن مُسح؛ العلم باقٍ ليعود القفل بعد الدخول التالي
      expect(store.values, {_flag: '1'});
    });

    testWidgets('no biometrics any more: lock turned off silently, token stays',
        (tester) async {
      lockIsOn();
      biometrics.enrolled = [];
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(find.byType(AppLockScreen), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(biometrics.prompts, 0);
      expect(store.values, {_tokenKey: _token});
      expect(await AppLock.isEnabled(), isFalse);
    });

    testWidgets('biometrics removed between the check and the prompt',
        (tester) async {
      lockIsOn();
      biometrics.answers.add(const LocalAuthException(
          code: LocalAuthExceptionCode.noBiometricsEnrolled));
      await tester.pumpWidget(start());
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(store.values, {_tokenKey: _token});
    });
  });

  group('lock after the background', () {
    late GlobalKey<NavigatorState> navigator;
    late DateTime clock;

    Widget app() {
      navigator = GlobalKey<NavigatorState>();
      return MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => AppLockGuard(
          navigatorKey: navigator,
          loginBuilder: (_) => const Scaffold(body: Text('LOGIN')),
          child: child!,
        ),
        home: const Scaffold(body: Text('STUDENT DATA')),
      );
    }

    Future<void> background(WidgetTester tester, Duration time) async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      clock = clock.add(time);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    setUp(() {
      clock = DateTime(2026, 12, 20, 10);
      AppLock.now = () => clock;
    });

    Future<void> signedInWithLock(WidgetTester tester) async {
      lockIsOn();
      expect(await AppLock.isEnabled(), isTrue);
      AuthService.accessToken = _token;
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
    }

    testWidgets('two minutes or less: stays open', (tester) async {
      await signedInWithLock(tester);
      await background(tester, const Duration(minutes: 2));
      expect(find.byType(AppLockScreen), findsNothing);
      expect(find.text('STUDENT DATA'), findsOneWidget);
      expect(biometrics.prompts, 0);
    });

    testWidgets('more than two minutes: covered until unlocked',
        (tester) async {
      await signedInWithLock(tester);
      biometrics.answers.addAll([false, true]);
      await background(tester, const Duration(minutes: 2, seconds: 1));
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(find.text('STUDENT DATA'), findsNothing);

      // زر الرجوع لا يزيل القفل
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsOneWidget);

      // نافذة البصمة (inactive ثم resumed) لا تُحسَب خروجًا ولا تكرّر القفل
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      clock = clock.add(const Duration(minutes: 5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('app-lock-unlock')));
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsNothing);
      expect(find.text('STUDENT DATA'), findsOneWidget);
      expect(AuthService.accessToken, _token);

      // ويعود القفل في المرة التالية
      await background(tester, const Duration(minutes: 3));
      expect(find.byType(AppLockScreen), findsOneWidget);
    });

    testWidgets('"Log in with password" signs out locally', (tester) async {
      await signedInWithLock(tester);
      await background(tester, const Duration(minutes: 10));
      await tester.tap(find.byKey(const ValueKey('app-lock-password')));
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(find.text('STUDENT DATA'), findsNothing);
      expect(navigator.currentState!.canPop(), isFalse);
      expect(AuthService.accessToken, isNull);
      expect(store.values, {_flag: '1'});
    });

    testWidgets('lock off, or not signed in: nothing is shown', (tester) async {
      AuthService.accessToken = _token;
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await background(tester, const Duration(minutes: 10));
      expect(find.byType(AppLockScreen), findsNothing);

      lockIsOn();
      AppLock.reset();
      expect(await AppLock.isEnabled(), isTrue);
      AuthService.accessToken = null;
      await background(tester, const Duration(minutes: 10));
      expect(find.byType(AppLockScreen), findsNothing);
    });
  });

  group('saved token', () {
    Future<void> login() => http.runWithClient(
        () => AuthService.login(
            identifier: 'sara@example.com',
            password: 'mango river window lamp 42'),
        () => MockClient((request) async => http.Response(
            jsonEncode({'access_token': 'n' * 43, 'token_type': 'bearer'}), 200,
            headers: {'content-type': 'application/json'})));

    test('lock off: a sign-in saves nothing', () async {
      store.values[_tokenKey] = _token; // توكن قديم بقي بعد تعطيل القفل بصمت
      await login();
      expect(AuthService.accessToken, 'n' * 43);
      expect(store.values, isEmpty);
    });

    test('lock on: a sign-in replaces the saved token, sign-out removes it',
        () async {
      store.values[_flag] = '1';
      await login();
      expect(store.values, {_flag: '1', _tokenKey: 'n' * 43});
      await AppLock.onSignedOut();
      expect(store.values, {_flag: '1'});
    });

    test('storage that fails or never answers does not block the app',
        () async {
      AppLock.store = _BrokenStore();
      expect(await AppLock.isEnabled(), isFalse);
      expect(await AppLock.storedToken(), isNull);
      expect(await AppLock.enable(_token), isFalse);
      await AppLock.onSignedIn(_token);
      await AppLock.onSignedOut();
      await AppLock.disable();
    });
  });
}

class _BrokenStore implements AppLockStore {
  @override
  Future<String?> read(String key) async => throw StateError('no storage');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('no storage');

  @override
  Future<void> delete(String key) async => throw StateError('no storage');
}
