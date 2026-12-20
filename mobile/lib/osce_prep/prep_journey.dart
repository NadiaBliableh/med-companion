// رحلة الدرس: ترتيب الشاشات (شاشة واحدة لكل فكرة) وربط الأسئلة بأقسامها.
// منطق خالص بلا واجهة: يُختبر مباشرة، وتستعمله شاشة الدرس كما هو.
import 'prep_activities.dart';
import 'prep_models.dart';

enum PrepStepKind {
  scenario,
  pre,
  objectives,
  content, // شاشة من قسم مرقّم
  checkpoint, // سؤال التحقق الوحيد للقسم
  order, // نشاط «رتّب الخطوات»
  spot, // نشاط «اكتشاف الخطأ»
  examiner, // أسئلة الممتحنين في النجاح
  mistakes, // أخطاء الطلاب الحقيقية
  keyPoints,
  quiz, // سؤال من الكويز النهائي
  viva, // نشاط «أسئلة الممتحن»
  result,
}

/// أقصى عدد بنود في شاشة واحدة: نقاط قصيرة، أو خطوات لها تفصيل.
const int prepMaxBullets = 5;
const int prepMaxSteps = 4;

/// خطوة في رحلة الدرس. [id] ثابت: به تُحفظ الإجابة وبه مفتاح الشاشة.
class PrepJourneyStep {
  const PrepJourneyStep(
    this.kind,
    this.id, {
    this.section,
    this.question,
    this.page = 0,
    this.pages = 1,
    this.group,
    this.texts = const [],
    this.steps = const [],
    this.offset = 0,
    this.examiner = const [],
    this.lastOfSection = false,
  });

  final PrepStepKind kind;
  final String id;
  final String? section; // القسم المرقّم الذي تتبعه الشاشة أو السؤال
  final PrepQuestion? question;
  final int page; // ترتيب الشاشة داخل قسمها (من صفر)
  final int pages; // عدد شاشات المحتوى في القسم
  final PrepGroup? group; // مجموعة التاريخ المرضي المعروضة
  final List<PrepText> texts; // نقاط هذه الشاشة
  final List<PrepStep> steps; // خطوات هذه الشاشة (فحص أو فحوصات)
  final int offset; // رقم أول خطوة في الشاشة ضمن القسم كله
  final List<PrepExaminerQuestion> examiner;
  final bool lastOfSection; // آخر شاشة محتوى في القسم: تحتها «للتعمق»

  bool get isQuestion => question != null;
}

/// رقم القسم المعروض (1–4)، أو صفر لغير الأقسام المرقّمة.
int prepSectionNumber(String? section) =>
    section == null ? 0 : prepSectionIds.indexOf(section) + 1;

List<PrepJourneyStep> _contentSteps(PrepLesson lesson, String section) {
  final raw = <PrepJourneyStep>[];
  switch (section) {
    case 'history':
      for (final g in lesson.history) {
        final parts = prepChunks(g.items, prepMaxBullets);
        for (var p = 0; p < parts.length; p++) {
          raw.add(PrepJourneyStep(PrepStepKind.content,
              'history-${g.id}${p == 0 ? '' : '-${p + 1}'}',
              section: section, group: g, texts: parts[p], page: p, pages: parts.length));
        }
      }
    case 'examination' || 'investigations':
      final all = section == 'examination' ? lesson.examination : lesson.investigations;
      var offset = 0;
      for (final part in prepChunks(all, prepMaxSteps)) {
        raw.add(PrepJourneyStep(PrepStepKind.content, '$section-${raw.length + 1}',
            section: section, steps: part, offset: offset));
        offset += part.length;
      }
    default:
      for (final part in prepChunks(lesson.pitfalls, prepMaxBullets)) {
        raw.add(PrepJourneyStep(PrepStepKind.content, '$section-${raw.length + 1}',
            section: section, texts: part));
      }
  }
  // الترقيم داخل القسم كله (2/5)، وآخر شاشة تحمل «للتعمق».
  return [
    for (var i = 0; i < raw.length; i++)
      PrepJourneyStep(raw[i].kind, raw[i].id,
          section: section,
          group: raw[i].group,
          texts: raw[i].texts,
          steps: raw[i].steps,
          offset: raw[i].offset,
          page: i,
          pages: raw.length,
          lastOfSection: i == raw.length - 1),
  ];
}

/// ترتيب الرحلة: السيناريو، السؤال الافتتاحي، الأهداف، ثم كل قسم مرقّم بشاشاته
/// وسؤال تحققه (وبعد الفحص «رتّب الخطوات»، وبعد الأخطاء «اكتشاف الخطأ»)، ثم أسئلة
/// الممتحنين، أهم النقاط، الكويز النهائي، «أسئلة الممتحن» بالعدّاد، والنتيجة.
List<PrepJourneyStep> prepJourney(PrepLesson lesson) {
  final steps = <PrepJourneyStep>[
    const PrepJourneyStep(PrepStepKind.scenario, 'scenario'),
    if (lesson.preQuestion != null)
      PrepJourneyStep(PrepStepKind.pre, 'pre', question: lesson.preQuestion),
    if (lesson.objectives.isNotEmpty) const PrepJourneyStep(PrepStepKind.objectives, 'objectives'),
  ];
  for (final section in prepSectionIds) {
    steps.addAll(_contentSteps(lesson, section));
    final check = lesson.checkpointFor(section);
    if (check != null) {
      steps.add(PrepJourneyStep(PrepStepKind.checkpoint, 'check-$section',
          section: section, question: check));
    }
    if (section == 'examination' && lesson.orderSteps.length > 1) {
      steps.add(const PrepJourneyStep(PrepStepKind.order, 'order', section: 'examination'));
    }
    if (section == 'pitfalls' && lesson.spot != null) {
      steps.add(const PrepJourneyStep(PrepStepKind.spot, 'spot', section: 'pitfalls'));
    }
  }
  final examiner = lesson.examiner;
  if (examiner != null) {
    final parts = prepChunks(examiner.questions, prepMaxBullets);
    for (var p = 0; p < parts.length; p++) {
      steps.add(PrepJourneyStep(PrepStepKind.examiner, 'examiner-${p + 1}',
          examiner: parts[p], page: p, pages: parts.length));
    }
    if (examiner.mistakes.isNotEmpty) {
      steps.add(PrepJourneyStep(PrepStepKind.mistakes, 'examiner-mistakes',
          texts: examiner.mistakes));
    }
  }
  if (lesson.keyPoints.isNotEmpty) {
    steps.add(const PrepJourneyStep(PrepStepKind.keyPoints, 'key-points'));
  }
  for (final q in lesson.quiz) {
    steps.add(PrepJourneyStep(PrepStepKind.quiz, 'quiz-${q.id}', section: q.section, question: q));
  }
  if (examiner != null && examiner.questions.isNotEmpty) {
    steps.add(const PrepJourneyStep(PrepStepKind.viva, 'viva'));
  }
  steps.add(const PrepJourneyStep(PrepStepKind.result, 'result'));
  return steps;
}

/// موضع أول شاشة في القسم [section] (لرابط «مراجعة القسم»)، أو -1 إن لم يوجد.
int prepSectionStart(List<PrepJourneyStep> steps, String? section) => section == null
    ? -1
    : steps.indexWhere((s) => s.kind == PrepStepKind.content && s.section == section);

/// أسئلة بلا قسم صالح أو أقسام بلا سؤال تحقق واحد بالضبط: قائمة فارغة = سليم.
List<String> prepQuestionProblems(PrepLesson lesson) {
  final problems = <String>[];
  for (final q in [...lesson.checkpoints, ...lesson.quiz]) {
    if (!prepSectionIds.contains(q.section)) {
      problems.add('${q.id}: unknown section "${q.section}"');
    }
  }
  for (final section in prepSectionIds) {
    final n = lesson.checkpoints.where((q) => q.section == section).length;
    if (n != 1) problems.add('$section: $n checkpoint questions');
  }
  final steps = prepJourney(lesson);
  for (final q in lesson.quiz) {
    if (prepSectionStart(steps, q.section) < 0) {
      problems.add('${q.id}: section "${q.section}" has no screen to review');
    }
  }
  return problems;
}
