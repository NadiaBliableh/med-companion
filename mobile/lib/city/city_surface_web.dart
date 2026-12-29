import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'city_bridge.dart';
import 'city_surface.dart';
import 'city_url.dart';

int _nextViewId = 0;

/// الويب: iframe من نفس الأصل (نفس نمط body_surface_web.dart).
CitySurface? createCitySurface({
  required ValueChanged<CityMessage> onMessage,
  required VoidCallback onLoadError,
  required Color background,
}) =>
    _IframeSurface(onMessage);

class _IframeSurface implements CitySurface {
  _IframeSurface(this._onMessage) {
    _viewType = 'med-companion-city-${_nextViewId++}';
    _frame = web.HTMLIFrameElement()
      ..id = _viewType
      ..title = 'My city';
    _frame.style
      ..border = '0'
      ..width = '100%'
      ..height = '100%';
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (_) => _frame);
    _messages = web.window.onMessage.listen(_receive);
  }

  final ValueChanged<CityMessage> _onMessage;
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
    final message = parseCityMessage(event.data.dartify());
    if (message != null) _onMessage(message);
  }

  @override
  void load(Map<String, String> query) =>
      _frame.src = Uri(path: 'city_journey/$cityPage', queryParameters: query).toString();

  // كائن لا نص: الصفحة لا تفكّ JSON.
  @override
  void send(String type, Map<String, Object?> payload) =>
      _frame.contentWindow?.postMessage(cityCommand(type, payload).jsify(), web.window.location.origin.toJS);

  @override
  void setInteractive(bool on) => _frame.style.pointerEvents = on ? 'auto' : 'none';

  @override
  Widget build() => HtmlElementView(viewType: _viewType);

  @override
  void dispose() {
    _messages.cancel();
    _frame.src = 'about:blank';
  }
}
