// لمن يُحفظ التقدّم على الجهاز؟ (I-760)
//
// تقدّم OSCE Prep ومدرّبَي ECG وABG وخطة الدراسة (ومعها موعد الامتحان) كان يُحفظ بمفتاح واحد
// للجهاز، فيرى الحساب الثاني على نفس الجهاز نتائج الأول. هنا يصير لكل حساب مفتاحه:
// `<المفتاح>_a<رقم الحساب>`.
//
// ما حُفظ قبل هذا التحديث بلا حساب يذهب مرة واحدة لأول حساب يُعرَف بعد التحديث، ولا يذهب
// لحساب ثانٍ أبدًا. الخروج لا يحذف شيئًا: كل حساب يجد ما تركه حين يعود.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';

class AccountScope {
  AccountScope({
    FlutterSecureStorage? storage,
    String? Function()? readToken,
    Future<int?> Function(String token)? ask,
    DateTime Function()? clock,
  })  : _storage = storage ?? const FlutterSecureStorage(),
        _readToken = readToken ?? _currentToken,
        _ask = ask ?? _askServer,
        _clock = clock ?? DateTime.now;

  /// الواحد الذي تستعمله أماكن التخزين. يُبدَّل في الاختبارات.
  static AccountScope instance = AccountScope();

  /// آخر جلسة دخول عُرف حسابها: {tag, account}. بلا التوكن نفسه.
  static const loginKey = 'mc_account_login_v1';

  /// رقم الحساب الذي أخذ ما حُفظ قبل التحديث. يُكتب مرة واحدة.
  static const legacyOwnerKey = 'mc_legacy_owner_v1';

  static const _timeout = Duration(seconds: 2); // منصّة بلا دعم: لا نعلّق الشاشة
  static const _askTimeout = Duration(seconds: 4);
  static const _retryAfter = Duration(seconds: 30); // بلا اتصال: لا نسأل عند كل قراءة

  final FlutterSecureStorage _storage;
  final String? Function() _readToken;
  final Future<int?> Function(String token) _ask;
  final DateTime Function() _clock;

  final Map<String, int> _known = {}; // بصمة جلسة الدخول ← رقم الحساب
  final Set<String> _settled = {}; // مفاتيح نُقل قديمها في هذا التشغيل
  bool _storedRead = false;
  DateTime? _askedAt;
  String? _askedTag;
  Future<void> _queue = Future.value();

  static String? _currentToken() => AuthService.accessToken;

  static Future<int?> _askServer(String token) async {
    final res = await http.get(
      Uri.parse('${AuthService.baseUrl}/students/me'),
      headers: {'Authorization': 'Bearer $token'},
    ).timeout(_askTimeout);
    if (res.statusCode != 200) return null;
    final body = jsonDecode(res.body);
    return body is Map && body['id'] is int ? body['id'] as int : null;
  }

  /// بصمة قصيرة للتوكن (FNV-1a): تميّز جلسة عن أخرى ولا يُستخرج منها التوكن.
  static String tagOf(String token) {
    var h = 0x811c9dc5;
    for (final c in token.codeUnits) {
      h ^= c;
      h = (h + ((h & 0xff) << 24) + (h << 8) + (h << 7) + (h << 4) + (h << 1)) & 0xffffffff;
    }
    return h.toRadixString(16);
  }

  Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: key).timeout(_timeout);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value).timeout(_timeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _delete(String key) async {
    try {
      await _storage.delete(key: key).timeout(_timeout);
    } catch (_) {}
  }

  /// عند الدخول: ردّ الخادم فيه رقم الحساب، فلا حاجة لسؤاله مرة أخرى.
  Future<void> remember(String? token, Object? accountId) async {
    if (token == null || token.isEmpty || accountId is! int) return;
    final tag = tagOf(token);
    _known[tag] = accountId;
    await _write(loginKey, jsonEncode({'tag': tag, 'account': accountId}));
  }

  /// رقم حساب جلسة الدخول الحالية، أو null إن لم يُعرف (لا دخول، أو بلا اتصال أول مرة).
  Future<int?> _account(String token) async {
    final tag = tagOf(token);
    final known = _known[tag];
    if (known != null) return known;
    if (!_storedRead) {
      _storedRead = true;
      try {
        final raw = await _read(loginKey);
        final j = raw == null ? null : jsonDecode(raw);
        if (j is Map && j['tag'] is String && j['account'] is int) {
          _known[j['tag'] as String] = j['account'] as int;
        }
      } catch (_) {}
      final stored = _known[tag];
      if (stored != null) return stored;
    }
    final last = _askedAt;
    if (_askedTag == tag && last != null && _clock().difference(last) < _retryAfter) return null;
    _askedTag = tag;
    _askedAt = _clock();
    try {
      final id = await _ask(token);
      if (id == null) return null;
      await remember(token, id);
      return id;
    } catch (_) {
      return null;
    }
  }

  Future<int?> _legacyOwner() async {
    final raw = await _read(legacyOwnerKey);
    return raw == null ? null : int.tryParse(raw);
  }

  /// مفتاح التخزين لـ[base] عند الحساب الحالي. ينقل القديم إن كان هذا الحساب صاحبه.
  Future<String> keyFor(String base) {
    final out = _queue.then((_) => _keyFor(base));
    _queue = out.then((_) {}, onError: (_) {});
    return out;
  }

  Future<String> _keyFor(String base) async {
    final token = _readToken();
    // لا دخول: لا حساب (شاشات قبل الدخول، الاختبارات). يبقى المفتاح كما كان.
    if (token == null || token.isEmpty) return base;
    final id = await _account(token);
    if (id == null) {
      // الحساب لم يُعرف بعد (بلا اتصال): ما دام القديم بلا صاحب فهذه الجلسة تكمل عليه، وإلا
      // يُحفظ باسم جلسة الدخول ويُضمّ إلى الحساب حين يُعرف.
      return await _legacyOwner() == null ? base : '${base}_t${tagOf(token)}';
    }
    final key = '${base}_a$id';
    if (_settled.contains(key)) return key;
    var owner = await _legacyOwner();
    if (owner == null && await _write(legacyOwnerKey, '$id')) owner = id;
    final mine = await _read(key);
    if (mine == null) {
      final waiting = '${base}_t${tagOf(token)}';
      final kept = await _read(waiting);
      final old = kept ?? (owner == id ? await _read(base) : null);
      if (old != null && await _write(key, old)) {
        await _delete(kept != null ? waiting : base);
      }
    }
    _settled.add(key);
    return key;
  }
}
