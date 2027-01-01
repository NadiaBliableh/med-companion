import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/app_language.dart';
import 'account_scope.dart';
import 'app_lock.dart';
import 'device_identity.dart';
import 'tab_session.dart';

/// خطأ من الخادم برسالة جاهزة للعرض + رمز ثابت (X-Error-Code) لتمييز الحالات.
class AuthException implements Exception {
  AuthException(this.message, {this.code, this.retryAfterSeconds});

  final String message;
  final String? code; // مثل: code_invalid, code_expired, resend_too_soon
  final int? retryAfterSeconds; // من ترويسة Retry-After عند 429

  @override
  String toString() => message;
}

class AuthService {
  /// عنوان الخادم. يُضبط وقت البناء/التشغيل:
  ///   (بلا شيء)                                   ⇒ الخادم الحقيقي
  ///   --dart-define=API_BASE_URL=local            ⇒ خادم جهازك (127.0.0.1 أو 10.0.2.2 على محاكي أندرويد)
  ///   --dart-define=API_BASE_URL=http://host:8001 ⇒ أي عنوان آخر
  static const String _configuredBaseUrl =
      String.fromEnvironment('API_BASE_URL');
  static const String _productionBaseUrl =
      'https://medcompanion-najah.austriaeast.cloudapp.azure.com';
  static const String _webBaseUrl = 'http://127.0.0.1:8001';
  static const String _androidBaseUrl = 'http://10.0.2.2:8001';

  static String get baseUrl {
    if (_configuredBaseUrl.isEmpty) return _productionBaseUrl;
    if (_configuredBaseUrl == 'local') {
      return !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? _androidBaseUrl
          : _webBaseUrl;
    }
    return _configuredBaseUrl.endsWith('/')
        ? _configuredBaseUrl.substring(0, _configuredBaseUrl.length - 1)
        : _configuredBaseUrl;
  }

  static String? _accessToken;
  static String? get accessToken => _accessToken;

  /// على الويب يُحفَظ التوكن لهذا التبويب فقط (TabSession)، ويُمسَح عند الخروج.
  static set accessToken(String? value) {
    _accessToken = value;
    TabSession.keep(value);
  }

  /// ويب، بعد إعادة تحميل الصفحة: جلسة هذا التبويب ما زالت صالحة؟ true ⇒ التوكن جاهز.
  /// جلسة رفضها الخادم (انتهت أو أُلغيت) تُمسَح. بلا اتصال: تبقى، والشاشات تعرض خطأها.
  static Future<bool> restoreTabSession() async {
    final saved = TabSession.read();
    if (saved == null) return false;
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/students/me'),
        headers: {'Authorization': 'Bearer $saved', 'Accept-Language': appLanguage.value},
      ).timeout(const Duration(seconds: 4));
      if (res.statusCode == 401 || res.statusCode == 403) {
        TabSession.keep(null);
        return false;
      }
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body is Map) await AccountScope.instance.remember(saved, body['id']);
      }
    } catch (_) {}
    accessToken = saved;
    return true;
  }

  /// التقدّم المحفوظ على الجهاز لكل حساب: رقم الحساب يأتي في ردّ الدخول.
  static Future<void> _rememberAccount(Map<String, dynamic> data) async {
    final user = data['user'];
    await AccountScope.instance.remember(accessToken, user is Map ? user['id'] : null);
  }

  static String _errorMessage(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      final detail = body['detail'];

      if (detail is String) return detail;

      if (detail is List && detail.isNotEmpty) {
        return detail
            .map((item) => item['msg']?.toString() ?? 'Invalid input')
            .join('\n');
      }

      return 'Request failed (${response.statusCode})';
    } catch (_) {
      return 'Request failed (${response.statusCode})';
    }
  }

  static AuthException _failure(http.Response response) {
    return AuthException(
      _errorMessage(response),
      code: response.headers['x-error-code'],
      retryAfterSeconds: int.tryParse(response.headers['retry-after'] ?? ''),
    );
  }

  /// ترويسات كل طلب: لغة التطبيق الحالية في Accept-Language، والخادم يردّ
  /// (رسائل الخطأ والإيميلات) بها.
  static Map<String, String> _jsonHeaders() => {
        'Content-Type': 'application/json',
        'Accept-Language': appLanguage.value,
      };

  /// [device]: يضيف X-Device-Id و X-Device-Name (الطلبات التي تنشئ جلسة أو تمهّد
  /// لها: الدخول والتسجيل)، ليعرف الخادم الجهاز في «الأجهزة المتصلة».
  static Future<http.Response> _post(String path, Map<String, dynamic> body,
      {bool device = false}) async {
    final headers = {
      ..._jsonHeaders(),
      if (device) ...await DeviceIdentity.headers(),
    };
    return http
        .post(
          Uri.parse('$baseUrl$path'),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
  }

  /// المرحلة 1: يحفظ البيانات مؤقتًا ويرسل رمز التأكيد للإيميل (لا حساب بعد).
  /// يعيد: email, code_ttl_seconds, resend_after_seconds.
  static Future<Map<String, dynamic>> signup({
    required String fullName,
    required String email,
    required String phone,
    required String password,
    required String studyYear,
    required String language,
    String? university,
    bool researchConsent = false,
  }) async {
    final response = await _post('/auth/signup', {
      'full_name': fullName.trim(),
      'email': email.trim(),
      'phone': phone.trim(),
      'password': password,
      'study_year': studyYear,
      'university':
          (university == null || university.trim().isEmpty) ? null : university.trim(),
      'preferred_language': language,
      'accept_terms': true,
      'research_consent': researchConsent,
    }, device: true);

    if (response.statusCode == 202) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }

    throw _failure(response);
  }

  /// المرحلة 2: الرمز صحيح ⇒ يُنشأ الحساب ويُحفَظ توكن الدخول.
  static Future<Map<String, dynamic>> verifySignup({
    required String email,
    required String code,
  }) async {
    final response = await _post('/auth/signup/verify', {
      'email': email,
      'code': code,
    }, device: true);

    if (response.statusCode == 201) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      accessToken = data['access_token'] as String?;
      await _rememberAccount(data);
      await AppLock.onSignedIn(accessToken);
      return data;
    }

    throw _failure(response);
  }

  /// رمز جديد. يعيد عدد الثواني قبل السماح بطلب آخر.
  static Future<int> resendSignupCode({
    required String email,
  }) async {
    final response = await _post('/auth/signup/resend', {
      'email': email,
    });

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return (data['resend_after_seconds'] as num?)?.toInt() ?? 60;
    }

    throw _failure(response);
  }

  /// نسيت كلمة السر، الخطوة 1: يطلب رمزًا للإيميل. الردّ واحد سواء كان للإيميل
  /// حساب أم لا. يعيد: code_ttl_seconds, resend_after_seconds.
  static Future<Map<String, dynamic>> requestPasswordReset({
    required String email,
  }) async {
    final response = await _post('/auth/password/forgot', {
      'email': email.trim(),
    });

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }

    throw _failure(response);
  }

  /// نسيت كلمة السر، الخطوة 2: الرمز + كلمة السر الجديدة. لا دخول تلقائي:
  /// كل الجلسات تُلغى، والمستخدم يسجّل الدخول بكلمة السر الجديدة.
  static Future<void> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    final response = await _post('/auth/password/reset', {
      'email': email.trim(),
      'code': code,
      'new_password': newPassword,
    });

    if (response.statusCode == 200) {
      accessToken = null;
      await AppLock.onSignedOut();
      return;
    }

    throw _failure(response);
  }

  /// الدخول بالإيميل أو برقم الجوال (خانة واحدة). جلسة التطبيق 30 يومًا.
  static Future<Map<String, dynamic>> login({
    required String identifier,
    required String password,
  }) async {
    final response = await _post('/auth/login', {
      'identifier': identifier.trim(),
      'password': password,
      'client': 'app',
    }, device: true);

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      accessToken = data['access_token'] as String?;
      await _rememberAccount(data);
      // القفل بالبصمة مفعّل على هذا الجهاز ⇒ التوكن الجديد يُحفَظ خلف القفل.
      await AppLock.onSignedIn(accessToken);
      return data;
    }

    throw _failure(response);
  }
}
