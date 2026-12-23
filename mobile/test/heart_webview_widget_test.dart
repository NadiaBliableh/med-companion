import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/chamber_cutaway_stub.dart';
import 'package:mobile/learn/heart_bridge.dart';
import 'package:mobile/learn/heart_explorer_view_stub.dart';
import 'package:mobile/learn/heart_url.dart';
import 'package:mobile/learn/heart_webview.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// مستكشف القلب ومقطع الحجرات داخل WebView وهمي (أندرويد افتراضيًا في flutter test).
void main() {
  late _FakePlatform platform;

  setUp(() {
    platform = _FakePlatform();
    WebViewPlatform.instance = platform;
  });

  String envelope(
    String type,
    Map<String, Object?> payload, {
    String attempt = '1',
  }) => jsonEncode({
    'channel': 'med-companion-heart',
    'version': 1,
    'attempt': attempt,
    'type': type,
    'payload': payload,
  });

  Widget host(Widget child) => MaterialApp(
    home: Scaffold(body: SizedBox(width: 400, height: 600, child: child)),
  );

  testWidgets(
    'explorer: loads /heart/ viewer, bridge in and out, stop + blank on dispose',
    (tester) async {
      expect(heartWebViewAvailable, isTrue);
      expect(heart3DAvailable, isTrue);
      final selected = <String>[];
      await tester.pumpWidget(
        host(
          heartExplorerView(
            lessonId: 2,
            simulationState: const {'structureId': 'aorta'},
            onStructureSelected: selected.add,
          ),
        ),
      );
      final c = platform.controller!;
      expect(c.channels, contains(heartChannelName));
      expect(c.javaScriptMode, JavaScriptMode.unrestricted);
      final page = c.loaded.single;
      expect(page.path, '/heart/heart-natural-separated.html');
      expect(page.queryParameters, {
        'embed': '1',
        'valveLab': '1',
        'attempt': '1',
      });
      expect(page.fragment, isEmpty);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Wrong attempt / channel: ignored, still loading.
      c.post(envelope('viewer.ready', {}, attempt: '9'));
      c.post('{"channel":"x"}');
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      c.post(envelope('viewer.ready', {'nodeNames': <String>[]}));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // Ready ⇒ the current simulation state goes to the page via runJavaScript.
      final sent = c.scripts.single;
      expect(sent, startsWith('try{if(window.mcHeartFromApp)'));
      expect(sent, contains(r'\"simulation.update\"'));
      expect(sent, contains(r'\"attempt\":\"1\"'));

      c.post(envelope('anatomy.selected', {'structureId': 'aorta'}));
      c.post(envelope('anatomy.selected', {'structureId': 'not_a_structure'}));
      await tester.pump();
      expect(selected, ['aorta']);
      expect(find.text('Selected: aorta'), findsOneWidget);

      // Leave: stop page work first, then about:blank. Later messages are ignored.
      await tester.pumpWidget(host(const SizedBox()));
      await tester.pump();
      expect(c.scripts.last, heartStopScript);
      expect(c.calls.sublist(c.calls.length - 2), ['js', 'load:about:blank']);
      c.post(envelope('anatomy.selected', {'structureId': 'aorta'}));
      expect(selected, ['aorta']);
    },
  );

  testWidgets('explorer: timeout shows error, retry loads attempt 2', (
    tester,
  ) async {
    await tester.pumpWidget(host(heartExplorerView()));
    final c = platform.controller!;
    await tester.pump(const Duration(seconds: 21));
    expect(
      find.text('The heart explorer took too long to load.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(c.loaded.last.queryParameters['attempt'], '2');
    // A late message from attempt 1 does not unlock attempt 2.
    c.post(envelope('viewer.ready', {}, attempt: '1'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    c.post(envelope('viewer.ready', {}, attempt: '2'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('explorer: main-frame load error shows the error state', (
    tester,
  ) async {
    await tester.pumpWidget(host(heartExplorerView()));
    platform.delegate!.onWebResourceError!(
      const WebResourceError(
        errorCode: -2,
        description: 'net::ERR_NAME_NOT_RESOLVED',
        isForMainFrame: true,
      ),
    );
    // Subframe / cancelled errors are ignored (checked in the session).
    await tester.pump();
    expect(find.textContaining('could not be reached'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('navigation: same origin stays, others blocked or sent out', (
    tester,
  ) async {
    await tester.pumpWidget(host(heartExplorerView()));
    final nav = platform.delegate!.onNavigationRequest!;
    final base = heartBaseUri();
    expect(
      await nav(
        NavigationRequest(
          url: '${base}chamber-cutaway.html',
          isMainFrame: true,
        ),
      ),
      NavigationDecision.navigate,
    );
    expect(
      await nav(
        const NavigationRequest(url: 'javascript:alert(1)', isMainFrame: true),
      ),
      NavigationDecision.prevent,
    );
    expect(
      await nav(
        const NavigationRequest(url: 'file:///etc/hosts', isMainFrame: false),
      ),
      NavigationDecision.prevent,
    );
  });

  testWidgets(
    'cutaway: ready → highlight, select → onSelect, error → SVG fallback',
    (tester) async {
      final picks = <String?>[];
      Widget cutaway(String? chamber) => host(
        SingleChildScrollView(
          child: chamberCutaway(
            chamber: chamber,
            tone: 'explore',
            onSelect: picks.add,
            fallback: const Text('svg-fallback'),
          ),
        ),
      );
      await tester.pumpWidget(cutaway('left_atrium'));
      final c = platform.controller!;
      expect(c.loaded.single.path, '/heart/chamber-cutaway.html');
      expect(c.loaded.single.query, isEmpty);
      expect(find.text('svg-fallback'), findsNothing);

      String msg(Map<String, Object?> m) =>
          jsonEncode({'channel': 'med-companion-chamber-cutaway', ...m});
      // Before ready: selections are ignored.
      c.post(msg({'type': 'select', 'chamber': 'right_atrium'}));
      c.post(msg({'type': 'ready'}));
      await tester.pump();
      expect(picks, isEmpty);
      expect(
        c.scripts.single,
        cutawayCommandScript(encodeCutawayHighlight('left_atrium', 'explore')),
      );

      c.post(msg({'type': 'select', 'chamber': 'right_ventricle'}));
      c.post(msg({'type': 'select', 'chamber': 'aorta'}));
      c.post(msg({'type': 'select', 'chamber': null}));
      expect(picks, ['right_ventricle', null]);

      await tester.pumpWidget(cutaway('right_ventricle'));
      expect(
        c.scripts.last,
        cutawayCommandScript(
          encodeCutawayHighlight('right_ventricle', 'explore'),
        ),
      );

      c.post(msg({'type': 'error'}));
      await tester.pump();
      expect(find.text('svg-fallback'), findsOneWidget);
      expect(find.text('The 3D model could not load.'), findsOneWidget);
      expect(c.loaded.last.toString(), 'about:blank');

      // Retry: a new WebView session loads the cutaway again.
      await tester.tap(find.text('Retry 3D cutaway'));
      await tester.pump();
      expect(platform.controller, isNot(same(c)));
      expect(
        platform.controller!.loaded.single.path,
        '/heart/chamber-cutaway.html',
      );
    },
  );
}

// ------------------------------ WebView وهمي ------------------------------

class _FakePlatform extends WebViewPlatform {
  _FakeController? controller;
  _FakeDelegate? delegate;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = _FakeController(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => delegate = _FakeDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWidget(params);
}

class _FakeController extends PlatformWebViewController {
  _FakeController(super.params) : super.implementation();

  final List<Uri> loaded = [];
  final List<String> scripts = [];
  final List<String> calls = [];
  final Map<String, void Function(JavaScriptMessage)> _channels = {};
  Iterable<String> get channels => _channels.keys;
  JavaScriptMode? javaScriptMode;

  void post(String message) =>
      _channels[heartChannelName]!(JavaScriptMessage(message: message));

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    loaded.add(params.uri);
    calls.add('load:${params.uri}');
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    scripts.add(javaScript);
    calls.add('js');
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async =>
      this.javaScriptMode = javaScriptMode;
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

  NavigationRequestCallback? onNavigationRequest;
  WebResourceErrorCallback? onWebResourceError;
  HttpResponseErrorCallback? onHttpError;

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback c) async =>
      onNavigationRequest = c;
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
  Widget build(BuildContext context) =>
      const SizedBox.expand(key: ValueKey('fake-webview'));
}
