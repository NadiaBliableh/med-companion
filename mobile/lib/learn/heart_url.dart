import '../osce/station_url.dart';

/// عنوان صفحات مستكشف القلب 3D داخل الـWebView على أندرويد و iOS (كود Dart صافٍ
/// يُختبَر بلا جهاز). الخادم يقدّم mobile/web/heart_explorer على /heart/ من نفس أصل
/// المحطة، فالعنوان يُشتقّ من [stationBaseUri] بنفس الإعداد (STATION_URL):
///   (بلا شيء)                    ⇒ `production/heart/`
///   STATION_URL=local            ⇒ /heart/ على نفس عنوان الـAPI (خادم جهازك)
///   STATION_URL=https://host/station/ ⇒ https://host/heart/
/// الصفحات عامة: لا توكن ولا API، فلا fragment ولا بيانات حساب في العنوان أبدًا.

/// اسم قناة JavaScript التي تكلّم بها صفحات القلب التطبيق (window.MedCompanionHeart).
const String heartChannelName = 'MedCompanionHeart';

/// صفحة العارض التشريحي (نفس صفحة iframe الويب).
const String heartViewerPage = 'heart-natural-separated.html';

/// صفحة مقطع الحجرات (درس Heart Chambers، تاب Visual Lab).
const String heartCutawayPage = 'chamber-cutaway.html';

const Set<String> _heartPages = {heartViewerPage, heartCutawayPage};

/// المجلّد الأساسي `/heart/` (بشرطة مائلة في الآخر حتى تعمل المسارات النسبية).
Uri heartBaseUri({String configured = configuredStationUrl, String? apiBase}) {
  final station = stationBaseUri(configured: configured, apiBase: apiBase);
  final heart = station.resolve('../heart/');
  return Uri(
    scheme: heart.scheme,
    host: heart.host,
    port: heart.hasPort ? heart.port : null,
    path: heart.path,
  );
}

/// عنوان صفحة من صفحات القلب فقط (قائمة ثابتة) مع query اختياري.
Uri buildHeartUri({
  required Uri base,
  required String page,
  Map<String, String> query = const {},
}) {
  if (!_heartPages.contains(page)) {
    throw ArgumentError.value(page, 'page', 'not a heart explorer page');
  }
  final uri = base.removeFragment().resolve(page);
  return query.isEmpty ? uri : uri.replace(queryParameters: query);
}

/// نفس query صفحة iframe الويب (heart_explorer_view_web.dart) حرفيًا.
Map<String, String> heartViewerQuery({
  String? view,
  int? lessonId,
  Map<String, Object?>? simulationState,
  bool lesson = false,
  required int attempt,
}) => {
  if (lessonId != null) 'embed': '1',
  if (lessonId == 2) 'valveLab': '1',
  if (lessonId == 3) 'circulationLab': '1',
  if (lessonId == 4 && simulationState?['cardiac'] == true) 'cardiacLab': '1',
  if (lesson) 'lesson': '1',
  'view': ?view,
  'attempt': '$attempt',
};

/// تاب 3D Lab: مفتوح إن كان مستكشف القلب يعمل على هذه المنصة (ويب، أو WebView
/// على أندرويد/iOS)، أو للدروس التفاعلية التي لها محتوى بديل دائمًا.
bool threeDLabReady({
  required bool heart3DAvailable,
  int? interactiveLessonNumber,
}) => heart3DAvailable || interactiveLessonNumber != null;
