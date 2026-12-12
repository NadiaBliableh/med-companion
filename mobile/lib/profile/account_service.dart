import 'dart:convert';

import 'package:http/http.dart' as http;

import '../l10n/app_language.dart';
import 'profile_api.dart';

/// بيانات الدخول للحساب كما يعيدها الخادم (GET /auth/account).
class AccountInfo {
  const AccountInfo({
    required this.email,
    required this.emailVerified,
    required this.phone,
    required this.phoneVerified,
  });

  final String email;
  final bool emailVerified;
  final String? phone;
  final bool phoneVerified;

  factory AccountInfo.fromJson(Map<String, dynamic> json) => AccountInfo(
        email: (json['email'] ?? '') as String,
        emailVerified: json['email_verified'] == true,
        phone: json['phone'] as String?,
        phoneVerified: json['phone_verified'] == true,
      );
}

/// جلسة دخول فعّالة كما تظهر في «الأجهزة المتصلة» (GET /auth/sessions).
class DeviceSession {
  const DeviceSession({
    required this.id,
    required this.label,
    required this.client,
    required this.lastSeenAt,
    required this.current,
  });

  final int id;
  final String label; // "Android app"، "Chrome on Windows"
  final String client; // app أو station
  final DateTime lastSeenAt;
  final bool current;

  bool get isStation => client == 'station';

  factory DeviceSession.fromJson(Map<String, dynamic> json) => DeviceSession(
        id: (json['id'] as num).toInt(),
        label: (json['device_label'] ?? '') as String,
        client: (json['client'] ?? 'app') as String,
        lastSeenAt: DateTime.tryParse('${json['last_seen_at']}') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        current: json['current'] == true,
      );
}

/// طلب ربط جهاز معلَّق كما يعيده الخادم قبل الموافقة (POST /auth/device/lookup).
class DevicePairingRequest {
  const DevicePairingRequest({
    required this.userCode,
    required this.deviceLabel,
    required this.requestedAt,
  });

  final String userCode; // BCDF-GHJK
  final String deviceLabel; // "Quest Browser"، "Chrome on Windows"
  final DateTime requestedAt;

  factory DevicePairingRequest.fromJson(Map<String, dynamic> json) =>
      DevicePairingRequest(
        userCode: (json['user_code'] ?? '') as String,
        deviceLabel: (json['device_label'] ?? '') as String,
        requestedAt: DateTime.tryParse('${json['requested_at']}') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );
}

/// رفض من الخادم برسالته + رمز ثابت (X-Error-Code) + Retry-After عند 429.
class AccountException extends ApiException {
  AccountException(super.message, {this.code, this.retryAfterSeconds});

  final String? code; // current_password_wrong, code_invalid, code_expired, ...
  final int? retryAfterSeconds;
}

/// تعديل الحساب: كلمة السر، الإيميل (برمز)، رقم الجوال.
class AccountService {
  AccountService(this.api);
  final ProfileApi api;

  Map<String, dynamic> _json(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    }
    var message = tr('حدث خطأ غير متوقع (${res.statusCode}).',
        'Unexpected error (${res.statusCode}).');
    try {
      final detail = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['detail'];
      if (detail is String) {
        message = detail;
      } else if (detail is List && detail.isNotEmpty) {
        message = tr('البيانات المدخلة غير مقبولة.',
            'The submitted data was not accepted.');
      }
    } catch (_) {}
    throw AccountException(
      message,
      code: res.headers['x-error-code'],
      retryAfterSeconds: int.tryParse(res.headers['retry-after'] ?? ''),
    );
  }

  /// الأجهزة المتصلة: الحالي أولًا.
  Future<List<DeviceSession>> listSessions() async {
    final data = _json(await api.send('GET', '/auth/sessions'));
    return [
      for (final item in (data['sessions'] as List? ?? const []))
        DeviceSession.fromJson(item as Map<String, dynamic>),
    ];
  }

  /// يسجّل الخروج من جهاز واحد.
  Future<void> revokeSession(int id) async {
    final res = await api.send('DELETE', '/auth/sessions/$id');
    if (res.statusCode != 204) _json(res);
  }

  /// يسجّل الخروج من كل الأجهزة غير هذا الجهاز.
  Future<void> revokeOtherSessions() async {
    _json(await api.send('POST', '/auth/sessions/revoke-others'));
  }

  /// ربط نظارة أو محطة، الخطوة 1: يجد الطلب بالكود الظاهر على الجهاز.
  Future<DevicePairingRequest> lookupDeviceRequest(String userCode) async {
    return DevicePairingRequest.fromJson(_json(await api.send(
        'POST', '/auth/device/lookup',
        body: {'user_code': userCode.trim()})));
  }

  /// الخطوة 2: الموافقة تُدخل الجهاز إلى الحساب (جلسة محطة).
  Future<void> approveDevice(String userCode) async {
    _json(await api.send('POST', '/auth/device/approve',
        body: {'user_code': userCode.trim()}));
  }

  Future<void> denyDevice(String userCode) async {
    _json(await api.send('POST', '/auth/device/deny',
        body: {'user_code': userCode.trim()}));
  }

  Future<AccountInfo> getAccount() async =>
      AccountInfo.fromJson(_json(await api.send('GET', '/auth/account')));

  /// يغيّر كلمة السر. الجلسات الأخرى تُلغى، وهذه تبقى.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    _json(await api.send('POST', '/auth/account/password', body: {
      'current_password': currentPassword,
      'new_password': newPassword,
    }));
  }

  /// يرسل رمزًا إلى الإيميل الجديد (بعد تأكيده تُلغى الجلسات الأخرى). يعيد: email, code_ttl_seconds, resend_after_seconds.
  Future<Map<String, dynamic>> startEmailChange({
    required String currentPassword,
    required String newEmail,
  }) async {
    return _json(await api.send('POST', '/auth/account/email', body: {
      'current_password': currentPassword,
      'new_email': newEmail.trim(),
    }));
  }

  /// رمز جديد لنفس الإيميل. يعيد عدد الثواني قبل السماح بطلب آخر.
  Future<int> resendEmailCode() async {
    final data = _json(await api.send('POST', '/auth/account/email/resend'));
    return (data['resend_after_seconds'] as num?)?.toInt() ?? 60;
  }

  Future<AccountInfo> verifyEmailChange(String code) async {
    return AccountInfo.fromJson(_json(await api
        .send('POST', '/auth/account/email/verify', body: {'code': code})));
  }

  /// الجوال معرّف دخول: تغييره يحتاج كلمة السر الحالية.
  Future<AccountInfo> changePhone({
    required String currentPassword,
    required String phone,
  }) async {
    return AccountInfo.fromJson(
        _json(await api.send('POST', '/auth/account/phone', body: {
      'current_password': currentPassword,
      'phone': phone.trim(),
    })));
  }
}
