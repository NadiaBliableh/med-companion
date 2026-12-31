import 'dart:async';

import 'package:flutter/widgets.dart';

import '../learn/heart_webview.dart';
import 'lab_bridge.dart';
import 'lab_surface.dart';
import 'lab_url.dart';

/// غير-ويب: صفحة /lab/ داخل نفس جلسة WebView التي يستعملها القلب والجسم والمدينة.
/// منصّة بلا WebView (سطح مكتب) ⇒ null فتعرض الشاشة رسالة.
LabSurface? createLabSurface({
  required ValueChanged<LabMessage> onMessage,
  required VoidCallback onLoadError,
  required Color background,
}) =>
    heartWebViewAvailable ? _WebViewSurface(onMessage, onLoadError, background) : null;

class _WebViewSurface implements LabSurface {
  _WebViewSurface(ValueChanged<LabMessage> onMessage, VoidCallback onLoadError, Color background) {
    _session = HeartWebViewSession(
      base: _base,
      channelName: labChannelName,
      backgroundColor: background,
      onMessage: (raw) {
        final message = parseLabMessage(raw);
        if (message != null) onMessage(message);
      },
      onLoadError: onLoadError,
    );
  }

  final Uri _base = labBaseUri();
  late final HeartWebViewSession _session;

  @override
  void load(LabEngine engine, Map<String, String> query) =>
      _session.load(_base.resolve('../${engine.serverPath}/$labPage').replace(queryParameters: query));

  @override
  void stopSound() => _session.run(labStopSoundScript);

  // ما يُرسم فوق الـWebView يأخذ اللمس وحده.
  @override
  void setInteractive(bool on) {}

  @override
  Widget build() => HeartWebViewWidget(session: _session);

  @override
  void dispose() => unawaited(_session.close());
}
