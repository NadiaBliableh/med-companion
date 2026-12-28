// جلسة التركيز: الحالة والحساب فقط، بلا واجهة ولا مؤقّت.
// كل الأوقات تُحسب من لحظات محفوظة (بداية، إيقاف، استئناف)، لا من عدّ الثواني، فتبقى
// صحيحة بعد النوم أو إغلاق التطبيق. الجلسة لا تتجاوز طولها المخطَّط أبدًا.
import 'dart:math' as math;

import '../l10n/app_language.dart';

/// ما يُدرَس. لا محطات OSCE: لها وقتها الخاص. [code] ثابت (نفس قائمة الخادم).
enum FocusActivity {
  plan('plan'),
  lesson('lesson'),
  cards('cards'),
  quiz('quiz'),
  body('body'),
  outside('outside');

  const FocusActivity(this.code);
  final String code;

  bool get inApp => this != outside;
  String get kind => inApp ? 'in_app' : 'outside';

  static FocusActivity? fromCode(Object? code) {
    for (final a in values) {
      if (a.code == code) return a;
    }
    return null;
  }

  String get label => switch (this) {
        plan => tr('خطة اليوم', "Today's plan"),
        lesson => tr('درس', 'A lesson'),
        cards => tr('البطاقات المستحقة', 'Due cards'),
        quiz => tr('اختبار قصير', 'A short quiz'),
        body => tr('الجسم 3D', '3D body'),
        outside => tr('خارج التطبيق', 'Outside the app'),
      };
}

/// حدود الطول بالدقائق (نفس حدود الخادم).
abstract final class FocusLength {
  static const List<int> presets = [15, 25, 50];
  static const int min = 5;
  static const int max = 180;
  static const int step = 5;
  static const int extra = 5; // زر «+5 دقائق»
  static const int normal = 25;
}

/// أقل من دقيقة لا يُحفَظ.
const int focusMinSavedSeconds = 60;

/// داخل التطبيق: مهلة في الخلفية قبل الإيقاف المؤقت.
const Duration focusBackgroundGrace = Duration(seconds: 10);

const Duration focusBreakLength = Duration(minutes: 5);

class FocusChoice {
  const FocusChoice({this.activity = FocusActivity.plan, this.minutes = FocusLength.normal});
  final FocusActivity activity;
  final int minutes;

  Map<String, dynamic> toJson() => {'activity': activity.code, 'minutes': minutes};

  factory FocusChoice.fromJson(Object? j) {
    final m = j is Map ? j : const {};
    final minutes = m['minutes'];
    return FocusChoice(
      activity: FocusActivity.fromCode(m['activity']) ?? FocusActivity.plan,
      minutes: minutes is num ? minutes.toInt().clamp(FocusLength.min, FocusLength.max) : FocusLength.normal,
    );
  }
}

class FocusSession {
  FocusSession({
    required this.id,
    required this.activity,
    required this.plannedSeconds,
    required this.startedAt,
    this.accumulatedMs = 0,
    this.runningSince,
    DateTime? lastActiveAt,
    this.leftAt,
    this.lastSeen,
    this.askContinue = false,
    List<String>? lessons,
  })  : lastActiveAt = lastActiveAt ?? startedAt,
        lessons = lessons ?? [];

  final String id; // UUID: مفتاح عدم التكرار على الخادم
  final FocusActivity activity;
  int plannedSeconds; // الطول المختار + الدقائق المضافة
  final DateTime startedAt;
  int accumulatedMs; // ما دُرس قبل [runningSince]
  DateTime? runningSince; // null = متوقفة مؤقتًا
  DateTime lastActiveAt; // آخر لحظة دراسة: نهاية الجلسة على الخادم
  DateTime? leftAt; // داخل التطبيق: لحظة الخروج إلى الخلفية
  DateTime? lastSeen; // داخل التطبيق: آخر نبضة (إن أُغلق التطبيق بلا تنبيه)
  bool askContinue; // توقفت وحدها ⇒ سؤال عن المتابعة
  final List<String> lessons; // عناوين الدروس التي فُتحت

  bool get running => runningSince != null;
  bool get canExtend => plannedSeconds + FocusLength.extra * 60 <= FocusLength.max * 60;

  int activeMs(DateTime now) {
    final since = runningSince;
    final run = since == null ? 0 : math.max(0, now.difference(since).inMilliseconds);
    return math.min(plannedSeconds * 1000, accumulatedMs + run);
  }

  int activeSeconds(DateTime now) => activeMs(now) ~/ 1000;

  /// الثواني الباقية، مقرّبة للأعلى (لا يظهر 0 قبل النهاية).
  int remainingSeconds(DateTime now) => ((plannedSeconds * 1000 - activeMs(now)) / 1000).ceil();

  bool isOver(DateTime now) => activeMs(now) >= plannedSeconds * 1000;

  void pauseAt(DateTime at) {
    final since = runningSince;
    if (since == null) return;
    final total = activeMs(at);
    lastActiveAt = since.add(Duration(milliseconds: total - accumulatedMs));
    accumulatedMs = total;
    runningSince = null;
    leftAt = null;
  }

  void resumeAt(DateTime at) {
    if (running) return;
    runningSince = at;
    leftAt = null;
    lastSeen = at;
    askContinue = false;
  }

  /// داخل التطبيق فقط: لحظة الإيقاف إن طال الغياب عن المهلة، وإلا null.
  DateTime? backgroundPauseAt(DateTime now) {
    final left = leftAt;
    if (!activity.inApp || !running || left == null) return null;
    final limit = left.add(focusBackgroundGrace);
    return now.isBefore(limit) ? null : limit;
  }

  /// نهاية الجلسة كما تُرسل: آخر لحظة دراسة، ولا تقلّ عن البداية + وقت الدراسة
  /// (إن تراجعت ساعة الجهاز أثناء الجلسة).
  DateTime get endedAt {
    final least = startedAt.add(Duration(milliseconds: accumulatedMs));
    return lastActiveAt.isBefore(least) ? least : lastActiveAt;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'activity': activity.code,
        'planned': plannedSeconds,
        'started': startedAt.toUtc().toIso8601String(),
        'ms': accumulatedMs,
        'last': lastActiveAt.toUtc().toIso8601String(),
        if (runningSince != null) 'running': runningSince!.toUtc().toIso8601String(),
        if (leftAt != null) 'left': leftAt!.toUtc().toIso8601String(),
        if (lastSeen != null) 'seen': lastSeen!.toUtc().toIso8601String(),
        if (askContinue) 'ask': true,
        if (lessons.isNotEmpty) 'lessons': lessons,
      };

  /// null إن كان المحفوظ ناقصًا أو تالفًا.
  static FocusSession? fromJson(Object? j) {
    if (j is! Map) return null;
    DateTime? at(String key) => j[key] is String ? DateTime.tryParse(j[key] as String) : null;
    final activity = FocusActivity.fromCode(j['activity']);
    final started = at('started');
    final planned = j['planned'];
    if (j['id'] is! String || activity == null || started == null || planned is! num) return null;
    return FocusSession(
      id: j['id'] as String,
      activity: activity,
      plannedSeconds: planned.toInt(),
      startedAt: started,
      accumulatedMs: j['ms'] is num ? (j['ms'] as num).toInt() : 0,
      lastActiveAt: at('last'),
      runningSince: at('running'),
      leftAt: at('left'),
      lastSeen: at('seen'),
      askContinue: j['ask'] == true,
      lessons: [for (final l in (j['lessons'] is List ? j['lessons'] as List : const [])) '$l'],
    );
  }

  /// جسم POST /students/me/focus-sessions (بعد الإيقاف).
  Map<String, dynamic> toRequest() => {
        'client_id': id,
        'kind': activity.kind,
        'activity': activity.code,
        'planned_seconds': plannedSeconds,
        'active_seconds': accumulatedMs ~/ 1000,
        'started_at': _iso(startedAt),
        'ended_at': _iso(endedAt),
      };

  // دقة الميلّي ثانية: active_seconds لا يزيد عن الفرق بين الوقتين بسبب التقريب.
  static String _iso(DateTime t) => DateTime.fromMillisecondsSinceEpoch(t.millisecondsSinceEpoch, isUtc: true).toIso8601String();
}

/// اسم عنصر أو مدينة من ردّ الخادم.
class CityName {
  const CityName(this.ar, this.en);
  final String ar;
  final String en;
  String get text => tr(ar, en);

  static List<CityName> listFrom(Object? raw) => [
        for (final e in raw is List ? raw : const [])
          if (e is Map && e['name_ar'] is String && e['name_en'] is String)
            CityName(e['name_ar'] as String, e['name_en'] as String),
      ];
}

enum FocusSaveStatus {
  tooShort, // أقل من دقيقة: لا يُحفَظ
  sending,
  saved,
  queued, // محفوظة على الجهاز وتُرسل لاحقًا
  refused, // رفضها الخادم نهائيًا
}

class FocusResult {
  FocusResult({required this.session, required this.endedAt, required this.status});
  final FocusSession session;
  final DateTime endedAt;
  FocusSaveStatus status;
  int? totalSeconds;
  List<CityName> newItems = const [];
  List<CityName> newCities = const [];
  String? refusal; // رسالة الخادم

  int get activeSeconds => session.accumulatedMs ~/ 1000;
}

/// «دقيقة واحدة»، «دقيقتان»، «5 دقائق»، «25 دقيقة».
String minutesLabel(int n) => tr(
      switch (n) {
        1 => 'دقيقة واحدة',
        2 => 'دقيقتان',
        >= 3 && <= 10 => '$n دقائق',
        _ => '$n دقيقة',
      },
      n == 1 ? '1 minute' : '$n minutes',
    );

/// 25:00، أو 1:05:00 فوق الساعة.
String clockLabel(int seconds) {
  final s = math.max(0, seconds);
  String two(int n) => n.toString().padLeft(2, '0');
  final h = s ~/ 3600;
  final rest = '${two((s % 3600) ~/ 60)}:${two(s % 60)}';
  return h > 0 ? '$h:$rest' : rest;
}
