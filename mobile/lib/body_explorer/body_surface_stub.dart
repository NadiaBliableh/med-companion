import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../learn/heart_webview.dart';
import 'body_bridge.dart';
import 'body_surface.dart';
import 'body_url.dart';

/// غير-ويب: صفحة /body/ من الخادم داخل نفس جلسة WebView التي يستعملها القلب.
/// منصّة بلا WebView (سطح مكتب) ⇒ null فتعرض الواجهة رسالة.
BodySurface? createBodySurface({
  required ValueChanged<BodyMessage> onMessage,
  required VoidCallback onLoadError,
  required Color background,
}) => heartWebViewAvailable
    ? _WebViewSurface(onMessage, onLoadError, background)
    : null;

class _WebViewSurface implements BodySurface {
  _WebViewSurface(
    ValueChanged<BodyMessage> onMessage,
    VoidCallback onLoadError,
    Color background,
  ) {
    _session = HeartWebViewSession(
      base: _base,
      channelName: bodyChannelName,
      backgroundColor: background,
      onMessage: (raw) {
        final message = parseBodyMessage(raw);
        if (message != null) onMessage(message);
      },
      onLoadError: onLoadError,
    );
  }

  final Uri _base = bodyBaseUri();
  late final HeartWebViewSession _session;

  @override
  void load(Map<String, String> query) => _session.load(
    _base.resolve(bodyViewerPage).replace(queryParameters: query),
  );

  @override
  void send(String type, Map<String, Object?> payload) =>
      _session.run(bodyCommandScript(encodeBodyCommand(type, payload)));

  @override
  void addStyle(String css) => _session.run(
    "try{var s=document.createElement('style');s.textContent=${jsonEncode(css)};"
    'document.head.appendChild(s);}catch(e){}',
  );

  // الـWebView المخفي (Offstage) يحتفظ بصفحته ولا يستقبل لمسًا.
  @override
  void setState({required bool shown, required bool interactive}) {}

  // HeartWebViewWidget يأخذ كل السحب: يدوّر النموذج ولا يمرّر الصفحة.
  @override
  Widget build() => HeartWebViewWidget(session: _session);

  @override
  void dispose() => unawaited(_session.close());
}
