// شاشة المدينة: التحميل والتحرير، الحالة، الحفظ والرفض، الفشل، النصائح، الصورة عند الخروج،
// ثم نفس الشيء عبر WebView وهمي (القناة، السكربت، السحب)، والمقاسات واللغتان.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/city/city_controller.dart';
import 'package:mobile/city/city_screen.dart';
import 'package:mobile/city/city_store.dart';
import 'package:mobile/city/city_url.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'city_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  late FakeCityServer server;
  late MemoryCityStore store;
  late CityController c;
  FakeCitySurface? page;
  late int created;
  late bool signedOut;
  String? token;

  setUp(() {
    appLanguage.value = 'en';
    server = FakeCityServer()..seconds[1] = 3600 * 12;
    store = MemoryCityStore();
    token = 't';
    page = null;
    created = 0;
    signedOut = false;
  });
  tearDown(() => appLanguage.value = 'en');

  Widget screen({Future<void>? after, bool supported = true}) {
    final api = server.api(() => token, onCleared: () => token = null);
    c = CityController(api: api, store: store);
    return CityScreen(
      api: api,
      controller: c,
      onSignedOut: () => signedOut = true,
      after: after,
      surfaceFactory: ({required onMessage, required onLoadError, required background}) {
        if (!supported) return null;
        created++;
        return page = FakeCitySurface(onMessage, onLoadError);
      },
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// الشاشة فوق صفحة أخرى، كما تُفتح من التطبيق.
  Future<void> open(WidgetTester tester, Widget city,
      {Size size = const Size(375, 812), double scale = 1, bool ready = true}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      navigatorKey: navigator,
      theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: const Color(0xFF050608)),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: const Scaffold(body: Text('home')),
    ));
    unawaited(navigator.currentState!.push(MaterialPageRoute(builder: (_) => city)));
    await settle(tester);
    if (ready) {
      page?.post('journey.ready', {'hours': 0});
      await settle(tester);
    }
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.tap(_k('city-back'));
    await settle(tester);
    await tester.pump(CityScreen.leaveWait);
    await settle(tester);
  }

  testWidgets('opens with language and theme, never demo nor the app background (the sky); state after ready', (tester) async {
    server.saved[1] = {
      'nablus': [placed('tree', 1, 1)]
    };
    await open(tester, screen(), ready: false);
    expect(page!.loads.single, {
      'lang': 'en',
      'primary': '4FD1C5',
      'onPrimary': '050608',
      'surface': '0D1520',
      'text': 'FFFFFF',
      'muted': '9DB8CB',
      'border': '1C2A38',
    });
    expect(page!.sent, isEmpty); // لا شيء قبل journey.ready
    expect(page!.interactive, isFalse);
    expect(_k('city-loading'), findsOneWidget);

    page!.post('journey.ready', {'hours': 0});
    await settle(tester);
    final state = page!.states.single;
    expect(state['hours'], 12);
    expect(state['city'], 'nablus');
    expect((state['cities']! as Map)['nablus'], [placed('tree', 1, 1)]);
    expect(page!.interactive, isTrue);
    expect(_k('city-loading'), findsNothing);
  });

  testWidgets('a finished session: waits for it, then prevHours goes once', (tester) async {
    server.seconds[1] = 3600 * 39;
    final sent = Completer<void>();
    final city = screen(after: sent.future);
    await open(tester, city);
    expect(page!.states, isEmpty);
    server.seconds[1] = 3600 * 41;
    await c.sessionStored({'total_study_seconds': 3600 * 41, 'active_seconds': 7200});
    sent.complete();
    await settle(tester);
    expect(page!.states.single['hours'], 41);
    expect(page!.states.single['prevHours'], 39);
    // المتصفح أعاد تحميل الـiframe: الحالة من جديد، بلا بطاقة «مدينة جديدة» ثانية.
    page!.post('journey.ready', {'hours': 0});
    await settle(tester);
    expect(page!.states, hasLength(2));
    expect(page!.states.last.containsKey('prevHours'), isFalse);
  });

  testWidgets('save, and a change before the state is ignored', (tester) async {
    await open(tester, screen(), ready: false);
    page!.layout('nablus', []);
    await settle(tester);
    expect(server.posts, isEmpty);
    page!.post('journey.ready');
    await settle(tester);
    page!.layout('nablus', [placed('tree', 2, 1)]);
    await settle(tester);
    expect(server.saved[1]!['nablus'], [placed('tree', 2, 1)]);
    expect(_k('city-notice'), findsNothing);
  });

  testWidgets('rejected save: the server state is sent again and a line says so', (tester) async {
    server.saved[1] = {
      'nablus': [placed('tree', 5, 5)]
    };
    await open(tester, screen());
    server.postStatus = 422;
    page!.layout('nablus', [placed('imaging', 0, 0)]);
    await settle(tester);
    expect(page!.states, hasLength(2));
    expect((page!.states.last['cities']! as Map)['nablus'], [placed('tree', 5, 5)]);
    expect(find.textContaining('was not accepted'), findsOneWidget);
    server.postStatus = 200;
    page!.layout('nablus', [placed('tree', 6, 6)]);
    await settle(tester);
    expect(_k('city-notice'), findsNothing);
    expect(page!.states, hasLength(2));
  });

  testWidgets('offline save: kept, and sent again by itself', (tester) async {
    await open(tester, screen());
    server.online = false;
    page!.layout('nablus', [placed('tree', 2, 1)]);
    await settle(tester);
    expect(find.textContaining('Saved on this device'), findsOneWidget);
    server.online = true;
    await tester.pump(CityScreen.retryEvery);
    await settle(tester);
    expect(server.saved[1]!['nablus'], [placed('tree', 2, 1)]);
    expect(_k('city-notice'), findsNothing);
  });

  testWidgets('load failures show a message, and Retry loads again', (tester) async {
    await open(tester, screen(), ready: false);
    page!.onLoadError();
    await settle(tester);
    expect(find.textContaining('could not be reached'), findsOneWidget);
    page!.post('journey.ready'); // رسالة متأخرة من صفحة فاشلة
    await settle(tester);
    expect(page!.states, isEmpty);

    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(page!.loads, hasLength(2));
    await tester.pump(CityScreen.loadTimeout);
    expect(find.textContaining('took too long'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await settle(tester);
    page!.post('journey.error', {'reason': 'webgl'});
    await settle(tester);
    expect(find.text('The 3D city could not start.'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await settle(tester);
    page!.post('journey.ready');
    await settle(tester);
    expect(find.text('Retry'), findsNothing);
    expect(page!.states, hasLength(1));
    await tester.pump(CityScreen.loadTimeout * 2); // المهلة أُلغيت
    expect(find.text('Retry'), findsNothing);
    expect(created, 1);
  });

  testWidgets('no state and nothing saved: Retry; an expired sign-in leaves', (tester) async {
    server.stateFails = true;
    await open(tester, screen());
    expect(find.text('Retry'), findsOneWidget);
    server.stateFails = false;
    await tester.tap(find.text('Retry'));
    await settle(tester);
    page!.post('journey.ready');
    await settle(tester);
    expect(page!.states, hasLength(1));

    server.accounts.clear();
    await open(tester, screen());
    expect(signedOut, isTrue);
    expect(token, isNull);
  });

  testWidgets('platform without a page shows a message and can be left', (tester) async {
    await open(tester, screen(supported: false), ready: false);
    expect(find.textContaining('available on web'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await leave(tester);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('leaving takes the picture, waits for the last change, then frees the page', (tester) async {
    await open(tester, screen());
    await tester.tap(_k('city-back'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(page!.sent.last.$1, 'snapshot.get');
    expect(page!.interactive, isFalse);
    expect(page!.disposed, isFalse);
    await tester.tap(_k('city-back')); // ضغطة ثانية: لا طلب ثانٍ ولا خروج مزدوج
    page!.layout('nablus', [placed('tree', 3, 1)]); // آخر تغيير يصل متأخرًا 0.4 ثانية
    await tester.pump(CityScreen.leaveWait);
    await tester.pumpAndSettle(); // حركة الإغلاق
    expect(page!.sent.where((m) => m.$1 == 'snapshot.get'), hasLength(1));
    expect(find.text('home'), findsOneWidget);
    expect(page!.disposed, isTrue);
    expect(server.saved[1]!['nablus'], [placed('tree', 3, 1)]);
    expect(c.pictureCity, 'nablus');
    expect((await store.loadPicture(1))!.base64, tinyJpeg);
  });

  testWidgets('the system back works too, and a page that never answers does not trap', (tester) async {
    await open(tester, screen());
    page!.answersSnapshot = false;
    await tester.binding.handlePopRoute();
    await tester.pump(CityScreen.snapshotTimeout);
    await settle(tester);
    expect(find.text('home'), findsOneWidget);
    expect(c.picture, isNull);
  });

  testWidgets('tips: three, once, and they can be skipped', (tester) async {
    await open(tester, screen());
    expect(find.textContaining('Choose an item'), findsOneWidget);
    await tester.tap(_k('city-tips-next'));
    await settle(tester);
    expect(find.textContaining('Tap the ground'), findsOneWidget);
    await tester.tap(_k('city-tips-next'));
    await settle(tester);
    expect(find.textContaining('move or remove'), findsOneWidget);
    expect(_k('city-tips-skip'), findsNothing);
    await tester.tap(_k('city-tips-next'));
    await settle(tester);
    expect(_k('city-tips'), findsNothing);
    expect(page!.interactive, isTrue);

    await open(tester, screen()); // زيارة ثانية
    expect(_k('city-tips'), findsNothing);

    token = 'other'; // حساب آخر: زيارته الأولى
    await open(tester, screen());
    await tester.tap(_k('city-tips-skip'));
    await settle(tester);
    expect(_k('city-tips'), findsNothing);
  });

  testWidgets('language change reloads the page with the new language', (tester) async {
    await open(tester, screen());
    appLanguage.value = 'ar';
    await settle(tester);
    expect(page!.loads.last['lang'], 'ar');
    page!.post('journey.ready');
    await settle(tester);
    expect(page!.states, hasLength(2));
    expect(Directionality.of(tester.element(_k('city-page'))), TextDirection.rtl);
  });

  testWidgets('fits phone, tablet and split view, AR/EN, large text', (tester) async {
    final semantics = tester.ensureSemantics();
    for (final lang in ['en', 'ar']) {
      appLanguage.value = lang;
      for (final size in const [Size(375, 667), Size(600, 1024), Size(744, 1133), Size(1133, 744)]) {
        for (final scale in [1.0, 2.0]) {
          store = MemoryCityStore(); // النصائح ظاهرة
          server.online = true;
          await open(tester, screen(), size: size, scale: scale);
          server.online = false;
          page!.layout('nablus', []);
          await settle(tester);
          final reason = '$lang $size $scale';
          expect(_k('city-tips'), findsOneWidget, reason: reason);
          expect(_k('city-notice'), findsOneWidget, reason: reason);
          expect(tester.takeException(), isNull, reason: reason);
          expect(tester.getSize(_k('city-page')).height, greaterThan(size.height * .25), reason: reason);
          expect(tester.getSize(_k('city-page')).width, size.width);
          expect(Directionality.of(tester.element(_k('city-page'))),
              lang == 'ar' ? TextDirection.rtl : TextDirection.ltr);
          if (scale == 1) await expectLater(tester, meetsGuideline(iOSTapTargetGuideline), reason: reason);
        }
      }
    }
    semantics.dispose();
  });

  group('in the WebView', () {
    late _FakePlatform platform;
    setUp(() => WebViewPlatform.instance = platform = _FakePlatform());

    Widget real() {
      final api = server.api(() => token);
      c = CityController(api: api, store: store);
      return CityScreen(api: api, controller: c, onSignedOut: () {});
    }

    testWidgets('channel, object commands, a large picture, and about:blank on leaving', (tester) async {
      await open(tester, real());
      final web = platform.controller!;
      expect(web.loaded.single.path, '/journey/index.html');
      expect(web.loaded.single.queryParameters.containsKey('demo'), isFalse);
      expect(web.loaded.single.hasFragment, isFalse);
      web.post('journey.ready');
      await settle(tester);
      expect(web.scripts.single, contains('window.postMessage(JSON.parse('));
      expect(web.scripts.single, contains('state.set'));

      await tester.tap(_k('city-back'));
      await tester.pump();
      expect(web.scripts.last, contains('snapshot.get'));
      final big = base64Encode(List.filled(66000, 65)); // نحو 88 KB
      web.post('journey.snapshot', {'city': 'nablus', 'items': 0, 'image': 'data:image/jpeg;base64,$big'});
      await tester.pump(CityScreen.leaveWait);
      await tester.pumpAndSettle();
      expect(c.picture, hasLength(66000));
      expect(web.loaded.last.toString(), 'about:blank');
    });

    testWidgets('dragging belongs to the city: no scroll view around it, no back swipe', (tester) async {
      await open(tester, real());
      platform.controller!.post('journey.ready');
      await settle(tester);
      expect(platform.widgetParams!.gestureRecognizers.map((f) => f.constructor()),
          contains(isA<EagerGestureRecognizer>()));
      expect(find.ancestor(of: _k('city-page'), matching: find.byType(Scrollable)), findsNothing);
      final route = ModalRoute.of(tester.element(_k('city-page')))! as PageRoute;
      expect(route.popGestureEnabled, isFalse);
    });

    testWidgets('a server without /journey (404) shows the message', (tester) async {
      await open(tester, real());
      final uri = platform.controller!.loaded.single;
      platform.delegate!.onHttpError!(HttpResponseError(
        request: WebResourceRequest(uri: uri),
        response: WebResourceResponse(uri: uri, statusCode: 404),
      ));
      await settle(tester);
      expect(find.text('Retry'), findsOneWidget);
    });
  });
}

// ------------------------------ WebView وهمي ------------------------------

class _FakePlatform extends WebViewPlatform {
  _FakeController? controller;
  _FakeDelegate? delegate;
  PlatformWebViewWidgetCreationParams? widgetParams;

  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) =>
      controller = _FakeController(params);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(PlatformNavigationDelegateCreationParams params) =>
      delegate = _FakeDelegate(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(PlatformWebViewWidgetCreationParams params) =>
      _FakeWidget(widgetParams = params);
}

class _FakeController extends PlatformWebViewController {
  _FakeController(super.params) : super.implementation();
  final List<Uri> loaded = [];
  final List<String> scripts = [];
  final Map<String, void Function(JavaScriptMessage)> _channels = {};

  void post(String type, [Map<String, Object?> payload = const {}]) => _channels[cityChannelName]!(
      JavaScriptMessage(message: jsonEncode({'source': 'city-journey', 'type': type, 'payload': payload})));

  @override
  Future<void> loadRequest(LoadRequestParams params) async => loaded.add(params.uri);
  @override
  Future<void> runJavaScript(String javaScript) async => scripts.add(javaScript);
  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}
  @override
  Future<void> setBackgroundColor(Color color) async {}
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async =>
      _channels[params.name] = params.onMessageReceived;
  @override
  Future<void> setPlatformNavigationDelegate(PlatformNavigationDelegate handler) async {}
}

class _FakeDelegate extends PlatformNavigationDelegate {
  _FakeDelegate(super.params) : super.implementation();
  HttpResponseErrorCallback? onHttpError;

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback c) async {}
  @override
  Future<void> setOnPageStarted(PageEventCallback c) async {}
  @override
  Future<void> setOnPageFinished(PageEventCallback c) async {}
  @override
  Future<void> setOnProgress(ProgressCallback c) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback c) async {}
  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback c) async => onHttpError = c;
  @override
  Future<void> setOnUrlChange(UrlChangeCallback c) async {}
  @override
  Future<void> setOnHttpAuthRequest(HttpAuthRequestCallback c) async {}
  @override
  Future<void> setOnSSlAuthError(SslAuthErrorCallback c) async {}
}

class _FakeWidget extends PlatformWebViewWidget {
  _FakeWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
