// شاشة المختبر: ما يُرسل للصفحة، الاستئناف، الإنهاء مرة واحدة بلا تقييم، الفشل وإعادة المحاولة،
// تغيير اللغة، تقليل الحركة، المقاسات، ثم القناة LabBridge عبر WebView وهمي.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/focus/focus_bar.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/lab/lab_bridge.dart';
import 'package:mobile/lab/lab_models.dart';
import 'package:mobile/lab/lab_screen.dart';
import 'package:mobile/lab/lab_surface.dart';
import 'package:mobile/lab/lab_url.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/services/activity_reporter.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

const _id = 'bs.cvs.ecg-basics-lab';
const _valve = 'bs.cvs.broken-valve-lab'; // مختبر أصوات القلب، ويطلب رابط المحطة

Finder _k(String key) => find.byKey(ValueKey(key));

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

class _BrokenBundle extends CachingAssetBundle {
  bool broken = true;
  @override
  Future<ByteData> load(String key) async =>
      broken ? throw FlutterError('no $key') : ByteData.sublistView(File(key).readAsBytesSync());
}

class _FakeSurface implements LabSurface {
  _FakeSurface(this._onMessage, this.onLoadError);
  final ValueChanged<LabMessage> _onMessage;
  final VoidCallback onLoadError;
  final List<Map<String, String>> loads = [];
  final List<LabEngine> engines = [];
  bool interactive = false, disposed = false;
  int stops = 0;

  void post(String type, [Map<String, Object?> payload = const {}]) => _onMessage(LabMessage(type, payload));
  void step(int i, String id) => post('lab.step', {'id': id, 'index': i, 'total': 10});
  void ready([String id = _id]) => post('lab.ready', {'id': id, 'version': 1});

  @override
  void load(LabEngine engine, Map<String, String> query) {
    engines.add(engine);
    loads.add(query);
  }

  @override
  void stopSound() => stops++;
  @override
  void setInteractive(bool on) => interactive = on;
  @override
  Widget build() => const SizedBox.expand();
  @override
  void dispose() => disposed = true;
}

void main() {
  late MemoryPrepProgressStore store;
  late NavigatorState navigator;
  _FakeSurface? page;

  setUp(() {
    appLanguage.value = 'en';
    store = MemoryPrepProgressStore();
    page = null;
  });
  tearDown(() {
    appLanguage.value = 'en';
    ActivityReporter.instance = null;
  });

  Widget screen({String id = _id, AssetBundle? bundle, bool supported = true, WidgetBuilder? library}) =>
      LabLessonScreen(
        lessonId: id,
        repository: LabRepository(bundle: bundle ?? _DiskBundle()),
        progressStore: store,
        stationLibraryBuilder: library,
        surfaceFactory: ({required onMessage, required onLoadError, required background}) =>
            supported ? page = _FakeSurface(onMessage, onLoadError) : null,
      );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  /// فوق صفحة أخرى، كما تُفتح من المنهج.
  Future<void> open(WidgetTester tester, Widget lab,
      {Size size = const Size(375, 812), double scale = 1, bool still = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      navigatorKey: key,
      theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: const Color(0xFF050608)),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: still),
        child: child!,
      ),
      home: const Scaffold(body: Text('home')),
    ));
    navigator = key.currentState!;
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => lab)));
    await settle(tester);
  }

  Future<PrepLessonProgress?> saved() async => (await store.load()).peek(_id);

  testWidgets('opens the lesson with language and app colours; touch only when ready', (tester) async {
    await open(tester, screen());
    expect(page!.loads.single, {
      'lesson': 'ecg-basics', 'lang': 'en', 'step': '0', //
      'primary': '4FD1C5', 'onPrimary': '050608', 'background': '050608', 'surface': page!.loads.single['surface'],
      'text': 'FFFFFF', 'muted': page!.loads.single['muted'], 'border': page!.loads.single['border'],
    });
    expect(_k('lab-loading'), findsOneWidget);
    expect(page!.interactive, isFalse);
    expect(FocusBarZone.current.value, FocusBarMode.slim);
    page!
      ..step(0, 'watch')
      ..ready();
    await settle(tester);
    expect(_k('lab-loading'), findsNothing);
    expect(page!.interactive, isTrue);
    expect((await saved())!.started, isFalse, reason: 'opening is not starting');
    navigator.pop();
    await tester.pumpAndSettle();
    expect(page!.disposed, isTrue);
    expect(FocusBarZone.current.value, FocusBarMode.full);
  });

  testWidgets('resumes at the last step; a finished lesson opens from the start', (tester) async {
    await open(tester, screen());
    page!
      ..step(0, 'watch')
      ..ready()
      ..step(1, 'p-wave')
      ..step(2, 'pr')
      ..step(1, 'p-wave');
    await settle(tester);
    final p = (await saved())!;
    expect((p.lastStep, p.furthest, p.total, p.completed), ('p-wave', 2, 10, false));

    await open(tester, screen());
    expect(page!.loads.single['step'], '1');
    page!
      ..step(1, 'p-wave')
      ..ready()
      ..step(9, 'summary');
    await settle(tester);
    page!.post('lab.completed', {'id': _id, 'predictions': {'pr': false}, 'challenge': [false, true]});
    await settle(tester);

    await open(tester, screen());
    expect(page!.loads.single['step'], '0');
    page!
      ..step(0, 'watch')
      ..ready();
    await settle(tester);
    expect((await saved())!.completed, isTrue, reason: 'opening again keeps it finished');
  });

  testWidgets('finish: complete once, an activity, the shared ending, and nothing graded', (tester) async {
    final sent = <Map<String, dynamic>>[];
    ActivityReporter.instance = ActivityReporter(
        send: (body) async {
          sent.add(body);
          return 200;
        },
        store: MemoryActivityQueueStore());
    await open(tester, screen());
    page!
      ..post('lab.completed', {'id': _id}) // before ready: ignored
      ..step(0, 'watch')
      ..ready()
      ..post('lab.completed', {'id': 'bs.cvs.other'}); // another lesson: ignored
    await settle(tester);
    expect((await saved())!.completed, isFalse);

    final done = {'id': _id, 'predictions': {'pr': true, 't-wave': false}, 'challenge': [true, false, true, true]};
    page!
      ..post('lab.completed', done)
      ..post('lab.completed', done); // double tap
    await tester.pumpAndSettle();
    // الدرس لا يُغلق وحده: الخاتمة المشتركة تأخذ مكان الصفحة، مرة واحدة، بلا نقاط مكرّرة.
    expect(_k('lab-page'), findsNothing);
    expect(find.descendant(of: _k('lab-ending'), matching: _k('lesson-ending')), findsOneWidget);
    expect(tester.widget<Text>(_k('ending-title')).data, isNotEmpty);
    expect(_k('ending-learned'), findsNothing);
    expect(_k('ending-next'), findsOneWidget);
    expect(page!.stops, greaterThan(0));
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    final p = (await saved())!;
    expect(p.completed, isTrue);
    expect(p.answers, isEmpty);
    expect((p.quizCorrect, p.quizTotal), (null, null));
    expect(jsonEncode(p.toJson()), isNot(anyOf(contains('predictions'), contains('challenge'))));
    expect([for (final e in sent) (e['kind'], e['ref'])], [('lesson', _id)]);
    expect(jsonEncode(sent), isNot(contains('predictions')));
  });

  for (final (name, fail) in <(String, void Function(WidgetTester, _FakeSurface))>[
    ('no connection', (_, s) => s.onLoadError()),
    ('the page reports an error', (_, s) => s.post('lab.error', {'reason': 'data'})),
    ('another lesson answered', (_, s) => s.post('lab.ready', {'id': 'bs.cvs.other'})),
  ]) {
    testWidgets('failure: $name, a message, and Retry opens the same step', (tester) async {
      await open(tester, screen());
      page!.step(4, 'st');
      fail(tester, page!);
      await settle(tester);
      expect(_k('lab-error'), findsOneWidget);
      expect(page!.interactive, isFalse);
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(_k('lab-loading'), findsOneWidget);
      expect([for (final q in page!.loads) q['step']], ['0', '4']);
      page!.ready();
      await settle(tester);
      expect(_k('lab-error'), findsNothing);
      expect(page!.interactive, isTrue);
    });
  }

  testWidgets('failure: no answer in time; a late failure after ready also shows', (tester) async {
    await open(tester, screen());
    await tester.pump(LabLessonScreen.loadTimeout);
    await settle(tester);
    expect(find.textContaining('took too long'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await settle(tester);
    page!.ready();
    await settle(tester);
    await tester.pump(LabLessonScreen.loadTimeout);
    expect(_k('lab-error'), findsNothing, reason: 'the timer stopped at ready');
  });

  testWidgets('unknown lesson, unreadable files, and a platform without a viewer', (tester) async {
    await open(tester, screen(id: 'bs.cvs.nothing'));
    expect(find.text('This lesson is not available yet.'), findsOneWidget);
    expect(page, isNull);

    final bundle = _BrokenBundle();
    await open(tester, screen(bundle: bundle));
    expect(find.text('Could not load the lesson.'), findsOneWidget);
    bundle.broken = false;
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(page!.loads, hasLength(1));

    await open(tester, screen(supported: false));
    expect(find.textContaining('available on web, Android and iOS'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('language change reloads at the same step; reduced motion is passed on', (tester) async {
    await open(tester, screen(), still: true);
    expect(page!.loads.single['motion'], 'reduce');
    page!
      ..step(0, 'watch')
      ..ready()
      ..step(6, 'rate');
    await settle(tester);
    appLanguage.value = 'ar';
    await settle(tester);
    expect(page!.loads, hasLength(2));
    expect((page!.loads.last['lang'], page!.loads.last['step']), ('ar', '6'));
  });

  testWidgets('a dialog above the lesson takes the touch away from the page', (tester) async {
    await open(tester, screen());
    page!.ready();
    await settle(tester);
    unawaited(showDialog<void>(context: navigator.context, builder: (_) => const Dialog(child: Text('above'))));
    await settle(tester);
    expect(page!.interactive, isFalse);
    navigator.pop();
    await settle(tester);
    expect(page!.interactive, isTrue);
  });

  testWidgets('the lesson engine picks the page: the heart sounds lab for the two sound lessons', (tester) async {
    await open(tester, screen());
    expect(page!.engines.single, LabEngine.conduction);
    expect(page!.loads.single.containsKey('station'), isFalse);
    navigator.pop();
    await tester.pumpAndSettle();
    for (final (id, file) in [('bs.cvs.heart-sounds-lab', 'heart-sounds'), (_valve, 'broken-valve')]) {
      await open(tester, screen(id: id));
      expect(page!.engines.single, LabEngine.heartSounds, reason: id);
      expect(page!.loads.single['lesson'], file);
      expect(page!.loads.single['primary'], '4FD1C5', reason: 'same theme parameters');
      expect(page!.loads.single.containsKey('station'), isFalse, reason: 'no library to open');
      navigator.pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('the sound stops on lock, on leaving the app and when a screen opens above', (tester) async {
    await open(tester, screen(id: _valve));
    page!.ready(_valve);
    await settle(tester);
    expect(page!.stops, 0);
    // a tap inside the page (web: the iframe takes the focus) is not a reason to stop
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(page!.stops, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(page!.stops, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(page!.stops, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final before = page!.stops;
    unawaited(showDialog<void>(context: navigator.context, builder: (_) => const Dialog(child: Text('above'))));
    await settle(tester);
    expect(page!.stops, before + 1);
    navigator.pop();
    await settle(tester);
    expect(page!.stops, before + 1, reason: 'coming back does not restart or stop anything');
    // back: the page is closed (the iframe or WebView goes to about:blank)
    navigator.pop();
    await tester.pumpAndSettle();
    expect(page!.disposed, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(page!.stops, before + 1, reason: 'no longer listening after leaving');
  });

  testWidgets('the station link: only for a lesson that asks, with a library, and it names no case', (tester) async {
    Widget library(BuildContext _) => const Scaffold(body: Text('station library'));
    // the conduction lab never asks for it
    await open(tester, screen(library: library));
    expect(page!.loads.single.containsKey('station'), isFalse);
    page!.ready();
    await settle(tester);
    page!.post('lab.open', {'target': 'station'});
    await settle(tester);
    expect(find.text('station library'), findsNothing);
    navigator.pop();
    await tester.pumpAndSettle();
    // Lub and dub does not ask either
    await open(tester, screen(id: 'bs.cvs.heart-sounds-lab', library: library));
    expect(page!.loads.single.containsKey('station'), isFalse);
    navigator.pop();
    await tester.pumpAndSettle();

    await open(tester, screen(id: _valve, library: library));
    expect(page!.loads.single['station'], '1');
    expect(page!.loads.single.keys.where((k) => k.contains('case') || k.contains('diagnos')), isEmpty);
    page!.post('lab.open', {'target': 'station'});
    await settle(tester);
    expect(find.text('station library'), findsNothing, reason: 'not before the page is ready');
    page!.ready(_valve);
    await settle(tester);
    page!.post('lab.open', {'target': 'elsewhere'});
    await settle(tester);
    expect(find.text('station library'), findsNothing);
    page!.post('lab.open', {'target': 'station'});
    await tester.pumpAndSettle();
    expect(find.text('station library'), findsOneWidget);
    expect(page!.stops, greaterThanOrEqualTo(1), reason: 'the sound stops before the library opens');
    expect((await store.load()).peek(_valve)?.completed ?? false, isFalse, reason: 'the link does not finish the lesson');
    navigator.pop();
    await tester.pumpAndSettle();
    expect(page!.disposed, isFalse, reason: 'back from the library returns to the lesson');
    expect(page!.interactive, isTrue);
  });

  testWidgets('375, 744 and 1133 wide, both languages, large text: no overflow', (tester) async {
    for (final size in const [Size(375, 812), Size(744, 1133), Size(1133, 744)]) {
      for (final lang in ['en', 'ar']) {
        for (final scale in [1.0, 1.6]) {
          appLanguage.value = lang;
          await open(tester, screen(), size: size, scale: scale);
          page!.ready();
          await settle(tester);
          expect(find.text(lang == 'ar' ? 'مختبر تفاعلي' : 'Interactive lab'), findsOneWidget);
          expect(tester.getSize(_k('lab-page')).width, size.width, reason: 'the page gets the full width');
          page!.onLoadError();
          await settle(tester);
          expect(find.text(lang == 'ar' ? 'إعادة المحاولة' : 'Retry'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: '$size $lang $scale');
        }
      }
    }
  });

  group('in the WebView', () {
    late _FakePlatform platform;
    setUp(() => WebViewPlatform.instance = platform = _FakePlatform());
    Widget real() => LabLessonScreen(
        lessonId: _id, repository: LabRepository(bundle: _DiskBundle()), progressStore: store);

    testWidgets('LabBridge carries the messages; about:blank on leaving', (tester) async {
      await open(tester, real());
      final web = platform.controller!;
      final uri = web.loaded.single;
      expect(uri.path, '/lab/index.html');
      expect(uri.queryParameters['lesson'], 'ecg-basics');
      expect(uri.hasFragment, isFalse, reason: 'no token');
      web
        ..post('lab.step', {'id': 'watch', 'index': 0, 'total': 10})
        ..post('lab.ready', {'id': _id})
        ..post('lab.step', {'id': 'p-wave', 'index': 1, 'total': 10});
      await settle(tester);
      expect(_k('lab-loading'), findsNothing);
      expect((await saved())!.lastStep, 'p-wave');
      web.post('lab.completed', {'id': _id, 'predictions': {}, 'challenge': []});
      await tester.pumpAndSettle();
      expect((await saved())!.completed, isTrue);
      expect(_k('lesson-ending'), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(web.loaded.last.toString(), 'about:blank');
    });

    testWidgets('the heart sounds lab loads from /lab-sounds/ and is told to stop its sound', (tester) async {
      await open(
          tester,
          LabLessonScreen(
              lessonId: _valve, repository: LabRepository(bundle: _DiskBundle()), progressStore: store));
      final web = platform.controller!;
      final uri = web.loaded.single;
      expect(uri.path, '/lab-sounds/index.html');
      expect(uri.queryParameters['lesson'], 'broken-valve');
      expect(uri.hasFragment, isFalse, reason: 'no token');
      web.post('lab.ready', {'id': _valve});
      await settle(tester);
      expect(_k('lab-loading'), findsNothing);
      expect(web.scripts, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(web.scripts.single, labStopSoundScript);
      expect(labStopSoundScript, contains("type:'sound.stop'"));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(web.loaded.last.toString(), 'about:blank');
    });

    testWidgets('a server without /lab (404) shows the message', (tester) async {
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

  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) =>
      controller = _FakeController(params);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(PlatformNavigationDelegateCreationParams params) =>
      delegate = _FakeDelegate(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(PlatformWebViewWidgetCreationParams params) => _FakeWidget(params);
}

class _FakeController extends PlatformWebViewController {
  _FakeController(super.params) : super.implementation();
  final List<Uri> loaded = [];
  final List<String> scripts = []; // أوامر إيقاف الصوت فقط
  final Map<String, void Function(JavaScriptMessage)> _channels = {};

  void post(String type, [Map<String, Object?> payload = const {}]) => _channels['LabBridge']!(
      JavaScriptMessage(message: jsonEncode({'source': 'break-it-lab', 'type': type, 'payload': payload})));

  @override
  Future<void> loadRequest(LoadRequestParams params) async => loaded.add(params.uri);
  @override
  Future<void> runJavaScript(String javaScript) async {
    if (javaScript.contains('sound.stop')) scripts.add(javaScript);
  }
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
