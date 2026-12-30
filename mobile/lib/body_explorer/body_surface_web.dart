import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'body_bridge.dart';
import 'body_surface.dart';
import 'body_url.dart';

int _nextViewId = 0;

/// الويب: iframe من نفس الأصل (نفس نمط heart_explorer_view_web.dart).
BodySurface? createBodySurface({
  required ValueChanged<BodyMessage> onMessage,
  required VoidCallback onLoadError,
  required Color background,
}) => _IframeSurface(onMessage);

class _IframeSurface implements BodySurface {
  _IframeSurface(this._onMessage) {
    _viewType = 'med-companion-body-explorer-${_nextViewId++}';
    _frame = web.HTMLIFrameElement()
      ..id = _viewType
      ..title = '3D body explorer'
      ..allow = 'fullscreen';
    _frame.style
      ..border = '0'
      ..width = '100%'
      ..height = '100%';
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (_) => _frame);
    _messages = web.window.onMessage.listen(_receive);
  }

  final ValueChanged<BodyMessage> _onMessage;
  late final String _viewType;
  late final web.HTMLIFrameElement _frame;
  late final StreamSubscription<web.MessageEvent> _messages;

  void _receive(web.MessageEvent event) {
    final target = _frame.contentWindow;
    // رسائل هذا الـiframe فقط، ومن أصل التطبيق فقط.
    if (target == null ||
        event.origin != web.window.location.origin ||
        !event.source.strictEquals(target).toDart) {
      return;
    }
    final message = parseBodyMessage(event.data.dartify());
    if (message != null) _onMessage(message);
  }

  @override
  void load(Map<String, String> query) => _frame.src = Uri(
    path: 'body_explorer/$bodyViewerPage',
    queryParameters: query,
  ).toString();

  @override
  void send(String type, Map<String, Object?> payload) =>
      _frame.contentWindow?.postMessage(
        encodeBodyCommand(type, payload).toJS,
        web.window.location.origin.toJS,
      );

  // نفس الأصل، فالمستند متاح. قبل التحميل لا يوجد head فلا يحدث شيء.
  @override
  void addStyle(String css) {
    final doc = _frame.contentDocument;
    final head = doc?.head;
    if (doc == null || head == null) return;
    head.appendChild(doc.createElement('style')..textContent = css);
  }

  // عنصر HTML يستقبل اللمس حتى لو رسم Flutter فوقه، فيُعطَّل هنا صراحةً.
  @override
  void setState({required bool shown, required bool interactive}) {
    _frame.style.visibility = shown ? 'visible' : 'hidden';
    _frame.style.pointerEvents = shown && interactive ? 'auto' : 'none';
  }

  @override
  Widget build() => HtmlElementView(viewType: _viewType);

  @override
  void dispose() {
    _messages.cancel();
    _frame.src = 'about:blank';
  }
}
