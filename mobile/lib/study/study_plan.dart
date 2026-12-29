// خطة اليوم (دالة خالصة): ثلاث كتل — مراجعات مستحقة (حدّها 20)، مجال ضعيف واحد (5 بطاقات
// + رابط درس OSCE Prep أو المحطة)، وموضوع جديد واحد (أول بطاقة لم تُرَ بترتيب المنهج).
// وضع موعد الامتحان: سقف الفواصل، سقف البطاقات الجديدة، وآخر يومين مراجعة ومحطة تجريبية فقط.
import 'card_bank.dart';
import 'leitner.dart';
import 'local_weak_areas.dart';
import 'quiz_builder.dart';
import 'study_store.dart';

const int planDueCap = 20;
const int planWeakCards = 5;

class StudyPlan {
  const StudyPlan({
    required this.today,
    required this.params,
    required this.due,
    required this.dueTotal,
    required this.poolSize,
    required this.seenCount,
    required this.newAllowed,
    this.exam,
    this.weak,
    this.weakCards = const [],
    this.weakHasCards = false,
    this.newTopic,
  });

  final int today;
  final QuizParams params; // معاملات الاختبار لهذا اليوم
  final ExamMode? exam;
  final List<StudyCard> due; // حتى [planDueCap]
  final int dueTotal;
  final WeakArea? weak;
  final List<StudyCard> weakCards;
  final bool weakHasCards; // false = التواصل/السلامة ⇒ «تدريب على المحطة مرة أخرى»
  final StudyCard? newTopic;
  final int poolSize;
  final int seenCount;
  final int newAllowed; // بطاقات جديدة مسموح بها اليوم (وضع الامتحان)

  bool get finalDays => exam?.finalDays ?? false;
}

/// معاملات الاختبار من الحالة: النطاق، الطول، الامتحان، أعلى مجال ضعيف، مستوى ABG.
QuizParams quizParamsFor(StudyState state, List<WeakArea> weak, int today) => QuizParams(
      today: today,
      scope: state.scope,
      length: state.length,
      exam: state.exam(today),
      weak: weak.isEmpty ? null : weak.first.key,
      abgLevel: state.abg.level,
      newIntroducedToday: state.newIntroducedOn(today),
    );

StudyPlan buildStudyPlan({
  required CardBank bank,
  required StudyState state,
  required List<WeakArea> weakAreas,
  required int today,
  required int seed,
}) {
  final params = quizParamsFor(state, weakAreas, today);
  final pool = studyPool(bank, params);
  final due = dueCards(pool, state.leitner, today, seed);
  final newAllowed = allowedNewToday(pool, state.leitner, params);

  // أعلى مجال ضعيف ضمن النطاق (التواصل/السلامة يُعرض بلا بطاقات)
  WeakArea? weak;
  for (final a in weakAreas) {
    if (state.scope.systems.isEmpty || state.scope.systems.contains(a.key.system)) {
      weak = a;
      break;
    }
  }
  var weakCards = <StudyCard>[];
  var hasCards = false;
  if (weak != null) {
    int order(StudyCard a, StudyCard b) {
      final ba = state.leitner[a.id]?.box ?? 99, bb = state.leitner[b.id]?.box ?? 99;
      if (ba != bb) return ba.compareTo(bb);
      final k = studyKey(seed, a.id).compareTo(studyKey(seed, b.id));
      return k != 0 ? k : a.id.compareTo(b.id);
    }

    weakCards = [for (final c in pool) if (matchesWeak(c, weak.key)) c]..sort(order);
    hasCards = weakCards.isNotEmpty;
    if (!hasCards) {
      weakCards = [for (final c in pool) if (matchesWeak(c, weak.key, systemOnly: true)) c]..sort(order);
    }
    weakCards = weakCards.take(planWeakCards).toList();
  }

  StudyCard? newTopic;
  if (newAllowed > 0) {
    for (final c in pool) {
      // بطاقات مختبر أُنهي للتو ليست «موضوعًا جديدًا»؛ تدخل المراجعة كبطاقات جديدة.
      if (!state.leitner.seen(c.id) && !bank.afterFinish.contains(c.lessonId)) {
        newTopic = c;
        break;
      }
    }
  }

  return StudyPlan(
    today: today,
    params: params,
    exam: params.exam,
    due: due.take(planDueCap).toList(),
    dueTotal: due.length,
    weak: weak,
    weakCards: weakCards,
    weakHasCards: hasCards,
    newTopic: newTopic,
    poolSize: pool.length,
    seenCount: pool.where((c) => state.leitner.seen(c.id)).length,
    newAllowed: newAllowed,
  );
}
