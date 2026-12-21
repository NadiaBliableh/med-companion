import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

import '../l10n/app_language.dart';

/// أين تُحفَظ حالة القفل والتوكن المقفول عليه. يُستبدَل في الاختبارات.
abstract class AppLockStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _SecureAppLockStore implements AppLockStore {
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// نتيجة طلب البصمة / Face ID.
enum AppLockResult {
  /// نجح التحقق.
  success,

  /// فشل أو أُلغي: يبقى القفل وتُعرَض إعادة المحاولة.
  failed,

  /// محاولات كثيرة: النظام أوقف البصمة مؤقتًا.
  lockedOut,

  /// لا بصمة مسجَّلة أو لا عتاد: القفل لم يعد ممكنًا على هذا الجهاز.
  unavailable,
}

/// قفل التطبيق بالبصمة / Face ID. قفل محلي فقط: الخادم لا يعرف به، ولا تخرج
/// أي بيانات حيوية من الجهاز (النظام يردّ بنجاح أو فشل، لا أكثر).
///
/// المحفوظ في التخزين الآمن: علم «القفل مفعّل» وتوكن الجلسة. التوكن يُحفَظ فقط
/// والقفل مفعّل، ويُقرأ إلى الذاكرة بعد نجاح البصمة.
class AppLock {
  AppLock._();

  static AppLockStore store = _SecureAppLockStore();
  static LocalAuthentication auth = LocalAuthentication();

  /// الساعة. تُستبدَل في الاختبارات.
  static DateTime Function() now = DateTime.now;

  /// مدة البقاء في الخلفية التي يُطلَب بعدها الفتح من جديد.
  static const relockAfter = Duration(minutes: 2);

  static const _flagKey = 'mc_app_lock_enabled';
  static const _tokenKey = 'mc_app_lock_token';

  /// التخزين الآمن أو البصمة قد لا يردّان (منصّة بلا دعم): لا نعلّق التطبيق.
  static const _timeout = Duration(seconds: 2);

  static bool? _enabled;

  /// آخر قيمة معروفة لعلم القفل، بلا انتظار (للقرار الفوري عند العودة للتطبيق).
  static bool get enabledNow => _enabled ?? false;

  static Future<bool> isEnabled() async {
    final cached = _enabled;
    if (cached != null) return cached;
    try {
      return _enabled = await store.read(_flagKey).timeout(_timeout) == '1';
    } catch (_) {
      return false;
    }
  }

  /// هل في الجهاز عتاد بصمة / وجه يدعمه النظام؟ (يحدّد ظهور الخيار في الإعدادات.)
  static Future<bool> isSupported() async {
    if (kIsWeb) return false;
    try {
      return await auth.canCheckBiometrics.timeout(_timeout) &&
          await auth.isDeviceSupported().timeout(_timeout);
    } catch (_) {
      return false;
    }
  }

  /// هل ما زالت هناك بصمة أو وجه مسجَّل يمكن للتطبيق استعماله الآن؟
  static Future<bool> hasBiometrics() async {
    if (!await isSupported()) return false;
    try {
      return (await auth.getAvailableBiometrics().timeout(_timeout)).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// يعرض نافذة النظام للبصمة / Face ID (بلا رمز الجهاز: البديل هو كلمة المرور).
  static Future<AppLockResult> authenticate() async {
    try {
      final ok = await auth.authenticate(
        localizedReason: tr('تأكيد الهوية لفتح Med Companion',
            'Confirm your identity to open Med Companion'),
        authMessages: [
          AndroidAuthMessages(
            signInTitle: tr('فتح Med Companion', 'Unlock Med Companion'),
            cancelButton: tr('إلغاء', 'Cancel'),
          ),
        ],
        biometricOnly: true,
      );
      return ok ? AppLockResult.success : AppLockResult.failed;
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.noBiometricsEnrolled:
        case LocalAuthExceptionCode.noBiometricHardware:
        case LocalAuthExceptionCode.noCredentialsSet:
          return AppLockResult.unavailable;
        case LocalAuthExceptionCode.temporaryLockout:
        case LocalAuthExceptionCode.biometricLockout:
          return AppLockResult.lockedOut;
        default:
          return AppLockResult.failed;
      }
    } catch (_) {
      return AppLockResult.failed;
    }
  }

  /// يفعّل القفل ويحفظ توكن الجلسة الحالية. يُستدعى بعد نجاح البصمة فقط.
  /// يعيد false إن تعذّر الحفظ (القفل يبقى معطّلًا).
  static Future<bool> enable(String token) async {
    try {
      await store.write(_tokenKey, token).timeout(_timeout);
      await store.write(_flagKey, '1').timeout(_timeout);
      _enabled = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// يعطّل القفل. [keepToken]: عند اختفاء البصمة من الجهاز يُعطَّل القفل بصمت
  /// ويبقى التوكن المحفوظ كما هو؛ غير ذلك يُمسَح معه.
  static Future<void> disable({bool keepToken = false}) async {
    _enabled = false;
    try {
      await store.delete(_flagKey).timeout(_timeout);
      if (!keepToken) await store.delete(_tokenKey).timeout(_timeout);
    } catch (_) {}
  }

  /// التوكن المحفوظ، أو null. يُقرأ بعد نجاح البصمة.
  static Future<String?> storedToken() async {
    try {
      final token = await store.read(_tokenKey).timeout(_timeout);
      return (token == null || token.isEmpty) ? null : token;
    } catch (_) {
      return null;
    }
  }

  /// بعد دخول ناجح: والقفل مفعّل يُحفَظ التوكن الجديد، وإلا لا يبقى توكن محفوظ.
  static Future<void> onSignedIn(String? token) async {
    try {
      if (token != null && token.isNotEmpty && await isEnabled()) {
        await store.write(_tokenKey, token).timeout(_timeout);
      } else {
        await store.delete(_tokenKey).timeout(_timeout);
      }
    } catch (_) {}
  }

  /// خروج أو جلسة منتهية أو «الدخول بكلمة المرور»: يُمسَح التوكن المحفوظ.
  /// علم القفل يبقى، فيعود القفل للعمل بعد الدخول التالي.
  static Future<void> onSignedOut() async {
    try {
      await store.delete(_tokenKey).timeout(_timeout);
    } catch (_) {}
  }

  /// للاختبارات: ينسى القيمة المحفوظة في الذاكرة.
  @visibleForTesting
  static void reset() => _enabled = null;
}
