import 'package:flutter/material.dart';

import '../body_explorer/body_url.dart' show bodyViewerTheme;
import '../osce/station_url.dart';

/// عنوان صفحة المختبر ومعاملاتها (web/break_it_lab/README.md). الخادم يقدّمها على /lab/ من
/// نفس أصل المحطة، بنفس نمط /heart/ و /body/. صفحة عامة: لا توكن ولا بيانات حساب في العنوان.
const String labPage = 'index.html';

/// محرّك الدرس (حقل "engine" في ملفه) يختار الصفحة: مسارها على الخادم ومجلدها في نسخة الويب.
/// الرسائل ومعاملات الألوان واحدة في الصفحتين.
enum LabEngine {
  conduction('lab', 'break_it_lab'),
  heartSounds('lab-sounds', 'heart_sounds_lab');

  const LabEngine(this.serverPath, this.webFolder);
  final String serverPath;
  final String webFolder;

  /// غائب = مختبر التوصيل. اسم غير معروف يرفضه الفاحص قبل الوصول إلى هنا.
  static LabEngine of(Object? name) => name == 'heart_sounds' ? heartSounds : conduction;
}

/// أمر إيقاف الصوت للصفحة (web/heart_sounds_lab/README.md): عند قفل الشاشة أو مغادرة التطبيق أو
/// فتح شاشة فوق الدرس. صفحة بلا صوت تتجاهله.
const String labStopSoundScript =
    "window.postMessage({target:'break-it-lab',type:'sound.stop'},location.origin)";

/// قناة JavaScript التي تكلّم بها الصفحة التطبيق (window.LabBridge).
const String labChannelName = 'LabBridge';

Uri labBaseUri({
  String configured = configuredStationUrl,
  String? apiBase,
  LabEngine engine = LabEngine.conduction,
}) {
  final lab = stationBaseUri(configured: configured, apiBase: apiBase).resolve('../${engine.serverPath}/');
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
  bool station = false, // الصفحة تعرض رابط «التدريب في المحطة» فقط إن استطاع التطبيق فتحه
}) {
  final theme = bodyViewerTheme(context);
  return {
    'lesson': lesson,
    'lang': language == 'ar' ? 'ar' : 'en',
    'step': '$step',
    if (MediaQuery.disableAnimationsOf(context)) 'motion': 'reduce',
    if (station) 'station': '1',
    for (final k in const ['primary', 'onPrimary', 'background', 'surface', 'text', 'muted', 'border'])
      k: theme[k]!,
  };
}
