// شاشات التركيز: البدء بضغطتين، الشريط الصغير، الإنهاء، الاستراحة، المقاسات واللغتان.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/focus/focus_content.dart';
import 'package:mobile/focus/focus_controller.dart';
import 'package:mobile/focus/focus_models.dart';
import 'package:mobile/focus/focus_screen.dart';
import 'package:mobile/focus/focus_sheet.dart';
import 'package:mobile/focus/focus_store.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/profile/profile_api.dart';

import 'focus_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

ProfileApi _api() => ProfileApi(
      baseUrl: 'http://test.invalid',
      readToken: () async => 't',
      clearToken: () async {},
      client: MockClient((_) async => http.Response(jsonEncode({'subjects': []}), 200)),
    );

class _Page extends StatefulWidget {
  const _Page({required this.visible});
  final bool visible;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  int count = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          Text('count $count'),
          TextButton(key: const ValueKey('page-add'), onPressed: () => setState(() => count++), child: const Text('add')),
          TextButton(
            key: const ValueKey('page-push'),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('second page')))),
            child: const Text('push'),
          ),
          TextButton(
              key: const ValueKey('page-back'), onPressed: () => Navigator.of(context).maybePop(), child: const Text('back')),
        ]),
      );
}

void main() {
  late FakeFocusServer server;
  late MemoryFocusStore store;
  late FakeDevice device;
  late DateTime now;
  var ids = 0;

  FocusController controller() => FocusController(
      send: server.send, store: store, device: device, clock: () => now, newId: () => 'w-${ids++}');

  setUp(() {
    appLanguage.value = 'en';
    server = FakeFocusServer();
    store = MemoryFocusStore();
    device = FakeDevice();
    now = DateTime.utc(2026, 12, 28, 10);
  });
  tearDown(() => appLanguage.value = 'en');

  Future<void> pump(WidgetTester tester, Widget home, {Size size = const Size(375, 812), double scale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: home,
    ));
    await tester.pumpAndSettle();
  }

  Widget screen(FocusController c, {VoidCallback? city}) => FocusScreen(
        controller: c,
        api: _api(),
        onSignedOut: () {},
        onOpenCity: city,
        contentBuilder: (_, {required visible}) => _Page(visible: visible),
      );

  /// الوقت يمر، ثم نبضة من مؤقّت الشاشة.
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

  testWidgets('starts in two taps with the last choice, and hides what is under it', (tester) async {
    await store.save(FocusState(last: const FocusChoice(activity: FocusActivity.outside, minutes: 50)));
    final c = controller();
    await pump(
      tester,
      Scaffold(
        body: FocusEntryButton(api: _api(), onSignedOut: () {}, controller: c),
        bottomNavigationBar: const Text('bottom bar'),
      ),
    );
    await tap(tester, 'focus-entry'); // 1
    await tap(tester, 'focus-start'); // 2
    expect(_k('focus-outside'), findsOneWidget);
    expect(clock(tester), '50:00');
    expect(find.text('bottom bar'), findsNothing);
  });

  testWidgets('sheet: another activity, a custom length, no OSCE station; the choice is remembered', (tester) async {
    final c = controller();
    await pump(tester, Scaffold(body: FocusEntryButton(api: _api(), onSignedOut: () {}, controller: c)));
    await tap(tester, 'focus-entry');
    expect(find.textContaining('OSCE'), findsNothing);
    await tap(tester, 'focus-activity-outside');
    await tap(tester, 'focus-minutes-custom');
    tester.widget<Slider>(_k('focus-slider')).onChanged!(5);
    await tester.pumpAndSettle();
    expect(find.text('5 minutes'), findsOneWidget);
    await tap(tester, 'focus-alerts');
    await tap(tester, 'focus-start');
    expect(clock(tester), '05:00');
    final saved = await store.load();
    expect((saved.last.activity, saved.last.minutes, saved.alerts), (FocusActivity.outside, 5, false));
  });

  testWidgets('outside: pause, resume, +5, and ending early asks once', (tester) async {
    final c = controller();
    await c.start(const FocusChoice(activity: FocusActivity.outside, minutes: 15));
    await pump(tester, screen(c));
    await pass(tester, const Duration(minutes: 5));
    expect(clock(tester), '10:00');
    await tap(tester, 'focus-pause');
    await pass(tester, const Duration(minutes: 5));
    expect(clock(tester), '10:00');
    await tap(tester, 'focus-pause');
    await tap(tester, 'focus-extend');
    expect(clock(tester), '15:00');

    await tap(tester, 'focus-end');
    expect(find.textContaining('5 minutes so far'), findsOneWidget);
    await tap(tester, 'focus-end-no');
    expect(c.phase, FocusPhase.session);
    await tap(tester, 'focus-end');
    await tap(tester, 'focus-end-yes');
    expect(_k('focus-done'), findsOneWidget);
    expect(find.text('Well done! 5 minutes'), findsOneWidget);
    expect(server.stored.single['active_seconds'], 300);
  });

  testWidgets('under a minute: says before and after that it is not saved', (tester) async {
    final c = controller();
    await c.start(const FocusChoice(activity: FocusActivity.outside));
    await pump(tester, screen(c));
    await tap(tester, 'focus-end');
    expect(find.textContaining("won't be saved"), findsOneWidget);
    await tap(tester, 'focus-end-yes');
    expect(find.textContaining('it was not saved'), findsOneWidget);
    expect(_k('focus-break'), findsNothing);
    expect(server.calls, 0);
  });

  testWidgets('in-app: content with a small timer; controls on tap; back asks before ending', (tester) async {
    final c = controller();
    await c.start(const FocusChoice(activity: FocusActivity.plan));
    await pump(tester, screen(c));
    expect(find.text('count 0'), findsOneWidget);
    expect(_k('focus-pause'), findsNothing);
    expect(tester.getSize(_k('focus-bar')).height, lessThan(64));
    await tap(tester, 'focus-bar');
    expect(_k('focus-pause'), findsOneWidget);
    await tap(tester, 'focus-bar');

    await tap(tester, 'page-push');
    expect(find.text('second page'), findsOneWidget);
    expect(_k('focus-bar'), findsOneWidget); // المؤقّت يبقى فوق كل شاشة
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('count 0'), findsOneWidget);
    await tap(tester, 'page-back'); // سهم الشاشة الأولى
    expect(_k('focus-end-question'), findsOneWidget);
    expect(c.phase, FocusPhase.session);
  });

  testWidgets('in-app: background over 10 seconds asks to continue; the page keeps its state', (tester) async {
    final c = controller();
    await c.start(const FocusChoice(activity: FocusActivity.plan));
    await pump(tester, screen(c));
    await tap(tester, 'page-add');
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    now = now.add(const Duration(minutes: 30));
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(_k('focus-continue-question'), findsOneWidget);
    expect(clock(tester), '24:50');
    await tap(tester, 'focus-continue');
    expect(find.text('count 1'), findsOneWidget);
    expect(c.active!.running, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive); // split view
    await pass(tester, const Duration(minutes: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(c.active!.running, isTrue);
  });

  testWidgets('the end: new items by name, city, break, another session on the same page', (tester) async {
    server.extra = {
      'new_items': [
        {'id': 'bench', 'name_ar': 'مقعد', 'name_en': 'Bench'},
        {'id': 'nurse', 'name_ar': 'تمريض', 'name_en': 'Nurse'},
      ],
      'new_cities': [
        {'id': 'jenin', 'name_ar': 'جنين', 'name_en': 'Jenin'}
      ],
    };
    var city = 0;
    final c = controller();
    await c.start(const FocusChoice(activity: FocusActivity.plan, minutes: 15));
    c.lessonOpened('Heart chambers');
    await pump(tester, screen(c, city: () => city++));
    await tap(tester, 'page-add');
    await pass(tester, const Duration(minutes: 15));
    expect(device.chimes, 1);
    expect(find.text('Well done! 15 minutes'), findsOneWidget);
    expect(find.text('Heart chambers'), findsOneWidget);
    expect(find.text('New in your city: Bench, Nurse'), findsOneWidget);
    expect(find.text('New city: Jenin'), findsOneWidget);
    await tap(tester, 'focus-city');
    expect(city, 1);

    await tap(tester, 'focus-break');
    expect(clock(tester), '05:00');
    await pass(tester, const Duration(minutes: 5));
    expect(find.text('Break is over'), findsOneWidget);
    expect(device.chimes, 2);
    await tap(tester, 'focus-another');
    await tap(tester, 'focus-start');
    expect(find.text('count 1'), findsOneWidget); // نفس المكان
    expect(server.stored, hasLength(1)); // الاستراحة لا تُحفظ
  });

  testWidgets('the break can be skipped; no city button before the city page exists', (tester) async {
    final c = controller();
    await c.start(const FocusChoice(activity: FocusActivity.outside, minutes: 5));
    await pump(tester, screen(c));
    await pass(tester, const Duration(minutes: 5));
    expect(_k('focus-city'), findsNothing);
    await tap(tester, 'focus-break');
    await tap(tester, 'focus-break-skip');
    expect(_k('focus-start'), findsOneWidget);
  });

  testWidgets('offline: the end says it is kept on the device', (tester) async {
    server.online = false;
    final c = controller();
    await c.start(const FocusChoice(activity: FocusActivity.outside, minutes: 5));
    await pump(tester, screen(c));
    await pass(tester, const Duration(minutes: 5));
    expect(find.textContaining('Saved on this device'), findsOneWidget);
  });

  testWidgets('study services inside a session have no way to an OSCE station', (tester) async {
    expect(focusStudyServices(_api()).api, isNull);
  });

  group('every view fits', () {
    final views = <String, Future<FocusController> Function()>{
      'outside': () async {
        final c = controller();
        await c.start(const FocusChoice(activity: FocusActivity.outside, minutes: 180));
        return c;
      },
      'in-app, asking to continue': () async {
        final c = controller();
        await c.start(const FocusChoice(activity: FocusActivity.plan));
        c.screenClosed();
        return c;
      },
      'done': () async {
        server.extra = {
          'new_items': [
            for (var i = 0; i < 6; i++) {'id': '$i', 'name_ar': 'مبنى المستشفى $i', 'name_en': 'Hospital building $i'}
          ],
        };
        final c = controller();
        await c.start(const FocusChoice(activity: FocusActivity.outside));
        now = now.add(const Duration(minutes: 25));
        c.tick();
        return c;
      },
      'break': () async {
        final c = controller();
        await c.start(const FocusChoice(activity: FocusActivity.outside));
        now = now.add(const Duration(minutes: 25));
        c.tick();
        c.startBreak();
        return c;
      },
    };
    const sizes = [Size(375, 667), Size(744, 1133), Size(1133, 744)];
    for (final view in views.entries) {
      testWidgets(view.key, (tester) async {
        final semantics = tester.ensureSemantics();
        for (final lang in ['en', 'ar']) {
          appLanguage.value = lang;
          for (final size in sizes) {
            for (final scale in [1.0, 1.5, 2.0]) {
              server.stored.clear();
              await pump(tester, screen(await view.value(), city: () {}), size: size, scale: scale);
              expect(tester.takeException(), isNull, reason: '${view.key} $lang $size $scale');
              expect(Directionality.of(tester.element(_k('focus-clock').evaluate().isEmpty ? _k('focus-done') : _k('focus-clock'))),
                  lang == 'ar' ? TextDirection.rtl : TextDirection.ltr);
              if (scale == 1) await expectLater(tester, meetsGuideline(iOSTapTargetGuideline), reason: '$lang $size');
            }
          }
        }
        semantics.dispose();
      });
    }

    testWidgets('sheet: Start is always on screen', (tester) async {
      for (final lang in ['en', 'ar']) {
        appLanguage.value = lang;
        for (final size in sizes) {
          for (final scale in [1.0, 2.0]) {
            final c = controller();
            await pump(tester, Scaffold(body: FocusEntryButton(api: _api(), onSignedOut: () {}, controller: c)),
                size: size, scale: scale);
            await tap(tester, 'focus-entry');
            await tap(tester, 'focus-minutes-custom');
            expect(tester.takeException(), isNull, reason: '$lang $size $scale');
            expect(tester.getRect(_k('focus-start')).bottom, lessThanOrEqualTo(size.height));
          }
        }
      }
    });
  });
}
