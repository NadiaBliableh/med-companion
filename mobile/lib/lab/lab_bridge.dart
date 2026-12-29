import 'dart:convert';

/// رسائل صفحة المختبر (web/break_it_lab/README.md). كود Dart صافٍ يُختبَر بلا جهاز.
class LabMessage {
  const LabMessage(this.type, this.payload);
  final String type;
  final Map<Object?, Object?> payload;

  String? get id => payload['id'] is String ? payload['id'] as String : null;

  /// رقم صحيح من الرسالة (على الويب قد يصل كـdouble)، أو null.
  int? number(String key) {
    final v = payload[key];
    return v is num && v.isFinite ? v.toInt() : null;
  }
}

const int _maxLength = 12000;

/// يقبل نص JSON (قناة الـWebView) أو كائنًا (postMessage على الويب). غير ذلك ⇒ null.
LabMessage? parseLabMessage(Object? raw) {
  var data = raw;
  if (raw is String) {
    if (raw.length > _maxLength) return null;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }
  if (data is! Map || data['source'] != 'break-it-lab') return null;
  final type = data['type'];
  if (type is! String) return null;
  final payload = data['payload'];
  return LabMessage(type, payload is Map ? payload : const {});
}
