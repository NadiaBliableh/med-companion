// ما يُحفَظ من «مدينتي» على الجهاز، بمفتاح لكل حساب: آخر حالة من الخادم، التخطيطات التي لم
// تصله بعد، والصورة. حساب آخر على نفس الجهاز لا يقرأ منها شيئًا.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'city_models.dart';

class CityData {
  CityData({this.state, Map<String, CityLayout>? pending, this.prevHours, this.tipsSeen = false})
      : pending = pending ?? {};

  CityState? state;
  final Map<String, CityLayout> pending; // آخر تخطيط لكل مدينة لم يصل الخادم
  double? prevHours; // المجموع قبل آخر جلسة، حتى تراه الصفحة مرة واحدة
  bool tipsSeen;

  Map<String, dynamic> toJson() => {
        'v': 1,
        if (state != null) 'state': state!.toJson(),
        'pending': pending,
        if (prevHours != null) 'prev': prevHours,
        if (tipsSeen) 'tips': true,
      };

  factory CityData.fromJson(Map<String, dynamic> j) => CityData(
        state: CityState.fromJson(j['state']),
        pending: parseCityLayouts(j['pending']),
        prevHours: j['prev'] is num ? (j['prev'] as num).toDouble() : null,
        tipsSeen: j['tips'] == true,
      );
}

/// صورة المدينة لبطاقة الملف الشخصي: JPEG بترميز base64.
class CityPicture {
  const CityPicture(this.city, this.base64);
  final String city;
  final String base64;
}

/// تخزين نص بمفتاح. الأخطاء تُبتلع: غياب التخزين لا يوقف المدينة.
abstract class CityStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);

  static const _session = 'mc_city_session_v1';
  static String _data(int account) => 'mc_city_v1_$account';
  static String _picture(int account) => 'mc_city_picture_v1_$account';

  Future<Map<String, dynamic>?> _json(String key) async {
    try {
      final j = jsonDecode(await read(key) ?? 'null');
      return j is Map<String, dynamic> ? j : null;
    } on FormatException {
      return null;
    }
  }

  /// الحساب صاحب آخر جلسة دخول، إن كانت هي نفسها ([tag]): يلزم بلا اتصال فقط.
  Future<int?> accountOf(String tag) async {
    final j = await _json(_session);
    return j != null && j['tag'] == tag && j['account'] is int ? j['account'] as int : null;
  }

  Future<void> rememberAccount(String tag, int account) =>
      write(_session, jsonEncode({'tag': tag, 'account': account}));

  Future<CityData> load(int account) async {
    final j = await _json(_data(account));
    return j == null ? CityData() : CityData.fromJson(j);
  }

  Future<void> save(int account, CityData data) => write(_data(account), jsonEncode(data.toJson()));

  Future<CityPicture?> loadPicture(int account) async {
    final j = await _json(_picture(account));
    return j != null && j['city'] is String && j['jpeg'] is String
        ? CityPicture(j['city'] as String, j['jpeg'] as String)
        : null;
  }

  Future<void> savePicture(int account, CityPicture p) =>
      write(_picture(account), jsonEncode({'city': p.city, 'jpeg': p.base64}));
}

class MemoryCityStore extends CityStore {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class SecureCityStore extends CityStore {
  SecureCityStore({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();
  static const _timeout = Duration(seconds: 3); // منصّة بلا دعم: لا نعلّق شيئًا
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key).timeout(_timeout);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value).timeout(_timeout);
    } catch (_) {}
  }
}
