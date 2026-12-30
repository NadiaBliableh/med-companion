// كل ما يحفظه التركيز على الجهاز، في التخزين الآمن (مثل تقدّم المدرّبات): الجلسة غير المنتهية،
// طابور الجلسات التي لم تصل الخادم، وصوت التنبيه. مفتاح لكل حساب: حساب آخر على نفس الجهاز لا
// يقرأ منها شيئًا ولا يرسلها، وما بقي لحساب ينتظره حتى يعود. لا شيء يُحذف عند تسجيل الخروج.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'focus_models.dart';

class FocusState {
  FocusState({this.active, List<Map<String, dynamic>>? queue, this.alerts = true})
      : queue = queue ?? [];

  FocusSession? active;
  final List<Map<String, dynamic>> queue; // أجسام الطلبات كما تُرسل
  bool alerts;

  /// لا جلسة ولا طابور ولا إعداد مختلف عن الافتراضي.
  bool get isEmpty => active == null && queue.isEmpty && alerts;

  /// يضمّ [other] (ما حُفظ لنفس الحساب تحت مفتاح آخر) بلا فقدان شيء: الطابوران معًا بلا تكرار،
  /// الأقدم أولًا. إن كان في كلٍّ جلسة غير منتهية تبقى الأحدث بدايةً مفتوحة، وتُغلق الأقدم عند
  /// [now] ويدخل وقتها الطابور (دقيقة فأكثر). [takeAlerts]: إعداد الصوت من [other].
  void absorb(FocusState other, DateTime now, {bool takeAlerts = false}) {
    final ids = {for (final e in queue) e['client_id']};
    void add(Map<String, dynamic> e) {
      if (ids.add(e['client_id'])) queue.add(e);
    }

    other.queue.forEach(add);
    final mine = active;
    final theirs = other.active;
    if (theirs != null && theirs.id != mine?.id) {
      if (mine == null) {
        active = theirs;
      } else {
        final earlier = theirs.startedAt.isBefore(mine.startedAt) ? theirs : mine;
        active = identical(earlier, theirs) ? mine : theirs;
        earlier.pauseAt(now);
        if (earlier.accumulatedMs ~/ 1000 >= focusMinSavedSeconds) add(earlier.toRequest());
      }
    }
    queue.sort((a, b) => '${a['started_at']}'.compareTo('${b['started_at']}'));
    if (takeAlerts) alerts = other.alerts;
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        if (active != null) 'active': active!.toJson(),
        'queue': queue,
        'alerts': alerts,
      };

  factory FocusState.fromJson(Map<String, dynamic> j) => FocusState(
        active: FocusSession.fromJson(j['active']),
        queue: [
          for (final e in j['queue'] is List ? j['queue'] as List : const [])
            if (e is Map && e['client_id'] is String) Map<String, dynamic>.from(e),
        ],
        alerts: j['alerts'] != false,
      );
}

/// [owner]: صاحب المحفوظ ([FocusOwner.key]). null = المفتاح الواحد للجهاز كما حفظته النسخ السابقة
/// (ومتحكّم بلا حسابات في الاختبارات).
abstract class FocusStore {
  /// ما نُقل من مفتاح الجهاز القديم ولم يُعرف صاحبه: يبقى محفوظًا، لا يُعرض ولا يُرسل.
  static const unclaimed = 'unclaimed';

  Future<FocusState> load([String? owner]);
  Future<void> save(FocusState state, [String? owner]);
}

class MemoryFocusStore implements FocusStore {
  final Map<String?, String> _json = {};

  /// أصحاب ما حُفظ (للاختبارات).
  Iterable<String?> get owners => _json.keys;

  @override
  Future<FocusState> load([String? owner]) async {
    final raw = _json[owner];
    return raw == null ? FocusState() : FocusState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  @override
  Future<void> save(FocusState state, [String? owner]) async => _json[owner] = jsonEncode(state.toJson());
}

class SecureFocusStore implements FocusStore {
  SecureFocusStore({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  static const key = 'mc_focus_v1';
  static String keyOf(String? owner) => owner == null ? key : '${key}_$owner';
  static const _timeout = Duration(seconds: 2); // منصّة بلا دعم: لا نعلّق شيئًا

  final FlutterSecureStorage _storage;

  @override
  Future<FocusState> load([String? owner]) async {
    try {
      final raw = await _storage.read(key: keyOf(owner)).timeout(_timeout);
      if (raw != null) return FocusState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
    return FocusState();
  }

  @override
  Future<void> save(FocusState state, [String? owner]) async {
    try {
      await _storage.write(key: keyOf(owner), value: jsonEncode(state.toJson())).timeout(_timeout);
    } catch (_) {}
  }
}
