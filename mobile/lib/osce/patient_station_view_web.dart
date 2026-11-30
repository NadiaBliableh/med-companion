import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

final Set<String> _registered = {};

/// iframe يحمّل محطة المريض من web/patient_station/ على نفس أصل التطبيق.
/// يمرّر توكن الطالب [token] وعنوان الباك-إند [apiBase] للصفحة، فتتطابق مع
/// التطبيق وتتخطّى تسجيل الدخول (بلا دخول ثانٍ).
Widget patientStationView({String? token, String? apiBase}) {
  final q = <String>[];
  if (token != null && token.isNotEmpty) {
    q.add('token=${Uri.encodeComponent(token)}');
  }
  if (apiBase != null && apiBase.isNotEmpty) {
    q.add('api=${Uri.encodeComponent(apiBase)}');
  }
  final src =
      'patient_station/index.html${q.isEmpty ? '' : '?${q.join('&')}'}';
  // viewType فريد حسب التوكن حتى يُعاد تحميل الـiframe عند تغيّره.
  final vt = 'med-companion-patient-station-${(token ?? '').hashCode}';
  if (!_registered.contains(vt)) {
    ui_web.platformViewRegistry.registerViewFactory(vt, (int viewId) {
      final iframe = web.HTMLIFrameElement()
        ..src = src
        ..title = 'Virtual Patient Station'
        ..allow = 'microphone; autoplay; fullscreen'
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
