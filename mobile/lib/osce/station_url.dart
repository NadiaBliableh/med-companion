import '../services/auth_service.dart';

/// عنوان محطة المريض وسياسة التنقّل داخل الـWebView (كود Dart صافٍ يُختبَر بلا جهاز).
///
/// عنوان المحطة يُضبط وقت البناء مثل API_BASE_URL:
///   (بلا شيء)                                    ⇒ محطة الخادم الحقيقي: `production/station/`
///   --dart-define=STATION_URL=local              ⇒ /station/ على نفس عنوان الـAPI (خادم جهازك)
///   --dart-define=STATION_URL=https://host/station/ ⇒ أي عنوان آخر
const String configuredStationUrl = String.fromEnvironment('STATION_URL');

/// اسم قناة JavaScript التي تكلّم بها المحطة التطبيق (window.MedCompanionApp.postMessage).
const String stationChannelName = 'MedCompanionApp';

/// وضع المحطة: تدريب (إرشاد ظاهر، بلا حدّ زمني) أو اختبار (بلا إرشاد، عدّاد تنازلي).
/// يُمرَّر للمحطة في `?mode=` فلا تسأل الصفحة عنه مرة ثانية.
enum StationMode {
  practice,
  exam;

  /// القيمة في العنوان (`?mode=practice|exam`).
  String get param => name;
}

/// رسائل المحطة للتطبيق.
const String stationMsgSessionEnded = 'session_ended';
const String stationMsgClose = 'close';

/// `open_lesson:<id>`: الطالب ضغط رابط درس OSCE Prep في التقرير النهائي.
const String stationMsgOpenLessonPrefix = 'open_lesson:';
final RegExp _lessonIdRe = RegExp(r'^[a-z0-9]+(?:[.\-][a-z0-9]+)*$');

/// معرّف الدرس من رسالة المحطة، أو null إن لم تكن رسالة درس أو كان المعرّف غير صالح.
String? stationLessonFromMessage(String message) {
  if (!message.startsWith(stationMsgOpenLessonPrefix)) return null;
  final id = message.substring(stationMsgOpenLessonPrefix.length);
  return id.length <= 100 && _lessonIdRe.hasMatch(id) ? id : null;
}

const String _productionStation =
    'https://medcompanion-najah.austriaeast.cloudapp.azure.com/station/';

/// العنوان الأساسي للمحطة (بشرطة مائلة في الآخر حتى تعمل مسارات ui-web.css و lib/ النسبية).
Uri stationBaseUri({String configured = configuredStationUrl, String? apiBase}) {
  String raw;
  if (configured.isEmpty) {
    raw = _productionStation;
  } else if (configured == 'local') {
    raw = '${_trimSlash(apiBase ?? AuthService.baseUrl)}/station/';
  } else {
    raw = configured;
  }
  final uri = Uri.parse(raw.trim());
  var path = uri.path.isEmpty ? '/' : uri.path;
  if (!path.endsWith('/') && !path.endsWith('.html')) path = '$path/';
  // بلا query ولا fragment: العنوان الأساسي فقط.
  return Uri(
      scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: path);
}

String _trimSlash(String s) => s.endsWith('/') ? s.substring(0, s.length - 1) : s;

/// عنوان فتح حالة: `?case=ID`، و`?mode=practice|exam`، و`?api=ORIGIN` فقط إذا كان
/// الـAPI على أصل غير أصل المحطة.
/// التوكن في الـfragment فقط (#token=...): لا يُرسَل للخادم ولا يظهر في سجلاته،
/// والمحطة تمسحه من العنوان فور قراءته. لا يوضع أبدًا في الـquery.
Uri buildStationUri({
  required Uri base,
  int? caseId,
  StationMode? mode,
  String? apiBase,
  String? token,
}) {
  final q = <String>[];
  if (caseId != null) q.add('case=$caseId');
  if (mode != null) q.add('mode=${mode.param}');
  if (apiBase != null && apiBase.isNotEmpty) {
    final api = Uri.tryParse(apiBase);
    if (api != null && api.hasScheme && !sameOrigin(api, base)) {
      q.add('api=${Uri.encodeComponent(_trimSlash(apiBase))}');
    }
  }
  final fragment = (token != null && token.isNotEmpty)
      ? '#token=${Uri.encodeComponent(token)}'
      : '';
  final s = base.removeFragment().toString();
  return Uri.parse('$s${q.isEmpty ? '' : '?${q.join('&')}'}$fragment');
}

/// نسخة آمنة للعرض أو السجلّ: بلا fragment (فلا توكن).
String redactStationUrl(Uri uri) => uri.removeFragment().toString();

int _port(Uri u) => u.hasPort ? u.port : (u.scheme == 'https' ? 443 : (u.scheme == 'http' ? 80 : 0));

/// نفس الأصل = نفس scheme و host و port.
bool sameOrigin(Uri a, Uri b) =>
    a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
    a.host.toLowerCase() == b.host.toLowerCase() &&
    _port(a) == _port(b);

enum StationNavDecision { allow, openExternally, block }

/// سياسة التنقّل: البقاء على أصل المحطة. أي http(s) آخر يُفتح في المتصفّح الخارجي
/// (للإطار الرئيسي فقط)، وأي مخطّط آخر (javascript: intent: file: data: ...) يُمنع.
StationNavDecision decideStationNavigation(String url, Uri station, {bool isMainFrame = true}) {
  if (url == 'about:blank' || url == 'about:srcdoc') return StationNavDecision.allow;
  final u = Uri.tryParse(url);
  if (u == null) return StationNavDecision.block;
  final scheme = u.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return StationNavDecision.block;
  if (sameOrigin(u, station)) return StationNavDecision.allow;
  return isMainFrame ? StationNavDecision.openExternally : StationNavDecision.block;
}

/// هل الصفحة الحالية على أصل المحطة؟ (شرط منح إذن الميكروفون للـWebView).
bool isOnStationOrigin(String? currentUrl, Uri station) {
  if (currentUrl == null) return false;
  final u = Uri.tryParse(currentUrl);
  return u != null && sameOrigin(u, station);
}
