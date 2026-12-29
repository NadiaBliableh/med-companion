// بطاقة «مدينتي»: فارغة، ممتلئة، بلا اتصال؛ مكانها في الملف الشخصي؛ وزر شاشة النهاية.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/city/city_card.dart';
import 'package:mobile/city/city_controller.dart';
import 'package:mobile/city/city_screen.dart';
import 'package:mobile/city/city_store.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_models.dart';
import 'package:mobile/focus/focus_screen.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/profile/profile_screen.dart';

import 'city_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  late FakeCityServer server;
  late MemoryCityStore store;

  setUp(() {
    appLanguage.value = 'en';
    server = FakeCityServer();
    store = MemoryCityStore();
  });
  tearDown(() {
    appLanguage.value = 'en';
    CityController.defaultStore = MemoryCityStore.new;
  });

  CityController controller() => CityController(api: server.api(() => 't'), store: store);

  Future<void> pump(WidgetTester tester, Widget child,
      {Size size = const Size(375, 812), double scale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: page!,
      ),
      home: child,
    ));
    await tester.pumpAndSettle();
  }

  Widget card(CityController c) => Directionality(
        textDirection: appTextDirection,
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CityCard(api: server.api(() => 't'), onSignedOut: () {}, controller: c),
          ),
        ),
      );

  String text(WidgetTester tester, String key) => tester.widget<Text>(_k(key)).data!;

  testWidgets('empty: one friendly line and Start, which opens the session sheet', (tester) async {
    final c = controller();
    await pump(tester, card(c));
    expect(_k('city-card-loading'), findsOneWidget);
    await c.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Your city starts with one session'), findsOneWidget);
    await tester.tap(_k('city-start'));
    await tester.pumpAndSettle();
    expect(_k('focus-start'), findsOneWidget);
  });

  testWidgets('filled: picture, its name, hours, next city, next item; the whole card opens the city', (tester) async {
    server.seconds[1] = 3600 * 30 + 1800;
    final c = controller();
    await c.refresh();
    await pump(tester, card(c));
    expect(_k('city-no-picture'), findsOneWidget); // لم تُفتح المدينة بعد
    await c.savePicture('nablus', tinyJpeg);
    await tester.pumpAndSettle();
    expect(_k('city-picture'), findsOneWidget);
    expect(text(tester, 'city-name'), 'Nablus');
    expect(text(tester, 'city-hours'), 'City hours: 30h 30m');
    expect(text(tester, 'city-next-city'), 'Jenin in 9.5 hours');
    expect(text(tester, 'city-next-item'), 'Next item: Bench in 30 minutes');

    expect(find.byType(CityScreen), findsNothing);
    for (final at in [tester.getCenter(_k('city-picture')), tester.getBottomLeft(_k('city-card')) + const Offset(12, -12)]) {
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(find.byType(CityScreen), findsOneWidget);
      await tester.tap(_k('city-back'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('an older city in the picture keeps its own name; all cities open', (tester) async {
    server.seconds[1] = 3600 * 90;
    final c = controller();
    await c.refresh();
    await c.savePicture('nablus', tinyJpeg);
    await pump(tester, card(c));
    expect(text(tester, 'city-name'), 'Nablus');
    expect(text(tester, 'city-next-city'), 'All cities are open');
    expect(_k('city-next-item'), findsNothing);
  });

  testWidgets('offline: the saved card; with nothing saved, a line and Retry', (tester) async {
    server.seconds[1] = 3600 * 12;
    final before = controller();
    await before.refresh();
    await before.savePicture('nablus', tinyJpeg);

    server.online = false;
    final c = controller();
    await c.refresh();
    await pump(tester, card(c));
    expect(_k('city-picture'), findsOneWidget);
    expect(text(tester, 'city-hours'), 'City hours: 12h 0m');

    store = MemoryCityStore();
    final fresh = controller();
    await fresh.refresh();
    await pump(tester, card(fresh));
    expect(_k('city-card-unavailable'), findsOneWidget);
    server.online = true;
    await tester.tap(_k('city-retry'));
    await tester.pumpAndSettle();
    expect(_k('city-card'), findsOneWidget);
  });

  testWidgets('fits 375, 744, 1133 and split view, AR/EN, large text', (tester) async {
    final semantics = tester.ensureSemantics();
    for (final hours in [0, 30]) {
      server.seconds[1] = 3600 * hours;
      final c = controller();
      await c.refresh();
      if (hours > 0) await c.savePicture('nablus', tinyJpeg);
      for (final lang in ['en', 'ar']) {
        appLanguage.value = lang;
        for (final size in const [Size(375, 812), Size(600, 1024), Size(744, 1133), Size(1133, 744)]) {
          for (final scale in [1.0, 2.0]) {
            await pump(tester, card(c), size: size, scale: scale);
            final reason = '$hours $lang $size $scale';
            expect(tester.takeException(), isNull, reason: reason);
            if (scale == 1) await expectLater(tester, meetsGuideline(iOSTapTargetGuideline), reason: reason);
            if (hours > 0 && scale == 1 && size.width > 700) {
              // عريضة: الصورة عند بداية القراءة.
              final picture = tester.getCenter(_k('city-picture')).dx;
              final name = tester.getCenter(_k('city-name')).dx;
              expect(picture < name, lang == 'en', reason: reason);
              expect(tester.getSize(_k('city-picture')).height, closeTo(tester.getSize(_k('city-card')).height, 2),
                  reason: reason);
            }
          }
        }
      }
      if (hours > 0) expect(text(tester, 'city-next-city'), 'جنين بعد 10 ساعات');
    }
    semantics.dispose();
  });

  group('in the app', () {
    late List<String> paths;

    ProfileApi api() => ProfileApi(
          baseUrl: 'http://test.invalid',
          readToken: () async => 't',
          clearToken: () async {},
          client: MockClient((req) async {
            paths.add(req.url.path);
            final Object body = switch (req.url.path) {
              '/students/me/profile-overview' => {
                  'profile': {'full_name': 'Test Student', 'preferred_language': 'en'},
                  'stats': {'total_study_seconds': 43200},
                },
              '/students/me/journey' => server.state(1),
              '/students/me/focus-sessions' => {'active_seconds': 1500, 'total_study_seconds': 43200},
              _ => {'id': 1, 'full_name': 'Test Student', 'email': 's@test.local', 'preferred_language': 'en'},
            };
            return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
          }),
        );

    setUp(() {
      paths = [];
      server.seconds[1] = 43200;
    });

    testWidgets('the profile shows the card after the stats, without loading the city page', (tester) async {
      for (final size in const [Size(375, 812), Size(1133, 744)]) {
        await pump(tester, ProfileScreen(api: api(), onSignedOut: () {}), size: size);
        await tester.scrollUntilVisible(_k('city-card'), 200, scrollable: find.byType(Scrollable).first);
        expect(tester.getTopLeft(_k('city-card')).dy, greaterThan(tester.getTopLeft(find.text('Studied')).dy));
        expect(find.byType(CityScreen, skipOffstage: false), findsNothing);
      }
    });

    testWidgets('the end of a session offers the city, with the hours before it', (tester) async {
      final a = api();
      final focus = FocusController.of(a);
      await focus.start(const FocusChoice(activity: FocusActivity.outside));
      focus.active!.accumulatedMs = 1500 * 1000;
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => openFocusScreen(context, controller: focus, api: a, onSignedOut: () {}),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump(const Duration(seconds: 1));
      focus.end();
      await tester.pumpAndSettle();
      await tester.ensureVisible(_k('focus-city'));
      await tester.tap(_k('focus-city'));
      await tester.pumpAndSettle();
      expect(find.byType(CityScreen), findsOneWidget);
      await CityController.of(a).refresh(); // بلا WebView هنا لا تُطلب الحالة
      final prev = CityController.of(a).statePayload(fresh: true)['prevHours']! as double;
      expect(prev, closeTo((43200 - 1500) / 3600, 1e-9));
      await tester.tap(_k('city-back'));
      await tester.pumpAndSettle();
      expect(_k('focus-done'), findsOneWidget); // الرجوع إلى شاشة النهاية
      await tester.tap(_k('focus-close'));
      await tester.pumpAndSettle();
      expect(paths, contains('/students/me/focus-sessions'));
    });
  });
}
