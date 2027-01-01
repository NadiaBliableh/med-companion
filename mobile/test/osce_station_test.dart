// محطة المريض داخل التطبيق (WebView): بناء العنوان (التوكن في الـfragment فقط)،
// سياسة التنقّل، تصنيف أخطاء التحميل، واتجاه الشاشة وأشرطة النظام عند الدخول والخروج.
// الـWebView نفسه بديل وهمي (WebViewPlatform مزيّف): لا شبكة ولا جهاز.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/osce/osce_library_screen.dart';
import 'package:mobile/osce/osce_models.dart';
import 'package:mobile/osce/osce_specialty_screen.dart';
import 'package:mobile/osce/patient_station_screen.dart';
import 'package:mobile/osce/station_system_ui.dart';
import 'package:mobile/osce/station_url.dart';
import 'package:mobile/osce/station_webview.dart';
import 'package:mobile/osce_prep/prep_lesson_link.dart';
import 'package:mobile/profile/pair_device_screen.dart';
import 'package:mobile/profile/profile_api.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

const _jwt = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiI3In0.s1g-n_at+ure/=';
final _station = Uri.parse('https://medcompanion-najah.austriaeast.cloudapp.azure.com/station/');

/// نداءات SystemChrome الخاصة بالاتجاه وأشرطة النظام، بالترتيب.
List<MethodCall> _recordSystemChrome() {
  final calls = <MethodCall>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (call) async {
    const watched = {
      'SystemChrome.setPreferredOrientations',
      'SystemChrome.setEnabledSystemUIMode',
      'SystemChrome.setEnabledSystemUIOverlays',
    };
    if (watched.contains(call.method)) calls.add(call);
    return null;
  });
  return calls;
}

List<String> _orientationsOf(MethodCall c) => List<String>.from(c.arguments as List);

void main() {
  setUp(() {
    appLanguage.value = 'en';
    AuthService.accessToken = null;
  });

  testWidgets('without a WebView implementation: browser fallback, no orientation change',
      (tester) async {
    final chrome = _recordSystemChrome();
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    // أول اختبار في الملف: لا WebViewPlatform مسجّل بعد (لا يمكن إرجاعه null لاحقًا).
    expect(WebViewPlatform.instance, isNull);
    await tester.pumpWidget(const MaterialApp(home: PatientStationScreen(caseId: 1)));
    expect(find.byKey(const ValueKey('station-browser-fallback')), findsOneWidget);
    expect(find.text('Open in browser'), findsOneWidget);
    expect(chrome.where((c) => c.method == 'SystemChrome.setPreferredOrientations'), isEmpty);
  });

  group('web build (station inside the screen): leaving asks first (I-669)', () {
    setUp(() => PatientStationScreen.debugEmbedded = true);
    tearDown(() => PatientStationScreen.debugEmbedded = null);

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<Object?>(
                    builder: (_) => const PatientStationScreen(caseId: 12, caseTitle: 'T'))),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(PatientStationScreen), findsOneWidget);
    }

    final dialog = find.byKey(const ValueKey('station-exit-dialog'));

    testWidgets('Back arrow: a question; Stay keeps the station, End leaves', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      expect(find.byType(PatientStationScreen), findsOneWidget);

      await tester.tap(find.text('Stay in the station'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(find.byType(PatientStationScreen), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('station-exit-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(PatientStationScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('the system Back key asks the same question', (tester) async {
      await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      expect(find.byType(PatientStationScreen), findsOneWidget);
    });

    testWidgets('after the station says the session ended: Back leaves at once', (tester) async {
      await open(tester);
      // ignore: avoid_dynamic_calls
      (tester.state(find.byType(PatientStationScreen)) as dynamic).onStationMessage('session_ended');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(find.byType(PatientStationScreen), findsNothing);
    });

    testWidgets('Arabic: the question is in Arabic and gender-neutral', (tester) async {
      appLanguage.value = 'ar';
      await open(tester);
      await tester.tap(find.byTooltip('رجوع'));
      await tester.pumpAndSettle();
      expect(find.text('إنهاء الجلسة؟'), findsOneWidget);
      expect(find.text('متابعة المحطة'), findsOneWidget);
    });

    test('the station page tells the web app when the session ended', () {
      final page = File('web/patient_station/index.html').readAsStringSync();
      expect(page, contains("window.parent.postMessage({ source: 'med-companion-station', message: String(msg) }, location.origin)"));
      final view = File('lib/osce/patient_station_view_web.dart').readAsStringSync();
      expect(view, contains("e.origin != web.window.location.origin")); // نفس الأصل فقط
      expect(view, contains("data['source'] == 'med-companion-station'"));
    });
  });

  group('OSCE library opened on top of a lesson has a way back (I-695)', () {
    ProfileApi api() => ProfileApi(
          baseUrl: 'http://server.test',
          readToken: () async => 't',
          clearToken: () async {},
          client: MockClient((request) async => http.Response('[]', 200)),
        );

    testWidgets('as a tab (first screen): no Back arrow, as before', (tester) async {
      await tester.pumpWidget(MaterialApp(home: OsceLibraryScreen(api: api())));
      await tester.pumpAndSettle();
      expect(find.text('OSCE Library'), findsOneWidget);
      expect(find.byKey(const ValueKey('osce-library-back')), findsNothing);
    });

    for (final lang in ['en', 'ar']) {
      testWidgets('pushed from a lesson ($lang): Back arrow returns to the lesson', (tester) async {
        appLanguage.value = lang;
        final a = api();
        await tester.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => OsceLibraryScreen(api: a))),
                  child: const Text('LESSON'),
                ),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('LESSON'));
        await tester.pumpAndSettle();
        final back = find.byKey(const ValueKey('osce-library-back'));
        expect(back, findsOneWidget);
        expect(tester.getSize(back).width, greaterThanOrEqualTo(44));
        // أيقونة واحدة، والاتجاه يعكسها مرة واحدة: تشير إلى خارج الصفحة في اللغتين (I-736)
        final icon = tester.widget<Icon>(find.descendant(of: back, matching: find.byType(Icon)));
        expect(icon.icon, Icons.arrow_back);
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(find.byType(OsceLibraryScreen), findsNothing);
        expect(find.text('LESSON'), findsOneWidget);
      });
    }
  });

  group('station URL', () {
    test('default is the production /station/ page', () {
      expect(stationBaseUri(configured: '').toString(),
          'https://medcompanion-najah.austriaeast.cloudapp.azure.com/station/');
    });

    test('STATION_URL=local follows the API server; custom URLs get a trailing slash', () {
      expect(stationBaseUri(configured: 'local', apiBase: 'http://10.0.2.2:8001/').toString(),
          'http://10.0.2.2:8001/station/');
      expect(stationBaseUri(configured: 'https://host.example/station').toString(),
          'https://host.example/station/');
      // query و fragment في القيمة المضبوطة لا تنتقل للعنوان الأساسي
      expect(stationBaseUri(configured: 'https://host.example/station/?x=1#token=abc').toString(),
          'https://host.example/station/');
      expect(stationBaseUri(configured: 'https://host.example/s/index.html').path, '/s/index.html');
    });

    test('token travels only in the #token= fragment, never in the query', () {
      final uri = buildStationUri(
          base: _station, caseId: 12, apiBase: _station.origin, token: _jwt);
      expect(uri.queryParameters, {'case': '12'});
      expect(uri.query, isNot(contains('token')));
      expect(uri.query, isNot(contains('eyJ')));
      expect(uri.path, '/station/');
      expect(uri.fragment, 'token=${Uri.encodeComponent(_jwt)}');
      // المحطة تقرأه بـ URLSearchParams: نفس القيمة بعد فكّ الترميز
      expect(Uri.splitQueryString(uri.fragment)['token'], _jwt);
    });

    test('mode travels in the query (practice | exam); the token stays in the fragment', () {
      final exam = buildStationUri(
          base: _station, caseId: 12, mode: StationMode.exam, token: _jwt);
      expect(exam.queryParameters, {'case': '12', 'mode': 'exam'});
      expect(exam.query, isNot(contains('eyJ')));
      expect(buildStationUri(base: _station, caseId: 12, mode: StationMode.practice)
          .queryParameters['mode'], 'practice');
      expect(buildStationUri(base: _station, caseId: 12).queryParameters.containsKey('mode'),
          isFalse);
    });

    test('no token means no fragment at all', () {
      expect(buildStationUri(base: _station, caseId: 3).hasFragment, isFalse);
      expect(buildStationUri(base: _station, caseId: 3, token: '').hasFragment, isFalse);
    });

    test('api= only when the API is on another origin', () {
      final same = buildStationUri(base: _station, caseId: 1, apiBase: '${_station.origin}/');
      expect(same.queryParameters.containsKey('api'), isFalse);
      final other = buildStationUri(base: _station, caseId: 1, apiBase: 'http://10.0.2.2:8001/');
      expect(other.queryParameters['api'], 'http://10.0.2.2:8001');
    });

    test('redacted URL for logs/errors has no token', () {
      final uri = buildStationUri(base: _station, caseId: 5, token: _jwt);
      final shown = redactStationUrl(uri);
      expect(shown, isNot(contains('token')));
      expect(shown, isNot(contains('eyJ')));
      expect(shown, '$_station?case=5');
    });
  });

  group('navigation policy', () {
    test('same origin stays inside the app', () {
      for (final u in [
        '${_station}index.html?case=1',
        '${_station.origin}/station/lib/talkinghead.mjs',
        '${_station.origin}/other/page',
        'about:blank',
      ]) {
        expect(decideStationNavigation(u, _station), StationNavDecision.allow, reason: u);
      }
    });

    test('other http(s) sites open in the external browser (main frame only)', () {
      expect(decideStationNavigation('https://immersiveweb.dev/', _station),
          StationNavDecision.openExternally);
      expect(decideStationNavigation('http://medcompanion-najah.austriaeast.cloudapp.azure.com/station/',
          _station), StationNavDecision.openExternally); // http ≠ https: أصل آخر
      expect(decideStationNavigation('https://medcompanion-najah.austriaeast.cloudapp.azure.com:8443/',
          _station), StationNavDecision.openExternally); // منفذ آخر
      expect(decideStationNavigation('https://ads.example/frame', _station, isMainFrame: false),
          StationNavDecision.block);
    });

    test('non-web schemes are blocked', () {
      for (final u in [
        'javascript:alert(1)',
        'intent://scan/#Intent;scheme=zxing;end',
        'file:///etc/hosts',
        'data:text/html,<b>x</b>',
        'tel:123',
      ]) {
        expect(decideStationNavigation(u, _station), StationNavDecision.block, reason: u);
      }
    });

    test('microphone is granted only while on the station origin', () {
      expect(isOnStationOrigin('${_station}index.html', _station), isTrue);
      expect(isOnStationOrigin('https://evil.example/station/', _station), isFalse);
      expect(isOnStationOrigin(null, _station), isFalse);
    });
  });

  group('load errors', () {
    WebResourceError err(int code, {WebResourceErrorType? type, bool? main = true}) =>
        WebResourceError(errorCode: code, description: 'x', errorType: type, isForMainFrame: main);

    test('network failures show the offline message', () {
      expect(classifyStationLoadError(err(-2, type: WebResourceErrorType.hostLookup)),
          StationLoadFailure.offline);
      expect(classifyStationLoadError(err(-1009)), StationLoadFailure.offline); // iOS بلا إنترنت
      expect(classifyStationLoadError(err(-8, type: WebResourceErrorType.timeout)),
          StationLoadFailure.offline);
    });

    test('other main-frame errors show the generic error; sub-frames and cancels are ignored', () {
      expect(classifyStationLoadError(err(-11, type: WebResourceErrorType.failedSslHandshake)),
          StationLoadFailure.server);
      expect(classifyStationLoadError(err(-2, main: false)), isNull);
      expect(classifyStationLoadError(err(-999)), isNull);
      expect(classifyStationLoadError(err(102)), isNull);
    });
  });

  group('orientation and system bars', () {
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    test('enter locks landscape + immersive; exit restores the app defaults', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final calls = _recordSystemChrome();
      final ui = StationSystemUi();
      await ui.enter();
      expect(calls.map((c) => c.method), [
        'SystemChrome.setPreferredOrientations',
        'SystemChrome.setEnabledSystemUIMode',
      ]);
      expect(_orientationsOf(calls[0]),
          ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);
      expect(calls[1].arguments, 'SystemUiMode.immersiveSticky');

      calls.clear();
      await ui.exit();
      expect(calls.map((c) => c.method), [
        'SystemChrome.setPreferredOrientations',
        'SystemChrome.setEnabledSystemUIOverlays',
      ]);
      expect(_orientationsOf(calls[0]), isEmpty); // [] = كل الاتجاهات (افتراضي التطبيق)
      expect(calls[1].arguments, ['SystemUiOverlay.top', 'SystemUiOverlay.bottom']);
    });

    test('exit twice, exit without enter, enter twice: no extra calls', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final calls = _recordSystemChrome();
      final ui = StationSystemUi();
      await ui.exit();
      expect(calls, isEmpty);
      await ui.enter();
      await ui.enter();
      expect(calls, hasLength(2));
      await ui.exit();
      await ui.exit();
      expect(calls, hasLength(4));
      expect(ui.active, isFalse);
    });
  });

  group('station screen (fake WebView)', () {
    late _FakeWebViewPlatform platform;
    late List<MethodCall> chrome;

    setUp(() {
      platform = _FakeWebViewPlatform();
      WebViewPlatform.instance = platform;
      chrome = _recordSystemChrome();
      AuthService.accessToken = _jwt;
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Future<void> openStation(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<Object?>(
                    builder: (_) => const PatientStationScreen(caseId: 12, caseTitle: 'T'))),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500)); // مؤشّر التحميل يدور: لا pumpAndSettle
    }

    Future<void> openCaseList(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: OsceSpecialtyScreen(specialtyKey: 'cardiology', cases: [
          OsceCase(id: 21, title: 'Chest pain', specialty: 'Cardiology', difficulty: 'medium',
              patientAge: 57, patientSex: 'male'),
        ]),
      ));
      await tester.tap(find.text('Chest pain'));
      await tester.pumpAndSettle();
    }

    testWidgets('case list → mode sheet → Exam opens the station with ?mode=exam',
        (tester) async {
      await openCaseList(tester);
      expect(find.byKey(const ValueKey('station-mode-sheet')), findsOneWidget);
      expect(find.text('Practice'), findsOneWidget);
      expect(find.text('Exam'), findsOneWidget);
      expect(find.byKey(const ValueKey('station-open-headset')), findsNothing); // بلا api
      expect(find.byType(StationWebViewScreen), findsNothing); // لا محطة قبل الاختيار
      await tester.tap(find.byKey(const ValueKey('station-mode-exam')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(StationWebViewScreen), findsOneWidget);
      expect(tester.widget<StationWebViewScreen>(find.byType(StationWebViewScreen)).mode,
          StationMode.exam);
      final loaded = platform.controller!.loaded.single;
      expect(loaded.queryParameters, {'case': '21', 'mode': 'exam'});
      expect(Uri.splitQueryString(loaded.fragment)['token'], _jwt);
    });

    testWidgets('case list → mode sheet → Practice passes ?mode=practice', (tester) async {
      await openCaseList(tester);
      await tester.tap(find.byKey(const ValueKey('station-mode-practice')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(platform.controller!.loaded.single.queryParameters['mode'], 'practice');
    });

    testWidgets('Arabic sheet; closing it without a choice opens nothing', (tester) async {
      appLanguage.value = 'ar';
      await openCaseList(tester);
      expect(find.text('اختيار وضع المحطة'), findsOneWidget);
      expect(find.text('تدريب'), findsOneWidget);
      expect(find.text('اختبار'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10)); // خارج النافذة
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('station-mode-sheet')), findsNothing);
      expect(find.byType(StationWebViewScreen), findsNothing);
      expect(platform.controller, isNull);
    });

    testWidgets('mode sheet → "Open on a VR headset" shows the existing pairing screen',
        (tester) async {
      final requests = <http.Request>[];
      final api = ProfileApi(
        baseUrl: 'http://server.test',
        readToken: () async => 't' * 43,
        clearToken: () async {},
        client: MockClient((r) async {
          requests.add(r);
          return http.Response('{}', 404);
        }),
      );
      await tester.binding.setSurfaceSize(const Size(844, 390)); // جوال أفقيًا
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        home: OsceSpecialtyScreen(specialtyKey: 'cardiology', api: api, cases: [
          OsceCase(id: 21, title: 'Chest pain', specialty: 'Cardiology', difficulty: 'medium',
              patientAge: 57, patientSex: 'male'),
        ]),
      ));
      await tester.tap(find.text('Chest pain'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const ValueKey('station-open-headset')), 120,
          scrollable: find.byType(Scrollable).last);
      expect(find.text('Open on a VR headset'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('station-open-headset')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('station-mode-sheet')), findsNothing);
      expect(find.byType(PairDeviceScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('headset-steps')), findsOneWidget);
      expect(tester.widget<SelectableText>(find.byKey(const ValueKey('headset-address'))).data,
          _station.toString());
      expect(find.text('Pairing code'), findsOneWidget); // نفس شاشة الربط الموجودة
      expect(find.byType(StationWebViewScreen), findsNothing); // لا محطة على الجوال
      expect(requests, isEmpty); // لا طلب قبل كتابة الكود
      expect(tester.takeException(), isNull); // لا overflow على 844×390
    });

    /// الصفحة حمّلت ⇒ يختفي مؤشّر التحميل.
    Future<void> finishLoading(WidgetTester tester) async {
      platform.controller!.delegate!.onPageFinished!('${_station}index.html');
      await tester.pumpAndSettle();
    }

    testWidgets('loads the station with the token in the fragment, landscape + immersive',
        (tester) async {
      await openStation(tester);
      expect(find.byType(StationWebViewScreen), findsOneWidget);
      final c = platform.controller!;
      final loaded = c.loaded.single;
      // بلا اختيار صريح (مثل زرّ "تدرّب على محطة" في التحضير): تدريب
      expect(loaded.queryParameters, {'case': '12', 'mode': 'practice'});
      expect(Uri.splitQueryString(loaded.fragment)['token'], _jwt);
      expect(c.javaScriptMode, JavaScriptMode.unrestricted);
      expect(c.channels, contains(stationChannelName));
      expect(chrome.first.method, 'SystemChrome.setPreferredOrientations');
      expect(_orientationsOf(chrome.first),
          ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);
      expect(find.byKey(const ValueKey('station-loading')), findsOneWidget);
      c.delegate!.onPageFinished!('${_station}index.html');
      await tester.pump();
      expect(find.byKey(const ValueKey('station-loading')), findsNothing);
    });

    testWidgets('back asks "End the session?"; staying keeps the station, ending restores',
        (tester) async {
      await openStation(tester);
      await finishLoading(tester);
      chrome.clear();

      await tester.binding.handlePopRoute(); // زرّ الرجوع في أندرويد
      await tester.pumpAndSettle();
      expect(find.text('End the session?'), findsOneWidget);
      await tester.tap(find.text('Stay in the station'));
      await tester.pumpAndSettle();
      expect(find.byType(StationWebViewScreen), findsOneWidget);
      expect(chrome, isEmpty);

      await tester.tap(find.byKey(const ValueKey('station-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('station-exit-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(StationWebViewScreen), findsNothing);
      expect(chrome.map((c) => c.method), [
        'SystemChrome.setPreferredOrientations',
        'SystemChrome.setEnabledSystemUIOverlays',
      ]);
      expect(_orientationsOf(chrome.first), isEmpty);
    });

    testWidgets('station "close" returns without a dialog; "session_ended" is reported back',
        (tester) async {
      Object? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await Navigator.of(context).push<Object?>(MaterialPageRoute<Object?>(
                  builder: (_) => const StationWebViewScreen(caseId: 4)));
            },
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final c = platform.controller!;
      await finishLoading(tester);
      c.post(stationMsgSessionEnded);
      // بعد انتهاء الجلسة: الرجوع بلا سؤال
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('End the session?'), findsNothing);
      expect(result, isA<StationExitResult>());
      expect((result! as StationExitResult).sessionEnded, isTrue);

      // جلسة جديدة: "close" من المحطة يرجع فورًا
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      platform.controller!.post(stationMsgClose);
      await tester.pumpAndSettle();
      expect(find.byType(StationWebViewScreen), findsNothing);
      expect((result! as StationExitResult).sessionEnded, isFalse);
    });

    testWidgets('closing the station stops all its audio, then unloads the page',
        (tester) async {
      await openStation(tester);
      await finishLoading(tester);
      final c = platform.controller!;
      expect(c.scripts, isEmpty);

      await tester.tap(find.byKey(const ValueKey('station-close')));
      await tester.pumpAndSettle();
      expect(c.scripts, isEmpty); // الحوار فقط: لا إيقاف قبل التأكيد
      await tester.tap(find.byKey(const ValueKey('station-exit-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(StationWebViewScreen), findsNothing);
      expect(c.scripts, [stationStopAudioScript(closing: true)]);
      expect(c.loaded.last, Uri.parse('about:blank'));
      expect(c.calls.sublist(c.calls.length - 2), ['js', 'load:about:blank']); // الإيقاف أولًا
      expect(find.byKey(const ValueKey('station-loading')), findsNothing);
    });

    testWidgets('station "close" message and the Android back button also stop the audio',
        (tester) async {
      await openStation(tester);
      await finishLoading(tester);
      platform.controller!.post(stationMsgClose);
      await tester.pumpAndSettle();
      expect(platform.controller!.scripts, [stationStopAudioScript(closing: true)]);
      expect(platform.controller!.loaded.last, Uri.parse('about:blank'));

      await openStation(tester);
      await finishLoading(tester);
      platform.controller!.post(stationMsgSessionEnded);
      await tester.binding.handlePopRoute(); // بعد التقرير: بلا حوار
      await tester.pumpAndSettle();
      expect(find.byType(StationWebViewScreen), findsNothing);
      expect(platform.controller!.scripts, [stationStopAudioScript(closing: true)]);
    });

    testWidgets('app to background: the page stops its audio but stays loaded', (tester) async {
      await openStation(tester);
      await finishLoading(tester);
      final c = platform.controller!;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(c.scripts.toSet(), {stationStopAudioScript(closing: false)});
      expect(c.loaded.where((u) => u.toString() == 'about:blank'), isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byType(StationWebViewScreen), findsOneWidget);
    });

    test('stop script is guarded and asks for a full stop only when closing', () {
      final close = stationStopAudioScript(closing: true);
      final bg = stationStopAudioScript(closing: false);
      expect(close, startsWith('try{'));
      expect(close, contains("window.mcStopAllAudio('app-close',true)"));
      expect(bg, contains("window.mcStopAllAudio('app-background',false)"));
    });

    test('open_lesson message: only a plain lesson id is accepted', () {
      expect(stationLessonFromMessage('open_lesson:im.cvs.chest-pain'), 'im.cvs.chest-pain');
      for (final bad in ['open_lesson:', 'open_lesson:../x', 'open_lesson:im cvs',
                         'open_lesson:IM.CVS', 'im.cvs.chest-pain', 'close', 'session_ended',
                         'open_lesson:${'a' * 101}']) {
        expect(stationLessonFromMessage(bad), isNull, reason: bad);
      }
    });

    testWidgets('report lesson link: ignored before the end, then replaces the station',
        (tester) async {
      Object? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await Navigator.of(context).push<Object?>(MaterialPageRoute<Object?>(
                  builder: (_) => const StationWebViewScreen(caseId: 4)));
            },
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final c = platform.controller!;
      await finishLoading(tester);
      c.post('open_lesson:im.cvs.chest-pain'); // الجلسة لم تنتهِ: لا شيء
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(StationWebViewScreen), findsOneWidget);
      c.post(stationMsgSessionEnded);
      c.post('open_lesson:../catalog'); // معرّف غير صالح: لا شيء
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(StationWebViewScreen), findsOneWidget);
      chrome.clear();
      c.post('open_lesson:im.cvs.chest-pain');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500)); // يبدأ الانتقال
      await tester.pump(const Duration(milliseconds: 500)); // ينتهي (لا pumpAndSettle: مؤشّر تحميل)
      expect(find.byType(StationWebViewScreen), findsNothing);
      final lesson = tester.widget<PrepLessonByIdScreen>(find.byType(PrepLessonByIdScreen));
      expect(lesson.lessonId, 'im.cvs.chest-pain');
      expect(result, isA<StationExitResult>());
      expect((result! as StationExitResult).sessionEnded, isTrue);
      expect(chrome.map((m) => m.method), contains('SystemChrome.setPreferredOrientations'));
      await tester.pumpWidget(const SizedBox()); // الدرس نفسه مختبَر في osce_prep_test
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('offline error shows retry; retry loads again', (tester) async {
      await openStation(tester);
      final c = platform.controller!;
      c.delegate!.onWebResourceError!(const WebResourceError(
          errorCode: -2, description: 'x', errorType: WebResourceErrorType.hostLookup,
          isForMainFrame: true));
      await tester.pump();
      expect(find.byKey(const ValueKey('station-offline')), findsOneWidget);
      expect(find.byKey(const ValueKey('station-open-browser')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('station-retry')));
      await tester.pump();
      expect(c.loaded, hasLength(2));
      expect(find.byKey(const ValueKey('station-loading')), findsOneWidget);
      // الخروج بعد خطأ: بلا سؤال
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(StationWebViewScreen), findsNothing);
    });

    testWidgets('links to other sites are not loaded inside the WebView', (tester) async {
      await openStation(tester);
      final d = platform.controller!.delegate!;
      expect(await d.onNavigationRequest!(const NavigationRequest(
          url: 'javascript:alert(1)', isMainFrame: true)), NavigationDecision.prevent);
      expect(await d.onNavigationRequest!(NavigationRequest(
          url: '${_station}index.html', isMainFrame: true)), NavigationDecision.navigate);
    });

    testWidgets('page confirm() is answered by a Flutter dialog', (tester) async {
      await openStation(tester);
      await finishLoading(tester);
      final answer = platform.controller!.confirm!(const JavaScriptConfirmDialogRequest(
          message: 'تأكيد التسليم وإنهاء المحطة؟', url: 'https://x/'));
      await tester.pumpAndSettle();
      expect(find.text('تأكيد التسليم وإنهاء المحطة؟'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('station-js-ok')));
      await tester.pumpAndSettle();
      expect(await answer, isTrue);
    });

    testWidgets('permission: microphone only, and only on the station origin', (tester) async {
      await openStation(tester);
      await finishLoading(tester);
      final c = platform.controller!;
      // ليس ميكروفون ⇒ رفض
      final cam = _FakePermissionRequest({WebViewPermissionResourceType.camera});
      c.permission!(cam);
      await tester.pumpAndSettle();
      expect(cam.decision, 'deny');
      // ميكروفون لكن الصفحة على أصل آخر ⇒ رفض
      c.url = 'https://evil.example/';
      final mic = _FakePermissionRequest({WebViewPermissionResourceType.microphone});
      c.permission!(mic);
      await tester.pumpAndSettle();
      expect(mic.decision, 'deny');
    });
  });
}

// ------------------------------ WebView وهمي ------------------------------

class _FakeWebViewPlatform extends WebViewPlatform {
  _FakeController? controller;

  @override
  PlatformWebViewController createPlatformWebViewController(
          PlatformWebViewControllerCreationParams params) =>
      controller = _FakeController(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
          PlatformNavigationDelegateCreationParams params) =>
      _FakeDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(PlatformWebViewWidgetCreationParams params) =>
      _FakeWidget(params);
}

class _FakeController extends PlatformWebViewController {
  _FakeController(super.params) : super.implementation();

  final List<Uri> loaded = [];
  final List<String> scripts = [];
  final List<String> calls = []; // ترتيب: 'js' (سكربت) و'load' (تحميل)
  final Map<String, void Function(JavaScriptMessage)> _channels = {};
  Iterable<String> get channels => _channels.keys;
  JavaScriptMode? javaScriptMode;
  _FakeDelegate? delegate;
  String? url = 'https://medcompanion-najah.austriaeast.cloudapp.azure.com/station/index.html';
  Future<bool> Function(JavaScriptConfirmDialogRequest)? confirm;
  void Function(PlatformWebViewPermissionRequest)? permission;

  void post(String message) => _channels[stationChannelName]!(JavaScriptMessage(message: message));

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
  Future<String?> currentUrl() async => url;
  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async =>
      this.javaScriptMode = javaScriptMode;
  @override
  Future<void> setBackgroundColor(Color color) async {}
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async =>
      _channels[params.name] = params.onMessageReceived;
  @override
  Future<void> setPlatformNavigationDelegate(PlatformNavigationDelegate handler) async =>
      delegate = handler as _FakeDelegate;
  @override
  Future<void> setOnPlatformPermissionRequest(
          void Function(PlatformWebViewPermissionRequest request) onPermissionRequest) async =>
      permission = onPermissionRequest;
  @override
  Future<void> setOnJavaScriptAlertDialog(
      Future<void> Function(JavaScriptAlertDialogRequest request) onJavaScriptAlertDialog) async {}
  @override
  Future<void> setOnJavaScriptConfirmDialog(
          Future<bool> Function(JavaScriptConfirmDialogRequest request) onJavaScriptConfirmDialog)
      async =>
      confirm = onJavaScriptConfirmDialog;
}

class _FakeDelegate extends PlatformNavigationDelegate {
  _FakeDelegate(super.params) : super.implementation();

  NavigationRequestCallback? onNavigationRequest;
  PageEventCallback? onPageStarted;
  PageEventCallback? onPageFinished;
  WebResourceErrorCallback? onWebResourceError;
  HttpResponseErrorCallback? onHttpError;

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback c) async => onNavigationRequest = c;
  @override
  Future<void> setOnPageStarted(PageEventCallback c) async => onPageStarted = c;
  @override
  Future<void> setOnPageFinished(PageEventCallback c) async => onPageFinished = c;
  @override
  Future<void> setOnProgress(ProgressCallback c) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback c) async => onWebResourceError = c;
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
  Widget build(BuildContext context) => const SizedBox.expand(key: ValueKey('fake-webview'));
}

class _FakePermissionRequest extends PlatformWebViewPermissionRequest {
  _FakePermissionRequest(Set<WebViewPermissionResourceType> types) : super(types: types);
  final List<String> _decisions = [];
  String? get decision => _decisions.isEmpty ? null : _decisions.last;

  @override
  Future<void> grant() async => _decisions.add('grant');
  @override
  Future<void> deny() async => _decisions.add('deny');
}
