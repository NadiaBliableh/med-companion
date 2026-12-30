// متحكّم التركيز: جلسة واحدة في كل وقت، تعدّ حتى يوقفها الطالب، حفظها على الجهاز، وإرسالها
// للخادم مرة واحدة عند انتهائها. ما لا يصل يبقى في طابور ويُعاد إرساله بنفس الـUUID. لا علاقة له بأي علامة.
//
// المحفوظ باسم الحساب الذي بدأه ([FocusOwner]): حساب آخر على نفس الجهاز لا يرى جلسة مفتوحة أو
// غير مرسلة ولا يرسلها، وتُرسل حين يعود حسابها. تسجيل الخروج لا يحذف شيئًا.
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

/// صاحب ما يُحفظ على الجهاز: الحساب، أو (إلى أن يُعرف رقمه) جلسة الدخول نفسها.
class FocusOwner {
  /// [sameLogin]: جلسة الدخول هذه كانت على الجهاز قبل فتح التطبيق (ليست دخولًا جديدًا)، فما حفظته
  /// نسخة سابقة بمفتاح واحد للجهاز هو لها.
  const FocusOwner.account(int id, {required this.login, this.sameLogin = false})
      : key = 'a$id',
        settled = true;

  /// رقم الحساب لم يُعرف بعد (بلا اتصال): يُحفظ باسم جلسة الدخول ويُضمّ إلى الحساب حين يُعرف.
  const FocusOwner.login(this.login)
      : key = 't$login',
        settled = false,
        sameLogin = false;

  final String key; // مفتاح التخزين
  final String login; // بصمة جلسة الدخول
  final bool settled; // عُرف رقم الحساب
  final bool sameLogin;
}

/// من صاحب جلسة الدخول الحالية؟ [ask] false: مما على الجهاز فقط، بلا انتظار الشبكة. null = لا دخول.
typedef FocusOwnerResolver = Future<FocusOwner?> Function({required bool ask});

enum FocusPhase { idle, session, done }

/// رسالة قصيرة في شريط المؤقّت، تختفي وحدها.
enum FocusNotice { goalReached, breakOver }

class FocusController extends ChangeNotifier {
  FocusController({
    required this._send,
    this._onStored,
    FocusStore? store,
    FocusDevice? device,
    DateTime Function()? clock,
    String Function()? newId,
    FocusOwnerResolver? owner,
  })  : _resolveOwner = owner,
        _store = store ?? defaultStore(),
        _device = device ?? defaultDevice(),
        _clock = clock ?? DateTime.now,
        _newId = newId ?? uuidV4 {
    ready = _restore();
  }

  static FocusStore Function() defaultStore = SecureFocusStore.new;
  static FocusDevice Function() defaultDevice = defaultFocusDevice;

  static const path = '/students/me/focus-sessions';
  static const _alertWindow = Duration(seconds: 5);
  static const noticeLength = Duration(seconds: 8);

  /// متحكّم الحساب المفتوح الآن، أو null قبل تسجيل الدخول وبعد الخروج. يقرؤه شريط المؤقّت.
  static final ValueNotifier<FocusController?> current = ValueNotifier(null);
  static ProfileApi? _currentApi;

  /// المتحكّم الواحد لهذه الجلسة من التطبيق: MainShell والشاشات تطلبه بنفس [api].
  factory FocusController.of(ProfileApi api) {
    final existing = current.value;
    if (existing != null && identical(_currentApi, api)) return existing;
    _currentApi = api;
    return current.value = FocusController(
      send: apiSender(api),
      onStored: (reply) => CityController.of(api).sessionStored(reply),
      owner: ownerOf(api),
    );
  }

  /// الحساب من جلسة الدخول الحالية، بنفس طريقة «مدينتي» (رقم الحساب محفوظ لكل جلسة دخول).
  static FocusOwnerResolver ownerOf(ProfileApi api) => ({required bool ask}) async {
        final city = CityController.of(api);
        final known = await city.knownAccount();
        if (known != null) return FocusOwner.account(known.id, login: known.tag, sameLogin: !known.fresh);
        final tag = await city.loginTag();
        if (tag == null) return null;
        if (ask) {
          try {
            final a = await city.account();
            if (a.tag == tag) return FocusOwner.account(a.id, login: tag, sameLogin: !a.fresh);
          } catch (_) {} // بلا اتصال: يبقى باسم جلسة الدخول
        }
        return FocusOwner.login(tag);
      };

  @visibleForTesting
  static void use(ProfileApi api, FocusController controller) {
    _currentApi = api;
    current.value = controller;
  }

  /// بعد الخروج من الحساب: يختفي الشريط. جلسة لم تنتهِ تبقى محفوظة باسم حسابها، متوقفة مؤقتًا
  /// (وقت الخروج لا يُحسب دراسة)، وتعود له حين يدخل. لا شيء يُرسل بعد هذه اللحظة.
  static void detach(ProfileApi api) {
    if (!identical(_currentApi, api)) return;
    current.value?._leave();
    _currentApi = null;
    current.value = null;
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

  void _leave() {
    _left = true;
    final s = active;
    if (s == null || !s.running) return;
    s.pauseAt(_clock());
    unawaited(_save());
  }

  final FocusSender _send;
  final FocusOwnerResolver? _resolveOwner; // null = بلا حسابات: مفتاح الجهاز الواحد
  FocusOwner? _owner;
  bool _left = false; // خرج الحساب: لا إرسال بعدها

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
  FocusNotice? _notice;
  DateTime? _noticeAt;
  Future<void> _writes = Future.value();
  Future<void>? _flushing;

  FocusSession? get active => _state.active;
  FocusResult? get result => _result;
  FocusNotice? get notice => _notice;
  bool get alerts => _state.alerts;
  int get pendingCount => _state.queue.length;
  bool get onBreak => active?.breakEnds != null;
  DateTime now() => _clock();

  FocusPhase get phase => active != null
      ? FocusPhase.session
      : _result != null
          ? FocusPhase.done
          : FocusPhase.idle;

  /// ما يعرضه المؤقّت: ثواني الدراسة صعودًا، أو الباقي من الاستراحة. يتغيّر وحده كل ثانية،
  /// بلا إعادة بناء الشريط كله.
  final ValueNotifier<int> seconds = ValueNotifier(0);

  /// كم جلسة وصلت الخادم منذ فتح التطبيق (الملف الشخصي يحدّث أرقامه عندها).
  final ValueNotifier<int> stored = ValueNotifier(0);

  // المفتاح يُقرأ عند الكتابة نفسها: كتابة انتظرت إلى ما بعد معرفة الحساب تذهب إلى مفتاحه.
  Future<void> _save() => _writes = _writes.then((_) => _store.save(_state, _owner?.key));

  Future<void> _restore() async {
    final resolve = _resolveOwner;
    if (resolve != null) {
      FocusOwner? owner;
      try {
        owner = await resolve(ask: false);
      } catch (_) {}
      _owner = owner ?? const FocusOwner.login('none'); // لا دخول: لا يقرأ ما لغيره
    }
    _state = await _store.load(_owner?.key);
    final owner = _owner;
    if (owner != null && owner.settled) {
      // ما حُفظ لهذه الجلسة قبل أن يُعرف رقم حسابها ينضم إلى الحساب. الوجهة تُكتب قبل تفريغ المصدر.
      final heldAs = FocusOwner.login(owner.login).key;
      final held = await _store.load(heldAs);
      if (!held.isEmpty) {
        _state.absorb(held, _clock());
        await _store.save(_state, owner.key);
        await _store.save(FocusState(), heldAs);
      }
      await _claimOld(owner);
    }
    tick(); // جلسة بقيت تعدّ والتطبيق مغلق: قد تكون بلغت الهدف أو الحد
    notifyListeners();
    unawaited(flush());
  }

  /// ما حفظته نسخة سابقة بمفتاح واحد للجهاز: يُضمّ إلى الحساب إن كانت جلسة الدخول هذه هي نفسها
  /// التي كانت على الجهاز؛ وإلا يُنقل إلى «بلا صاحب»، فلا يراه ولا يرسله أحد ولا يُحذف.
  Future<void> _claimOld(FocusOwner owner) async {
    final old = await _store.load();
    if (old.isEmpty) return;
    if (owner.sameLogin) {
      _state.absorb(old, _clock(), takeAlerts: true);
      await _store.save(_state, owner.key);
    } else {
      final kept = await _store.load(FocusStore.unclaimed);
      await _store.save(kept..absorb(old, _clock()), FocusStore.unclaimed);
    }
    await _store.save(FocusState(), null);
  }

  /// المحفوظ باسم جلسة الدخول (رقم الحساب لم يكن معروفًا): يُسأل الخادم، ثم يُضمّ ما على الشاشة
  /// إلى ما حُفظ للحساب ويُكتب بمفتاحه. داخل سلسلة الكتابة، فلا تسبقه كتابة بالمفتاح القديم.
  Future<void> _settle() async {
    final resolve = _resolveOwner;
    final from = _owner;
    if (resolve == null || from == null || from.settled || _left) return;
    FocusOwner? found;
    try {
      found = await resolve(ask: true);
    } catch (_) {}
    final to = found;
    if (to == null || !to.settled || to.login != from.login || _left) return;
    await (_writes = _writes.then((_) async {
      if (!identical(_owner, from)) return;
      final hadActive = active != null;
      await _store.save(_state, from.key);
      _owner = to;
      // [_state] الحيّ يبقى (ما على الشاشة)، وما حُفظ للحساب ينضم إليه.
      final stored = await _store.load(to.key);
      if (!stored.isEmpty) _state.absorb(stored, _clock(), takeAlerts: true);
      await _store.save(_state, to.key);
      await _store.save(FocusState(), from.key);
      await _claimOld(to);
      if (!hadActive && active != null) tick();
      _changed();
    }));
  }

  // ── الجلسة ─────────────────────────────────────────────────────────────────

  Future<void> start() async {
    _device.prepare(); // قبل أي انتظار: المتصفح يسمح بالصوت من الضغطة نفسها
    await ready;
    if (active != null) return;
    final now = _clock();
    _result = null;
    _state.active = FocusSession(id: _newId(), startedAt: now)..resumeAt(now);
    _changed();
    await _save();
  }

  void pause() {
    final s = active;
    if (s == null || !s.running || _endIfAtLimit(s)) return;
    s.pauseAt(_clock());
    _changed();
    unawaited(_save());
  }

  void resume() {
    final s = active;
    if (s == null || s.running) return;
    _device.prepare();
    _setNotice(null);
    s.resumeAt(_clock());
    _changed();
    unawaited(_save());
  }

  /// null = بلا هدف. هدف أقل مما دُرس يُعدّ محقَّقًا بلا تنبيه.
  void setGoal(int? minutes) {
    final s = active;
    if (s == null) return;
    _device.prepare();
    s.goalMinutes = minutes;
    s.goalReached = s.atGoal(_clock());
    if (_notice == FocusNotice.goalReached) _setNotice(null);
    _changed();
    unawaited(_save());
  }

  /// استراحة: الوقت يقف، ولا يعود إلا بضغطة «متابعة».
  void startBreak() {
    final s = active;
    if (s == null || _endIfAtLimit(s)) return;
    _device.prepare();
    _setNotice(null);
    s
      ..pauseAt(_clock())
      ..breakEnds = _clock().add(focusBreakLength);
    _changed();
    unawaited(_save());
  }

  /// ما دُرس يُحفظ (دقيقة فأكثر). [showResult] false عند تسجيل الخروج: بلا شاشة نهاية.
  void end({bool showResult = true}) {
    if (active == null) return;
    _finish();
    if (!showResult) close();
  }

  void setAlerts(bool on) {
    _state.alerts = on;
    if (on) _device.prepare();
    notifyListeners();
    unawaited(_save());
  }

  bool _endIfAtLimit(FocusSession s) {
    if (!s.running || !s.atLimit(_clock())) return false;
    _finish();
    return true;
  }

  void _finish() {
    final s = active!;
    final now = _clock();
    final limit = s.atLimit(now);
    s.pauseAt(now);
    final seconds = s.accumulatedMs ~/ 1000;
    final short = seconds < focusMinSavedSeconds;
    // في كتابة واحدة: تخرج من «غير منتهية» وتدخل الطابور، فلا تضيع ولا تتكرر.
    _state.active = null;
    if (!short) _state.queue.add(s.toRequest());
    _setNotice(null);
    _result = FocusResult(
      id: s.id,
      activeSeconds: seconds,
      limitReached: limit,
      status: short ? FocusSaveStatus.tooShort : FocusSaveStatus.sending,
    );
    if (limit) _ring(s.endedAt);
    _changed();
    unawaited(_save());
    unawaited(flush());
  }

  /// صوت ناعم، إلا إن مرّ وقت على اللحظة نفسها (كان التطبيق في الخلفية أو مغلقًا).
  void _ring(DateTime at) {
    if (alerts && _clock().difference(at) < _alertWindow) unawaited(_device.chime());
  }

  void _setNotice(FocusNotice? notice) {
    _notice = notice;
    _noticeAt = notice == null ? null : _clock();
  }

  // ── الوقت ──────────────────────────────────────────────────────────────────

  /// نبضة كل ثانية من شريط المؤقّت. لا تعدّ شيئًا: تقارن الساعة باللحظات المحفوظة فقط،
  /// فلا فرق إن توقفت النبضات في الخلفية.
  void tick() {
    final s = active;
    if (s == null || _endIfAtLimit(s)) return;
    final now = _clock();
    final breakEnds = s.breakEnds;
    if (s.running && !s.goalReached && s.atGoal(now)) {
      s.goalReached = true;
      _setNotice(FocusNotice.goalReached);
      _ring(now.subtract(Duration(milliseconds: s.activeMs(now) - s.goalMinutes! * 60000)));
      notifyListeners();
      unawaited(_save());
    } else if (breakEnds != null && !now.isBefore(breakEnds)) {
      s.breakEnds = null; // تبقى متوقفة مؤقتًا
      _setNotice(FocusNotice.breakOver);
      _ring(breakEnds);
      notifyListeners();
      unawaited(_save());
    } else if (_noticeAt != null && now.difference(_noticeAt!) >= noticeLength) {
      _setNotice(null);
      notifyListeners();
    }
    _updateSeconds();
  }

  void cameBack() {
    tick();
    unawaited(flush());
  }

  /// إغلاق شاشة النهاية.
  void close() {
    _result = null;
    _changed();
  }

  void _changed() {
    _updateSeconds();
    notifyListeners();
  }

  void _updateSeconds() {
    final s = active;
    final now = _clock();
    final breakEnds = s?.breakEnds;
    seconds.value = s == null
        ? 0
        : breakEnds == null
            ? s.activeSeconds(now)
            : (breakEnds.difference(now).inMilliseconds / 1000).ceil().clamp(0, focusBreakLength.inSeconds);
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
    await _settle();
    final tried = <Object?>{};
    var online = true;
    while (online && !_left) {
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
      if (stored) {
        await _onStored?.call(reply.body);
        this.stored.value++;
      }
    }
    // بقي بلا محاولة (انقطع الاتصال قبله).
    for (final e in _state.queue) {
      if (!tried.contains(e['client_id'])) _tell(e['client_id'], FocusSaveStatus.queued, null);
    }
  }

  void _tell(Object? id, FocusSaveStatus status, FocusReply? reply) {
    final r = _result;
    if (r == null || r.id != id) return;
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
}
