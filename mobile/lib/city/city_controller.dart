// متحكّم «مدينتي»: الحالة من الخادم، حفظ التخطيط وإرساله، والصورة. مكافأة بصرية فقط: لا شيء
// في التطبيق (دروس، حالات، الجسم) يقرأ منه.
//
// الحساب يُعرَف من جلسة الدخول الحالية عند كل عملية، فتبديل الحساب على نفس الجهاز لا يخلط
// البيانات، وما لم يُرسل لحساب يبقى محفوظًا باسمه حتى يعود.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../profile/profile_api.dart';
import 'city_models.dart';
import 'city_store.dart';

class _Account {
  _Account(this.tag, this.id, this.data, this.picture) : bytes = _decode(picture);
  final String tag;
  final int id;
  final CityData data;
  CityPicture? picture;
  Uint8List? bytes;
  bool offline = false; // آخر محاولة إرسال لم تصل
  bool rejected = false; // آخر تخطيط رفضه الخادم
  Future<bool>? sending;

  static Uint8List? _decode(CityPicture? p) {
    if (p == null) return null;
    try {
      return base64Decode(p.base64);
    } on FormatException {
      return null;
    }
  }
}

class CityController extends ChangeNotifier {
  CityController({required this._api, CityStore? store}) : _store = store ?? defaultStore();

  static CityStore Function() defaultStore = SecureCityStore.new;
  static const path = '/students/me/journey';
  static const _timeout = Duration(seconds: 10);

  static CityController? _current;

  /// المتحكّم الواحد لهذه الجلسة من التطبيق (مثل FocusController.of).
  factory CityController.of(ProfileApi api) {
    final current = _current;
    if (current != null && identical(current._api, api)) return current;
    return _current = CityController(api: api);
  }

  final ProfileApi _api;
  final CityStore _store;

  _Account? _account;
  Future<_Account>? _opening;
  Future<void> _writes = Future.value();
  bool _loaded = false;

  /// ردّ الخادم على تخطيط بالرفض: تُعاد الصفحة إلى حالة الخادم. تضبطها شاشة المدينة.
  VoidCallback? onReset;

  CityState? get state => _account?.data.state;
  Uint8List? get picture => _account?.bytes;
  String? get pictureCity => _account?.picture?.city;
  bool get tipsSeen => _account?.data.tipsSeen ?? false;
  bool get rejected => _account?.rejected ?? false;

  /// انتهت أول محاولة تحميل (نجحت أو لا).
  bool get loaded => _loaded;

  /// تخطيط محفوظ على الجهاز ولم يصل الخادم.
  bool get waiting => (_account?.offline ?? false) && _account!.data.pending.isNotEmpty;

  // ── الحساب ────────────────────────────────────────────────────────────────

  /// بصمة قصيرة للتوكن (FNV-1a): تميّز جلسة عن أخرى ولا يُستخرج منها التوكن.
  static String _tag(String token) {
    var h = 0x811c9dc5;
    for (final c in token.codeUnits) {
      h ^= c;
      // h × 0x01000193 بحدود 32 بت، بلا تجاوز دقة أرقام الويب.
      h = (h + ((h & 0xff) << 24) + (h << 8) + (h << 7) + (h << 4) + (h << 1)) & 0xffffffff;
    }
    return h.toRadixString(16);
  }

  /// بصمات جلسات دخول سُئل الخادم عن حسابها منذ فتح التطبيق (دخول جديد، لا جلسة قديمة).
  final Set<String> _asked = {};

  /// بصمة جلسة الدخول الحالية. null = لا توكن.
  Future<String?> loginTag() async {
    final token = await _api.readToken();
    return token == null || token.isEmpty ? null : _tag(token);
  }

  /// حساب جلسة الدخول الحالية إن كان معروفًا على الجهاز، بلا اتصال. null = لم يُعرف بعد.
  /// [fresh]: عُرف من الخادم منذ فتح التطبيق (دخول جديد).
  Future<({int id, String tag, bool fresh})?> knownAccount() async {
    final tag = await loginTag();
    if (tag == null) return null;
    final current = _account;
    final id = current != null && current.tag == tag ? current.id : await _store.accountOf(tag);
    return id == null ? null : (id: id, tag: tag, fresh: _asked.contains(tag));
  }

  /// حساب جلسة الدخول الحالية؛ يسأل الخادم إن لم يكن معروفًا. يرمي إن تعذّر.
  Future<({int id, String tag, bool fresh})> account() async {
    final a = await _open();
    return (id: a.id, tag: a.tag, fresh: _asked.contains(a.tag));
  }

  Future<_Account> _open() async {
    final token = await _api.readToken();
    if (token == null || token.isEmpty) throw UnauthorizedException();
    final tag = _tag(token);
    final current = _account;
    if (current != null && current.tag == tag) return current;
    final opening = _opening ??= _openAs(tag).whenComplete(() => _opening = null);
    final account = await opening;
    return account.tag == tag ? account : _open();
  }

  Future<_Account> _openAs(String tag) async {
    var id = await _store.accountOf(tag);
    if (id == null) {
      final res = await _api.send('GET', '/students/me', timeout: _timeout);
      final found = _body(res)?['id'];
      if (res.statusCode != 200 || found is! int) throw ApiException('account');
      id = found;
      _asked.add(tag);
      await _store.rememberAccount(tag, id);
    }
    final account = _Account(tag, id, await _store.load(id), await _store.loadPicture(id));
    _account = account;
    notifyListeners();
    return account;
  }

  static Map<String, dynamic>? _body(http.Response res) {
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      return j is Map<String, dynamic> ? j : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _save(_Account a) => _writes = _writes.then((_) => _store.save(a.id, a.data));

  // ── الحالة ────────────────────────────────────────────────────────────────

  /// يرسل ما بقي ثم يقرأ الحالة. true = حالة جديدة من الخادم؛ false = بقي المحفوظ (إن وُجد).
  /// يرمي [UnauthorizedException] فقط.
  Future<bool> refresh() async {
    try {
      final a = await _open();
      await _flushOnce(a);
      return !a.offline && await _read(a);
    } on UnauthorizedException {
      rethrow;
    } catch (_) {
      return false;
    } finally {
      _loaded = true;
      notifyListeners();
    }
  }

  Future<bool> _read(_Account a) async {
    final res = await _api.send('GET', path, timeout: _timeout);
    final state = res.statusCode == 200 ? CityState.fromJson(_body(res)) : null;
    if (state == null) return false;
    a.data.state = state;
    await _save(a);
    return true;
  }

  /// حمولة state.set: حالة الخادم وفوقها ما لم يصله بعد.
  /// [first]: أول إرسال بعد فتح الصفحة، فتُختار المدينة المعروضة.
  /// [fresh]: الساعات من الخادم الآن؛ عندها فقط يُرسَل prevHours، ومرة واحدة.
  Map<String, Object?> statePayload({bool first = false, bool fresh = false}) {
    final a = _account!;
    final state = a.data.state!;
    final prev = fresh ? a.data.prevHours : null;
    if (prev != null) {
      a.data.prevHours = null;
      unawaited(_save(a));
    }
    final last = a.picture?.city;
    return {
      'hours': state.hours,
      'prevHours': ?prev,
      if (first) 'city': state.openIds.contains(last) ? last : state.currentId,
      'cities': {...state.cities, ...a.data.pending},
    };
  }

  /// ردّ حفظ جلسة تركيز: المجموع قبلها يُحفَظ حتى تُفتح المدينة. عدة جلسات بلا فتح ⇒ الأقدم.
  Future<void> sessionStored(Map<String, dynamic> reply) async {
    final total = reply['total_study_seconds'];
    final active = reply['active_seconds'];
    if (total is! num || active is! num) return;
    try {
      final a = await _open();
      final before = (total - active).clamp(0, double.infinity) / 3600;
      final known = a.data.prevHours;
      if (known != null && known <= before) return;
      a.data.prevHours = before;
      await _save(a);
    } catch (_) {} // البطاقة «مدينة جديدة» تجميلية فقط
  }

  void markTipsSeen() {
    final a = _account;
    if (a == null || a.data.tipsSeen) return;
    a.data.tipsSeen = true;
    unawaited(_save(a));
  }

  // ── التخطيط ───────────────────────────────────────────────────────────────

  /// layout.changed: يُحفَظ على الجهاز أولًا ثم يُرسَل. الأحدث لكل مدينة يحلّ محل ما قبله.
  Future<void> layoutChanged(String city, CityLayout items) async {
    final a = _account;
    if (a == null) return;
    a.data.pending[city] = items;
    a.rejected = false;
    await _save(a);
    await flush();
  }

  /// يرسل ما لم يصل. لا يرمي.
  Future<void> flush() async {
    try {
      final a = await _open();
      var refused = false;
      do {
        refused = await _flushOnce(a) || refused;
      } while (!a.offline && a.data.pending.isNotEmpty); // أُضيف لحظة انتهاء إرسال سابق
      if (!refused) return;
      try {
        await _read(a);
      } catch (_) {} // بلا اتصال: آخر حالة معروفة من الخادم
      if (identical(a, _account)) onReset?.call();
      notifyListeners();
    } catch (_) {}
  }

  /// استدعاءان متزامنان يتشاركان نفس الإرسال. true = رُفض تخطيط.
  Future<bool> _flushOnce(_Account a) =>
      a.sending ??= _send(a).whenComplete(() => a.sending = null);

  Future<bool> _send(_Account a) async {
    var refused = false;
    final pending = a.data.pending;
    a.offline = false;
    while (pending.isNotEmpty) {
      final city = pending.keys.first;
      final items = pending[city]!;
      final http.Response res;
      try {
        res = await _api.send('POST', '$path/cities/${Uri.encodeComponent(city)}',
            body: {'items': items}, timeout: _timeout);
      } on UnauthorizedException {
        a.offline = true; // انتهت جلسة الدخول: يبقى محفوظًا باسم هذا الحساب
        rethrow;
      } catch (_) {
        a.offline = true;
        break;
      }
      final stored = res.statusCode >= 200 && res.statusCode < 300;
      if (!stored && !_isRefusal(res)) {
        a.offline = true; // خطأ مؤقت في الخادم
        break;
      }
      if (stored) a.data.state?.cities[city] = items;
      // تغيّر أثناء الإرسال ⇒ الأحدث يُرسَل في الدورة التالية.
      if (identical(pending[city], items)) {
        pending.remove(city);
        if (!stored) refused = a.rejected = true;
      }
      await _save(a);
    }
    notifyListeners();
    return refused;
  }

  /// رفض نهائي بقاعدة من قواعد المدينة، أو جسم غير مقبول. 404 بلا رمز = خادم أقدم: يبقى.
  static bool _isRefusal(http.Response res) =>
      res.statusCode == 422 || (res.headers['x-error-code'] ?? '').startsWith('journey_');

  // ── الصورة ────────────────────────────────────────────────────────────────

  Future<void> savePicture(String city, String base64) async {
    final a = _account;
    if (a == null) return;
    final picture = CityPicture(city, base64);
    final bytes = _Account._decode(picture);
    if (bytes == null) return;
    a
      ..picture = picture
      ..bytes = bytes;
    notifyListeners();
    await (_writes = _writes.then((_) => _store.savePicture(a.id, picture)));
  }
}
