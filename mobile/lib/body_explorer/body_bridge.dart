import 'dart:convert';

/// رسائل العارض (README: Messages in / Messages out). كود Dart صافٍ يُختبَر بلا جهاز.
class BodyMessage {
  const BodyMessage(this.type, this.payload);
  final String type;
  final Map<Object?, Object?> payload;
}

const int _maxLength = 12000;

/// يقبل نص JSON (قناة الـWebView) أو كائنًا (postMessage على الويب). غير ذلك ⇒ null.
BodyMessage? parseBodyMessage(Object? raw) {
  var data = raw;
  if (raw is String) {
    if (raw.length > _maxLength) return null;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }
  if (data is! Map || data['source'] != 'body-explorer') return null;
  final type = data['type'];
  if (type is! String) return null;
  final payload = data['payload'];
  return BodyMessage(type, payload is Map ? payload : const {});
}

String encodeBodyCommand(String type, Map<String, Object?> payload) =>
    jsonEncode({'target': 'body-explorer', 'type': type, 'payload': payload});

/// نفس الأمر داخل الـWebView. النص يُهرَّب بـjsonEncode فلا يُحقن كود.
String bodyCommandScript(String command) =>
    "try{window.postMessage(${jsonEncode(command)},'*');}catch(e){}";
