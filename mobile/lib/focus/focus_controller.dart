// متحكّم التركيز: جلسة واحدة في كل وقت، حفظها على الجهاز، وإرسالها للخادم مرة واحدة عند
// انتهائها. ما لا يصل يبقى في طابور ويُعاد إرساله بنفس الـUUID. لا علاقة له بأي علامة.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../city/city_controller.dart';
import '../profile/profile_api.dart';
import '../services/activity_reporter.dart' show uuidV4;
import 'focus_device.dart';
import 'focus_models.dart';
import 'focus_store.dart';

class FocusReply {
  const FocusReply(this.status, {this.code, this.body = const {}});
  final int status;
  final String? code; // X-Error-Code
  final Map<String, dynamic> body;
}

/// يرسل جلسة منتهية. أي استثناء = لا اتصال (تبقى في الطابور).
typedef FocusSender = Future<FocusReply> Function(Map<String, dynamic> body);

enum FocusPhase { idle, session, done, breakTime }

class FocusController extends ChangeNotifier {
  FocusController({
    required this._send,
    this._onStored,
    FocusStore? store,
    FocusDevice? device,
    DateTime Function()? clock,
    String Function()? newId,
  })  : _store = store ?? defaultStore(),
        _device = device ?? defaultDevice(),
        _clock = clock ?? DateTime.now,
        _newId = newId ?? uuidV4 {
    ready = _restore();
  }

  static FocusStore Function() defaultStore = SecureFocusStore.new;
  static FocusDevice Function() defaultDevice = defaultFocusDevice;

  static const path = '/students/me/focus-sessions';
  static const _heartbeat = Duration(seconds: 30);
  static const _alertWindow = Duration(seconds: 5);

  static FocusController? _current;
  static ProfileApi? _currentApi;

  /// المتحكّم الواحد لهذه الجلسة من التطبيق: MainShell والشاشات تطلبه بنفس [api].
  factory FocusController.of(ProfileApi api) {
    final current = _current;
    if (current != null && identical(_currentApi, api)) return current;
    _currentApi = api;
    return _current = FocusController(
      send: apiSender(api),
      onStored: (reply) => CityController.of(api).sessionStored(reply),
    );
  }

  static FocusSender apiSender(ProfileApi api) => (body) async {
        final res = await api.send('POST', path, body: body, timeout: const Duration(seconds: 10));
        Object? json;
        try {
          json = jsonDecode(utf8.decode(res.bodyBytes));
        } catch (_) {}
        return FocusReply(res.statusCode,
            code: res.headers['x-error-code'], body: json is Map<String, dynamic> ? json : const {});
      };

  final FocusSender _send;

  /// ردّ الخادم على كل جلسة حُفظت («مدينتي» تعرف منه المجموع قبلها).
  final Future<void> Function(Map<String, dynamic> reply)? _onStored;
  final FocusStore _store;
  final FocusDevice _device;
  final DateTime Function() _clock;
  final String Function() _newId;

  /// يكتمل بعد قراءة المحفوظ (واستعادة جلسة غير منتهية إن وُجدت).
  late final Future<void> ready;

  FocusState _state = FocusState();
  FocusResult? _result;
  DateTime? _breakEnds;
  bool _breakRung = false;
  Future<void> _writes = Future.value();
  Future<void>? _flushing;

  FocusSession? get active => _state.active;
  FocusResult? get result => _result;
  FocusChoice get last => _state.last;
  bool get alerts => _state.alerts;
  int get pendingCount => _state.queue.length;
  DateTime now() => _clock();

  FocusPhase get phase => active != null
      ? FocusPhase.session
      : _breakEnds != null
          ? FocusPhase.breakTime
          : _result != null
              ? FocusPhase.done
              : FocusPhase.idle;

  /// الثواني الباقية (الجلسة أو الاستراحة). تتغيّر وحدها كل ثانية، بلا إعادة بناء الشاشة.
  final ValueNotifier<int> remaining = ValueNotifier(0);

  Future<void> _save() => _writes = _writes.then((_) => _store.save(_state));

  // ── الاستعادة ──────────────────────────────────────────────────────────────

  Future<void> _restore() async {
    _state = await _store.load();
    final s = active;
    if (s != null && s.running) {
      if (s.activity.inApp) {
        // التطبيق أُغلق أثناء الجلسة: الوقت يقف بعد المهلة، أو عند آخر نبضة إن أُغلق فجأة.
        final now = _clock();
        final stop = s.leftAt?.add(focusBackgroundGrace) ?? s.lastSeen ?? s.lastActiveAt;
        s.pauseAt(stop.isAfter(now) ? now : stop);
        if (s.isOver(now)) {
          _finish(now);
        } else {
          s.askContinue = true;
          await _save();
        }
      } else if (s.isOver(_clock())) {
        _finish(_clock()); // انتهت وحدها والتطبيق مغلق: بطولها المخطَّط لا أكثر
      } else {
        unawaited(_device.keepScreenOn(true));
      }
    }
    _updateRemaining();
    notifyListeners();
    unawaited(flush());
  }

  // ── الجلسة ─────────────────────────────────────────────────────────────────

  Future<void> start(FocusChoice choice) async {
    await ready;
    if (active != null) return;
    _device.prepare();
    final now = _clock();
    _result = null;
    _breakEnds = null;
    _state
      ..last = choice
      ..active = (FocusSession(
        id: _newId(),
        activity: choice.activity,
        plannedSeconds: choice.minutes * 60,
        startedAt: now,
      )..resumeAt(now));
    unawaited(_device.keepScreenOn(true));
    _changed();
    await _save();
  }

  void pause() {
    final s = active;
    if (s == null || !s.running) return;
    if (_endIfOver(s)) return;
    s.pauseAt(_clock());
    unawaited(_device.keepScreenOn(false));
    _changed();
    unawaited(_save());
  }

  void resume() {
    final s = active;
    if (s == null || s.running) return;
    s.resumeAt(_clock());
    unawaited(_device.keepScreenOn(true));
    _changed();
    unawaited(_save());
  }

  void addFive() {
    final s = active;
    if (s == null || _endIfOver(s) || !s.canExtend) return;
    s.plannedSeconds += FocusLength.extra * 60;
    _changed();
    unawaited(_save());
  }

  /// إنهاء قبل الموعد: ما دُرس يبقى (دقيقة فأكثر).
  void end() {
    if (active != null) _finish(_clock());
  }

  void lessonOpened(String title) {
    final s = active;
    if (s == null || s.lessons.contains(title)) return;
    s.lessons.add(title);
    unawaited(_save());
  }

  void setAlerts(bool on) {
    _state.alerts = on;
    notifyListeners();
    unawaited(_save());
  }

  bool _endIfOver(FocusSession s) {
    if (!s.running || !s.isOver(_clock())) return false;
    _finish(_clock());
    return true;
  }

  void _finish(DateTime now) {
    final s = active!;
    final auto = s.isOver(now);
    s.pauseAt(now);
    final result = FocusResult(
      session: s,
      endedAt: s.endedAt,
      status: s.accumulatedMs ~/ 1000 < focusMinSavedSeconds ? FocusSaveStatus.tooShort : FocusSaveStatus.sending,
    );
    // في كتابة واحدة: تخرج من «غير منتهية» وتدخل الطابور، فلا تضيع ولا تتكرر.
    _state.active = null;
    if (result.status == FocusSaveStatus.sending) _state.queue.add(s.toRequest());
    _result = result;
    unawaited(_device.keepScreenOn(false));
    if (auto && _clock().difference(s.endedAt) < _alertWindow) _ring(); // لا رنين لما انتهى منذ زمن
    _changed();
    unawaited(_save());
    unawaited(flush());
  }

  void _ring() {
    if (alerts) unawaited(_device.chime());
  }

  // ── الوقت والخلفية ─────────────────────────────────────────────────────────

  /// نبضة كل ثانية من الشاشة. لا تعدّ شيئًا: تقارن الساعة باللحظات المحفوظة فقط.
  void tick() {
    final now = _clock();
    final s = active;
    if (s != null) {
      final away = s.backgroundPauseAt(now);
      if (away != null) {
        _pauseAway(s, away);
      } else if (!_endIfOver(s) && s.running && s.activity.inApp && s.leftAt == null) {
        final seen = s.lastSeen;
        if (seen == null || now.difference(seen) >= _heartbeat) {
          s.lastSeen = now;
          unawaited(_save());
        }
      }
    } else if (_breakEnds != null && !_breakRung && !now.isBefore(_breakEnds!)) {
      _breakRung = true;
      if (now.difference(_breakEnds!) < _alertWindow) _ring();
      notifyListeners();
    }
    _updateRemaining();
  }

  void _pauseAway(FocusSession s, DateTime at) {
    if (s.isOver(at)) {
      _finish(at);
      return;
    }
    s
      ..pauseAt(at)
      ..askContinue = true;
    unawaited(_device.keepScreenOn(false));
    _changed();
    unawaited(_save());
  }

  void wentToBackground() {
    final s = active;
    if (s == null || !s.running || !s.activity.inApp || s.leftAt != null) return;
    s.leftAt = _clock();
    unawaited(_save());
  }

  void cameBack() {
    tick(); // طال الغياب ⇒ إيقاف وسؤال؛ انتهى الوقت ⇒ نهاية
    final s = active;
    if (s != null && s.running) {
      if (s.leftAt != null) {
        s.leftAt = null;
        s.lastSeen = _clock();
        unawaited(_save());
      }
      unawaited(_device.keepScreenOn(true)); // الويب يحرّر القفل عند الإخفاء
    }
    unawaited(flush());
  }

  /// الشاشة أُزيلت والجلسة لم تنتهِ (انتهاء تسجيل الدخول مثلًا): داخل التطبيق تتوقف وتسأل
  /// عند الرجوع. بلا notify: تُستدعى أثناء هدم الشاشة.
  void screenClosed() {
    final s = active;
    unawaited(_device.keepScreenOn(false));
    if (s == null || !s.running || !s.activity.inApp) return;
    s
      ..pauseAt(_clock())
      ..askContinue = true;
    unawaited(_save());
  }

  // ── بعد النهاية ────────────────────────────────────────────────────────────

  void startBreak() {
    _device.prepare();
    _breakEnds = _clock().add(focusBreakLength);
    _breakRung = false;
    _changed();
  }

  bool get breakOver => _breakRung;

  /// إغلاق شاشة النهاية أو الاستراحة.
  void close() {
    _result = null;
    _breakEnds = null;
    _breakRung = false;
    _changed();
  }

  void _changed() {
    _updateRemaining();
    notifyListeners();
  }

  void _updateRemaining() {
    final now = _clock();
    final s = active;
    final ends = _breakEnds;
    remaining.value = s != null
        ? s.remainingSeconds(now)
        : ends == null || _breakRung
            ? 0
            : (ends.difference(now).inMilliseconds / 1000).ceil().clamp(0, focusBreakLength.inSeconds);
  }

  // ── الإرسال ────────────────────────────────────────────────────────────────

  /// رفض نهائي = لا فائدة من الإعادة. 404 يبقى: تطبيق أحدث من الخادم. و focus_future
  /// يبقى: ساعة الجهاز متقدمة، ويُقبل حين يلحقها الوقت.
  static bool _refused(FocusReply r) =>
      const {400, 403, 409, 422}.contains(r.status) && r.code != 'focus_future';

  /// يرسل الطابور بالترتيب، الأقدم أولًا. استدعاءان متزامنان يتشاركان نفس الإرسال.
  Future<void> flush() => _flushing ??= _flushNow().whenComplete(() => _flushing = null);

  Future<void> _flushNow() async {
    await ready;
    final tried = <Object?>{};
    var online = true;
    while (online) {
      // ما أُضيف أثناء الإرسال يُرسل أيضًا.
      final next = _state.queue.where((e) => !tried.contains(e['client_id'])).firstOrNull;
      if (next == null) break;
      final id = next['client_id'];
      tried.add(id);
      FocusReply? reply;
      try {
        reply = await _send(next);
      } catch (_) {
        online = false; // لا اتصال: لا ننتظر مهلة لكل جلسة
      }
      final stored = reply != null && reply.status >= 200 && reply.status < 300;
      final refused = reply != null && _refused(reply);
      if (stored || refused) {
        _state.queue.removeWhere((e) => e['client_id'] == id);
        await _save();
      }
      _tell(id, stored ? FocusSaveStatus.saved : (refused ? FocusSaveStatus.refused : FocusSaveStatus.queued), reply);
      if (stored) await _onStored?.call(reply.body);
    }
    // بقي بلا محاولة (انقطع الاتصال قبله).
    for (final e in _state.queue) {
      if (!tried.contains(e['client_id'])) _tell(e['client_id'], FocusSaveStatus.queued, null);
    }
  }

  void _tell(Object? id, FocusSaveStatus status, FocusReply? reply) {
    final r = _result;
    if (r == null || r.session.id != id) return;
    r.status = status;
    if (status == FocusSaveStatus.saved) {
      final total = reply!.body['total_study_seconds'];
      r
        ..totalSeconds = total is num ? total.toInt() : null
        ..newItems = CityName.listFrom(reply.body['new_items'])
        ..newCities = CityName.listFrom(reply.body['new_cities']);
    } else if (status == FocusSaveStatus.refused) {
      final detail = reply?.body['detail'];
      r.refusal = detail is String ? detail : null;
    }
    notifyListeners();
  }

  /// عند تسجيل الخروج: لا تُرسل جلسات هذا الحساب باسم حساب آخر يدخل بعده.
  Future<void> clearForSignOut() async {
    await ready;
    _state
      ..active = null
      ..queue.clear();
    _result = null;
    _breakEnds = null;
    await _save();
  }
}
