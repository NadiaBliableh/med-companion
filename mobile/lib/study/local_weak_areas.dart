// المجالات الضعيفة: جدول قواعد ثابت (لا LLM). المفتاح = (نظام، قسم)، النافذة آخر 30 يومًا،
// والأوزان معاملات تصميم قابلة للضبط. كل مجال يحمل صفوف الأدلة التي سبّبته («لماذا؟»).
// الحساب بأنصاف النقاط كأعداد صحيحة (score2 = النقاط × 2) فالنتيجة حتمية تمامًا.
//
// القواعد (بالنقاط):
//   بند تقييم OSCE فائت            +1 (حدّه 5 لكل جلسة)     osce_rubric
//   بند حرج فائت                   +3                        osce_critical
//   نقطة probe فائتة               +1 (المعلَّمة «قلتها بكلمات أخرى» ½)
//   ECG نظم خطأ / معدل خطأ         +2 / +1                   ecg_trainer
//   خطوة ABG خاطئة                 +1 (حدّه 5 لكل خطوة)      abg_trainer
//   سؤال Prep خطأ، viva «لم أعرفها» +1                        prep_answer / viva_review
//   بطاقة خطأ في المراجعة          +1                        study_card
//   بطاقة صحيحة بعد خطأ           −1                        study_card_correct
// ضعيف = النقاط ≥ 3 مع حدثين منفصلين على الأقل. التعادل: الأحدث تاريخًا ثم المفتاح.
import '../abg_trainer/abg_scoring.dart';
import '../ecg_trainer/ecg_scoring.dart';
import '../osce_prep/prep_progress.dart';
import 'card_bank.dart';
import 'leitner.dart';
import 'quiz_builder.dart';

const int weakWindowDays = 30;
const int weakMinScore2 = 6; // 3 نقاط
const int weakMinEvents = 2;
const int _rubricCap2PerSession = 10; // 5 نقاط
const int _abgCap2PerStep = 10; // 5 نقاط

/// صف دليل من GET /students/me/weak-areas (بلا نص حر من الطالب).
class WeakServerRow {
  const WeakServerRow({
    required this.source,
    required this.sessionId,
    required this.section,
    required this.key,
    required this.occurredAt,
    this.caseKey,
    this.prepLessonId,
    this.specialty,
    this.label,
    this.critical = false,
    this.flagged = false,
  });

  final String source; // osce_rubric / osce_probe
  final int sessionId;
  final String? caseKey; // للوسم فقط؛ لا يُعرض أبدًا (يكشف التشخيص)
  final String? prepLessonId;
  final String? specialty;
  final String section;
  final String key;
  final String? label; // نص من ملف الحالة
  final bool critical;
  final bool flagged;
  final DateTime occurredAt;

  static const int maxLabel = 160;

  static WeakServerRow? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = j['occurred_at'] is String ? DateTime.tryParse(j['occurred_at'] as String) : null;
    final source = j['source'], sid = j['session_id'], section = j['section'], key = j['key'];
    if (at == null || source is! String || sid is! num || section is! String || key is! String) return null;
    var label = j['label'] is String ? j['label'] as String : null;
    if (label != null && label.length > maxLabel) label = '${label.substring(0, maxLabel - 1)}…';
    return WeakServerRow(
      source: source,
      sessionId: sid.toInt(),
      caseKey: j['case_key'] as String?,
      prepLessonId: j['prep_lesson_id'] as String?,
      specialty: j['specialty'] as String?,
      section: section,
      key: key,
      label: label,
      critical: j['critical'] == true,
      flagged: j['flagged'] == true,
      occurredAt: at.toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
        'source': source,
        'session_id': sessionId,
        if (caseKey != null) 'case_key': caseKey,
        if (prepLessonId != null) 'prep_lesson_id': prepLessonId,
        if (specialty != null) 'specialty': specialty,
        'section': section,
        'key': key,
        if (label != null) 'label': label,
        'critical': critical,
        'flagged': flagged,
        'occurred_at': occurredAt.toIso8601String(),
      };
}

/// قسم البطاقات المقابل لقسم بند التقييم أو مجال سؤال الـprobe.
String weakSectionOf(String serverSection) => switch (serverSection) {
      'history' => StudySection.history,
      'physical_exam' => StudySection.examination,
      'investigations' => StudySection.investigations,
      'clinical_reasoning' || 'management' || 'diagnosis' => StudySection.management,
      _ => serverSection, // communication / safety / other: بلا بطاقات ⇒ «تدرّب على المحطة»
    };

/// سطر دليل واحد («لماذا هذا المجال ضعيف؟»).
class WeakEvidence {
  const WeakEvidence(
      {required this.kind, required this.ref, required this.points2, this.at, this.label, this.lessonId, this.caseKey});
  final String kind;
  final String ref; // id بطاقة، أو "<session>:<criterion|question:point>"
  final int points2; // سالب للتصحيح
  final DateTime? at; // null = تقدّم محفوظ بلا تاريخ (مدرّبات/Prep)
  final String? label;
  final String? lessonId; // درس OSCE Prep المرتبط (رابط في الخطة)
  final String? caseKey; // لفتح المحطة نفسها مرة أخرى فقط؛ لا يُعرض أبدًا (يكشف التشخيص)
}

class WeakArea {
  WeakArea(this.key, this.evidence);
  final WeakKey key;
  final List<WeakEvidence> evidence;

  int get score2 => evidence.fold(0, (s, e) => s + e.points2).clamp(0, 1 << 30);
  double get score => score2 / 2;
  int get events => evidence.where((e) => e.points2 > 0).length;
  DateTime? get lastAt {
    DateTime? last;
    for (final e in evidence) {
      if (e.at != null && (last == null || e.at!.isAfter(last))) last = e.at;
    }
    return last;
  }

  bool get isWeak => score2 >= weakMinScore2 && events >= weakMinEvents;

  /// درس OSCE Prep الأكثر ظهورًا في الأدلة (التعادل بالاسم).
  String? get lessonId {
    final n = <String, int>{};
    for (final e in evidence) {
      if (e.lessonId != null && e.points2 > 0) n[e.lessonId!] = (n[e.lessonId!] ?? 0) + 1;
    }
    if (n.isEmpty) return null;
    final ids = n.keys.toList()..sort((a, b) => n[b] != n[a] ? n[b]!.compareTo(n[a]!) : a.compareTo(b));
    return ids.first;
  }

  bool get fromOsce => evidence.any((e) => e.kind.startsWith('osce_'));

  /// مفاتيح حالات OSCE في الأدلة (لزر «تدريب على المحطة مرة أخرى»)، مرتّبة.
  List<String> get caseKeys =>
      ({for (final e in evidence) if (e.caseKey != null && e.points2 > 0) e.caseKey!}.toList()..sort());
}

/// كل المدخلات (كلها اختيارية: ما لا يُقرأ يُتجاهل).
class WeakAreaInputs {
  const WeakAreaInputs({
    this.server = const [],
    this.ecg = const {},
    this.abg,
    this.prep,
    this.log = const [],
  });
  final List<WeakServerRow> server;
  final Map<String, EcgAttempt> ecg;
  final AbgProgress? abg;
  final PrepProgress? prep;
  final List<StudyReview> log;
}

/// يحسب المجالات الضعيفة، مرتّبة: النقاط ↓، الأحدث ↓، المفتاح ↑. [all] يعيد غير الضعيفة أيضًا.
List<WeakArea> detectWeakAreas({
  required CardBank bank,
  required TopicMap topicMap,
  required WeakAreaInputs inputs,
  required DateTime now,
  int windowDays = weakWindowDays,
  bool all = false,
}) {
  final since = now.toUtc().subtract(Duration(days: windowDays));
  final areas = <WeakKey, List<WeakEvidence>>{};
  void add(Iterable<String> systems, String section, WeakEvidence e) {
    for (final s in systems) {
      (areas[WeakKey(s, section)] ??= []).add(e);
    }
  }

  // 1) OSCE (الخادم أو النسخة المخزّنة)
  final rows = [...inputs.server.where((r) => !r.occurredAt.isBefore(since))]
    ..sort((a, b) => a.sessionId != b.sessionId ? a.sessionId.compareTo(b.sessionId) : a.key.compareTo(b.key));
  final rubricUsed = <int, int>{};
  for (final r in rows) {
    final systems = topicMap.systemsForCase(prepLessonId: r.prepLessonId, caseKey: r.caseKey, specialty: r.specialty);
    final section = weakSectionOf(r.section);
    int points2;
    String kind;
    if (r.source == 'osce_probe') {
      kind = 'osce_probe';
      points2 = r.flagged ? 1 : 2;
    } else if (r.critical) {
      kind = 'osce_critical';
      points2 = 6;
    } else {
      kind = 'osce_rubric';
      final used = rubricUsed[r.sessionId] ?? 0;
      if (used >= _rubricCap2PerSession) continue;
      points2 = 2;
      rubricUsed[r.sessionId] = used + points2;
    }
    add(systems, section,
        WeakEvidence(kind: kind, ref: '${r.sessionId}:${r.key}', points2: points2, at: r.occurredAt, label: r.label,
            lessonId: r.prepLessonId, caseKey: r.caseKey));
  }

  // بطاقات خاطئة سابقًا (من التقدّم المحفوظ أو السجل): التصحيح اللاحق يطرح نقطة.
  final wrongBefore = <String>{};

  // 2) ECG trainer (آخر محاولة لكل تمرين)
  for (final id in inputs.ecg.keys.toList()..sort()) {
    final a = inputs.ecg[id]!;
    final card = bank.byId('ecg:$id');
    if (card == null) continue;
    final p2 = (a.rhythmCorrect ? 0 : 4) + (a.hrCorrect ? 0 : 2);
    if (p2 == 0) continue;
    wrongBefore.add(card.id);
    add(card.systems, StudySection.ecg, WeakEvidence(kind: 'ecg_trainer', ref: card.id, points2: p2));
  }

  // 3) ABG trainer (خطوات خاطئة، بحدّ لكل خطوة)
  final abg = inputs.abg;
  if (abg != null) {
    final systems = topicMap.systemsForTrainer('abg');
    for (final step in abg.steps.keys.toList()..sort((a, b) => a.code.compareTo(b.code))) {
      final t = abg.steps[step]!;
      final wrong = t.attempted - t.correct;
      if (wrong <= 0) continue;
      final p2 = (wrong * 2).clamp(0, _abgCap2PerStep);
      add(systems, StudySection.abg, WeakEvidence(kind: 'abg_trainer', ref: 'abg:step:${step.code}', points2: p2));
    }
  }

  // 4) OSCE Prep: إجابات خاطئة محفوظة، وأسئلة الممتحن «لم أعرفها»
  final prep = inputs.prep;
  if (prep != null) {
    final byScreen = <String, StudyCard>{
      for (final c in bank.cards)
        if (c.source == CardSource.prep && c.screenId != null) '${c.lessonId}|${c.screenId}': c,
    };
    for (final lessonId in prep.lessons.keys.toList()..sort()) {
      final lp = prep.lessons[lessonId]!;
      for (final screen in lp.answers.keys.toList()..sort()) {
        final card = byScreen['$lessonId|$screen'];
        if (card == null || lp.answers[screen] == card.question!.answer) continue;
        wrongBefore.add(card.id);
        add(card.systems, card.section,
            WeakEvidence(kind: 'prep_answer', ref: card.id, points2: 2, lessonId: lessonId));
      }
      for (final q in lp.reviewLater.toList()..sort()) {
        final card = bank.byId('viva:$lessonId:$q');
        if (card == null) continue;
        wrongBefore.add(card.id);
        add(card.systems, card.section,
            WeakEvidence(kind: 'viva_review', ref: card.id, points2: 2, lessonId: lessonId));
      }
    }
  }

  // 5) سجل المراجعة (داخل النافذة، بالترتيب الزمني)
  final log = [...inputs.log.where((r) => !r.at.isBefore(since))]..sort((a, b) => a.at.compareTo(b.at));
  for (final r in log) {
    final card = bank.byId(r.cardId);
    if (card == null) continue; // بطاقة متقاعدة
    if (!r.correct) {
      wrongBefore.add(card.id);
      add(card.systems, card.section,
          WeakEvidence(kind: 'study_card', ref: card.id, points2: 2, at: r.at, lessonId: card.lessonId));
    } else if (wrongBefore.contains(card.id)) {
      add(card.systems, card.section,
          WeakEvidence(kind: 'study_card_correct', ref: card.id, points2: -2, at: r.at, lessonId: card.lessonId));
    }
  }

  final out = [for (final e in areas.entries) WeakArea(e.key, List.unmodifiable(e.value))];
  final result = all ? out : out.where((a) => a.isWeak).toList();
  result.sort((a, b) {
    if (a.score2 != b.score2) return b.score2.compareTo(a.score2);
    final la = a.lastAt, lb = b.lastAt;
    if (la != lb) {
      if (la == null) return 1;
      if (lb == null) return -1;
      return lb.compareTo(la);
    }
    return a.key.toString().compareTo(b.key.toString());
  });
  return result;
}

/// هل للمجال بطاقات بنفس القسم؟ (التواصل والسلامة بلا بطاقات ⇒ «تدرّب على المحطة مرة أخرى»).
bool weakAreaHasCards(CardBank bank, WeakKey k) => bank.cards.any((c) => matchesWeak(c, k));
