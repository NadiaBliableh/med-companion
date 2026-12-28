// التركيز داخل شاشات التطبيق الحقيقية: أزرار البدء، المحتوى الفعلي، والاستعادة من MainShell.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_models.dart';
import 'package:mobile/focus/focus_screen.dart';
import 'package:mobile/focus/focus_store.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/learn_home_screen.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/profile/profile_screen.dart';
import 'package:mobile/shell/main_shell.dart';
import 'package:mobile/services/activity_reporter.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/study/study_screens.dart';

import 'focus_fakes.dart';

/// ملفات التطبيق من القرص مباشرة (حزمة جديدة في كل اختبار).
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());

  @override
  Future<String> loadString(String key, {bool cache = true}) async => File(key).readAsStringSync();
}

/// نفس خدمات الجلسة (بلا api)، بملفات من القرص.
StudyServices _study() => StudyServices(bundle: _DiskBundle(), fetchWeak: (_) async => []);

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  late List<http.Request> requests;
  late bool online;

  ProfileApi api() => ProfileApi(
        baseUrl: 'http://test.invalid',
        readToken: () async => 't',
        clearToken: () async {},
        client: MockClient((req) async {
          requests.add(req);
          final path = req.url.path;
          if (path.endsWith('/focus-sessions') && !online) throw http.ClientException('offline');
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
        }),
      );

  setUp(() {
    appLanguage.value = 'en';
    requests = [];
    online = true;
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(744, 1133);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: home));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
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
    await pump(tester, StudyPlanScreen(services: _study()));
    expect(_k('focus-entry'), findsNothing); // داخل الجلسة
  });

  for (final activity in FocusActivity.values.where((a) => a.inApp)) {
    testWidgets('real content opens under the timer: ${activity.code}', (tester) async {
      final a = api();
      final c = FocusController(send: FocusController.apiSender(a), device: FakeDevice());
      await c.start(FocusChoice(activity: activity));
      await pump(tester, FocusScreen(controller: c, api: a, onSignedOut: () {}, study: _study()));
      expect(tester.takeException(), isNull);
      expect(_k('focus-bar'), findsOneWidget);
      expect(
        switch (activity) {
          FocusActivity.plan => find.byType(StudyPlanScreen),
          FocusActivity.cards || FocusActivity.quiz => find.byType(StudyQuizScreen),
          FocusActivity.body => _k('body-credit-line'),
          _ => _k('focus-subject-1'),
        },
        findsOneWidget,
      );
    });
  }

  testWidgets('leaving the quiz offers another round, not an empty page', (tester) async {
    final a = api();
    final c = FocusController(send: FocusController.apiSender(a), device: FakeDevice());
    await c.start(const FocusChoice(activity: FocusActivity.quiz));
    await pump(tester, FocusScreen(controller: c, api: a, onSignedOut: () {}, study: _study()));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Another round?'), findsOneWidget);
    await tap(tester, find.text('Start another round'));
    expect(find.byType(StudyQuizScreen), findsOneWidget);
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

    Future<void> restartWith(WidgetTester tester, FocusChoice choice, Duration ago) async {
      final store = MemoryFocusStore();
      final start = DateTime.now().subtract(ago);
      await store.save(FocusState(
          active: FocusSession(
              id: 'r', activity: choice.activity, plannedSeconds: choice.minutes * 60, startedAt: start)
            ..resumeAt(start)));
      FocusController.defaultStore = () => store;
      await pump(tester, MainShell(loginBuilder: () => const Text('login')));
    }

    testWidgets('an outside session that is still running opens again', (tester) async {
      await restartWith(tester, const FocusChoice(activity: FocusActivity.outside), const Duration(minutes: 5));
      expect(_k('focus-outside'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      await settleShell(tester);
    });

    testWidgets('one that ended while the app was closed shows its result', (tester) async {
      await restartWith(tester, const FocusChoice(activity: FocusActivity.outside), const Duration(hours: 5));
      expect(find.text('Well done! 25 minutes'), findsOneWidget);
      await tap(tester, _k('focus-close'));
      expect(find.byType(NavigationBar), findsOneWidget);
      await settleShell(tester);
    });
  });

  testWidgets('logging out with unsent minutes asks first', (tester) async {
    online = false;
    final a = api();
    final c = FocusController.of(a);
    await c.start(const FocusChoice(activity: FocusActivity.outside));
    c.active!.accumulatedMs = 120000;
    c.end();
    await tester.pumpAndSettle();
    var out = false;
    await pump(tester, ProfileScreen(api: a, onSignedOut: () => out = true));
    await tester.ensureVisible(find.text('Log out'));
    await tester.tap(find.text('Log out'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200)); // الزر يدور خلف السؤال
    }
    expect(_k('focus-logout-warning'), findsOneWidget);
    await tap(tester, find.text('Stay'));
    expect(out, isFalse);
    expect(c.pendingCount, 1);
    online = true;
    await tester.tap(find.text('Log out'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(_k('focus-logout-warning'), findsNothing);
    expect(out, isTrue);
    expect(requests.where((r) => r.url.path.endsWith('/focus-sessions') && r.method == 'POST'), isNotEmpty);
  });
}
