// جلسة التركيز: الحالة والحساب فقط، بلا واجهة ولا مؤقّت.
// كل الأوقات تُحسب من لحظات محفوظة (بداية، إيقاف، استئناف)، لا من عدّ الثواني، فتبقى
// صحيحة في الخلفية وبعد النوم أو إغلاق التطبيق.
import 'dart:math' as math;

import '../l10n/app_language.dart';

/// حدّ الأمان الوحيد: عند 3 ساعات دراسة تتوقف الجلسة وتُحفظ كلها (نفس حدّ الخادم).
const Duration focusLimit = Duration(hours: 3);

/// أقل من دقيقة لا يُحفَظ.
const int focusMinSavedSeconds = 60;

const Duration focusBreakLength = Duration(minutes: 5);

/// الهدف الاختياري بالدقائق (نفس حدود الخادم).
abstract final class FocusGoal {
  static const List<int> presets = [25, 50];
  static const int min = 5;
  static const int max = 180;
  static const int step = 5;
}

class FocusSession {
  FocusSession({
    required this.id,
    required this.startedAt,
    this.accumulatedMs = 0,
    this.runningSince,
    DateTime? lastActiveAt,
    this.goalMinutes,
    this.goalReached = false,
    this.breakEnds,
  }) : lastActiveAt = lastActiveAt ?? startedAt;

  final String id; // UUID: مفتاح عدم التكرار على الخادم
  final DateTime startedAt;
  int accumulatedMs; // ما دُرس قبل [runningSince]
  DateTime? runningSince; // null = متوقفة مؤقتًا
  DateTime lastActiveAt; // آخر لحظة دراسة: نهاية الجلسة على الخادم
  int? goalMinutes; // null = بلا هدف
  bool goalReached; // نُبّه عليه (أو كان محقَّقًا عند اختياره)
  DateTime? breakEnds; // في استراحة: الجلسة متوقفة مؤقتًا

  bool get running => runningSince != null;

  int activeMs(DateTime now) {
    final since = runningSince;
    final run = since == null ? 0 : math.max(0, now.difference(since).inMilliseconds);
    return math.min(focusLimit.inMilliseconds, accumulatedMs + run);
  }

  int activeSeconds(DateTime now) => activeMs(now) ~/ 1000;

  bool atLimit(DateTime now) => activeMs(now) >= focusLimit.inMilliseconds;

  bool atGoal(DateTime now) {
    final goal = goalMinutes;
    return goal != null && activeMs(now) >= goal * 60000;
  }

  void pauseAt(DateTime at) {
    final since = runningSince;
    if (since == null) return;
    final total = activeMs(at);
    lastActiveAt = since.add(Duration(milliseconds: total - accumulatedMs));
    accumulatedMs = total;
    runningSince = null;
  }

  void resumeAt(DateTime at) {
    breakEnds = null;
    runningSince ??= at;
  }

  /// نهاية الجلسة كما تُرسل: آخر لحظة دراسة، ولا تقلّ عن البداية + وقت الدراسة
  /// (إن تراجعت ساعة الجهاز أثناء الجلسة).
  DateTime get endedAt {
    final least = startedAt.add(Duration(milliseconds: accumulatedMs));
    return lastActiveAt.isBefore(least) ? least : lastActiveAt;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'started': startedAt.toUtc().toIso8601String(),
        'ms': accumulatedMs,
        'last': lastActiveAt.toUtc().toIso8601String(),
        if (runningSince != null) 'running': runningSince!.toUtc().toIso8601String(),
        if (goalMinutes != null) 'goal': goalMinutes,
        if (goalReached) 'reached': true,
        if (breakEnds != null) 'break': breakEnds!.toUtc().toIso8601String(),
      };

  /// null إن كان المحفوظ ناقصًا أو تالفًا.
  static FocusSession? fromJson(Object? j) {
    if (j is! Map) return null;
    DateTime? at(String key) => j[key] is String ? DateTime.tryParse(j[key] as String) : null;
    final started = at('started');
    if (j['id'] is! String || started == null) return null;
    return FocusSession(
      id: j['id'] as String,
      startedAt: started,
      accumulatedMs: j['ms'] is num ? (j['ms'] as num).toInt() : 0,
      lastActiveAt: at('last'),
      runningSince: at('running'),
      goalMinutes: j['goal'] is num ? (j['goal'] as num).toInt().clamp(FocusGoal.min, FocusGoal.max) : null,
      goalReached: j['reached'] == true,
      breakEnds: at('break'),
    );
  }

  /// جسم POST /students/me/focus-sessions (بعد الإيقاف).
  Map<String, dynamic> toRequest() => {
        'client_id': id,
        'kind': 'in_app',
        if (goalMinutes != null) 'planned_seconds': goalMinutes! * 60,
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
  FocusResult({required this.id, required this.activeSeconds, required this.status, this.limitReached = false});
  final String id;
  final int activeSeconds;
  final bool limitReached; // توقفت وحدها عند 3 ساعات
  FocusSaveStatus status;
  int? totalSeconds;
  List<CityName> newItems = const [];
  List<CityName> newCities = const [];
  String? refusal; // رسالة الخادم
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
