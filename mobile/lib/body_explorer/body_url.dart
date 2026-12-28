import 'package:flutter/material.dart';

import '../osce/station_url.dart';
import '../profile/profile_theme.dart';

/// عنوان مستكشف الجسم 3D ومعاملاته الموثّقة في mobile/web/body_explorer/README.md.
/// الخادم يقدّمه على /body/ من نفس أصل المحطة (نفس نمط heart_url.dart):
///   (بلا شيء)         ⇒ `production/body/`
///   STATION_URL=local ⇒ /body/ على نفس عنوان الـAPI
/// صفحة عامة: لا توكن ولا بيانات حساب في العنوان. ولا يُمرَّر `?case=` أبدًا من هنا:
/// عرض الحالة يكشف التشخيص.
const String bodyViewerPage = 'index.html';

/// قناة JavaScript التي يكلّم بها العارض التطبيق (window.BodyBridge).
const String bodyChannelName = 'BodyBridge';

Uri bodyBaseUri({String configured = configuredStationUrl, String? apiBase}) {
  final body = stationBaseUri(
    configured: configured,
    apiBase: apiBase,
  ).resolve('../body/');
  return Uri(
    scheme: body.scheme,
    host: body.host,
    port: body.hasPort ? body.port : null,
    path: body.path,
  );
}

/// ألوان العارض من ثيم التطبيق الفعلي: الخلفية من [ThemeData]، والباقي من ألوان
/// البطاقات المشتركة (profile_theme.dart) التي ترسم بها كل الشاشات.
Map<String, String> bodyViewerTheme(BuildContext context) => {
  'primary': _hex(pTeal),
  'onPrimary': _hex(pBackground),
  'background': _hex(Theme.of(context).scaffoldBackgroundColor),
  'surface': _hex(pCard),
  'text': _hex(Colors.white),
  'muted': _hex(pMuted),
  'border': _hex(pCardBorder),
  'borderStrong': _hex(pDivider),
  'radius': '20',
};

String _hex(Color c) =>
    (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

Map<String, String> bodyViewerQuery({
  required String language,
  required Map<String, String> theme,
}) => {'lang': language == 'ar' ? 'ar' : 'en', ...theme};
