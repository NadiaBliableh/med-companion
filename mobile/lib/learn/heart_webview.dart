import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../osce/station_url.dart';
import 'heart_bridge.dart';
import 'heart_url.dart';

/// WebView متاح لصفحات القلب: أندرويد/iOS فقط، وبعد تسجيل منصّة الـWebView
/// (تُسجَّل تلقائيًا عند تشغيل التطبيق؛ في `flutter test` لا تُسجَّل فيبقى البديل القديم).
bool get heartWebViewAvailable =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) &&
    WebViewPlatform.instance != null;

/// مستكشف القلب 3D يعمل على هذه المنصة (iframe على الويب، أو WebView على الموبايل).
bool get heart3DAvailable => kIsWeb || heartWebViewAvailable;

/// جلسة WebView واحدة لصفحة من صفحات /heart/ (نفس سياسات WebView المحطة)، ويستعملها
/// أيضًا مستكشف الجسم (/body/) بقناته ولون خلفيته:
/// - التنقّل يبقى على أصل الخادم؛ http(s) آخر يُفتح في المتصفّح (للإطار الرئيسي)،
///   وأي مخطّط آخر يُمنع (decideStationNavigation).
/// - رسائل الصفحة تصل عبر قناة [heartChannelName] فقط، وتتحقّق منها الواجهة.
/// - الإغلاق: إيقاف حلقة الرسم ثم about:blank (الـWebView في أندرويد لا يُهدم فورًا).
class HeartWebViewSession {
  HeartWebViewSession({
    required this.base,
    required this.onMessage,
    required this.onLoadError,
    String channelName = heartChannelName,
    Color backgroundColor = const Color(0xff050608),
  }) {
    final c = WebViewController();
    c
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(backgroundColor)
      ..addJavaScriptChannel(
        channelName,
        onMessageReceived: (m) {
          if (!_closed) onMessage(m.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigationRequest,
          onWebResourceError: (e) {
            if (_closed || e.isForMainFrame == false) return;
            // iOS: -999 = أُلغي، 102 = "Frame load interrupted" بعد منع تنقّل.
            if (e.errorCode == -999 || e.errorCode == 102) return;
            onLoadError();
          },
          onHttpError: (e) {
            // الصفحة نفسها فقط (خادم قديم بلا /heart ⇒ 404). الأصول الفرعية
            // تُبلِغ عنها الصفحة عبر viewer.error.
            final u = e.request?.uri;
            final code = e.response?.statusCode ?? 0;
            final page = _page;
            if (_closed || u == null || page == null || code < 400) return;
            if (sameOrigin(u, page) && u.path == page.path) onLoadError();
          },
        ),
      );
    final platform = c.platform;
    if (platform is AndroidWebViewController) {
      AndroidWebViewController.enableDebugging(kDebugMode);
    }
    controller = c;
  }

  final Uri base;
  final ValueChanged<String> onMessage;
  final VoidCallback onLoadError;
  late final WebViewController controller;
  Uri? _page;
  bool _closed = false;

  NavigationDecision _onNavigationRequest(NavigationRequest r) {
    switch (decideStationNavigation(r.url, base, isMainFrame: r.isMainFrame)) {
      case StationNavDecision.allow:
        return NavigationDecision.navigate;
      case StationNavDecision.openExternally:
        unawaited(
          launchUrl(Uri.parse(r.url), mode: LaunchMode.externalApplication),
        );
        return NavigationDecision.prevent;
      case StationNavDecision.block:
        return NavigationDecision.prevent;
    }
  }

  void load(Uri page) {
    if (_closed) return;
    _page = page;
    unawaited(controller.loadRequest(page).catchError((Object _) {}));
  }

  /// أمر للصفحة. لا يرمي: صفحة لم تكتمل أو أُغلقت ⇒ لا شيء.
  void run(String script) {
    if (_closed) return;
    unawaited(
      controller
          .runJavaScript(script)
          .timeout(const Duration(seconds: 2))
          .catchError((Object _) {}),
    );
  }

  /// يوقف عمل الصفحة ثم about:blank. مرة واحدة؛ بعدها تُتجاهل كل الرسائل.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await controller
          .runJavaScript(heartStopScript)
          .timeout(const Duration(milliseconds: 800));
    } catch (_) {}
    try {
      await controller.loadRequest(Uri.parse('about:blank'));
    } catch (_) {}
  }
}

/// الـWebView نفسه. السحب داخل النموذج يدوّره بدل أن يمرّر الصفحة (مثل iframe الويب).
class HeartWebViewWidget extends StatelessWidget {
  const HeartWebViewWidget({super.key, required this.session});
  final HeartWebViewSession session;

  @override
  Widget build(BuildContext context) => WebViewWidget(
    controller: session.controller,
    gestureRecognizers: {
      Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
    },
  );
}
