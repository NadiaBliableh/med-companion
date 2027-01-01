// شريط المؤقّت فوق تطبيق صغير: لا يغطّي، يبقى مع كل شاشة، أدواته، الرسائل، وشاشة النهاية.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/focus/focus_bar.dart';
import 'package:mobile/focus/focus_button.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_end_screen.dart';
import 'package:mobile/focus/focus_store.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/profile/profile_api.dart';

import 'focus_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

/// شاشة بحالة، وأزرار تفتح شاشة ثانية ونافذة وشاشة 3D.
class _Page extends StatefulWidget {
  const _Page(this.api);
  final ProfileApi api;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  int count = 0;

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Column(children: [
            Text('top $count', key: const ValueKey('page-top')),
            FocusEntryButton(api: widget.api),
            TextButton(key: const ValueKey('page-add'), onPressed: () => setState(() => count++), child: const Text('add')),
            TextButton(
              key: const ValueKey('page-push'),
              onPressed: () => _push(const Scaffold(body: Text('second page', key: ValueKey('second')))),
              child: const Text('push'),
            ),
            TextButton(
              key: const ValueKey('page-station'),
              onPressed: () => _push(const FocusBarZone(
                  mode: FocusBarMode.quiet, child: Scaffold(body: Text('station', key: ValueKey('station'))))),
              child: const Text('station'),
            ),
            TextButton(
              key: const ValueKey('page-dialog'),
              onPressed: () => showDialog<void>(context: context, builder: (_) => const AlertDialog(content: Text('dialog'))),
              child: const Text('dialog'),
            ),
          ]),
        ),
        bottomNavigationBar: const SizedBox(key: ValueKey('bottom'), height: 56),
      );
}

void main() {
  late FakeFocusServer server;
  late MemoryFocusStore store;
  late FakeDevice device;
  late DateTime now;
  late ProfileApi api;
  final nav = GlobalKey<NavigatorState>();

  // يُنشأ داخل الاختبار لا في setUp: وإلا علقت وعوده خارج ساعة الاختبار الوهمية.
  FocusController? made;
  FocusController create() {
    final c = FocusController(send: server.send, store: store, device: device, clock: () => now);
    FocusController.use(api, c);
    return c;
  }

  setUp(() {
    appLanguage.value = 'en';
    server = FakeFocusServer();
    store = MemoryFocusStore();
    device = FakeDevice();
    now = DateTime.utc(2026, 12, 28, 10);
    api = ProfileApi(
      baseUrl: 'http://test.invalid',
      readToken: () async => 't',
      clearToken: () async {},
      client: MockClient((_) async => http.Response(jsonEncode({}), 200)),
    );
    made = null;
  });
  tearDown(() {
    FocusController.detach(api);
    appLanguage.value = 'en';
  });

  FocusController c() => made ??= create();

  Future<void> pump(WidgetTester tester,
      {Size size = const Size(375, 812), double scale = 1, double notch = 0, Widget? home}) async {
    c();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      builder: (context, child) => Directionality(
        textDirection: appTextDirection,
        child: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale), padding: EdgeInsets.only(top: notch)),
          child: FocusBarHost(child: child!),
        ),
      ),
      home: home ?? _Page(api),
    ));
    await tester.pumpAndSettle();
  }

  /// الوقت يمر، ثم نبضة من مؤقّت الشريط.
  Future<void> pass(WidgetTester tester, Duration d) async {
    now = now.add(d);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(_k(key));
    await tester.tap(_k(key));
    await tester.pumpAndSettle();
  }

  String clock(WidgetTester tester) => tester.widget<Text>(_k('focus-clock')).data!;
  double barBottom(WidgetTester tester) => tester.getRect(_k('focus-bar')).bottom;

  testWidgets('one tap starts; the timer counts up above the screen and covers nothing', (tester) async {
    await pump(tester, notch: 40);
    expect(_k('focus-bar'), findsNothing);
    expect(tester.getRect(_k('page-top')).top, 40);
    await tap(tester, 'page-add');
    await tap(tester, 'focus-entry');
    expect(clock(tester), '00:00');
    expect(_k('focus-entry'), findsNothing);
    expect(barBottom(tester), 40 + 44); // الحافة + الشريط
    expect(tester.getRect(_k('page-top')).top, barBottom(tester)); // الحافة لا تُحتسب مرتين
    expect(tester.getRect(_k('bottom')).bottom, 812);
    expect(find.text('top 1'), findsOneWidget); // الشاشة نفسها، بحالتها
    await pass(tester, const Duration(minutes: 65));
    expect(clock(tester), '1:05:00');
  });

  testWidgets('it stays above a pushed screen and above a dialog, and back works', (tester) async {
    await pump(tester);
    await tap(tester, 'focus-entry');
    await tap(tester, 'page-push');
    expect(tester.getRect(_k('second')).top, greaterThanOrEqualTo(barBottom(tester)));
    expect(c().active!.running, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'page-dialog');
    await tap(tester, 'focus-toggle'); // الشريط يعمل والنافذة مفتوحة
    expect(_k('focus-panel'), findsOneWidget);
    expect(find.text('dialog'), findsWidgets);
  });

  testWidgets('tap opens pause, goal, break and end; the panel pushes the screen down', (tester) async {
    await pump(tester);
    await tap(tester, 'focus-entry');
    expect(_k('focus-panel'), findsNothing);
    await tap(tester, 'focus-toggle');
    for (final k in ['focus-pause', 'focus-break', 'focus-end', 'focus-goal-none', 'focus-goal-25', 'focus-goal-50', 'focus-goal-custom']) {
      expect(_k(k), findsOneWidget, reason: k);
    }
    expect(tester.getRect(_k('page-top')).top, greaterThanOrEqualTo(barBottom(tester)));

    await pass(tester, const Duration(minutes: 5));
    await tap(tester, 'focus-pause');
    await pass(tester, const Duration(minutes: 5));
    expect(clock(tester), '05:00');
    expect(find.text('Paused'), findsOneWidget);
    await tap(tester, 'focus-pause');
    await pass(tester, const Duration(minutes: 1));
    expect(clock(tester), '06:00');

    await tap(tester, 'focus-break');
    expect(clock(tester), '05:00');
    await pass(tester, const Duration(minutes: 5));
    expect(find.text('Break is over'), findsOneWidget);
    expect((device.chimes, clock(tester)), (1, '06:00'));
  });

  testWidgets('goal: chosen and changed from the timer, reached softly, and it keeps counting', (tester) async {
    await pump(tester);
    await tap(tester, 'focus-entry');
    await tap(tester, 'focus-toggle');
    await tap(tester, 'focus-goal-custom');
    expect(tester.widget<Text>(_k('focus-goal-label')).data, '30 minutes');
    // I-755: «هدف آخر» يبقى مفتوحًا عند المرور على 25 و50، فكل القيم من 5 إلى 180 ممكنة،
    // وسطر الصوت تحته لا يتحرّك تحت الإصبع.
    bool lit(String key) => tester.widget<ChoiceChip>(_k(key)).selected;
    final soundAt = tester.getTopLeft(_k('focus-alerts')).dy;
    await tap(tester, 'focus-goal-less');
    expect(c().active!.goalMinutes, 25);
    expect(tester.widget<Text>(_k('focus-goal-label')).data, '25 minutes');
    expect((lit('focus-goal-custom'), lit('focus-goal-25')), (true, false));
    expect(tester.getTopLeft(_k('focus-alerts')).dy, soundAt);
    expect(c().alerts, isTrue);
    for (var m = 20; m >= 5; m -= 5) {
      await tap(tester, 'focus-goal-less');
      expect(c().active!.goalMinutes, m);
    }
    expect(tester.widget<IconButton>(_k('focus-goal-less')).onPressed, isNull); // الحدّ الأدنى 5
    expect(tester.getTopLeft(_k('focus-alerts')).dy, soundAt);
    expect(c().alerts, isTrue); // لا ضغطة وصلت مفتاح الصوت
    for (var m = 10; m <= 55; m += 5) {
      await tap(tester, 'focus-goal-more');
      expect(c().active!.goalMinutes, m);
    }
    expect(tester.widget<Text>(_k('focus-goal-label')).data, '55 minutes'); // مرّ على 50 وبقي
    c().setGoal(180);
    await tester.pump();
    expect(tester.widget<IconButton>(_k('focus-goal-more')).onPressed, isNull); // الحدّ الأعلى 180
    // شارة جاهزة: يُغلق العدّاد وتُعلَّم هي
    await tap(tester, 'focus-goal-25');
    expect(_k('focus-goal-label'), findsNothing);
    expect((lit('focus-goal-custom'), lit('focus-goal-25')), (false, true));
    await tap(tester, 'focus-toggle');
    expect(_k('focus-goal-line'), findsOneWidget);

    await pass(tester, const Duration(minutes: 25));
    expect(find.text('Goal reached: 25 minutes'), findsOneWidget);
    expect(device.chimes, 1);
    await pass(tester, const Duration(minutes: 10));
    expect(find.text('Goal reached: 25 minutes'), findsNothing);
    expect(clock(tester), '35:00');
    expect(c().active!.running, isTrue);
  });

  testWidgets('background: it keeps counting, with no question on return', (tester) async {
    await pump(tester);
    await tap(tester, 'focus-entry');
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    now = now.add(const Duration(minutes: 90));
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(clock(tester), '1:30:00');
    expect(c().active!.running, isTrue);
    expect(_k('focus-panel'), findsNothing);
  });

  testWidgets('ending asks once; under a minute says it is not saved', (tester) async {
    await pump(tester);
    await tap(tester, 'focus-entry');
    await tap(tester, 'focus-toggle');
    await tap(tester, 'focus-end');
    expect(find.textContaining("won't be saved"), findsOneWidget);
    await pass(tester, const Duration(minutes: 5));
    expect(find.textContaining('5 minutes so far'), findsOneWidget); // يتحدّث والسؤال ظاهر
    await tap(tester, 'focus-end-no');
    expect(c().phase, FocusPhase.session);
    await tap(tester, 'focus-toggle');
    await tap(tester, 'focus-end');
    await tap(tester, 'focus-end-yes');
    expect(_k('focus-bar'), findsNothing);
    expect(server.stored.single['active_seconds'], 300);
  });

  testWidgets('station and full-screen 3D: a thin line; the end waits until they close', (tester) async {
    await pump(tester);
    await tap(tester, 'focus-entry');
    await tap(tester, 'page-station');
    expect(tester.getSize(_k('focus-bar')).height, FocusBarHost.slimHeight);
    await pass(tester, const Duration(minutes: 2));
    expect(clock(tester), '02:00');
    await pass(tester, const Duration(hours: 3));
    expect(tester.getSize(_k('focus-bar')).height, FocusBarHost.slimHeight);
    expect(find.text('The timer stopped at 3 hours. All of it is saved'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_k('focus-bar'), findsNothing);
    expect(c().phase, FocusPhase.done);
  });

  testWidgets('the app lock hides it, and time keeps counting', (tester) async {
    await pump(tester);
    await tap(tester, 'focus-entry');
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const FocusBarZone(mode: FocusBarMode.hidden, child: Scaffold(body: Text('locked')))));
    await tester.pumpAndSettle();
    expect(_k('focus-bar'), findsNothing);
    now = now.add(const Duration(minutes: 10));
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    await pass(tester, Duration.zero);
    expect(clock(tester), '10:00');
  });

  group('end screen', () {
    Future<void> end(WidgetTester tester, Duration length, {Size size = const Size(375, 812), double scale = 1}) async {
      await c().start();
      now = now.add(length);
      c().end();
      await pump(tester, size: size, scale: scale, home: FocusEndScreen(controller: c(), onOpenCity: () {}));
    }

    testWidgets('minutes, new items by name, the city and another session', (tester) async {
      server.extra = {
        'new_items': [
          {'id': 'bench', 'name_ar': 'مقعد', 'name_en': 'Bench'},
          {'id': 'nurse', 'name_ar': 'تمريض', 'name_en': 'Nurse'},
        ],
        'new_cities': [
          {'id': 'jenin', 'name_ar': 'جنين', 'name_en': 'Jenin'}
        ],
      };
      await end(tester, const Duration(minutes: 15));
      expect(find.text('Well done! 15 minutes'), findsOneWidget);
      expect(find.text('Saved. Total study time: 15 min'), findsOneWidget);
      expect(find.text('New in your city: Bench, Nurse'), findsOneWidget);
      expect(find.text('New city: Jenin'), findsOneWidget);
      expect(_k('focus-city'), findsOneWidget);
      expect(_k('focus-another'), findsOneWidget);
      expect(_k('focus-limit'), findsNothing);
    });

    testWidgets('three hours: says so kindly', (tester) async {
      await end(tester, const Duration(hours: 9));
      expect(find.text('Well done! 180 minutes'), findsOneWidget);
      expect(_k('focus-limit'), findsOneWidget);
    });

    testWidgets('under a minute, and offline', (tester) async {
      await end(tester, const Duration(seconds: 40));
      expect(find.textContaining('it was not saved'), findsOneWidget);
      expect(_k('focus-city'), findsNothing);
      server.online = false;
      await tester.pumpWidget(const SizedBox());
      await end(tester, const Duration(minutes: 5));
      expect(find.textContaining('Saved on this device'), findsOneWidget);
    });

    testWidgets('"another session" starts at once; close goes back', (tester) async {
      await pump(tester);
      Future<void> finish() async {
        now = now.add(const Duration(minutes: 5));
        c().end();
        openFocusEnd(nav.currentContext!, controller: c(), api: api, onSignedOut: () {});
        await tester.pumpAndSettle();
      }

      await tap(tester, 'focus-entry');
      await finish();
      await tap(tester, 'focus-another');
      expect(_k('focus-done'), findsNothing);
      expect(clock(tester), '00:00');
      await finish();
      await tap(tester, 'focus-close');
      expect(c().phase, FocusPhase.idle);
      expect(_k('focus-entry'), findsOneWidget);
    });
  });

  group('fits, AR and EN', () {
    const sizes = [Size(375, 667), Size(744, 1133), Size(1133, 744)];
    final views = <String, Future<void> Function(WidgetTester)>{
      'panel': (tester) async {
        await tap(tester, 'focus-toggle');
        await tap(tester, 'focus-goal-custom');
      },
      'goal reached': (tester) async {
        c().setGoal(5);
        await pass(tester, const Duration(minutes: 5));
      },
      'end question': (tester) async {
        await tap(tester, 'focus-toggle');
        await tap(tester, 'focus-end');
      },
      'station': (tester) async {
        nav.currentState!.push(MaterialPageRoute<void>(
            builder: (_) => const FocusBarZone(mode: FocusBarMode.quiet, child: Scaffold(body: Text('station')))));
        await tester.pumpAndSettle();
      },
    };
    for (final view in views.entries) {
      testWidgets(view.key, (tester) async {
        final semantics = tester.ensureSemantics();
        for (final lang in ['en', 'ar']) {
          appLanguage.value = lang;
          for (final size in sizes) {
            for (final scale in [1.0, 2.0]) {
              c()
                ..end(showResult: false)
                ..close();
              await c().start();
              await tester.pumpWidget(const SizedBox());
              // الشاشة تحت الشريط قائمة تُمرَّر، كشاشات التطبيق.
              await pump(tester, size: size, scale: scale, home: Scaffold(body: ListView(children: [
                for (var i = 0; i < 30; i++) Text('line $i'),
              ])));
              await view.value(tester);
              final reason = '${view.key} $lang $size $scale';
              expect(tester.takeException(), isNull, reason: reason);
              expect(Directionality.of(tester.element(_k('focus-bar'))),
                  lang == 'ar' ? TextDirection.rtl : TextDirection.ltr);
              expect(barBottom(tester), lessThan(size.height * 0.85), reason: reason);
              if (scale == 1 && view.key != 'station') {
                await expectLater(tester, meetsGuideline(iOSTapTargetGuideline), reason: reason);
              }
            }
          }
        }
        semantics.dispose();
      });
    }

    testWidgets('end screen', (tester) async {
      server.extra = {
        'new_items': [
          for (var i = 0; i < 6; i++) {'id': '$i', 'name_ar': 'مبنى المستشفى $i', 'name_en': 'Hospital building $i'}
        ],
      };
      for (final lang in ['en', 'ar']) {
        appLanguage.value = lang;
        for (final size in sizes) {
          for (final scale in [1.0, 2.0]) {
            c()
              ..end(showResult: false)
              ..close();
            await c().start();
            now = now.add(const Duration(hours: 9));
            c().end();
            await tester.pumpWidget(const SizedBox());
            await pump(tester, size: size, scale: scale, home: FocusEndScreen(controller: c(), onOpenCity: () {}));
            expect(tester.takeException(), isNull, reason: '$lang $size $scale');
          }
        }
      }
    });
  });
}
