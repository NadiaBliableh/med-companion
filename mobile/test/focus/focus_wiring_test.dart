// التركيز داخل شاشات التطبيق الحقيقية: زر البدء، المؤقّت في كل تاب ومع درس واختبار، إعادة
// التشغيل، وتسجيل الخروج.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/auth/app_lock_screen.dart';
import 'package:mobile/city/city_controller.dart';
import 'package:mobile/city/city_store.dart';
import 'package:mobile/focus/focus_bar.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_models.dart';
import 'package:mobile/focus/focus_store.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/learn_home_screen.dart';
import 'package:mobile/osce/patient_station_screen.dart';
import 'package:mobile/patient_first/pf_lesson_screen.dart';
import 'package:mobile/patient_first/pf_models.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/profile/profile_screen.dart';
import 'package:mobile/shell/main_shell.dart';
import 'package:mobile/services/activity_reporter.dart';
import 'package:mobile/services/app_lock.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/study/study_screens.dart';

import '../flutter_test_config.dart' show MemoryAppLockStore;


/// ملفات التطبيق من القرص مباشرة (حزمة جديدة في كل اختبار).
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());

  @override
  Future<String> loadString(String key, {bool cache = true}) async => File(key).readAsStringSync();
}

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  late List<http.Request> requests;
  late bool online;
  var answered = 0; // جلسات تركيز وصلت الخادم الوهمي

  http.Client client() => MockClient((req) async {
      requests.add(req);
      final path = req.url.path;
      if (path.endsWith('/focus-sessions') && !online) throw http.ClientException('offline');
      if (path.endsWith('/focus-sessions')) answered++;
      final Object body = path.endsWith('/learning/subjects')
          ? {
              'subjects': [
                {'id': 1, 'title': 'Cardiovascular system', 'topics_count': 1, 'lessons_count': 1, 'available_lessons_count': 1}
              ]
            }
          : path.endsWith('/focus-sessions')
              ? {'status': 'recorded', 'active_seconds': 60, 'total_study_seconds': 60, 'new_items': [], 'new_cities': []}
              : path.endsWith('/weak-areas')
                  ? {'days': 30, 'items': [], 'truncated': false}
                  : path.endsWith('/profile-overview')
                      ? {
                          'profile': {'full_name': 'Test Student', 'study_year': 'year_3', 'preferred_language': 'en'},
                          'stats': {'current_streak_days': 0, 'total_study_seconds': 60},
                          'weekly_activity': [],
                        }
                      : {'id': 1, 'full_name': 'Test Student', 'email': 's@test.local', 'preferred_language': 'en'};
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
      });

  ProfileApi api() => ProfileApi(
      baseUrl: 'http://test.invalid', readToken: () async => 't', clearToken: () async {}, client: client());

  setUp(() {
    appLanguage.value = 'en';
    requests = [];
    online = true;
    answered = 0;
  });

  Future<void> pump(WidgetTester tester, Widget home, {Size size = const Size(744, 1133)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      builder: (_, child) =>
          Directionality(textDirection: appTextDirection, child: FocusBarHost(child: child!)),
      home: home,
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('the button is on Learn home, the study plan and the profile', (tester) async {
    await pump(tester, LearnHomeScreen(api: api(), onSignedOut: () {}));
    expect(_k('focus-entry'), findsOneWidget);
    expect(tester.getRect(_k('focus-entry')).bottom, lessThan(tester.getRect(_k('study-plan-entry')).top));
    await pump(tester, ProfileScreen(api: api(), onSignedOut: () {}));
    expect(_k('focus-entry'), findsOneWidget);
    await pump(tester, StudyPlanScreen(services: StudyServices(api: api(), bundle: _DiskBundle())));
    expect(_k('focus-entry'), findsOneWidget);
  });

  testWidgets('one tap on the real button, then a quiz and a lesson under the timer', (tester) async {
    final a = api();
    await pump(tester, StudyPlanScreen(services: StudyServices(api: a, bundle: _DiskBundle(), fetchWeak: (_) async => [])));
    final c = FocusController.of(a);
    await tap(tester, _k('focus-entry'));
    expect((c.active!.running, find.byType(StudyPlanScreen).evaluate().length), (true, 1));
    await tap(tester, _k('study-start'));
    expect(find.byType(StudyQuizScreen), findsOneWidget);
    expect(_k('focus-bar'), findsOneWidget);
    expect(tester.getRect(find.byType(StudyQuizScreen)).top, tester.getRect(_k('focus-bar')).bottom);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(StudyPlanScreen), findsOneWidget);

    final lesson = (jsonDecode(File('assets/patient_first/catalog.json').readAsStringSync())['lessons'] as List)
        .firstWhere((l) => l['available'] != false)['id'] as String;
    tester.state<NavigatorState>(find.byType(Navigator).first).push(
        MaterialPageRoute<void>(builder: (_) => PatientFirstLessonByIdScreen(lessonId: lesson, repository: PfRepository(bundle: _DiskBundle()))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(PatientFirstLessonByIdScreen)).top, tester.getRect(_k('focus-bar')).bottom);
    expect(c.active!.running, isTrue);
    c.end(showResult: false);
    await tester.pumpWidget(const SizedBox());
    FocusController.detach(a);
  });

  /// مهلات التخزين والطلبات في الـshell تنتهي قبل فحص المؤقّتات المعلّقة.
  Future<void> settleShell(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  group('restart through the app shell', () {
    setUp(() => AuthService.accessToken = 't');
    tearDown(() {
      AuthService.accessToken = null;
      ActivityReporter.instance = null;
      FocusController.defaultStore = MemoryFocusStore.new;
    });

    Future<void> restartWith(WidgetTester tester, Duration ago, {Size size = const Size(744, 1133)}) async {
      final store = MemoryFocusStore();
      final start = DateTime.now().subtract(ago);
      // محفوظة باسم الحساب 1 (الخادم الوهمي يعرّف صاحب التوكن بهذا الرقم)
      await store.save(FocusState(active: FocusSession(id: 'r', startedAt: start)..resumeAt(start)), 'a1');
      FocusController.defaultStore = () => store;
      // MainShell ينشئ ProfileApi بنفسه.
      await http.runWithClient(
          () => pump(tester, MainShell(loginBuilder: () => const Text('login')), size: size), client);
    }

    testWidgets('still running: back in the timer, on every main screen, with the bottom bar', (tester) async {
      for (final (lang, size) in const [
        ('en', Size(375, 812)),
        ('ar', Size(375, 812)),
        ('en', Size(744, 1133)),
        ('ar', Size(1133, 744)),
      ]) {
        appLanguage.value = lang;
        await restartWith(tester, const Duration(minutes: 5), size: size);
        for (var tab = 0; tab < 4; tab++) {
          await tester.tap(find.byType(NavigationDestination).at(tab));
          await tester.pumpAndSettle();
          final reason = '$lang $size tab $tab';
          expect(tester.takeException(), isNull, reason: reason);
          final bar = tester.getRect(_k('focus-bar'));
          expect(bar.top, 0, reason: reason);
          expect(bar.height, tab == 2 ? FocusBarHost.slimHeight : 44, reason: reason);
          expect(tester.getRect(find.byType(MainShell)).top, bar.bottom, reason: reason);
          expect(tester.widget<Text>(_k('focus-clock')).data, startsWith('05:'), reason: reason);
          expect(tester.getRect(find.byType(NavigationBar)).bottom, size.height, reason: reason);
          appLanguage.value = lang; // الملف الشخصي الوهمي إنجليزي
        }
        await settleShell(tester);
      }
    });

    testWidgets('forgotten for hours: three hours are saved, and the end says so once', (tester) async {
      await restartWith(tester, const Duration(hours: 5));
      expect(find.text('Well done! 180 minutes'), findsOneWidget);
      expect(_k('focus-limit'), findsOneWidget);
      expect(_k('focus-bar'), findsNothing);
      await tap(tester, _k('focus-close'));
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(_k('focus-done'), findsNothing);
      final sent = requests.singleWhere((r) => r.url.path.endsWith('/focus-sessions'));
      expect(jsonDecode(sent.body)['active_seconds'], 3 * 3600);
      await settleShell(tester);
    });

    testWidgets('ended from the timer on the profile: end screen, then fresh numbers', (tester) async {
      await restartWith(tester, const Duration(minutes: 5));
      await tester.tap(find.byType(NavigationDestination).at(3));
      await tester.pumpAndSettle();
      int loads() => requests.where((r) => r.url.path.endsWith('/profile-overview')).length;
      final before = loads();
      await tap(tester, _k('focus-toggle'));
      await tap(tester, _k('focus-end'));
      await tap(tester, _k('focus-end-yes'));
      expect(find.text('Well done! 5 minutes'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4)); // مهلة تخزين الأحداث قبل التحديث
      await tester.pumpAndSettle();
      expect(loads(), before + 1);
      await tap(tester, _k('focus-close'));
      await settleShell(tester);
    });

    testWidgets('three hours end behind the app lock: nothing shows until it is unlocked', (tester) async {
      final lock = MemoryAppLockStore()..values.addAll({'mc_app_lock_enabled': '1', 'mc_app_lock_token': 't'});
      final before = AppLock.store;
      AppLock.store = lock;
      AppLock.reset();
      expect(await AppLock.isEnabled(), isTrue);
      addTearDown(() {
        AppLock.store = before;
        AppLock.now = DateTime.now;
        AppLock.reset();
      });
      final nav = GlobalKey<NavigatorState>();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);
      await http.runWithClient(
          () => tester.pumpWidget(MaterialApp(
                navigatorKey: nav,
                builder: (_, child) => AppLockGuard(
                  navigatorKey: nav,
                  loginBuilder: (_) => const Text('login'),
                  child: FocusBarHost(child: child!),
                ),
                home: MainShell(loginBuilder: () => const Text('login')),
              )),
          client);
      await tester.pumpAndSettle();
      await tap(tester, _k('focus-entry'));
      final s = FocusController.current.value!.active!;
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      s.runningSince = s.runningSince!.subtract(const Duration(hours: 4));
      AppLock.now = () => DateTime.now().add(const Duration(hours: 4));
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsOneWidget);
      expect(_k('focus-bar'), findsNothing);
      expect(find.byKey(const ValueKey('focus-done'), skipOffstage: false), findsNothing);

      tester.widget<AppLockScreen>(find.byType(AppLockScreen)).onUnlocked();
      await tester.pumpAndSettle();
      expect(find.byType(AppLockScreen), findsNothing);
      expect(_k('focus-limit'), findsOneWidget);
      await settleShell(tester);
    });

    testWidgets('signed out: no timer on the login screen', (tester) async {
      await restartWith(tester, const Duration(minutes: 5));
      expect(_k('focus-bar'), findsOneWidget);
      tester.widget<LearnHomeScreen>(find.byType(LearnHomeScreen)).onSignedOut();
      await tester.pumpAndSettle();
      expect(find.text('login'), findsOneWidget);
      expect(_k('focus-bar'), findsNothing);
      await settleShell(tester);
    });
  });

  testWidgets('the real OSCE station gets the thin line', (tester) async {
    final a = api();
    await FocusController.of(a).start();
    await pump(tester, const PatientStationScreen(caseId: 1), size: const Size(812, 375));
    expect(tester.getSize(_k('focus-bar')).height, FocusBarHost.slimHeight);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    FocusController.detach(a);
  });

  testWidgets('logging out during a session saves its minutes first', (tester) async {
    final a = api();
    final c = FocusController.of(a);
    await c.start();
    c.active!.accumulatedMs = 120000;
    var out = false;
    await pump(tester, ProfileScreen(api: a, onSignedOut: () => out = true));
    await tester.ensureVisible(find.text('Log out'));
    await tester.tap(find.text('Log out'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(_k('focus-logout-warning'), findsNothing);
    expect(out, isTrue);
    final sent = requests.singleWhere((r) => r.url.path.endsWith('/focus-sessions'));
    expect(jsonDecode(sent.body)['active_seconds'], greaterThanOrEqualTo(120));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('logging out with unsent minutes asks nothing and deletes nothing: they wait for the account', (tester) async {
    final store = MemoryFocusStore();
    FocusController.defaultStore = () => store;
    addTearDown(() => FocusController.defaultStore = MemoryFocusStore.new);
    online = false;
    final a = api();
    final c = FocusController.of(a);
    await c.start();
    c.active!.accumulatedMs = 120000;
    c.end();
    await tester.pumpAndSettle();
    expect(c.pendingCount, 1);
    var out = false;
    await pump(tester, ProfileScreen(api: a, onSignedOut: () => out = true));
    await tester.ensureVisible(find.text('Log out'));
    await tester.tap(find.text('Log out'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(_k('focus-logout-warning'), findsNothing);
    expect(out, isTrue);
    await tester.pumpWidget(const SizedBox());
    FocusController.detach(a);
    // ما زالت على الجهاز باسم الحساب 1، ولم يصل الخادم شيء
    expect((await store.load('a1')).queue.single['active_seconds'], 120);
    expect(answered, 0);

    // الحساب نفسه يدخل من جديد والاتصال عاد: تُرسل
    online = true;
    requests.clear();
    final again = FocusController.of(api());
    await again.ready;
    await tester.pumpAndSettle();
    await again.flush();
    await tester.pumpAndSettle();
    final sent = requests.where((r) => r.url.path.endsWith('/focus-sessions')).toList();
    expect(jsonDecode(sent.single.body)['active_seconds'], 120);
    expect(again.pendingCount, 0);
    expect((await store.load('a1')).queue, isEmpty);
  });

  test('the owner of what is saved is the signed-in account, as "my city" knows it', () async {
    final cities = MemoryCityStore();
    CityController.defaultStore = () => cities;
    addTearDown(() => CityController.defaultStore = MemoryCityStore.new);
    online = true;
    requests = [];
    final a = api();
    final resolve = FocusController.ownerOf(a);
    // لم يُعرف رقم الحساب على الجهاز بعد: باسم جلسة الدخول، بلا أي طلب
    final before = (await resolve(ask: false))!;
    expect((before.settled, before.key), (false, 't${before.login}'));
    expect(requests, isEmpty);
    // يُسأل الخادم: دخول جديد
    final asked = (await resolve(ask: true))!;
    expect((asked.key, asked.settled, asked.sameLogin, asked.login), ('a1', true, false, before.login));
    expect(requests.single.url.path, endsWith('/students/me'));
    expect((await resolve(ask: false))!.sameLogin, isFalse);
    // التطبيق يُفتح من جديد بنفس جلسة الدخول: معروف من الجهاز، بلا طلب
    requests.clear();
    final reopened = (await FocusController.ownerOf(api())(ask: false))!;
    expect((reopened.key, reopened.sameLogin), ('a1', true));
    expect(requests, isEmpty);
    // جلسة دخول أخرى (توكن آخر) لا تُعرف من الجهاز
    final other = ProfileApi(
        baseUrl: 'http://test.invalid', readToken: () async => 'another', clearToken: () async {}, client: client());
    final second = (await FocusController.ownerOf(other)(ask: false))!;
    expect((second.settled, second.login == before.login), (false, false));
    // بلا توكن: لا صاحب
    final nobody = ProfileApi(
        baseUrl: 'http://test.invalid', readToken: () async => null, clearToken: () async {}, client: client());
    expect(await FocusController.ownerOf(nobody)(ask: true), isNull);
  });
}
