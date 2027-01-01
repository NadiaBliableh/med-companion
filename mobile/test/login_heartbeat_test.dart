// القلب النابض في صفحة الدخول والافتتاحية عند بدء التطبيق.
// الحركة مطفأة في باقي الاختبارات (flutter_test_config.dart)؛ هنا تُشغَّل، والوقت يُقدَّم
// بـ pump(مدة). لا pumpAndSettle والقلب يتحرّك (حركة بلا نهاية).
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:mobile/auth/app_lock_screen.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/main.dart';
import 'package:mobile/services/app_lock.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/ui/heartbeat/app_opening.dart';
import 'package:mobile/ui/heartbeat/heartbeat_art.dart';
import 'package:mobile/ui/heartbeat/heartbeat_style.dart';
import 'package:mobile/ui/heartbeat/login_heart.dart';

import 'flutter_test_config.dart';

const _flag = 'mc_app_lock_enabled';
const _tokenKey = 'mc_app_lock_token';
final _token = 't' * 43;

class _FakeLocalAuth extends LocalAuthPlatform {
  final answers = <bool>[];
  int prompts = 0;

  /// تأخير كل ردّ (فحص جلسة بطيء).
  Duration delay = Duration.zero;

  Future<T> _after<T>(T value) => delay == Duration.zero ? Future.value(value) : Future.delayed(delay, () => value);

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required Iterable<AuthMessages> authMessages,
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    prompts++;
    return answers.isEmpty ? false : answers.removeAt(0);
  }

  @override
  Future<bool> deviceSupportsBiometrics() => _after(true);

  @override
  Future<bool> isDeviceSupported() => _after(true);

  @override
  Future<List<BiometricType>> getEnrolledBiometrics() => _after([BiometricType.strong]);

  @override
  Future<bool> stopAuthentication() async => true;
}

/// تخزين لا يردّ أبدًا (كما لو تعطّل التخزين الآمن).
class _SilentStore implements AppLockStore {
  @override
  Future<String?> read(String key) => Completer<String?>().future;

  @override
  Future<void> write(String key, String value) => Completer<void>().future;

  @override
  Future<void> delete(String key) => Completer<void>().future;
}

const _beforeEnd = Duration(milliseconds: 4100); // الافتتاحية 4.2 ث
const _pastEnd = Duration(milliseconds: 200);

void main() {
  late _FakeLocalAuth biometrics;
  late MemoryAppLockStore store;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // الصور والـ shader الحقيقية، مرة واحدة (تحميل حقيقي خارج الوقت الوهمي).
    expect(await HeartbeatAssets.load(), isNotNull);
  });

  setUp(() {
    HeartbeatMotion.enabled = true;
    AppStartScreen.debugResetOpening(); // كل اختبار = بدء تطبيق جديد
    appLanguage.value = 'en';
    AuthService.accessToken = null;
    biometrics = _FakeLocalAuth();
    LocalAuthPlatform.instance = biometrics;
    store = MemoryAppLockStore();
    AppLock.store = store;
    AppLock.now = DateTime.now;
    AppLock.reset();
  });

  tearDown(() => HeartbeatMotion.enabled = false);

  void lockIsOn() {
    store.values[_flag] = '1';
    store.values[_tokenKey] = _token;
  }

  Widget start({bool reduceMotion = false, Key? key}) => MaterialApp(
        key: key,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: AppStartScreen(
          loginBuilder: (_) => const Scaffold(body: Text('LOGIN')),
          homeBuilder: (_) => const Scaffold(body: Text('HOME')),
        ),
      );

  final opening = find.byType(AppOpening);

  group('opening', () {
    testWidgets('signed out: plays for about 4 seconds, then the login screen', (tester) async {
      await tester.pumpWidget(start());
      await tester.pump();
      expect(opening, findsOneWidget);
      expect(find.text('LOGIN'), findsNothing);

      await tester.pump(_beforeEnd);
      expect(opening, findsOneWidget);
      expect(find.text('LOGIN'), findsNothing);

      await tester.pump(_pastEnd);
      await tester.pump();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(opening, findsNothing);
      expect(biometrics.prompts, 0);
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
    });

    testWidgets('one tap skips it', (tester) async {
      await tester.pumpWidget(start());
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('LOGIN'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('app-opening')));
      await tester.pump();
      await tester.pump(kOpeningSkipFade + const Duration(milliseconds: 20));
      await tester.pump();
      expect(find.text('LOGIN'), findsOneWidget);
      expect(opening, findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('reduced motion: no opening at all, straight on as before', (tester) async {
      lockIsOn();
      await tester.pumpWidget(start(reduceMotion: true));
      expect(opening, findsNothing);
      await tester.pumpAndSettle();
      expect(opening, findsNothing);
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(biometrics.prompts, 1);

      store.values.clear();
      AppLock.reset();
      await tester.pumpWidget(start(reduceMotion: true, key: UniqueKey()));
      expect(opening, findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
    });

    testWidgets('signed in with the lock: fingerprint step only after the opening, asked once', (tester) async {
      lockIsOn();
      biometrics.answers.addAll([false, true]);
      await tester.pumpWidget(start());
      await tester.pump(_beforeEnd);
      // أثناء الافتتاحية: لا شاشة قفل ولا طلب بصمة، والتوكن ليس في الذاكرة
      expect(opening, findsOneWidget);
      expect(find.byType(AppLockScreen), findsNothing);
      expect(biometrics.prompts, 0);
      expect(AuthService.accessToken, isNull);

      await tester.pump(_pastEnd);
      await tester.pump();
      expect(find.byType(AppLockScreen), findsOneWidget);
      await tester.pumpAndSettle();
      expect(opening, findsNothing); // اختفت فوق شاشة القفل
      expect(biometrics.prompts, 1); // مرة واحدة، لا تتكرّر بعد زوال الافتتاحية
      expect(find.text('Not verified. You can try again.'), findsOneWidget);
      expect(find.text('HOME'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('app-lock-unlock')));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(AuthService.accessToken, _token);
      expect(store.values, {_flag: '1', _tokenKey: _token});
    });

    testWidgets('a tap during the opening never reaches the screen under it', (tester) async {
      lockIsOn();
      await tester.pumpWidget(start());
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(tester.getCenter(opening));
      await tester.pump(kOpeningSkipFade + const Duration(milliseconds: 20));
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(biometrics.prompts, 1);
      expect(find.text('HOME'), findsNothing);
    });

    testWidgets('the same full length on every start, first or later', (tester) async {
      for (var run = 0; run < 3; run++) {
        AppStartScreen.debugResetOpening(); // التطبيق أُغلق وفُتح من جديد
        await tester.pumpWidget(start(key: UniqueKey()));
        await tester.pump(_beforeEnd);
        expect(opening, findsOneWidget, reason: 'start $run');
        expect(find.text('LOGIN'), findsNothing, reason: 'start $run');
        await tester.pump(_pastEnd);
        await tester.pump();
        expect(find.text('LOGIN'), findsOneWidget, reason: 'start $run');
        await tester.pumpAndSettle();
      }
      expect(kOpeningLength, const Duration(milliseconds: 4200));
    });

    testWidgets('not again in the same run: back from another app, or the start screen rebuilt', (tester) async {
      await tester.pumpWidget(start());
      await tester.pump(_beforeEnd + _pastEnd);
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(opening, findsNothing);
      expect(find.text('LOGIN'), findsOneWidget);

      await tester.pumpWidget(start(key: UniqueKey())); // بلا debugResetOpening
      expect(opening, findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('LOGIN'), findsOneWidget);
    });

    testWidgets('the session is checked while it plays: nothing is added after it', (tester) async {
      lockIsOn();
      biometrics.delay = const Duration(seconds: 1); // الفحص يأخذ 3 ثوانٍ، أقل من الافتتاحية
      await tester.pumpWidget(start());
      await tester.pump(_beforeEnd);
      expect(find.byType(AppLockScreen), findsNothing);
      await tester.pump(_pastEnd);
      await tester.pump();
      expect(find.byType(AppLockScreen), findsOneWidget);
      await tester.pumpAndSettle();
      expect(biometrics.prompts, 1);
    });

    testWidgets('a check slower than the opening: the heart keeps beating until it answers', (tester) async {
      lockIsOn();
      biometrics.delay = const Duration(milliseconds: 1900); // 5.7 ث
      await tester.pumpWidget(start());
      await tester.pump(_beforeEnd + _pastEnd);
      await tester.pump(const Duration(milliseconds: 300));
      expect(opening, findsOneWidget);
      expect(tester.state<AppOpeningState>(opening).finished, isTrue);
      expect(find.byType(AppLockScreen), findsNothing);
      expect(find.text('LOGIN'), findsNothing);

      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pump();
      expect(find.byType(AppLockScreen), findsOneWidget);
      await tester.pumpAndSettle();
      expect(opening, findsNothing);
      expect(biometrics.prompts, 1);
    });

    testWidgets('storage that never answers: the login screen, as today, with no request', (tester) async {
      AppLock.store = _SilentStore();
      var requests = 0;
      await http.runWithClient(() async {
        await tester.pumpWidget(start());
        await tester.pump(_beforeEnd); // مهلة التخزين (2 ث) تنتهي أثناء الافتتاحية
        expect(find.text('LOGIN'), findsNothing);
        await tester.pump(_pastEnd);
        await tester.pump();
        expect(find.text('LOGIN'), findsOneWidget);
        expect(find.byType(AppLockScreen), findsNothing);
        expect(biometrics.prompts, 0);
        expect(requests, 0);
        await tester.pumpAndSettle();
      }, () => MockClient((request) async {
            requests++;
            throw http.ClientException('no network');
          }));
    });

    testWidgets('the heart fits the screen on a small phone, a tablet and in landscape', (tester) async {
      for (final size in const [Size(320, 568), Size(390, 844), Size(844, 390), Size(820, 1180), Size(1366, 1024)]) {
        final rect = AppOpeningState.heartRectFor(size);
        expect(Offset.zero & size, predicate<Rect>((screen) => screen.contains(rect.topLeft) && screen.contains(rect.bottomRight)),
            reason: '$size');
        expect(rect.width / rect.height, moreOrLessEquals(HeartbeatAssets.aspect, epsilon: .001));
        expect(rect.width, lessThanOrEqualTo(520));
        expect(rect.center.dx, moreOrLessEquals(size.width / 2));
      }
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(start());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.state<AppOpeningState>(opening).heartRect, AppOpeningState.heartRectFor(const Size(844, 390)));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });

  group('opening into the real login page', () {
    Widget app() => MaterialApp(
          home: AppStartScreen(
            loginBuilder: (_) => const LoginScreen(),
            homeBuilder: (_) => const Scaffold(body: Text('HOME')),
          ),
        );

    double opacityOf(WidgetTester tester, Finder child) => tester
        .widget<FadeTransition>(find.ancestor(of: child, matching: find.byType(FadeTransition)).first)
        .opacity
        .value;

    testWidgets('the heart rises from its place in the opening, the page appears in turn', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app());
      await tester.pump(_beforeEnd);
      expect(find.byType(LoginScreen), findsNothing);
      final from = tester.state<AppOpeningState>(opening).heartRect!;

      await tester.pump(_pastEnd);
      await tester.pump();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(opening, findsNothing);
      final entrance = LoginEntrance.maybeOf(tester.element(find.byType(LoginHeart)))!;
      expect(entrance.from, from);
      expect(entrance.running, isTrue);
      // الحقول موجودة من أول لحظة؛ ظهورها يتدرّج مع انزلاق قصير إلى مكانها
      final email = find.byType(TextFormField).at(0);
      final password = find.byType(TextFormField).at(1);
      final emailAt = tester.getRect(email);
      expect(opacityOf(tester, password), lessThan(1));
      // القلب مرسوم الآن حيث كان في الافتتاحية
      final artBox = tester.renderObject<RenderBox>(find.byKey(const ValueKey('login-heart-art')));
      expect(artBox.localToGlobal(Offset.zero).dx, moreOrLessEquals(from.left, epsilon: .5));
      expect(artBox.localToGlobal(Offset.zero).dy, moreOrLessEquals(from.top, epsilon: .5));

      await tester.pump(const Duration(milliseconds: 600));
      expect(opacityOf(tester, find.text('Med Companion')), greaterThan(opacityOf(tester, password)));

      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pump();
      expect(entrance.running, isFalse);
      expect(opacityOf(tester, password), 1);
      expect(opacityOf(tester, find.text('Log in')), 1);
      expect(tester.getRect(email), emailAt.shift(const Offset(0, -LoginEntrance.slide)));
      // القلب في مكانه فوق العنوان ويتحرّك
      final heart = tester.state<LoginHeartState>(find.byType(LoginHeart));
      expect(heart.isAnimating, isTrue);
      expect(tester.getRect(find.byKey(const ValueKey('login-heart-art'))).bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Med Companion')).top));
    });

    testWidgets('typing is never delayed: focusing a field ends the entrance at once', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app());
      await tester.pump(_beforeEnd + _pastEnd);
      await tester.pump();
      final entrance = LoginEntrance.maybeOf(tester.element(find.byType(LoginHeart)))!;
      expect(entrance.running, isTrue);

      await tester.tap(find.byType(TextFormField).at(0));
      await tester.pump();
      expect(entrance.running, isFalse);
      expect(opacityOf(tester, find.byType(TextFormField).at(1)), 1);
      await tester.enterText(find.byType(TextFormField).at(0), 'student@example.com');
      await tester.pump();
      expect(find.text('student@example.com'), findsOneWidget);
    });
  });

  group('login heart', () {
    Widget page({bool reduceMotion = false, EdgeInsets keyboard = EdgeInsets.zero}) => MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion, viewInsets: keyboard),
            child: child!,
          ),
          home: const LoginScreen(),
        );

    LoginHeartState heart(WidgetTester tester) =>
        tester.state<LoginHeartState>(find.byType(LoginHeart, skipOffstage: false));
    final art = find.byKey(const ValueKey('login-heart-art'));

    testWidgets('beats while the page is visible; the page keeps its fields, buttons and colours', (tester) async {
      await tester.pumpWidget(page());
      await tester.pump(const Duration(milliseconds: 100));
      expect(art, findsOneWidget);
      expect(find.byType(Image), findsNothing); // الصورة الثابتة القديمة بديل فقط
      expect(heart(tester).isAnimating, isTrue);
      final first = heart(tester).frame;
      await tester.pump(const Duration(milliseconds: 500));
      expect(heart(tester).frame, isNot(first));

      expect(find.text('Email or phone number'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Forgot password?'), findsOneWidget);
      expect(find.text('Log in'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Sign up'), findsOneWidget);
      // الاسم كله أزرق؛ الأحمر على القلب وخط النبض فقط
      expect(tester.widget<Text>(find.text('Med Companion')).style!.color, neonCyan);
      final painter = tester.widget<CustomPaint>(art).painter! as HeartbeatPainter;
      expect(painter.color, kHeartbeatLightColor);
    });

    testWidgets('stops when another page covers it or the app leaves the screen', (tester) async {
      await tester.pumpWidget(page());
      await tester.pump(const Duration(milliseconds: 100));
      expect(heart(tester).isAnimating, isTrue);

      await tester.ensureVisible(find.text('Forgot password?'));
      await tester.pump();
      await tester.tap(find.text('Forgot password?'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(heart(tester).isAnimating, isFalse);

      Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(heart(tester).isAnimating, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(heart(tester).isAnimating, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(heart(tester).isAnimating, isTrue);
    });

    testWidgets('reduced motion: a still picture, nothing moves', (tester) async {
      await tester.pumpWidget(page(reduceMotion: true));
      await tester.pumpAndSettle(); // تنتهي: لا حركة
      expect(art, findsOneWidget);
      expect(heart(tester).isAnimating, isFalse);
      expect(heart(tester).frame, HeartbeatFrame.still);
      await tester.pump(const Duration(seconds: 2));
      expect(heart(tester).frame, HeartbeatFrame.still);
    });

    testWidgets('keyboard open: the heart never covers a field (small phone, tablet, landscape)', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      for (final size in const [Size(320, 568), Size(390, 844), Size(844, 390), Size(820, 1180), Size(1180, 820)]) {
        for (final language in ['en', 'ar']) {
          appLanguage.value = language;
          tester.view.physicalSize = size;
          final keyboard = size.height * .45;
          await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: page(keyboard: EdgeInsets.only(bottom: keyboard))));
          await tester.pump(const Duration(milliseconds: 100));
          for (var i = 0; i < 2; i++) {
            final field = find.byType(TextFormField).at(i);
            await tester.ensureVisible(field);
            await tester.pump();
            await tester.tap(field);
            await tester.pump(const Duration(milliseconds: 400));
            await tester.enterText(field, 'abc');
            await tester.pump(const Duration(milliseconds: 100));
            final fieldRect = tester.getRect(field);
            final reason = '$size $language field $i';
            expect(tester.getRect(art).overlaps(fieldRect), isFalse, reason: reason);
            expect(fieldRect.bottom, lessThanOrEqualTo(size.height - keyboard + .5), reason: reason);
            expect(fieldRect.top, greaterThanOrEqualTo(0), reason: reason);
            expect(tester.takeException(), isNull, reason: reason);
          }
          // القلب بعرض الصفحة على الأكثر، وبنسبة الصورة
          final artRect = tester.getRect(art);
          expect(artRect.width, lessThanOrEqualTo(size.width));
          expect(artRect.width / artRect.height, moreOrLessEquals(HeartbeatAssets.aspect, epsilon: .01));
        }
      }
      appLanguage.value = 'en';
    });

    testWidgets('off the screen it is not repainted', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(page(keyboard: const EdgeInsets.only(bottom: 250)));
      await tester.pump(const Duration(milliseconds: 100));
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pump();
      expect(tester.getRect(art).bottom, lessThan(0));
      final frozen = heart(tester).frame;
      await tester.pump(const Duration(milliseconds: 700));
      expect(heart(tester).frame, frozen);
      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(heart(tester).frame, isNot(frozen));
    });
  });

  group('motion', () {
    test('the pulse line moves from left to right and is back in place at the rest phase', () {
      expect(HeartbeatMath.lineShift(HeartbeatMath.restPhase), 0);
      var last = -1.0;
      for (var i = 1; i < 100; i++) {
        final shift = HeartbeatMath.lineShift((HeartbeatMath.restPhase + i / 100) % 1);
        expect(shift, greaterThan(last));
        last = shift;
      }
      expect(last, lessThan(HeartbeatMath.lineGap));
    });

    test('two beats (lub-dub) while the light is inside the heart, none elsewhere', () {
      double at(double p) => HeartbeatMath.beat(p);
      // الضوء داخل القلب بين .264 و .72 (من الخريطة)
      expect(at(.36), greaterThan(.045)); // lub
      expect(at(.50), greaterThan(.025)); // dub، أضعف
      expect(at(.36), greaterThan(at(.50)));
      expect(at(.43), lessThan(at(.36)));
      expect(at(.43), lessThan(at(.50)));
      for (final p in [0.0, .1, .2, .8, 1.0, HeartbeatMath.openingEnd]) {
        expect(at(p), lessThan(.001), reason: '$p');
      }
      expect(at(HeartbeatFrame.still.p), 0);
    });

    test('the opening ends exactly where the loop starts', () {
      expect(HeartbeatMath.openingLightAt(1), HeartbeatMath.lightAt(HeartbeatMath.restPhase));
      expect(HeartbeatMath.openingLightAt(0), 0);
      expect(HeartbeatFrame.rest.p, HeartbeatFrame.opening(1).p);
      expect(kHeartbeatLoop, const Duration(milliseconds: 3400));
    });
  });

  group('drawing', () {
    // يرسم إطارًا بالـ shader الحقيقي ويقرأ لونه.
    Future<ui.Image> draw(WidgetTester tester, HeartbeatFrame frame, Color color) async {
      final renderer = HeartbeatRenderer(HeartbeatAssets.ready!);
      final recorder = ui.PictureRecorder();
      renderer.paint(Canvas(recorder), HeartbeatAssets.canvas, frame, color);
      final image = await recorder.endRecording().toImage(720, 480);
      renderer.dispose();
      return image;
    }

    Future<List<double>> mean(WidgetTester tester, ui.Image image, Rect area) async {
      final data = (await tester.runAsync(() => image.toByteData()))!;
      var r = 0.0, g = 0.0, b = 0.0, n = 0;
      for (var y = area.top.toInt(); y < area.bottom; y++) {
        for (var x = area.left.toInt(); x < area.right; x++) {
          final i = (y * image.width + x) * 4;
          r += data.getUint8(i);
          g += data.getUint8(i + 1);
          b += data.getUint8(i + 2);
          n++;
        }
      }
      return [r / n, g / n, b / n];
    }

    // يسار القلب (حيث يدخل الضوء عند q = .28)، ومنطقة من الخلفية بعيدة عن القلب والخط
    const leftOfHeart = Rect.fromLTWH(255, 200, 30, 60);
    const background = Rect.fromLTWH(60, 40, 120, 60);
    const leftLine = Rect.fromLTWH(60, 262, 120, 8);

    testWidgets('the light is the one colour constant; the heart itself stays blue', (tester) async {
      final still = await mean(tester, await draw(tester, HeartbeatFrame.still, kHeartbeatLightColor), leftOfHeart);
      expect(still[2], greaterThan(still[0] + 60), reason: 'blue heart at rest: $still');

      final lit = await mean(tester, await draw(tester, HeartbeatFrame.loop(.28), kHeartbeatLightColor), leftOfHeart);
      final c = kHeartbeatLightColor;
      final strongest = [c.r, c.g, c.b].indexOf([c.r, c.g, c.b].reduce((a, b) => a > b ? a : b));
      expect(lit[strongest], greaterThan(still[strongest] + 40), reason: 'light in the constant colour: $lit vs $still');

      // أي لون آخر يعمل بلا صورة جديدة: أخضر
      final green = await mean(tester, await draw(tester, HeartbeatFrame.loop(.28), const Color(0xFF00D060)), leftOfHeart);
      expect(green[1], greaterThan(green[0] + 40), reason: '$green');
      expect(green[1], greaterThan(lit[1] + 40), reason: '$green vs $lit');
    });

    testWidgets('red is only on the heart and the pulse line', (tester) async {
      for (final q in [.1, .28, .45, .7, .867]) {
        final image = await draw(tester, HeartbeatFrame.loop(q), kHeartbeatLightColor);
        final bg = await mean(tester, image, background);
        expect(bg[0], lessThan(20), reason: 'background at $q: $bg');
      }
      // الضوء على الخط الأيسر في أول الدورة
      final line = await mean(tester, await draw(tester, HeartbeatFrame.loop(.1), kHeartbeatLightColor), leftLine);
      final lineRest = await mean(tester, await draw(tester, HeartbeatFrame.still, kHeartbeatLightColor), leftLine);
      expect(line[0], greaterThan(lineRest[0] + 15), reason: '$line vs $lineRest');
    });

    testWidgets('opening: nothing at first, the whole picture at the end', (tester) async {
      const heartCentre = Rect.fromLTWH(330, 250, 60, 60);
      final start = await mean(tester, await draw(tester, HeartbeatFrame.opening(0), kHeartbeatLightColor), heartCentre);
      expect(start.reduce((a, b) => a + b), lessThan(3), reason: '$start');
      final end = await mean(tester, await draw(tester, HeartbeatFrame.opening(1), kHeartbeatLightColor), heartCentre);
      final rest = await mean(tester, await draw(tester, HeartbeatFrame.rest, kHeartbeatLightColor), heartCentre);
      for (var i = 0; i < 3; i++) {
        expect(end[i], moreOrLessEquals(rest[i], epsilon: 1.5));
      }
      // تخطّي: عند نهاية التلاشي يساوي الإطار الأول من الدورة
      final skipped =
          await mean(tester, await draw(tester, HeartbeatFrame.opening(.3, fade: 1), kHeartbeatLightColor), heartCentre);
      for (var i = 0; i < 3; i++) {
        expect(skipped[i], moreOrLessEquals(rest[i], epsilon: 1.5));
      }
    });
  });
}
