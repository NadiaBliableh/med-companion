import 'dart:convert';

import 'city_models.dart';

/// رسائل صفحة «مدينتي» (mobile/web/city_journey/README.md). كود Dart صافٍ يُختبَر بلا جهاز.
class CityMessage {
  const CityMessage(this.type, this.payload);
  final String type;
  final Map<Object?, Object?> payload;
}

const String citySnapshotType = 'journey.snapshot';

/// حدّ الرسائل العادي، كباقي القنوات.
const int cityMaxLength = 12000;

/// صورة 640×360 (عادةً 40–90 KB): حدّ أكبر لهذه القناة ولهذا النوع فقط.
const int citySnapshotMaxLength = 400000;

const String _imagePrefix = 'data:image/jpeg;base64,';

/// يقبل نص JSON (قناة الـWebView) أو كائنًا (postMessage على الويب). غير ذلك ⇒ null.
CityMessage? parseCityMessage(Object? raw) {
  var data = raw;
  if (raw is String) {
    if (raw.length > citySnapshotMaxLength) return null;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }
  if (data is! Map || data['source'] != 'city-journey') return null;
  final type = data['type'];
  if (type is! String) return null;
  if (raw is String && raw.length > cityMaxLength && type != citySnapshotType) return null;
  final payload = data['payload'];
  return CityMessage(type, payload is Map ? payload : const {});
}

/// layout.changed ⇒ المدينة وتخطيطها كاملًا، أو null إن كانت الرسالة ناقصة.
(String, CityLayout)? cityLayoutFrom(CityMessage message) {
  final city = message.payload['city'];
  final items = message.payload['items'];
  if (city is! String || city.isEmpty || items is! List) return null;
  return (city, parseCityLayout(items));
}

/// journey.snapshot ⇒ المدينة وصورة JPEG بترميز base64 (بلا البادئة)، أو null.
(String, String)? citySnapshotFrom(CityMessage message) {
  final city = message.payload['city'];
  final image = message.payload['image'];
  if (city is! String || city.isEmpty || image is! String) return null;
  if (image.length > citySnapshotMaxLength || !image.startsWith(_imagePrefix)) return null;
  return (city, image.substring(_imagePrefix.length));
}

Map<String, Object?> cityCommand(String type, Map<String, Object?> payload) =>
    {'target': 'city-journey', 'type': type, 'payload': payload};

/// الأمر داخل الـWebView. الصفحة تقبل كائنًا لا نصًا؛ والنص يُهرَّب بـjsonEncode فلا يُحقن كود.
String cityCommandScript(String type, Map<String, Object?> payload) =>
    "try{window.postMessage(JSON.parse(${jsonEncode(jsonEncode(cityCommand(type, payload)))}),'*');}catch(e){}";
