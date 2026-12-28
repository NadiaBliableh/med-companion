import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/ai_tutor/ai_tutor.dart';
import 'package:mobile/body_explorer/body_bridge.dart';
import 'package:mobile/body_explorer/body_credits_screen.dart';
import 'package:mobile/body_explorer/body_explorer_screen.dart';
import 'package:mobile/body_explorer/body_explorer_view.dart';
import 'package:mobile/body_explorer/body_url.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/learn_home_screen.dart';
import 'package:mobile/osce/osce_library_screen.dart';
import 'package:mobile/profile/profile_screen.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/shell/main_shell.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// تاب «الجسم»: التنقّل، التحميل عند أول فتح، اللغة والثيم، الفشل وإعادة المحاولة،
/// والمصادر. الـWebView وهمي (أندرويد افتراضيًا في flutter test).
void main() {
  late _FakePlatform platform;

  setUp(() {
    platform = _FakePlatform();
    WebViewPlatform.instance = platform;
    changeAppLanguage('en');
    AuthService.accessToken = 'test'; // بلا توكن يرجع الإطار لشاشة الدخول
  });
  tearDown(() {
    changeAppLanguage('en');
    AuthService.accessToken = null;
  });

  void useScreen(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  // نفس بنية main.dart: كامل الـMaterialApp يُبنى من جديد عند تغيّر اللغة.
  Widget app({double textScale = 1}) => ValueListenableBuilder<String>(
    valueListenable: appLanguage,
    builder: (context, _, _) => MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF050608),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: MainShell(loginBuilder: () => const Text('login')),
    ),
  );

  Future<void> withApi(
    WidgetTester tester,
    Future<void> Function() body,
  ) => http.runWithClient(
    () async {
      await body();
      // مهلات طلبات الشاشات الأخرى تنتهي قبل فحص المؤقّتات المعلّقة.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    },
    () => MockClient(
      (_) async => http.Response(
        // Profile يطبّق لغة الحساب على التطبيق عند فتحه.
        jsonEncode({
          'subjects': <Object>[],
          'cases': <Object>[],
          'profile': {'preferred_language': appLanguage.value},
        }),
        200,
        headers: {'content-type': 'application/json'},
      ),
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder tab(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.text(label),
  );

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(tab(label));
    await settle(tester);
  }

  void ready(WidgetTester tester) => platform.controller!.post('viewer.ready');

  group('url and messages', () {
    test('served at /body/ on the station origin', () {
      expect(
        bodyBaseUri(configured: '').toString(),
        'https://medcompanion-najah.austriaeast.cloudapp.azure.com/body/',
      );
      expect(
        bodyBaseUri(
          configured: 'local',
          apiBase: 'http://10.0.2.2:8001',
        ).toString(),
        'http://10.0.2.2:8001/body/',
      );
      expect(
        bodyBaseUri(configured: 'https://h.example/station/').toString(),
        'https://h.example/body/',
      );
    });

    test('only messages from the viewer are accepted', () {
      String m(Object? source) =>
          jsonEncode({'source': source, 'type': 'viewer.ready', 'payload': {}});
      expect(parseBodyMessage(m('body-explorer'))!.type, 'viewer.ready');
      expect(parseBodyMessage(m('other')), isNull);
      expect(parseBodyMessage('not json'), isNull);
      expect(parseBodyMessage('[1]'), isNull);
      expect(parseBodyMessage(null), isNull);
      // الويب: كائن وليس نصًا.
      expect(
        parseBodyMessage({'source': 'body-explorer', 'type': 'viewer.error'})!
            .type,
        'viewer.error',
      );
    });
  });

  testWidgets('tab is in the bar in both languages, in reading order', (
    tester,
  ) async {
    useScreen(tester, const Size(390, 844));
    await withApi(tester, () async {
      await tester.pumpWidget(app());
      await settle(tester);
      double x(String label) => tester.getCenter(tab(label)).dx;

      expect(find.byType(NavigationDestination), findsNWidgets(4));
      expect(x('Learn'), lessThan(x('OSCE')));
      expect(x('OSCE'), lessThan(x('Anatomy')));
      expect(x('Anatomy'), lessThan(x('Profile')));

      changeAppLanguage('ar');
      await settle(tester);
      expect(x('تعلّم'), greaterThan(x('OSCE')));
      expect(x('OSCE'), greaterThan(x('الجسم')));
      expect(x('الجسم'), greaterThan(x('الملف الشخصي')));
    });
  });

  testWidgets('the other tabs still open the same screens', (tester) async {
    useScreen(tester, const Size(390, 844));
    await withApi(tester, () async {
      await tester.pumpWidget(app());
      await settle(tester);
      expect(find.byType(LearnHomeScreen), findsOneWidget);
      expect(find.byType(AiTutorLauncher), findsOneWidget);

      await openTab(tester, 'OSCE');
      expect(find.byType(OsceLibraryScreen), findsOneWidget);
      expect(find.byType(AiTutorLauncher), findsNothing);

      await openTab(tester, 'Anatomy');
      expect(find.byType(BodyExplorerScreen), findsOneWidget);
      expect(find.byType(OsceLibraryScreen), findsNothing);
      expect(find.byType(AiTutorLauncher), findsNothing);

      await openTab(tester, 'Profile');
      expect(find.byType(ProfileScreen), findsOneWidget);
      // العارض مركَّب لكنه مخفي عن اللمس وقارئ الشاشة.
      expect(find.byType(BodyExplorerView), findsNothing);
      expect(
        find.byType(BodyExplorerView, skipOffstage: false),
        findsOneWidget,
      );

      await openTab(tester, 'Learn');
      expect(find.byType(LearnHomeScreen), findsOneWidget);
      expect(find.byType(AiTutorLauncher), findsOneWidget);
    });
  });

  testWidgets('loads on first open only, and keeps its state between tabs', (
    tester,
  ) async {
    useScreen(tester, const Size(390, 844));
    await withApi(tester, () async {
      await tester.pumpWidget(app());
      await settle(tester);
      expect(platform.created, 0);

      await openTab(tester, 'Anatomy');
      final c = platform.controller!;
      final page = c.loaded.single;
      expect(page.path, '/body/index.html');
      expect(page.queryParameters, {
        'lang': 'en',
        'primary': '4FD1C5',
        'onPrimary': '050608',
        'background': '050608',
        'surface': '0D1520',
        'text': 'FFFFFF',
        'muted': '9DB8CB',
        'border': '1C2A38',
        'borderStrong': '07536B',
        'radius': '20',
      });
      expect(page.hasFragment, isFalse);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      ready(tester);
      await settle(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      for (final t in ['Learn', 'Anatomy', 'OSCE', 'Profile', 'Anatomy']) {
        await openTab(tester, t);
      }
      expect(platform.created, 1);
      expect(c.loaded, hasLength(1));
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  testWidgets('language change reloads once, when the tab is shown again', (
    tester,
  ) async {
    useScreen(tester, const Size(390, 844));
    await withApi(tester, () async {
      await tester.pumpWidget(app());
      await openTab(tester, 'Anatomy');
      ready(tester);
      await openTab(tester, 'Profile');
      changeAppLanguage('ar');
      await settle(tester);
      final c = platform.controller!;
      expect(c.loaded, hasLength(1));

      await openTab(tester, 'الجسم');
      expect(c.loaded, hasLength(2));
      expect(c.loaded.last.queryParameters['lang'], 'ar');
      ready(tester);
      await settle(tester);
      expect(
        Directionality.of(tester.element(find.byType(BodyExplorerView))),
        TextDirection.rtl,
      );
    });
  });

  testWidgets('theme change is sent as theme.set without a reload', (
    tester,
  ) async {
    Widget host(Color background) => MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
      ),
      themeAnimationDuration: Duration.zero,
      home: const BodyExplorerScreen(active: true),
    );
    await tester.pumpWidget(host(const Color(0xFF050608)));
    // قبل viewer.ready: يُرسَل بعد الجاهزية لا قبلها.
    await tester.pumpWidget(host(const Color(0xFF101112)));
    await settle(tester);
    final c = platform.controller!;
    expect(c.scripts, isEmpty);
    ready(tester);
    await settle(tester);
    expect(c.scripts.single, contains(r'\"type\":\"theme.set\"'));
    expect(c.scripts.single, contains(r'\"target\":\"body-explorer\"'));
    expect(c.scripts.single, contains('101112'));

    await tester.pumpWidget(host(const Color(0xFF202122)));
    await settle(tester);
    expect(c.scripts, hasLength(2));
    expect(c.scripts.last, contains('202122'));
    expect(c.loaded, hasLength(1));
  });

  testWidgets('load failure shows a message, and retry loads again', (
    tester,
  ) async {
    useScreen(tester, const Size(390, 844));
    await withApi(tester, () async {
      await tester.pumpWidget(app());
      await openTab(tester, 'Anatomy');
      final c = platform.controller!;

      platform.delegate!.onWebResourceError!(
        const WebResourceError(
          errorCode: -2,
          description: 'net::ERR_INTERNET_DISCONNECTED',
          isForMainFrame: true,
        ),
      );
      await settle(tester);
      expect(find.textContaining('could not be reached'), findsOneWidget);
      // رسالة متأخرة من الصفحة الفاشلة لا تفتح العارض.
      ready(tester);
      await settle(tester);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(c.loaded, hasLength(2));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.pump(BodyExplorerView.loadTimeout);
      expect(find.textContaining('took too long'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await settle(tester);
      c.post('viewer.error');
      await settle(tester);
      expect(find.text('The 3D body model could not start.'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await settle(tester);
      ready(tester);
      await settle(tester);
      expect(c.loaded, hasLength(4));
      expect(find.text('Retry'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // المهلة أُلغيت عند الجاهزية.
      await tester.pump(BodyExplorerView.loadTimeout * 2);
      expect(find.text('Retry'), findsNothing);
    });
  });

  testWidgets('server without /body (404) shows the error state', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: BodyExplorerScreen(active: true)),
    );
    final page = platform.controller!.loaded.single;
    platform.delegate!.onHttpError!(
      HttpResponseError(
        request: WebResourceRequest(uri: page),
        response: WebResourceResponse(uri: page, statusCode: 404),
      ),
    );
    await settle(tester);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('low memory frees the hidden viewer, and it loads again', (
    tester,
  ) async {
    useScreen(tester, const Size(390, 844));
    await withApi(tester, () async {
      await tester.pumpWidget(app());
      await openTab(tester, 'Anatomy');
      ready(tester);
      await openTab(tester, 'Learn');
      final first = platform.controller!;

      tester.binding.handleMemoryPressure();
      await settle(tester);
      expect(first.loaded.last.toString(), 'about:blank');
      expect(platform.created, 1);

      await openTab(tester, 'Anatomy');
      expect(platform.created, 2);
      ready(tester);
      await settle(tester);

      // التاب ظاهر: لا يختفي النموذج أثناء الاستعمال، ويُحرَّر عند المغادرة.
      final second = platform.controller!;
      tester.binding.handleMemoryPressure();
      await settle(tester);
      expect(second.loaded, hasLength(1));
      await openTab(tester, 'Profile');
      expect(second.loaded.last.toString(), 'about:blank');
    });
  });

  testWidgets('going to the background does not free the open viewer', (
    tester,
  ) async {
    useScreen(tester, const Size(390, 844));
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await withApi(tester, () async {
      await tester.pumpWidget(app());
      await openTab(tester, 'Anatomy');
      ready(tester);
      await settle(tester);
      for (final s in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      tester.binding.handleMemoryPressure();
      for (final s in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await settle(tester);
      await openTab(tester, 'Learn');
      await openTab(tester, 'Anatomy');
      expect(platform.created, 1);
      expect(platform.controller!.loaded, hasLength(1));
    });
  });

  testWidgets('dragging belongs to the model, not to the page', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: BodyExplorerScreen(active: true)),
    );
    final recognizers = platform.widgetParams!.gestureRecognizers;
    expect(
      recognizers.map((f) => f.constructor()),
      contains(isA<EagerGestureRecognizer>()),
    );
    expect(
      find.ancestor(
        of: find.byType(BodyExplorerView),
        matching: find.byType(Scrollable),
      ),
      findsNothing,
    );
  });

  testWidgets('credits: line always visible, full list with both sources', (
    tester,
  ) async {
    useScreen(tester, const Size(390, 844));
    for (final language in const ['en', 'ar']) {
      changeAppLanguage(language);
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(language),
          home: const BodyExplorerScreen(active: true),
        ),
      );
      final line = tester
          .widget<Text>(find.byKey(const ValueKey('body-credit-line')))
          .data!;
      expect(line, contains('Z-Anatomy'));
      expect(line, contains('Human Reference Atlas'));
      expect(
        line,
        contains(language == 'en' ? 'not medically reviewed' : 'لم تتم مراجعتها'),
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('body-credits-button')));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await settle(tester);
      expect(find.byType(BodyCreditsScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('body-review-note')), findsOneWidget);
      expect(find.byKey(const ValueKey('body-credit-z-anatomy')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('body-credit-human-reference-atlas')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('body-changes-note')),
        300,
        scrollable: find.descendant(
          of: find.byType(BodyCreditsScreen),
          matching: find.byType(Scrollable),
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('small screen and large text: no overflow in both languages', (
    tester,
  ) async {
    await withApi(tester, () async {
      for (final size in const [Size(320, 568), Size(568, 320)]) {
        for (final language in const ['en', 'ar']) {
          useScreen(tester, size);
          changeAppLanguage(language);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(app(textScale: 1.3));
          await openTab(tester, language == 'en' ? 'Anatomy' : 'الجسم');
          expect(
            tester.takeException(),
            isNull,
            reason: 'loading $size $language',
          );
          expect(
            tester.getSize(find.byType(BodyExplorerView)).height,
            greaterThan(100),
            reason: '$size $language',
          );
          platform.controller!.post('viewer.error');
          await settle(tester);
          expect(
            tester.takeException(),
            isNull,
            reason: 'error $size $language',
          );
          expect(
            find.text(language == 'en' ? 'Retry' : 'إعادة المحاولة'),
            findsOneWidget,
          );
        }
      }
    });
  });

  testWidgets('platform without a WebView shows a message, not a blank tab', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.pumpWidget(
      const MaterialApp(home: BodyExplorerScreen(active: true)),
    );
    expect(find.textContaining('available on web, Android'), findsOneWidget);
    expect(platform.created, 0);
    debugDefaultTargetPlatformOverride = null;
  });
}

// ------------------------------ WebView وهمي ------------------------------

class _FakePlatform extends WebViewPlatform {
  int created = 0;
  _FakeController? controller;
  _FakeDelegate? delegate;
  PlatformWebViewWidgetCreationParams? widgetParams;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    created++;
    return controller = _FakeController(params);
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => delegate = _FakeDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) {
    widgetParams = params;
    return _FakeWidget(params);
  }
}

class _FakeController extends PlatformWebViewController {
  _FakeController(super.params) : super.implementation();

  final List<Uri> loaded = [];
  final List<String> scripts = [];
  final Map<String, void Function(JavaScriptMessage)> _channels = {};

  void post(String type) => _channels[bodyChannelName]!(
    JavaScriptMessage(
      message: jsonEncode({
        'source': 'body-explorer',
        'type': type,
        'payload': <String, Object?>{},
      }),
    ),
  );

  @override
  Future<void> loadRequest(LoadRequestParams params) async =>
      loaded.add(params.uri);
  @override
  Future<void> runJavaScript(String javaScript) async =>
      scripts.add(javaScript);
  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}
  @override
  Future<void> setBackgroundColor(Color color) async {}
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async =>
      _channels[params.name] = params.onMessageReceived;
  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}
}

class _FakeDelegate extends PlatformNavigationDelegate {
  _FakeDelegate(super.params) : super.implementation();

  WebResourceErrorCallback? onWebResourceError;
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
  Future<void> setOnWebResourceError(WebResourceErrorCallback c) async =>
      onWebResourceError = c;
  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback c) async =>
      onHttpError = c;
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
