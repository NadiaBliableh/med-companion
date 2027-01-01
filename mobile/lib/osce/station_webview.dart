import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../l10n/app_language.dart';
import '../osce_prep/prep_lesson_link.dart';
import '../profile/profile_theme.dart';
import '../services/auth_service.dart';
import 'station_system_ui.dart';
import 'station_url.dart';

/// ما يرجع به [StationWebViewScreen] عند الخروج (Navigator.pop).
/// [sessionEnded] = المحطة أبلغت أن الجلسة انتهت (ظهر التقرير النهائي)،
/// فأي شاشة نتائج في التطبيق تعيد تحميل بياناتها.
class StationExitResult {
  const StationExitResult({required this.sessionEnded});
  final bool sessionEnded;
}

/// سؤال قبل ترك محطة شغّالة. واحد للـWebView (أندرويد/iOS) ولنسخة الويب (iframe).
Future<bool?> confirmStationExit(BuildContext context) => showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: appTextDirection,
        child: AlertDialog(
          key: const ValueKey('station-exit-dialog'),
          title: Text(tr('إنهاء الجلسة؟', 'End the session?')),
          content: Text(tr('سيتم إغلاق المحطة والرجوع إلى التطبيق.',
              'The station will close and the app will open again.')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(tr('متابعة المحطة', 'Stay in the station')),
            ),
            TextButton(
              key: const ValueKey('station-exit-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(tr('إنهاء', 'End')),
            ),
          ],
        ),
      ),
    );

/// سكربت إيقاف كل أصوات المحطة (window.mcStopAllAudio في index.html): السماعة، صوت
/// المريض والفاحص، المايك. [closing] = الـWebView سيُغلق (يُحرَّر المايك أيضًا).
/// محمي: صفحة بلا الدالة (تحميل لم يكتمل، صفحة خطأ) لا ترمي خطأ.
@visibleForTesting
String stationStopAudioScript({required bool closing}) =>
    "try{if(window.mcStopAllAudio)window.mcStopAllAudio('${closing ? 'app-close' : 'app-background'}',"
    "${closing ? 'true' : 'false'});}catch(e){}";

/// نوع فشل تحميل صفحة المحطة.
enum StationLoadFailure { offline, server }

/// تصنيف خطأ تحميل: انقطاع شبكة (رسالة "بلا إنترنت") أو غيره، أو null = نتجاهله
/// (إطار فرعي، أو تنقّل ألغيناه نحن بسياسة التنقّل).
@visibleForTesting
StationLoadFailure? classifyStationLoadError(WebResourceError e) {
  if (e.isForMainFrame == false) return null;
  // iOS: -999 = أُلغي، 102 = "Frame load interrupted" بعد منع تنقّل.
  if (e.errorCode == -999 || e.errorCode == 102) return null;
  const netTypes = {
    WebResourceErrorType.hostLookup,
    WebResourceErrorType.connect,
    WebResourceErrorType.timeout,
    WebResourceErrorType.io,
  };
  // NSURLError: -1009 بلا إنترنت، -1020 البيانات ممنوعة، -1005 انقطع، -1004 تعذّر الاتصال،
  // -1003 لا يوجد المضيف، -1001 انتهت المهلة. أندرويد: -2 host lookup، -6 connect، -7 io، -8 timeout.
  const netCodes = {-1009, -1020, -1005, -1004, -1003, -1001, -2, -6, -7, -8};
  if (netTypes.contains(e.errorType) || netCodes.contains(e.errorCode)) {
    return StationLoadFailure.offline;
  }
  return StationLoadFailure.server;
}

enum _Phase { loading, ready, failed }

/// محطة المريض داخل التطبيق (أندرويد/iOS): WebView بملء الشاشة، أفقيًا، بلا أشرطة النظام.
class StationWebViewScreen extends StatefulWidget {
  const StationWebViewScreen(
      {super.key, required this.caseId, this.mode = StationMode.practice});

  final int caseId;
  final StationMode mode;

  @override
  State<StationWebViewScreen> createState() => _StationWebViewScreenState();
}

class _StationWebViewScreenState extends State<StationWebViewScreen> with WidgetsBindingObserver {
  final StationSystemUi _systemUi = StationSystemUi();
  late final Uri _base = stationBaseUri();
  WebViewController? _controller;
  _Phase _phase = _Phase.loading;
  StationLoadFailure _failure = StationLoadFailure.server;
  int _progress = 0;
  bool _sessionEnded = false;
  bool _exiting = false;
  bool _silenced = false; // الصفحة أُوقفت وحُمّل about:blank (مرة واحدة)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_systemUi.enter());
    _controller = _createController();
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_silencePage()); // خروج لم يمرّ من _exit (احتياط)
    unawaited(_systemUi.exit()); // لا يفعل شيئًا إن خرجنا قبلها
    super.dispose();
  }

  /// التطبيق للخلفية: لا صوت من المحطة (السماعة تُشال، صوت المريض يقف). الصفحة تبقى.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      unawaited(_runStopScript(closing: false));
    }
  }

  Future<void> _runStopScript({required bool closing}) async {
    final c = _controller;
    if (c == null) return;
    try {
      await c
          .runJavaScript(stationStopAudioScript(closing: closing))
          .timeout(const Duration(milliseconds: 800));
    } catch (_) {
      // صفحة لم تحمّل بعد، أو منصّة بلا JavaScript: لا شيء نوقفه.
    }
  }

  /// قبل إغلاق الـWebView: الصفحة توقف كل أصواتها، ثم about:blank يهدم الصفحة نفسها.
  /// الـWebView في أندرويد لا يُهدم فور خروج الشاشة، فبدون هذا يكمل صوت السماعة.
  Future<void> _silencePage() async {
    if (_silenced) return;
    _silenced = true;
    await _runStopScript(closing: true);
    try {
      await _controller?.loadRequest(Uri.parse('about:blank'));
    } catch (_) {}
  }

  /// العنوان يُبنى عند كل تحميل من التوكن الحالي (قد يكون تجدّد). لا يُطبع ولا يُسجَّل.
  Uri _stationUri() => buildStationUri(
        base: _base,
        caseId: widget.caseId,
        mode: widget.mode,
        apiBase: AuthService.baseUrl,
        token: AuthService.accessToken,
      );

  WebViewController _createController() {
    PlatformWebViewControllerCreationParams params =
        const PlatformWebViewControllerCreationParams();
    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      // iOS: صوت المريض يشتغل بلا لمسة، والفيديو داخل الصفحة لا بملء الشاشة.
      params = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback: true,
        mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
      );
    }
    final c = WebViewController.fromPlatformCreationParams(
      params,
      onPermissionRequest: _onPermissionRequest,
    );
    c
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF1B1D22)) // نفس خلفية المحطة (--bg)
      ..addJavaScriptChannel(stationChannelName, onMessageReceived: _onStationMessage)
      // confirm() قبل التسليم: على iOS بلا معالج يُرجع false فورًا فلا يمكن التسليم.
      ..setOnJavaScriptConfirmDialog((r) async => await _jsDialog(r.message, withCancel: true) == true)
      ..setOnJavaScriptAlertDialog((r) => _jsDialog(r.message, withCancel: false))
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: _onNavigationRequest,
        onPageStarted: (_) {
          if (_silenced) return; // about:blank عند الخروج: لا شاشة تحميل
          if (mounted && _phase != _Phase.failed) setState(() => _phase = _Phase.loading);
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        onPageFinished: (_) {
          if (mounted && _phase == _Phase.loading) setState(() => _phase = _Phase.ready);
        },
        onWebResourceError: (e) {
          if (_silenced) return;
          final kind = classifyStationLoadError(e);
          if (kind != null) _fail(kind);
        },
        onHttpError: (e) {
          // فقط صفحة المحطة نفسها؛ أخطاء الـAPI (401، 409...) تعالجها الصفحة.
          final u = e.request?.uri;
          final code = e.response?.statusCode ?? 0;
          if (u == null || code < 400 || !sameOrigin(u, _base)) return;
          final page = _base.path;
          if (u.path == page || u.path == '${page}index.html') _fail(StationLoadFailure.server);
        },
      ));
    final platform = c.platform;
    if (platform is AndroidWebViewController) {
      AndroidWebViewController.enableDebugging(kDebugMode); // chrome://inspect في debug فقط
      platform.setMediaPlaybackRequiresUserGesture(false);
    }
    return c;
  }

  void _load() {
    setState(() {
      _phase = _Phase.loading;
      _progress = 0;
    });
    _controller?.loadRequest(_stationUri());
  }

  void _fail(StationLoadFailure kind) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.failed;
      _failure = kind;
    });
  }

  NavigationDecision _onNavigationRequest(NavigationRequest r) {
    switch (decideStationNavigation(r.url, _base, isMainFrame: r.isMainFrame)) {
      case StationNavDecision.allow:
        return NavigationDecision.navigate;
      case StationNavDecision.openExternally:
        unawaited(launchUrl(Uri.parse(r.url), mode: LaunchMode.externalApplication));
        return NavigationDecision.prevent;
      case StationNavDecision.block:
        return NavigationDecision.prevent;
    }
  }

  /// الميكروفون فقط، وفقط لصفحة على أصل المحطة. أي طلب آخر (كاميرا...) يُرفض.
  Future<void> _onPermissionRequest(WebViewPermissionRequest request) async {
    final c = _controller;
    final current = c == null ? null : await c.currentUrl();
    final micOnly = request.types.isNotEmpty &&
        request.types.every((t) => t == WebViewPermissionResourceType.microphone);
    if (!micOnly || !isOnStationOrigin(current, _base)) {
      await request.deny();
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      // إذن النظام (RECORD_AUDIO) شرط حتى يعمل getUserMedia داخل الـWebView.
      final status = await Permission.microphone.request();
      if (!status.isGranted) {
        await request.deny();
        return;
      }
    }
    await request.grant();
  }

  void _onStationMessage(JavaScriptMessage m) {
    switch (m.message) {
      case stationMsgSessionEnded:
        _sessionEnded = true;
      case stationMsgClose:
        unawaited(_exit(confirm: false));
      default:
        // رابط الدرس يظهر في التقرير فقط، أي بعد انتهاء الجلسة.
        final lesson = stationLessonFromMessage(m.message);
        if (lesson != null && _sessionEnded) unawaited(_openLesson(lesson));
    }
  }

  /// يغلق المحطة ويفتح درس OSCE Prep مكانها؛ الرجوع من الدرس يعود لما قبل المحطة
  /// بنفس نتيجة الخروج (sessionEnded) فتتحدّث شاشة النتائج كما عند الإغلاق العادي.
  Future<void> _openLesson(String lessonId) async {
    if (_exiting) return;
    _exiting = true;
    await _silencePage();
    await _systemUi.exit();
    if (!mounted) return;
    unawaited(Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => PrepLessonByIdScreen(lessonId: lessonId)),
      result: StationExitResult(sessionEnded: _sessionEnded),
    ));
  }

  Future<void> _exit({required bool confirm}) async {
    if (_exiting) return;
    // التأكيد فقط والجلسة ممكن تكون شغّالة: لا عند خطأ التحميل ولا بعد التقرير.
    if (confirm && _phase == _Phase.ready && !_sessionEnded) {
      final ok = await _confirmExit();
      if (ok != true || !mounted) return;
    }
    _exiting = true;
    await _silencePage();
    await _systemUi.exit();
    if (mounted) Navigator.of(context).pop(StationExitResult(sessionEnded: _sessionEnded));
  }

  Future<bool?> _confirmExit() => confirmStationExit(context);

  /// نافذة Flutter بدل alert()/confirm() الخاصة بالصفحة.
  Future<bool?> _jsDialog(String message, {required bool withCancel}) {
    if (!mounted) return Future.value(false);
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Directionality(
        textDirection: appTextDirection,
        child: AlertDialog(
          content: Text(message, textDirection: TextDirection.rtl),
          actions: [
            if (withCancel)
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(tr('إلغاء', 'Cancel')),
              ),
            TextButton(
              key: const ValueKey('station-js-ok'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(tr('موافق', 'OK')),
            ),
          ],
        ),
      ),
    );
  }

  /// احتياط عند فشل التحميل: فتح المحطة في المتصفّح الخارجي. بلا توكن: لا نسلّم
  /// توكن الحساب لتطبيق آخر؛ الدخول هناك بالإيميل أو "الدخول عبر التطبيق".
  Future<void> _openInBrowser() async {
    final uri = buildStationUri(
        base: _base, caseId: widget.caseId, mode: widget.mode, apiBase: AuthService.baseUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_exit(confirm: true));
      },
      child: Directionality(
        textDirection: appTextDirection,
        child: Scaffold(
          backgroundColor: const Color(0xFF1B1D22),
          body: Stack(
            children: [
              if (c != null)
                Positioned.fill(
                  child: Offstage(
                    offstage: _phase == _Phase.failed,
                    child: WebViewWidget(controller: c),
                  ),
                ),
              if (_phase == _Phase.loading) _LoadingCover(progress: _progress),
              if (_phase == _Phase.failed)
                _FailurePanel(failure: _failure, onRetry: _load, onOpenInBrowser: _openInBrowser),
              // زر الإغلاق: أعلى اليسار دائمًا (لوحة الفحوصات في المحطة على اليمين).
              Positioned(
                left: 0,
                top: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: _CloseButton(onPressed: () => _exit(confirm: true)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(side: BorderSide(color: pCardBorder)),
      child: IconButton(
        key: const ValueKey('station-close'),
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        tooltip: tr('إنهاء الجلسة', 'End session'),
        onPressed: onPressed,
        icon: const Icon(Icons.close, color: Colors.white, size: 22),
      ),
    );
  }
}

class _LoadingCover extends StatelessWidget {
  const _LoadingCover({required this.progress});
  final int progress;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0xFF1B1D22),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: pTeal),
              const SizedBox(height: 16),
              Text(
                tr('جارٍ تحميل المحطة...', 'Loading the station...'),
                key: const ValueKey('station-loading'),
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
              if (progress > 0 && progress < 100) ...[
                const SizedBox(height: 6),
                Text('$progress%', style: const TextStyle(color: pMuted, fontSize: 13)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FailurePanel extends StatelessWidget {
  const _FailurePanel({
    required this.failure,
    required this.onRetry,
    required this.onOpenInBrowser,
  });
  final StationLoadFailure failure;
  final VoidCallback onRetry;
  final VoidCallback onOpenInBrowser;

  @override
  Widget build(BuildContext context) {
    final offline = failure == StationLoadFailure.offline;
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0xFF1B1D22),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 64, vertical: 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(offline ? Icons.wifi_off_rounded : Icons.error_outline_rounded,
                        color: pTeal, size: 44),
                    const SizedBox(height: 12),
                    Text(
                      offline
                          ? tr('لا يوجد اتصال بالإنترنت', 'No internet connection')
                          : tr('تعذّر تحميل المحطة', 'The station could not be loaded'),
                      key: ValueKey(offline ? 'station-offline' : 'station-error'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      offline
                          ? tr('يرجى التأكد من الاتصال ثم إعادة المحاولة.',
                              'Please check the connection and try again.')
                          : tr('حدث خطأ أثناء فتح المحطة. يمكن إعادة المحاولة أو فتحها في المتصفّح.',
                              'Something went wrong while opening the station. Try again or open it in the browser.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        ElevatedButton.icon(
                          key: const ValueKey('station-retry'),
                          onPressed: onRetry,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: pTeal,
                            foregroundColor: const Color(0xFF04121A),
                            minimumSize: const Size(120, 46),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(tr('إعادة المحاولة', 'Try again'),
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('station-open-browser'),
                          onPressed: onOpenInBrowser,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: pCardBorder),
                            minimumSize: const Size(120, 46),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          icon: const Icon(Icons.open_in_new_rounded),
                          label: Text(tr('فتح في المتصفّح', 'Open in browser')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
