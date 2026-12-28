import 'dart:convert';

/// رسائل صفحات القلب داخل WebView التطبيق (كود Dart صافٍ يُختبَر بلا جهاز).
/// نفس الأظرف ونفس شروط التحقّق التي يستعملها مسار iframe على الويب
/// (heart_explorer_view_web.dart و chamber_cutaway_web.dart)، والفرق الوحيد هو
/// الناقل: قناة JavaScript للصفحة→التطبيق، و runJavaScript للتطبيق→الصفحة.

/// ضغطة على النموذج في درس: معرّف القاموس (أو null) واسم الجزء كما في ملف الـGLB.
typedef HeartPartTapped = void Function(String? structureId, String partName);

/// اسم الجزء من رسالة anatomy.selected (صفحة أقدم أو رسالة ناقصة ⇒ المعرّف نفسه).
String? heartPartName(Map<String, dynamic> payload) {
  final name = payload['nodeName'];
  if (name is String && name.trim().isNotEmpty) return name.trim();
  final id = payload['structureId'];
  return id is String && id.isNotEmpty ? id.replaceAll('_', ' ') : null;
}

const String heartBridgeChannel = 'med-companion-heart';
const int heartBridgeVersion = 1;
const String cutawayBridgeChannel = 'med-companion-chamber-cutaway';

/// أقصى طول رسالة نقبله أو نرسله (نفس حدّ الصفحة: 12000 للعارض، 1024 للمقطع).
const int heartBridgeMaxLength = 12000;
const int cutawayBridgeMaxLength = 1024;

const Set<String> cutawayChambers = {
  'right_atrium',
  'right_ventricle',
  'left_atrium',
  'left_ventricle',
};

/// ظرف العارض بعد التحقّق.
class HeartEnvelope {
  const HeartEnvelope(this.type, this.payload);
  final String type;
  final Map<String, dynamic> payload;
}

/// يتحقّق من رسالة العارض: channel، version == 1، attempt المحاولة الحالية،
/// type نص، payload كائن (لا قائمة). أي شيء آخر ⇒ null (تُتجاهل).
HeartEnvelope? parseHeartEnvelope(String raw, {required int attempt}) {
  if (raw.length > heartBridgeMaxLength) return null;
  final Object? data;
  try {
    data = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (data is! Map<String, dynamic> ||
      data['channel'] != heartBridgeChannel ||
      data['version'] != heartBridgeVersion ||
      data['attempt'] != '$attempt' ||
      data['type'] is! String ||
      data['payload'] is! Map<String, dynamic>) {
    return null;
  }
  return HeartEnvelope(
    data['type'] as String,
    data['payload'] as Map<String, dynamic>,
  );
}

/// ظرف أمر للعارض (نفس شكل postMessage على الويب).
String encodeHeartCommand(
  String type,
  Map<String, Object?> payload, {
  required int attempt,
}) => jsonEncode({
  'channel': heartBridgeChannel,
  'version': heartBridgeVersion,
  'attempt': '$attempt',
  'type': type,
  'payload': payload,
});

/// سكربت runJavaScript يسلّم الظرف لـwindow.mcHeartFromApp (تتحقّق منه الصفحة
/// مرة أخرى). الظرف يُمرَّر كنص JSON مُهرَّب (jsonEncode) فلا يُحقن كود. صفحة بلا
/// الدالة (لم تكتمل بعد) لا ترمي خطأ.
String heartCommandScript(String envelope) =>
    'try{if(window.mcHeartFromApp)window.mcHeartFromApp(${jsonEncode(envelope)});}catch(e){}';

/// رسائل مقطع الحجرات بعد التحقّق.
sealed class CutawayMessage {
  const CutawayMessage();
}

class CutawayReady extends CutawayMessage {
  const CutawayReady();
}

class CutawayError extends CutawayMessage {
  const CutawayError();
}

class CutawaySelect extends CutawayMessage {
  const CutawaySelect(this.chamber);

  /// null = ضغط خارج الحجرات.
  final String? chamber;
}

/// نفس تحقّق chamber_cutaway_web.dart: طول ≤ 1024، channel، type معروف،
/// والحجرة null أو واحدة من الأربع.
CutawayMessage? parseCutawayMessage(String raw) {
  if (raw.length > cutawayBridgeMaxLength) return null;
  final Object? message;
  try {
    message = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (message is! Map<String, dynamic> ||
      message['channel'] != cutawayBridgeChannel) {
    return null;
  }
  switch (message['type']) {
    case 'ready':
      return const CutawayReady();
    case 'error':
      return const CutawayError();
    case 'select':
      final id = message['chamber'];
      if (id == null) return const CutawaySelect(null);
      if (id is String && cutawayChambers.contains(id)) {
        return CutawaySelect(id);
      }
      return null;
  }
  return null;
}

/// أمر تمييز حجرة (نفس ظرف الويب).
String encodeCutawayHighlight(String? chamber, String tone) => jsonEncode({
  'channel': cutawayBridgeChannel,
  'type': 'highlight',
  'chamber': chamber,
  'tone': tone,
});

String cutawayCommandScript(String message) =>
    'try{if(window.mcCutawayFromApp)window.mcCutawayFromApp(${jsonEncode(message)});}catch(e){}';

/// قبل الإغلاق: يوقف حلقة رسم WebGL في الصفحة وفي الإطار الداخلي (المقطع يضمّ
/// العارض في iframe من نفس الأصل)، ثم يُحمَّل about:blank. محمي بالكامل.
const String heartStopScript =
    "try{var d=[document];document.querySelectorAll('iframe').forEach(function(f){"
    "try{if(f.contentDocument)d.push(f.contentDocument);}catch(e){}});"
    "d.forEach(function(x){var s=x.querySelector('a-scene');"
    "if(s&&s.renderer&&s.renderer.setAnimationLoop)s.renderer.setAnimationLoop(null);});}catch(e){}";
