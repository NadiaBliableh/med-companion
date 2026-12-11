import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// أين يُحفَظ معرّف الجهاز. يُستبدَل في الاختبارات.
abstract class DeviceIdStore {
  Future<String?> read();
  Future<void> write(String value);
}

class _SecureDeviceIdStore implements DeviceIdStore {
  static const _key = 'mc_device_id';
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
}

/// معرّف هذا الجهاز: UUID عشوائي يُولَّد أول مرة ويُحفَظ في التخزين الآمن، ويُرسَل
/// مع الدخول والتسجيل في X-Device-Id (ومعه X-Device-Name). ليس سرًّا ولا يكفي
/// للدخول؛ الخادم يستعمله ليعرف هل دخل الحساب من هذا الجهاز من قبل.
class DeviceIdentity {
  DeviceIdentity._();

  static DeviceIdStore store = _SecureDeviceIdStore();
  static String? _cached;

  /// التخزين الآمن قد لا يردّ (منصّة بلا دعم): لا نعلّق الدخول بسببه.
  static const _storeTimeout = Duration(seconds: 2);

  static final _valid = RegExp(r'^[A-Za-z0-9-]{8,64}$');

  /// UUID نسخة 4 من مولّد عشوائي آمن.
  static String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex =
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static Future<String> id() async {
    final cached = _cached;
    if (cached != null) return cached;
    String? saved;
    try {
      saved = await store.read().timeout(_storeTimeout);
    } catch (_) {}
    if (saved != null && _valid.hasMatch(saved)) return _cached = saved;
    final fresh = _newId();
    try {
      await store.write(fresh).timeout(_storeTimeout);
    } catch (_) {
      // تعذّر التخزين: المعرّف يبقى لهذه التشغيلة فقط.
    }
    return _cached = fresh;
  }

  /// اسم للعرض في «الأجهزة المتصلة». على الويب null: الخادم يشتقّه من المتصفح
  /// ("Chrome on Windows").
  static String? get name {
    if (kIsWeb) return null;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'Android app';
      case TargetPlatform.iOS:
        return 'iPhone app';
      case TargetPlatform.windows:
        return 'Windows app';
      case TargetPlatform.macOS:
        return 'Mac app';
      case TargetPlatform.linux:
        return 'Linux app';
      case TargetPlatform.fuchsia:
        return 'App';
    }
  }

  static Future<Map<String, String>> headers() async {
    final deviceName = name;
    return {
      'X-Device-Id': await id(),
      'X-Device-Name': ?deviceName,
    };
  }

  /// للاختبارات: ينسى المعرّف المحفوظ في الذاكرة.
  @visibleForTesting
  static void reset() => _cached = null;
}
