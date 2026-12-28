// مولّد الاختبار المتداخل: دالة خالصة بلا I/O، فتُختبر بـgolden. نفس الـseed = نفس القائمة.
//
// المزيج: 50% مستحقّة (الأقدم استحقاقًا أولًا)، 30% من أعلى مجال ضعيف، 20% جديدة؛ النقص يُكمَّل
// من باقي النطاق. التداخل: سلال بالنظام ثم بالمصدر، توزيع دوري، ولا بطاقتان متتاليتان من نفس
// الدرس/المدرّب، ونظامان على الأقل إن كان النطاق يحويهما. النِّسب معاملات تصميم.
import '../abg_trainer/abg_generator.dart' show AbgRng;
import '../osce_prep/prep_models.dart';
import 'card_bank.dart';
import 'leitner.dart';

// ── أرقام ثابتة على الهاتف والويب ───────────────────────────────────────────

int _mul32(int a, int b) {
  final lo = (a & 0xFFFF) * b;
  final hi = (((a >> 16) & 0xFFFF) * b) & 0xFFFF;
  return (lo + hi * 0x10000) & 0xFFFFFFFF;
}

/// FNV-1a بـ32 بت (عمليات آمنة على الويب).
int studyHash(String s) {
  var h = 0x811C9DC5;
  for (final c in s.codeUnits) {
    h = (h ^ c) & 0xFFFFFFFF;
    h = _mul32(h, 0x01000193);
  }
  return h;
}

/// مفتاح ترتيب ثابت لبطاقة في اختبار بـ[seed] (AbgRng: نفس الناتج على VM والويب).
int studyKey(int seed, String id) => AbgRng((seed ^ studyHash(id)) & 0xFFFFFFFF).nextU32();

/// الـseed الافتراضي: (ملح الجهاز، اليوم المحلي) ⇒ نفس الاختبار طوال اليوم.
int studySeed(int salt, int today) => studyHash('$salt|$today');

// ── النطاق ───────────────────────────────────────────────────────────────────

/// نطاق المراجعة من المنهج (رقائق مثل شاشة المنهج). مجموعة فارغة = الكل.
class StudyScope {
  const StudyScope({this.years = const {}, this.subjects = const {}, this.systems = const {}});
  final Set<String> years;
  final Set<String> subjects;
  final Set<String> systems;

  static const StudyScope all = StudyScope();

  bool get isAll => years.isEmpty && subjects.isEmpty && systems.isEmpty;

  bool matches(StudyCard c) =>
      (years.isEmpty || c.years.any(years.contains)) &&
      (subjects.isEmpty || c.subjects.any(subjects.contains)) &&
      (systems.isEmpty || c.systems.any(systems.contains));

  StudyScope copyWith({Set<String>? years, Set<String>? subjects, Set<String>? systems}) => StudyScope(
      years: years ?? this.years, subjects: subjects ?? this.subjects, systems: systems ?? this.systems);

  Map<String, dynamic> toJson() => {
        'years': years.toList()..sort(),
        'subjects': subjects.toList()..sort(),
        'systems': systems.toList()..sort(),
      };

  factory StudyScope.fromJson(Object? j) {
    final m = j is Map ? j : const {};
    Set<String> set(Object? v) => {for (final x in (v as List?) ?? const []) if (x is String) x};
    return StudyScope(years: set(m['years']), subjects: set(m['subjects']), systems: set(m['systems']));
  }
}

/// مفتاح مجال ضعيف: (نظام، قسم).
class WeakKey {
  const WeakKey(this.system, this.section);
  final String system;
  final String section;

  @override
  bool operator ==(Object other) => other is WeakKey && other.system == system && other.section == section;

  @override
  int get hashCode => Object.hash(system, section);

  @override
  String toString() => '$system/$section';
}

// ── المدخلات ─────────────────────────────────────────────────────────────────

class QuizParams {
  const QuizParams({
    required this.today,
    this.scope = StudyScope.all,
    this.length = 10,
    this.exam,
    this.weak,
    this.abgLevel = 1,
    this.newIntroducedToday = 0,
  });

  final int today;
  final StudyScope scope;
  final int length; // 5 / 10 / 20
  final ExamMode? exam;
  final WeakKey? weak; // أعلى مجال ضعيف
  final int abgLevel; // بطاقات ABG بمستوى الطالب الحالي فقط
  final int newIntroducedToday; // بطاقات جديدة رُوجعت اليوم (لسقف وضع الامتحان)

  static const List<int> lengths = [5, 10, 20];
}

/// بطاقات النطاق المتاحة الآن (ABG بالمستوى الحالي فقط).
List<StudyCard> studyPool(CardBank bank, QuizParams p) => [
      for (final c in bank.cards)
        if (p.scope.matches(c) && (c.source != CardSource.abg || c.abgLevel?.number == p.abgLevel)) c,
    ];

/// عدد البطاقات الجديدة المسموح بها اليوم (بلا امتحان = بلا حدّ).
int allowedNewToday(List<StudyCard> pool, LeitnerState state, QuizParams p) {
  final exam = p.exam;
  if (exam == null) return 1 << 30;
  final unseen = pool.where((c) => !state.seen(c.id)).length;
  final cap = exam.newPerDay(unseen) - p.newIntroducedToday;
  return cap < 0 ? 0 : cap;
}

/// يطابق البطاقة بالمجال الضعيف: النظام والقسم، أو النظام فقط إن [systemOnly].
bool matchesWeak(StudyCard c, WeakKey w, {bool systemOnly = false}) =>
    c.systems.contains(w.system) && (systemOnly || c.section == w.section);

/// البطاقات المستحقّة مرتّبة: الأقدم استحقاقًا، ثم الصندوق الأدنى، ثم مفتاح الـseed.
List<StudyCard> dueCards(List<StudyCard> pool, LeitnerState state, int today, int seed) {
  final due = [for (final c in pool) if (state[c.id]?.isDue(today) ?? false) c];
  due.sort((a, b) {
    final ea = state[a.id]!, eb = state[b.id]!;
    if (ea.due != eb.due) return ea.due.compareTo(eb.due);
    if (ea.box != eb.box) return ea.box.compareTo(eb.box);
    return _tie(seed, a, b);
  });
  return due;
}

int _tie(int seed, StudyCard a, StudyCard b) {
  final c = studyKey(seed, a.id).compareTo(studyKey(seed, b.id));
  return c != 0 ? c : a.id.compareTo(b.id);
}

/// يبني الاختبار. [seed] صريح في الاختبارات؛ في التطبيق [studySeed].
List<StudyCard> buildQuiz(CardBank bank, LeitnerState state, QuizParams p, int seed) {
  final pool = studyPool(bank, p);
  final length = p.length.clamp(0, pool.length);
  if (length == 0) return const [];

  var newLeft = allowedNewToday(pool, state, p);
  final chosen = <StudyCard>[];
  final taken = <String>{};

  bool add(StudyCard c) {
    if (taken.contains(c.id) || chosen.length >= length) return false;
    final isNew = !state.seen(c.id);
    if (isNew && newLeft <= 0) return false;
    if (isNew) newLeft--;
    chosen.add(c);
    taken.add(c.id);
    return true;
  }

  void takeFrom(Iterable<StudyCard> list, int n) {
    var got = 0;
    for (final c in list) {
      if (got >= n) break;
      if (add(c)) got++;
    }
  }

  final nDue = length * 50 ~/ 100;
  final nWeak = length * 30 ~/ 100;
  final nNew = length - nDue - nWeak;

  // 1) المستحقّة
  final due = dueCards(pool, state, p.today, seed);
  takeFrom(due, nDue);

  // 2) أعلى مجال ضعيف (النظام+القسم، وإلا النظام وحده): المرئية أولًا بالصندوق الأدنى
  int weakOrder(StudyCard a, StudyCard b) {
    final ba = state[a.id]?.box ?? 99, bb = state[b.id]?.box ?? 99;
    return ba != bb ? ba.compareTo(bb) : _tie(seed, a, b);
  }

  final weak = p.weak;
  var weakList = <StudyCard>[];
  if (weak != null) {
    weakList = [for (final c in pool) if (!taken.contains(c.id) && matchesWeak(c, weak)) c]..sort(weakOrder);
    if (weakList.isEmpty) {
      weakList = [
        for (final c in pool)
          if (!taken.contains(c.id) && matchesWeak(c, weak, systemOnly: true)) c
      ]..sort(weakOrder);
    }
    takeFrom(weakList, nWeak);
  }

  // 3) الجديدة (ترتيب الـseed)
  final fresh = [for (final c in pool) if (!state.seen(c.id)) c]..sort((a, b) => _tie(seed, a, b));
  takeFrom(fresh, nNew);

  // 4) النقص: باقي المستحقّة، باقي الضعيفة، الجديدة (ضمن السقف)، ثم المرئية غير المستحقّة
  final seenLater = [for (final c in pool) if (state.seen(c.id) && !(state[c.id]!.isDue(p.today))) c]
    ..sort((a, b) {
      final ea = state[a.id]!, eb = state[b.id]!;
      if (ea.box != eb.box) return ea.box.compareTo(eb.box);
      if (ea.due != eb.due) return ea.due.compareTo(eb.due);
      return _tie(seed, a, b);
    });
  for (final list in [due, weakList, fresh, seenLater]) {
    takeFrom(list, length);
  }

  // 5) نظامان على الأقل إن كان النطاق يحويهما: استبدال آخر بطاقة غير مستحقّة
  final poolSystems = {for (final c in pool) c.systems.first};
  final chosenSystems = {for (final c in chosen) c.systems.first};
  if (poolSystems.length >= 2 && chosenSystems.length == 1 && chosen.length >= 2) {
    final only = chosenSystems.first;
    StudyCard? other;
    for (final list in [due, weakList, fresh, seenLater]) {
      for (final c in list) {
        if (taken.contains(c.id) || c.systems.first == only) continue;
        final isNew = !state.seen(c.id);
        if (isNew && newLeft <= 0) continue;
        other = c;
        break;
      }
      if (other != null) break;
    }
    if (other != null) {
      var at = chosen.lastIndexWhere((c) => !(state[c.id]?.isDue(p.today) ?? false));
      if (at < 0) at = chosen.length - 1;
      final out = chosen[at];
      if (!state.seen(out.id)) newLeft++;
      if (!state.seen(other.id)) newLeft--;
      taken.remove(out.id);
      chosen[at] = other;
      taken.add(other.id);
    }
  }

  return interleave(chosen, seed);
}

/// ترتيب الثابت للمصادر داخل النظام.
const List<CardSource> _sourceOrder = [CardSource.prep, CardSource.viva, CardSource.ecg, CardSource.abg, CardSource.spot];

/// تداخل: سلال بالنظام (ترتيبها بالـseed) ثم بالمصدر، توزيع دوري، ثم إصلاح التجاور
/// (لا بطاقتان متتاليتان من نفس [StudyCard.group] متى أمكن ذلك).
List<StudyCard> interleave(List<StudyCard> cards, int seed) {
  final bySystem = <String, Map<CardSource, List<StudyCard>>>{};
  final ordered = [...cards]..sort((a, b) => _tie(seed, a, b));
  for (final c in ordered) {
    (bySystem.putIfAbsent(c.systems.first, () => {})[c.source] ??= []).add(c);
  }
  final systems = bySystem.keys.toList()
    ..sort((a, b) {
      final k = studyKey(seed, 'system:$a').compareTo(studyKey(seed, 'system:$b'));
      return k != 0 ? k : a.compareTo(b);
    });

  // داخل كل نظام: دوري بين المصادر
  final queues = <String, List<StudyCard>>{};
  for (final s in systems) {
    final lists = [for (final src in _sourceOrder) if (bySystem[s]![src] != null) [...bySystem[s]![src]!]];
    final q = <StudyCard>[];
    while (lists.any((l) => l.isNotEmpty)) {
      for (final l in lists) {
        if (l.isNotEmpty) q.add(l.removeAt(0));
      }
    }
    queues[s] = q;
  }
  // بين الأنظمة: دوري
  final rr = <StudyCard>[];
  while (queues.values.any((q) => q.isNotEmpty)) {
    for (final s in systems) {
      final q = queues[s]!;
      if (q.isNotEmpty) rr.add(q.removeAt(0));
    }
  }
  return fixAdjacency(rr);
}

/// يعيد الترتيب بأقل تغيير بحيث لا تتجاور بطاقتان من نفس المجموعة متى كان ذلك ممكنًا:
/// يأخذ أول بطاقة من مجموعة مختلفة عن السابقة، إلا إذا كانت مجموعة ما تحتاج المكان
/// (أكثر من نصف الباقي) فتُقدَّم هي.
List<StudyCard> fixAdjacency(List<StudyCard> cards) {
  final rest = [...cards];
  final out = <StudyCard>[];
  while (rest.isNotEmpty) {
    final counts = <String, int>{};
    for (final c in rest) {
      counts[c.group] = (counts[c.group] ?? 0) + 1;
    }
    final last = out.isEmpty ? null : out.last.group;
    String? forced;
    counts.forEach((g, n) {
      if (g != last && n * 2 > rest.length && forced == null) forced = g;
    });
    var at = forced != null ? rest.indexWhere((c) => c.group == forced) : rest.indexWhere((c) => c.group != last);
    if (at < 0) at = 0; // لا بديل: كل الباقي من نفس المجموعة
    out.add(rest.removeAt(at));
  }
  return out;
}

/// خيارات MCQ بترتيب الـseed (صعوبة مرغوبة)، مع نقل فهرس الجواب. النص نفسه لا يتغيّر.
PrepQuestion shuffledQuestion(PrepQuestion q, int seed) {
  final idx = [for (var i = 0; i < q.options.length; i++) i];
  final rng = AbgRng((seed ^ studyHash('options:${q.id}')) & 0xFFFFFFFF);
  for (var i = idx.length - 1; i > 0; i--) {
    final j = rng.intIn(0, i);
    final t = idx[i];
    idx[i] = idx[j];
    idx[j] = t;
  }
  return PrepQuestion(
    id: q.id,
    question: q.question,
    options: [for (final i in idx) q.options[i]],
    answer: idx.indexOf(q.answer),
    explanation: q.explanation,
    section: q.section,
    source: q.source,
  );
}
