// جدولة المراجعة: Leitner بخمسة صناديق، فواصلها 1/2/4/8/16 يومًا (معاملات تصميم قابلة للضبط،
// لا أرقام من مصدر). حساب بالأعداد الصحيحة فقط، والأيام أيام تقويم محلية (لا ساعات)، فلا
// مشكلة حول منتصف الليل أو تغيير التوقيت الصيفي. خلف واجهة [StudyScheduler] ليمكن استبداله
// لاحقًا (مثلًا FSRS) من سجل المراجعات نفسه.
import 'dart:math' as math;

/// رقم يوم تقويمي محلي: نفس الرقم لكل لحظات اليوم المحلي نفسه (00:00:00 حتى 23:59:59).
/// يُحسب من السنة/الشهر/اليوم فقط، فلا يتأثر بالتوقيت الصيفي.
int studyDay(DateTime t) {
  final l = t.isUtc ? t.toLocal() : t;
  return DateTime.utc(l.year, l.month, l.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
}

/// اليوم بصيغة YYYY-MM-DD (للتخزين وللعرض).
String studyDayIso(int day) {
  final d = DateTime.fromMillisecondsSinceEpoch(day * Duration.millisecondsPerDay, isUtc: true);
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// يقرأ YYYY-MM-DD. null إن لم يكن تاريخًا صحيحًا.
int? parseStudyDay(Object? s) {
  if (s is! String) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
  if (m == null) return null;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final dt = DateTime.utc(y, mo, d);
  if (dt.year != y || dt.month != mo || dt.day != d) return null;
  return dt.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
}

/// حالة بطاقة واحدة: صندوقها (1–5) ويوم استحقاقها.
class LeitnerEntry {
  const LeitnerEntry(this.box, this.due);
  final int box;
  final int due; // studyDay

  bool isDue(int today) => due <= today;

  List<Object> toJson() => [box, studyDayIso(due)];

  static LeitnerEntry? fromJson(Object? j) {
    if (j is! List || j.length != 2 || j[0] is! num) return null;
    final box = (j[0] as num).toInt();
    final due = parseStudyDay(j[1]);
    if (due == null || box < 1 || box > Leitner.boxes) return null;
    return LeitnerEntry(box, due);
  }

  @override
  bool operator ==(Object other) => other is LeitnerEntry && other.box == box && other.due == due;

  @override
  int get hashCode => Object.hash(box, due);

  @override
  String toString() => 'LeitnerEntry(box $box, due ${studyDayIso(due)})';
}

abstract class StudyScheduler {
  /// الحالة بعد مراجعة. [prev] null = بطاقة جديدة. [maxGap] سقف الفاصل (وضع موعد الامتحان).
  LeitnerEntry review(LeitnerEntry? prev, {required bool correct, required int today, int? maxGap});
}

class Leitner implements StudyScheduler {
  const Leitner();

  static const int boxes = 5;

  /// فاصل كل صندوق بالأيام (الصندوق 1 = يوم واحد).
  static const List<int> gaps = [1, 2, 4, 8, 16];

  static int gapOf(int box) => gaps[box.clamp(1, boxes) - 1];

  /// صحيح ⇒ صندوق أعلى (بطاقة جديدة ⇒ 2، الخامس يبقى 5). خطأ ⇒ الصندوق 1.
  /// الاستحقاق = اليوم + فاصل الصندوق الجديد، بحدّ [maxGap] إن وُجد (أقلّه يوم).
  @override
  LeitnerEntry review(LeitnerEntry? prev, {required bool correct, required int today, int? maxGap}) {
    final box = correct ? math.min((prev?.box ?? 1) + 1, boxes) : 1;
    var gap = gapOf(box);
    if (maxGap != null) gap = math.min(gap, math.max(1, maxGap));
    return LeitnerEntry(box, today + gap);
  }
}

/// حالة Leitner لكل البطاقات: {card_id: entry}. البطاقة غير الموجودة في البنك
/// (درس أُعيد ترقيمه أو حُذف) تُعامل كمتقاعدة: لا تُعرض، وتبقى في السجل.
class LeitnerState {
  LeitnerState([Map<String, LeitnerEntry>? entries]) : entries = entries ?? {};
  final Map<String, LeitnerEntry> entries;

  LeitnerEntry? operator [](String id) => entries[id];
  bool seen(String id) => entries.containsKey(id);

  Map<String, dynamic> toJson() => {
        for (final id in entries.keys.toList()..sort()) id: entries[id]!.toJson(),
      };

  factory LeitnerState.fromJson(Object? j) => LeitnerState({
        if (j is Map)
          for (final e in j.entries)
            if (e.key is String && LeitnerEntry.fromJson(e.value) != null)
              e.key as String: LeitnerEntry.fromJson(e.value)!,
      });
}

/// مراجعة واحدة في السجل: id البطاقة وصح/خطأ فقط (بلا أي نص حر).
/// [first] أول مراجعة للبطاقة (لسقف البطاقات الجديدة في اليوم).
class StudyReview {
  const StudyReview({
    required this.cardId,
    required this.correct,
    required this.boxAfter,
    required this.at,
    this.first = false,
  });
  final String cardId;
  final bool correct;
  final int boxAfter;
  final DateTime at; // UTC
  final bool first;

  List<Object> toJson() => [cardId, correct ? 1 : 0, boxAfter, at.toUtc().toIso8601String(), first ? 1 : 0];

  static StudyReview? fromJson(Object? j) {
    if (j is! List || j.length < 4 || j[0] is! String || j[1] is! num || j[2] is! num || j[3] is! String) {
      return null;
    }
    final at = DateTime.tryParse(j[3] as String);
    if (at == null) return null;
    return StudyReview(
      cardId: j[0] as String,
      correct: j[1] == 1,
      boxAfter: (j[2] as num).toInt(),
      at: at.toUtc(),
      first: j.length > 4 && j[4] == 1,
    );
  }
}

/// وضع موعد الامتحان. [daysLeft] = يوم الامتحان − اليوم (0 = يوم الامتحان).
class ExamMode {
  const ExamMode(this.daysLeft);
  final int daysLeft;

  /// null إن لم يُحدَّد موعد، أو إن مرّ.
  static ExamMode? of(int? examDay, int today) =>
      examDay == null || examDay < today ? null : ExamMode(examDay - today);

  /// كل فاصل محدود بنصف الأيام الباقية (أقلّه يوم).
  int get gapCap => math.max(1, daysLeft ~/ 2);

  /// آخر يومين (ويوم الامتحان): مراجعة ومحطة تجريبية واحدة، بلا بطاقات جديدة.
  bool get finalDays => daysLeft <= 2;

  /// بطاقات جديدة في اليوم = ⌈غير المرئية ÷ max(1, الأيام − 2)⌉.
  int newPerDay(int unseen) {
    if (finalDays || unseen <= 0) return 0;
    final d = math.max(1, daysLeft - 2);
    return (unseen + d - 1) ~/ d;
  }
}
