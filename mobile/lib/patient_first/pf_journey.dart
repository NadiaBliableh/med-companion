// رحلة درس «المريض أولًا»: الخطوات بترتيبها، وشرط فتح «التالي» في كل خطوة (كود Dart صافٍ).
// التقدّم يُحفظ في نفس مخزن دروس OSCE Prep ([PrepLessonProgress]) حتى ترى خطة الدراسة
// إجابات الكويز (المفتاح `quiz-<id>`) والمنهج الحلزوني علامة «تم البدء» بلا كود إضافي.
// لا وقت ولا علامات: اللغز لا يُصحَّح، و«لماذا؟» تقييم ذاتي.
import '../osce_prep/prep_progress.dart';
import 'pf_models.dart';

/// نوع الشاشة. نوع جديد: أضف القيمة هنا، ومرحلتها في [stage]، وموضعها في [pfJourney]، وشرط
/// إكمالها في [pfStepDone]، وشاشتها في pf_lesson_screen.dart (_body و _lockedHint، و_modelFor
/// إن كان يعرض النموذج). كل الـswitch بلا فرع افتراضي، فالمحلّل يدلّ على ما نقص.
enum PfStepKind {
  puzzle(PfStage.puzzle),
  explore(PfStage.explore),
  card(PfStage.learn),
  why(PfStage.explain),
  compare(PfStage.compare),
  quiz(PfStage.practice),
  finish(PfStage.summary);

  const PfStepKind(this.stage);
  final PfStage stage;
}

/// المرحلة كما يراها الطالب بجانب شريط التقدّم.
enum PfStage { puzzle, explore, learn, explain, compare, practice, summary }

class PfStep {
  const PfStep(this.kind, this.id, [this.index = 0]);
  final PfStepKind kind;

  /// id الشاشة (يُحفظ في last_step). الكويز: `quiz-<id>` كما في دروس OSCE Prep.
  final String id;
  final int index; // ترتيب البطاقة أو السؤال داخل نوعه
}

/// أقل عدد أحرف في إجابة «لماذا؟» قبل كشف النقاط (التزام حقيقي، لا حرف واحد).
const int pfWhyMinChars = 20;

/// مفاتيح التقدّم.
const String pfPuzzleKey = 'puzzle'; // answers: الخيار المثبَّت
const String pfWhyTextKey = 'why'; // texts: ما كتبه الطالب
const String pfWhyRevealedKey = 'why-revealed'; // answers: 1 بعد كشف النقاط
const String pfWhyRatingKey = 'why-rating'; // answers: 0 عرفتها / 1 جزئيًا / 2 لم أعرفها
const String pfCompareCheckedKey = 'compare-checked'; // answers: 1 بعد «تحقق»

String pfExploreKey(String structureId) => 'explore:$structureId'; // checked
String pfCompareKey(String row, String column) => 'compare:$row:$column'; // answers: الخيار
String pfQuizKey(String questionId) => 'quiz-$questionId'; // answers: الخيار

List<PfStep> pfJourney(PfLesson l) => [
      const PfStep(PfStepKind.puzzle, 'puzzle'),
      const PfStep(PfStepKind.explore, 'explore'),
      for (var i = 0; i < l.cards.length; i++) PfStep(PfStepKind.card, 'card-${l.cards[i].id}', i),
      const PfStep(PfStepKind.why, 'why'),
      const PfStep(PfStepKind.compare, 'compare'),
      for (var i = 0; i < l.quiz.length; i++) PfStep(PfStepKind.quiz, pfQuizKey(l.quiz[i].id), i),
      const PfStep(PfStepKind.finish, 'finish'),
    ];

bool pfPuzzleCommitted(PrepLessonProgress p) => p.answers.containsKey(pfPuzzleKey);

int pfFoundCount(PfLesson l, PrepLessonProgress p) =>
    l.explore.structures.where((s) => p.checked.contains(pfExploreKey(s.id))).length;

/// المهمة الحالية في الاستكشاف: أول بنية لم تُحدَّد بعد. null = وُجدت كلها.
PfStructure? pfExploreTask(PfLesson l, PrepLessonProgress p) {
  for (final s in l.explore.structures) {
    if (!p.checked.contains(pfExploreKey(s.id))) return s;
  }
  return null;
}

/// بعد هذا العدد من المحاولات يظهر زر «إظهار».
const int pfTriesBeforeShow = 2;

bool pfWhyRevealed(PrepLessonProgress p) => p.answers[pfWhyRevealedKey] == 1;

bool pfCompareFilled(PfLesson l, PrepLessonProgress p) => l.compare.fillRows
    .every((r) => l.compare.columns.every((c) => p.answers.containsKey(pfCompareKey(r.id, c.id))));

bool pfCompareChecked(PrepLessonProgress p) => p.answers[pfCompareCheckedKey] == 1;

int pfQuizCorrect(PfLesson l, PrepLessonProgress p) =>
    l.quiz.where((q) => p.answers[pfQuizKey(q.id)] == q.answer).length;

/// هل أنهى الطالب ما تطلبه الخطوة (فيُفتح «التالي»)؟
bool pfStepDone(PfLesson l, PfStep s, PrepLessonProgress p) => switch (s.kind) {
      PfStepKind.puzzle => pfPuzzleCommitted(p),
      PfStepKind.explore => pfFoundCount(l, p) == l.explore.structures.length,
      PfStepKind.card => true,
      PfStepKind.why => pfWhyRevealed(p) && p.answers.containsKey(pfWhyRatingKey),
      PfStepKind.compare => pfCompareChecked(p),
      PfStepKind.quiz => p.answers.containsKey(s.id),
      PfStepKind.finish => true,
    };

/// أبعد خطوة يُسمح بفتحها: أول خطوة لم تكتمل (لا قفز فوق خطوة مقفلة).
int pfReachable(PfLesson l, List<PfStep> steps, PrepLessonProgress p) {
  for (var i = 0; i < steps.length; i++) {
    if (!pfStepDone(l, steps[i], p)) return i;
  }
  return steps.length - 1;
}
