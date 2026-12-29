import 'package:flutter/material.dart';

import '../body_explorer/body_url.dart' show bodyViewerTheme;
import '../osce/station_url.dart';

/// عنوان صفحة المختبر ومعاملاتها (web/break_it_lab/README.md). الخادم يقدّمها على /lab/ من
/// نفس أصل المحطة، بنفس نمط /heart/ و /body/. صفحة عامة: لا توكن ولا بيانات حساب في العنوان.
const String labPage = 'index.html';

/// قناة JavaScript التي تكلّم بها الصفحة التطبيق (window.LabBridge).
const String labChannelName = 'LabBridge';

Uri labBaseUri({String configured = configuredStationUrl, String? apiBase}) {
  final lab = stationBaseUri(configured: configured, apiBase: apiBase).resolve('../lab/');
  return Uri(
    scheme: lab.scheme,
    host: lab.host,
    port: lab.hasPort ? lab.port : null,
    path: lab.path,
  );
}

/// الدرس والخطوة واللغة وألوان التطبيق، وإعداد «تقليل الحركة» إن كان مفعّلًا في الجهاز.
Map<String, String> labQuery(
  BuildContext context, {
  required String lesson,
  required String language,
  required int step,
}) {
  final theme = bodyViewerTheme(context);
  return {
    'lesson': lesson,
    'lang': language == 'ar' ? 'ar' : 'en',
    'step': '$step',
    if (MediaQuery.disableAnimationsOf(context)) 'motion': 'reduce',
    for (final k in const ['primary', 'onPrimary', 'background', 'surface', 'text', 'muted', 'border'])
      k: theme[k]!,
  };
}
