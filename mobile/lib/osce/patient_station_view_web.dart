import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

final Set<String> _registered = {};
final List<web.HTMLIFrameElement> _frames = [];

/// رسائل صفحة المحطة من داخل الـiframe (نفس الأصل فقط)، وإيقاف لمس الـiframe حين تُعرَض
/// نافذة Flutter فوقه (وإلا أخذ الـiframe الضغطات).
class StationFrameLink {
  StationFrameLink(void Function(String message) onMessage) {
    _listener = ((web.Event event) {
      try {
        final e = event as web.MessageEvent;
        if (e.origin != web.window.location.origin) return;
        final data = e.data.dartify();
        if (data is Map && data['source'] == 'med-companion-station' && data['message'] is String) {
          onMessage(data['message'] as String);
        }
      } catch (_) {}
    }).toJS;
    web.window.addEventListener('message', _listener);
  }

  late final JSFunction _listener;

  void setInteractive(bool on) {
    _frames.removeWhere((f) => !f.isConnected);
    for (final f in _frames) {
      f.style.pointerEvents = on ? 'auto' : 'none';
    }
  }

  void dispose() => web.window.removeEventListener('message', _listener);
}

/// iframe يحمّل محطة المريض من web/patient_station/ على نفس أصل التطبيق.
/// يمرّر توكن الطالب [token] وعنوان الباك-إند [apiBase] للصفحة، فتتطابق مع
/// التطبيق وتتخطّى تسجيل الدخول (بلا دخول ثانٍ).
Widget patientStationView({String? token, String? apiBase, int? caseId, String? mode}) {
  final q = <String>[];
  if (apiBase != null && apiBase.isNotEmpty) {
    q.add('api=${Uri.encodeComponent(apiBase)}');
  }
  if (caseId != null) {
    q.add('case=$caseId');
  }
  if (mode != null && mode.isNotEmpty) {
    q.add('mode=${Uri.encodeComponent(mode)}');
  }
  // التوكن في الـfragment (#token=...): لا يُرسَل للخادم ولا يظهر في سجلاته،
  // والصفحة تمسحه من العنوان بعد قراءته.
  final fragment = (token != null && token.isNotEmpty)
      ? '#token=${Uri.encodeComponent(token)}'
      : '';
  final src =
      'patient_station/index.html${q.isEmpty ? '' : '?${q.join('&')}'}$fragment';
  // viewType فريد حسب الحالة+الوضع+التوكن حتى يُعاد تحميل الـiframe عند تغيّرها.
  final vt = 'med-companion-patient-station-${caseId ?? 0}-${mode ?? ''}-${(token ?? '').hashCode}';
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
      _frames.add(iframe);
      return iframe;
    });
    _registered.add(vt);
  }
  return HtmlElementView(viewType: vt);
}
