import 'package:flutter/material.dart';

import '../body_explorer/body_url.dart' show bodyViewerTheme;
import '../osce/station_url.dart';

/// عنوان صفحة «مدينتي» ومعاملاتها (mobile/web/city_journey/README.md). الخادم يقدّمها على
/// /journey/ من نفس أصل المحطة، بنفس نمط /heart/ و /body/. صفحة عامة: لا توكن ولا بيانات
/// حساب في العنوان، ولا يُمرَّر `demo` أبدًا.
const String cityPage = 'index.html';

/// قناة JavaScript التي تكلّم بها الصفحة التطبيق (window.JourneyBridge).
const String cityChannelName = 'JourneyBridge';

Uri cityBaseUri({String configured = configuredStationUrl, String? apiBase}) {
  final city = stationBaseUri(configured: configured, apiBase: apiBase).resolve('../journey/');
  return Uri(
    scheme: city.scheme,
    host: city.host,
    port: city.hasPort ? city.port : null,
    path: city.path,
  );
}

/// اللغة وألوان التطبيق: نفس ألوان مستكشف الجسم، بالأسماء التي تعرفها هذه الصفحة. بلا
/// `background`: هو لون السماء فيها، فتبقى زرقاء فاتحة.
Map<String, String> cityQuery(BuildContext context, String language) {
  final theme = bodyViewerTheme(context);
  return {
    'lang': language == 'ar' ? 'ar' : 'en',
    for (final k in const ['primary', 'onPrimary', 'surface', 'text', 'muted', 'border']) k: theme[k]!,
  };
}
