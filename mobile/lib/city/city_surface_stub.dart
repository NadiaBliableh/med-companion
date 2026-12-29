import 'dart:async';

import 'package:flutter/widgets.dart';

import '../learn/heart_webview.dart';
import 'city_bridge.dart';
import 'city_surface.dart';
import 'city_url.dart';

/// غير-ويب: صفحة /journey/ داخل نفس جلسة WebView التي يستعملها القلب والجسم.
/// منصّة بلا WebView (سطح مكتب) ⇒ null فتعرض الشاشة رسالة.
CitySurface? createCitySurface({
  required ValueChanged<CityMessage> onMessage,
  required VoidCallback onLoadError,
  required Color background,
}) =>
    heartWebViewAvailable ? _WebViewSurface(onMessage, onLoadError, background) : null;

class _WebViewSurface implements CitySurface {
  _WebViewSurface(ValueChanged<CityMessage> onMessage, VoidCallback onLoadError, Color background) {
    _session = HeartWebViewSession(
      base: _base,
      channelName: cityChannelName,
      backgroundColor: background,
      onMessage: (raw) {
        final message = parseCityMessage(raw);
        if (message != null) onMessage(message);
      },
      onLoadError: onLoadError,
    );
  }

  final Uri _base = cityBaseUri();
  late final HeartWebViewSession _session;

  @override
  void load(Map<String, String> query) =>
      _session.load(_base.resolve(cityPage).replace(queryParameters: query));

  @override
  void send(String type, Map<String, Object?> payload) => _session.run(cityCommandScript(type, payload));

  // ما يُرسم فوق الـWebView يأخذ اللمس وحده.
  @override
  void setInteractive(bool on) {}

  // HeartWebViewWidget يأخذ كل السحب: يحرّك المدينة ولا يمرّر التطبيق.
  @override
  Widget build() => HeartWebViewWidget(session: _session);

  @override
  void dispose() => unawaited(_session.close());
}
