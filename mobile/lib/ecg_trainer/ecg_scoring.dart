// منطق التصحيح: Dart صافٍ بلا widgets، فيُختبر وحده.
import 'ecg_models.dart';

/// إجابة الطالب على تمرين واحد بعد التصحيح. تُحفظ محليًا (آخر محاولة لكل تمرين).
class EcgAttempt {
  const EcgAttempt({
    required this.exerciseId,
    required this.hrAnswer,
    required this.rhythmAnswer,
    required this.hrCorrect,
    required this.rhythmCorrect,
  });

  final String exerciseId;
  final double hrAnswer;
  final EcgRhythm rhythmAnswer;
  final bool hrCorrect;
  final bool rhythmCorrect;

  /// نقطة للمعدل ونقطة للنظم.
  int get score => (hrCorrect ? 1 : 0) + (rhythmCorrect ? 1 : 0);
  bool get allCorrect => hrCorrect && rhythmCorrect;

  Map<String, dynamic> toJson() => {
        'id': exerciseId,
        'hr': hrAnswer,
        'rhythm': rhythmAnswer.code,
        'hr_ok': hrCorrect,
        'rhythm_ok': rhythmCorrect,
      };

  factory EcgAttempt.fromJson(Map<String, dynamic> j) => EcgAttempt(
        exerciseId: j['id'] as String,
        hrAnswer: (j['hr'] as num).toDouble(),
        rhythmAnswer: EcgRhythm.fromCode(j['rhythm']),
        hrCorrect: j['hr_ok'] as bool,
        rhythmCorrect: j['rhythm_ok'] as bool,
      );
}

class EcgScoring {
  const EcgScoring({this.hrToleranceBpm = defaultHrTolerance});

  /// المعدل صحيح إذا كان ضمن ±10 نبضة/دقيقة من المعدل الحقيقي (قرار الفريق في المهمة:
  /// طريقة 300 ÷ المربعات الكبيرة تقرّب إلى مربع كامل، وعند 75 نبضة فرق مربع واحد ≈ 15).
  static const double defaultHrTolerance = 10;
  static const double maxPlausibleHr = 400;

  final double hrToleranceBpm;

  bool hrCorrect(double answer, double truth) =>
      (answer - truth).abs() <= hrToleranceBpm + 1e-9; // الحدّ نفسه صحيح

  bool rhythmCorrect(EcgRhythm answer, EcgRhythm truth) => answer == truth;

  EcgAttempt grade(EcgExercise e, double hrAnswer, EcgRhythm rhythmAnswer) => EcgAttempt(
        exerciseId: e.id,
        hrAnswer: hrAnswer,
        rhythmAnswer: rhythmAnswer,
        hrCorrect: hrCorrect(hrAnswer, e.hrTrue),
        rhythmCorrect: rhythmCorrect(rhythmAnswer, e.rhythm),
      );

  /// يقرأ رقم المعدل كما يكتبه الطالب: أرقام عربية أو هندية، فاصلة عشرية «٫» أو «,».
  /// null إذا لم يكن رقمًا موجبًا معقولًا.
  static double? parseHeartRate(String raw) {
    final buf = StringBuffer();
    for (final c in raw.trim().runes) {
      if (c >= 0x0660 && c <= 0x0669) {
        buf.writeCharCode(0x30 + c - 0x0660); // ٠-٩
      } else if (c >= 0x06F0 && c <= 0x06F9) {
        buf.writeCharCode(0x30 + c - 0x06F0); // ۰-۹
      } else if (c == 0x066B || c == 0x2C) {
        buf.write('.'); // ٫ أو ,
      } else {
        buf.writeCharCode(c);
      }
    }
    final v = double.tryParse(buf.toString());
    if (v == null || v.isNaN || v <= 0 || v > maxPlausibleHr) return null;
    return v;
  }
}

/// دقة نوع نظم واحد: كم تمرينًا حُلّ، وكم مرة كان النظم صحيحًا والمعدل صحيحًا.
class EcgRhythmStats {
  EcgRhythmStats(this.rhythm);
  final EcgRhythm rhythm;
  int total = 0;
  int attempted = 0;
  int rhythmCorrect = 0;
  int hrCorrect = 0;

  /// نسبة اختيار النظم الصحيح من المحاولات (null قبل أي محاولة).
  double? get rhythmAccuracy => attempted == 0 ? null : rhythmCorrect / attempted;
}

/// ملخّص كل التمارين من المحاولات المحفوظة.
class EcgSummary {
  EcgSummary._(this.exercises, this.attempts, this.byRhythm, this.wrong);

  factory EcgSummary.of(List<EcgExercise> exercises, Map<String, EcgAttempt> attempts) {
    final byRhythm = {for (final r in EcgRhythm.values) r: EcgRhythmStats(r)};
    final wrong = <EcgExercise>[];
    for (final e in exercises) {
      final s = byRhythm[e.rhythm]!..total += 1;
      final a = attempts[e.id];
      if (a == null) continue;
      s.attempted += 1;
      if (a.rhythmCorrect) s.rhythmCorrect += 1;
      if (a.hrCorrect) s.hrCorrect += 1;
      if (!a.allCorrect) wrong.add(e);
    }
    return EcgSummary._(exercises, Map.unmodifiable(attempts), byRhythm, wrong);
  }

  final List<EcgExercise> exercises;
  final Map<String, EcgAttempt> attempts;
  final Map<EcgRhythm, EcgRhythmStats> byRhythm;
  final List<EcgExercise> wrong; // فيه خطأ في المعدل أو النظم

  int get done => exercises.where((e) => attempts.containsKey(e.id)).length;
  bool get allDone => exercises.isNotEmpty && done == exercises.length;
  int get score => exercises.fold(0, (s, e) => s + (attempts[e.id]?.score ?? 0));
  int get maxScore => exercises.length * 2;
}
