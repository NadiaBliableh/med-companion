import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

final Set<String> _registered = {};

/// iframe يحمّل المستكشف المخدوم محليًا من web/heart_explorer/ على نفس أصل التطبيق.
/// [view] = structure_key لحجرة (مثل right_atrium) يفتح "وضع العرض المركّز" في نفس
/// الملف عبر ?view=...، أو null لوضع الاستكشاف الكامل (3D Lab).
Widget heartExplorerView({String? view}) {
  final vt = view == null
      ? 'med-companion-heart-explorer'
      : 'med-companion-heart-explorer-$view';
  final src = view == null
      ? 'heart_explorer/heart-natural-separated.html'
      : 'heart_explorer/heart-natural-separated.html?view=$view';
  if (!_registered.contains(vt)) {
    ui_web.platformViewRegistry.registerViewFactory(vt, (int viewId) {
      final iframe = web.HTMLIFrameElement()
        ..src = src
        ..title = 'Heart Explorer 3D'
        ..allow = 'fullscreen'
        ..allowFullscreen = true;
      iframe.style
        ..border = 'none'
        ..width = '100%'
        ..height = '100%'
        ..borderRadius = '12px';
      return iframe;
    });
    _registered.add(vt);
  }
  return HtmlElementView(viewType: vt);
}
