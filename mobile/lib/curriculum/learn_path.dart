// ترتيب «تعلّم»: سنة الطالب، ما يكمله الآن، والخطوة التالية بعد كل درس. دوال خالصة فوق
// المنهج (spiral.json) والتقدّم المحفوظ على الجهاز؛ لا شبكة ولا واجهة.
import 'learn_kind.dart';
import 'spiral_models.dart';

/// سنة المنهج لقيمة الملف الشخصي (year_1 … year_6، و intern = السادسة). غير معروفة ⇒ null.
SpiralYear? learnYearFor(SpiralCurriculum c, String? studyYear) {
  final number = studyYear == 'intern'
      ? 6
      : (studyYear != null && studyYear.startsWith('year_') ? int.tryParse(studyYear.substring(5)) : null);
  if (number == null || number < 1 || number > c.years.length) return null;
  return c.years[number - 1];
}

/// رابط داخل مادته.
class LearnItem {
  const LearnItem(this.subject, this.link);
  final SpiralSubject subject;
  final SpiralLink link;
}

/// مواد السنة المتاحة، بترتيب الملف.
List<SpiralSubject> learnOpenSubjects(SpiralCurriculum c, SpiralYear year) =>
    [for (final s in c.subjectsOf(year)) if (s.available) s];

/// عدد مواد السنة التي لم تُفتح بعد («قريبًا»).
int learnSoonCount(SpiralCurriculum c, SpiralYear year) => c.subjectsOf(year).where((s) => !s.available).length;

/// أين يقع درس (بمفتاحه في مخزن التقدّم) في المنهج. [subjectId] يُفضَّل إن كان الدرس فيه.
LearnItem? learnLocate(SpiralCurriculum c, String progressId, {String? subjectId}) {
  LearnItem? first;
  for (final s in c.subjects) {
    for (final l in s.links) {
      if (l.progressId != progressId) continue;
      if (s.id == subjectId) return LearnItem(s, l);
      first ??= LearnItem(s, l);
    }
  }
  return first;
}

/// بقي في هذا الرابط شيء: درس لم يُنهَ، أو تدريب/نموذج/محطات لم تُفتح بعد.
bool learnPending(SpiralLink l, SpiralLocalProgress p) =>
    l.finishable ? !p.isFinished(l) : p.stateOf(l) == LearnState.fresh;

/// مادة انتهت كل دروسها (ولها درس واحد على الأقل).
bool learnSubjectFinished(SpiralSubject s, SpiralLocalProgress p) {
  final lessons = s.links.where((l) => l.finishable);
  return lessons.isNotEmpty && lessons.every(p.isFinished);
}

enum LearnContinueKind { resume, start, yearDone, none }

/// بطاقة «المتابعة من حيث توقفت».
class LearnContinue {
  const LearnContinue(this.kind, {this.item, this.year, this.nextYear});
  final LearnContinueKind kind;
  final LearnItem? item; // resume / start
  final SpiralYear? year; // yearDone: السنة التي انتهت
  final SpiralYear? nextYear; // yearDone: السنة المقترحة (null بعد السادسة)
}

/// بالترتيب: آخر درس أو مختبر فُتح ولم يُنهَ؛ ثم أول درس غير منتهٍ في سنة الطالب؛ ثم اقتراح السنة
/// التالية إن انتهت دروس السنة كلها. سنة بلا دروس (تدريب ومحطات فقط): أول وجهة فيها.
LearnContinue learnContinue(SpiralCurriculum c, SpiralYear? year, SpiralLocalProgress p) {
  LearnItem? last;
  var lastAt = -1;
  for (final s in c.subjects) {
    for (final l in s.links) {
      final at = l.finishable && !p.isFinished(l) ? p.openedAt(l) : null;
      if (at != null && at > lastAt) {
        last = LearnItem(s, l);
        lastAt = at;
      }
    }
  }
  if (last != null) return LearnContinue(LearnContinueKind.resume, item: last);
  if (year == null) return const LearnContinue(LearnContinueKind.none);

  final open = learnOpenSubjects(c, year);
  var lessons = 0;
  for (final s in open) {
    for (final l in s.links) {
      if (!l.finishable) continue;
      lessons++;
      if (!p.isFinished(l)) return LearnContinue(LearnContinueKind.start, item: LearnItem(s, l));
    }
  }
  if (lessons > 0) {
    final next = year.number < c.years.length ? c.years[year.number] : null;
    return LearnContinue(LearnContinueKind.yearDone, year: year, nextYear: next);
  }
  for (final s in open) {
    if (s.links.isNotEmpty) return LearnContinue(LearnContinueKind.start, item: LearnItem(s, s.links.first));
  }
  return const LearnContinue(LearnContinueKind.none);
}

enum LearnNextKind { item, subject, allSubjects }

/// الخطوة التالية بعد إنهاء درس.
class LearnNext {
  const LearnNext.item(LearnItem this.item)
      : kind = LearnNextKind.item,
        subject = null;
  const LearnNext.subject(SpiralSubject this.subject)
      : kind = LearnNextKind.subject,
        item = null;
  const LearnNext.allSubjects()
      : kind = LearnNextKind.allSubjects,
        item = null,
        subject = null;

  final LearnNextKind kind;
  final LearnItem? item;
  final SpiralSubject? subject;
}

/// القاعدة بالترتيب: التالي غير المنتهي في المادة نفسها (بعد الدرس، ثم ما قبله)؛ ثم المادة التالية
/// في السنة نفسها التي بقي فيها شيء (بعد المادة، ثم ما قبلها)؛ ثم «كل المواد».
/// الدرس الحالي يُعَدّ منتهيًا حتى لو لم يُحفظ إنهاؤه بعد.
LearnNext learnNext(SpiralCurriculum c, LearnItem current, SpiralLocalProgress p) {
  bool pending(SpiralLink l) => !l.sameTarget(current.link) && learnPending(l, p);

  final links = current.subject.links;
  final at = links.indexOf(current.link);
  for (final l in [...links.skip(at + 1), ...links.take(at < 0 ? 0 : at)]) {
    if (pending(l)) return LearnNext.item(LearnItem(current.subject, l));
  }
  final subjects = learnOpenSubjects(c, current.subject.year);
  final si = subjects.indexOf(current.subject);
  for (final s in [...subjects.skip(si + 1), ...subjects.take(si < 0 ? 0 : si)]) {
    if (s.links.any(pending)) return LearnNext.subject(s);
  }
  return const LearnNext.allSubjects();
}
