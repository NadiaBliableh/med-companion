// أحداث النشاط الدراسي للـstreak (POST /students/me/activity).
//
// المدرّبات (ECG، ABG، OSCE Prep) تستدعي [ActivityReporter.record] عند انتهاء نشاط.
// الإرسال في الخلفية ولا يُنتظر أبدًا (لا يعطّل الواجهة). عند انقطاع الاتصال أو خطأ
// مؤقت يُحفظ الحدث في طابور صغير على الجهاز (flutter_secure_storage، مثل تقدّم
// المدرّبات) ويُعاد إرساله عند فتح التطبيق بعد الدخول وعند فتح الملف الشخصي.
// client_event_id (UUID v4) ثابت لكل حدث ⇒ إعادة الإرسال لا تُحتسب مرتين على الخادم.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../profile/profile_api.dart';

/// يرسل جسم الحدث ويُرجع رمز HTTP. أي استثناء = لا اتصال (يبقى في الطابور).
typedef ActivitySender = Future<int> Function(Map<String, dynamic> body);

/// تخزين الطابور. قائمة أحداث JSON كما تُرسل.
abstract class ActivityQueueStore {
  Future<List<Map<String, dynamic>>> load();
  Future<void> save(List<Map<String, dynamic>> events);
}

class MemoryActivityQueueStore implements ActivityQueueStore {
  List<Map<String, dynamic>> _events = [];

  @override
  Future<List<Map<String, dynamic>>> load() async => [for (final e in _events) Map.of(e)];

  @override
  Future<void> save(List<Map<String, dynamic>> events) async =>
      _events = [for (final e in events) Map.of(e)];
}

/// نفس التخزين الآمن الذي تستعمله المدرّبات، بمفتاح خاص.
class SecureActivityQueueStore implements ActivityQueueStore {
  SecureActivityQueueStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'mc_activity_queue_v1';
  static const _timeout = Duration(seconds: 2); // منصّة بلا دعم: لا نعلّق شيئًا

  final FlutterSecureStorage _storage;

  @override
  Future<List<Map<String, dynamic>>> load() async {
    try {
      final raw = await _storage.read(key: _key).timeout(_timeout);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List;
      return [
        for (final e in list)
          if (e is Map) e.cast<String, dynamic>(),
      ];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> save(List<Map<String, dynamic>> events) async {
    try {
      if (events.isEmpty) {
        await _storage.delete(key: _key).timeout(_timeout);
      } else {
        await _storage.write(key: _key, value: jsonEncode(events)).timeout(_timeout);
      }
    } catch (_) {}
  }
}

/// أنواع الأحداث التي يرسلها التطبيق (نفس قائمة الخادم؛ osce_session يحسبه الخادم وحده).
class ActivityKind {
  static const ecgExercise = 'ecg_exercise';
  static const abgCase = 'abg_case';
  static const oscePrepLesson = 'osce_prep_lesson';
  static const oscePrepActivity = 'osce_prep_activity';
}

class ActivityReporter {
  ActivityReporter({
    required ActivitySender send,
    ActivityQueueStore? store,
    DateTime Function()? clock,
    String Function()? newId,
  })  : _sender = send,
        _store = store ?? SecureActivityQueueStore(),
        _clock = clock ?? DateTime.now,
        _newId = newId ?? uuidV4;

  /// يُضبط في MainShell بعد الدخول. null (مثلًا في الاختبارات) ⇒ record لا يفعل شيئًا.
  static ActivityReporter? instance;

  static const path = '/students/me/activity';

  /// أقصى حجم للطابور (الأقدم يُحذف أولًا).
  static const maxQueued = 50;

  /// الخادم يحصر occurred_at بيومين؛ الأقدم يُحذف بدل أن يُحتسب ليوم خاطئ.
  static const maxAge = Duration(hours: 47);

  final ActivitySender _sender;
  final ActivityQueueStore _store;
  final DateTime Function() _clock;
  final String Function() _newId;

  /// نفس النشاط (النوع + المعرّف) يُرسل مرة واحدة في اليوم المحلي لكل تشغيل.
  final Set<String> _sentToday = {};
  Future<void> _lock = Future.value();
  Future<int>? _flushing;

  /// مُرسل عبر ProfileApi (التوكن والعنوان من نفس المكان).
  static ActivitySender apiSender(ProfileApi api) => (body) async {
        final res = await api.send('POST', path, body: body, timeout: const Duration(seconds: 10));
        return res.statusCode;
      };

  /// للمدرّبات: يُطلق ولا يُنتظر، ولا يرمي أبدًا.
  static void record(String kind, String ref) {
    final r = instance;
    if (r == null) return;
    unawaited(r.report(kind, ref).catchError((_) => false));
  }

  Future<T> _serial<T>(Future<T> Function() fn) {
    final done = Completer<void>();
    final prev = _lock;
    _lock = done.future;
    return prev.then((_) => fn()).whenComplete(done.complete);
  }

  static String _dayOf(DateTime t) {
    final l = t.toLocal();
    return '${l.year}-${l.month}-${l.day}';
  }

  /// 2xx = وصل؛ 400/403/404/409/422 = مرفوض نهائيًا (لا فائدة من الإعادة)؛
  /// الباقي (401، 429، 5xx) ولا اتصال = يبقى للإعادة.
  static bool _final(int status) =>
      (status >= 200 && status < 300) || (status >= 400 && status < 500 && status != 401 && status != 408 && status != 429);

  Future<bool> _trySend(Map<String, dynamic> event) async {
    try {
      return _final(await _sender(event));
    } catch (_) {
      return false;
    }
  }

  /// يرسل حدثًا جديدًا؛ عند الفشل يُضاف إلى الطابور. يرجع true إن وصل الخادم.
  Future<bool> report(String kind, String ref) async {
    final now = _clock();
    final dedupe = '$kind|$ref|${_dayOf(now)}';
    if (!_sentToday.add(dedupe)) return true;
    final event = <String, dynamic>{
      'kind': kind,
      'ref': ref,
      'client_event_id': _newId(),
      'occurred_at': now.toUtc().toIso8601String(),
    };
    if (await _trySend(event)) return true;
    await _serial(() async {
      final q = await _store.load()..add(event);
      while (q.length > maxQueued) {
        q.removeAt(0);
      }
      await _store.save(q);
    });
    return false;
  }

  /// يعيد إرسال الطابور. يرجع عدد الأحداث التي ما زالت معلّقة.
  /// استدعاءان متزامنان يتشاركان نفس الإرسال.
  Future<int> flush() => _flushing ??= _serial(_flushNow).whenComplete(() => _flushing = null);

  Future<int> _flushNow() async {
    final q = await _store.load();
    if (q.isEmpty) return 0;
    final now = _clock();
    final keep = <Map<String, dynamic>>[];
    for (final e in q) {
      final at = DateTime.tryParse((e['occurred_at'] ?? '').toString());
      if (at == null || now.difference(at) > maxAge) continue; // قديم جدًا أو تالف
      if (!await _trySend(e)) keep.add(e);
    }
    await _store.save(keep);
    return keep.length;
  }

  /// عند تسجيل الخروج: لا تُرسل أحداث هذا الحساب باسم حساب آخر يدخل بعده.
  Future<void> clearPending() => _serial(() async {
        _sentToday.clear();
        await _store.save(const []);
      });

  Future<int> pendingCount() async => (await _store.load()).length;
}

/// UUID v4 عشوائي (Random.secure)، بلا حزمة جديدة.
String uuidV4([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}
