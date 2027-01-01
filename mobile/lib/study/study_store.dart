// حالة خطة الدراسة على الجهاز (flutter_secure_storage، المفتاح mc_study_v1) — بلا migration:
// صناديق Leitner {card_id: [box, due]}، آخر 500 مراجعة (id + صح/خطأ فقط)، إعدادات الخطة
// (النطاق، موعد الامتحان، طول الاختبار)، مستوى ABG، ونسخة من آخر رد للمجالات الضعيفة.
// أول تشغيل: استيراد التقدّم الموجود (OSCE Prep، ECG، ABG) مرة واحدة.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../abg_trainer/abg_models.dart';
import '../abg_trainer/abg_scoring.dart';
import '../ecg_trainer/ecg_scoring.dart';
import '../osce_prep/prep_progress.dart';
import '../services/account_scope.dart';
import 'card_bank.dart';
import 'leitner.dart';
import 'local_weak_areas.dart';
import 'quiz_builder.dart';

/// مستوى ABG المتكيّف: يصعد بعد 5 صحيحة متتالية، وينزل بعد خطأين متتاليين (معاملات تصميم).
class AbgLadder {
  AbgLadder({this.level = 1, this.run = 0, this.wrongRun = 0});
  int level;
  int run;
  int wrongRun;

  static const int upAfter = 5;
  static const int downAfter = 2;

  void record(bool correct) {
    if (correct) {
      wrongRun = 0;
      run++;
      if (run >= upAfter && level < AbgLevel.mixed.number) {
        level++;
        run = 0;
      }
    } else {
      run = 0;
      wrongRun++;
      if (wrongRun >= downAfter && level > AbgLevel.simple.number) {
        level--;
        wrongRun = 0;
      }
    }
  }

  Map<String, dynamic> toJson() => {'level': level, 'run': run, 'wrong': wrongRun};

  factory AbgLadder.fromJson(Object? j) {
    final m = j is Map ? j : const {};
    int n(Object? v, int d) => v is num ? v.toInt() : d;
    return AbgLadder(level: n(m['level'], 1).clamp(1, 3), run: n(m['run'], 0), wrongRun: n(m['wrong'], 0));
  }
}

class StudyState {
  StudyState({
    int? salt,
    this.imported = false,
    LeitnerState? leitner,
    List<StudyReview>? log,
    this.scope = StudyScope.all,
    this.examDay,
    this.length = 10,
    AbgLadder? abg,
    List<WeakServerRow>? weakRows,
    this.weakFetchedAt,
  })  : salt = salt ?? math.Random().nextInt(1 << 30),
        leitner = leitner ?? LeitnerState(),
        log = log ?? [],
        abg = abg ?? AbgLadder(),
        weakRows = weakRows ?? [];

  static const int maxLog = 500;
  static const int maxWeakRows = 200;

  final int salt; // للـseed اليومي (ثابت على هذا الجهاز)
  bool imported;
  final LeitnerState leitner;
  final List<StudyReview> log;
  StudyScope scope;
  int? examDay;
  int length;
  final AbgLadder abg;
  List<WeakServerRow> weakRows; // آخر رد من الخادم (لعدم الاتصال)
  DateTime? weakFetchedAt;

  ExamMode? exam(int today) => ExamMode.of(examDay, today);

  /// بطاقات جديدة رُوجعت لأول مرة في [day].
  int newIntroducedOn(int day) => log.where((r) => r.first && studyDay(r.at.toLocal()) == day).length;

  /// يسجّل مراجعة: Leitner (بسقف الامتحان)، السجل، ومستوى ABG.
  StudyReview record(StudyCard card, {required bool correct, required DateTime now, StudyScheduler scheduler = const Leitner()}) {
    final today = studyDay(now);
    final prev = leitner[card.id];
    final next = scheduler.review(prev, correct: correct, today: today, maxGap: exam(today)?.gapCap);
    leitner.entries[card.id] = next;
    final r = StudyReview(cardId: card.id, correct: correct, boxAfter: next.box, at: now.toUtc(), first: prev == null);
    log.add(r);
    if (log.length > maxLog) log.removeRange(0, log.length - maxLog);
    if (card.source == CardSource.abg && card.abgLevel?.number == abg.level) abg.record(correct);
    return r;
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'salt': salt,
        'imported': imported,
        'boxes': leitner.toJson(),
        'log': [for (final r in log) r.toJson()],
        'scope': scope.toJson(),
        if (examDay != null) 'exam': studyDayIso(examDay!),
        'length': length,
        'abg': abg.toJson(),
        'weak': {
          if (weakFetchedAt != null) 'fetched_at': weakFetchedAt!.toUtc().toIso8601String(),
          'rows': [for (final r in weakRows.take(maxWeakRows)) r.toJson()],
        },
      };

  /// يتحمّل JSON ناقصًا أو تالفًا: ما لا يُقرأ يبدأ من جديد.
  factory StudyState.fromJson(Map<String, dynamic> j) {
    final weak = j['weak'] is Map ? j['weak'] as Map : const {};
    final length = j['length'];
    return StudyState(
      salt: j['salt'] is num ? (j['salt'] as num).toInt() : null,
      imported: j['imported'] == true,
      leitner: LeitnerState.fromJson(j['boxes']),
      log: [
        for (final r in (j['log'] as List?) ?? const [])
          if (StudyReview.fromJson(r) != null) StudyReview.fromJson(r)!,
      ],
      scope: StudyScope.fromJson(j['scope']),
      examDay: parseStudyDay(j['exam']),
      length: length is num && QuizParams.lengths.contains(length.toInt()) ? length.toInt() : 10,
      abg: AbgLadder.fromJson(j['abg']),
      weakRows: [
        for (final r in (weak['rows'] as List?) ?? const [])
          if (WeakServerRow.fromJson(r) != null) WeakServerRow.fromJson(r)!,
      ],
      weakFetchedAt: weak['fetched_at'] is String ? DateTime.tryParse(weak['fetched_at'] as String) : null,
    );
  }
}

abstract class StudyStore {
  Future<StudyState> load();
  Future<void> save(StudyState state);
}

class MemoryStudyStore implements StudyStore {
  MemoryStudyStore([StudyState? initial]) : _json = initial == null ? null : jsonEncode(initial.toJson());
  String? _json;

  String? get raw => _json;

  @override
  Future<StudyState> load() async =>
      _json == null ? StudyState() : StudyState.fromJson(jsonDecode(_json!) as Map<String, dynamic>);

  @override
  Future<void> save(StudyState state) async => _json = jsonEncode(state.toJson());
}

/// نفس التخزين الآمن الذي تستعمله المدرّبات، بمفتاح خاص. الحالة على هذا الجهاز، لكل حساب مفتاحه (AccountScope).
class SecureStudyStore implements StudyStore {
  SecureStudyStore({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  static const key = 'mc_study_v1';
  static const _timeout = Duration(seconds: 2);

  final FlutterSecureStorage _storage;

  @override
  Future<StudyState> load() async {
    try {
      final raw = await _storage.read(key: await AccountScope.instance.keyFor(key)).timeout(_timeout);
      if (raw != null) return StudyState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
    return StudyState();
  }

  @override
  Future<void> save(StudyState state) async {
    try {
      await _storage
          .write(key: await AccountScope.instance.keyFor(key), value: jsonEncode(state.toJson()))
          .timeout(_timeout);
    } catch (_) {}
  }
}

// ── الاستيراد الأول ──────────────────────────────────────────────────────────

/// عتبة «دقة منخفضة» لنوع ABG (معامل تصميم): أقل من النصف مع محاولتين على الأقل.
const double abgLowAccuracy = 0.5;
const int abgLowMinAttempts = 2;

/// يستورد التقدّم الموجود مرة واحدة. لا يغيّر بطاقة لها صندوق أصلًا، ولا يكتب في السجل.
/// الصندوق 1 مستحق اليوم (ما أُخطئ فيه يأتي أولًا)، والصندوق 2 بعد يومين.
/// يُرجع عدد البطاقات المستوردة.
int importExistingProgress({
  required StudyState state,
  required CardBank bank,
  required int today,
  PrepProgress? prep,
  Map<String, EcgAttempt>? ecg,
  AbgProgress? abg,
}) {
  if (state.imported) return 0;
  var n = 0;
  void put(String id, int box) {
    if (!bank.contains(id) || state.leitner.seen(id)) return;
    state.leitner.entries[id] = LeitnerEntry(box, box == 1 ? today : today + Leitner.gapOf(box));
    n++;
  }

  if (prep != null) {
    final byScreen = <String, StudyCard>{
      for (final c in bank.cards)
        if (c.source == CardSource.prep && c.screenId != null) '${c.lessonId}|${c.screenId}': c,
    };
    for (final lessonId in prep.lessons.keys.toList()..sort()) {
      final lp = prep.lessons[lessonId]!;
      for (final screen in lp.answers.keys.toList()..sort()) {
        final card = byScreen['$lessonId|$screen'];
        if (card == null) continue;
        put(card.id, lp.answers[screen] == card.question!.answer ? 2 : 1);
      }
      for (final q in lp.reviewLater.toList()..sort()) {
        put('viva:$lessonId:$q', 1);
      }
    }
  }
  if (ecg != null) {
    for (final id in ecg.keys.toList()..sort()) {
      put('ecg:$id', ecg[id]!.allCorrect ? 2 : 1);
    }
  }
  if (abg != null) {
    state.abg.level = abg.level.number;
    for (final k in AbgKind.values) {
      final t = abg.kinds[k];
      final acc = t?.accuracy;
      if (t == null || acc == null || t.attempted < abgLowMinAttempts || acc >= abgLowAccuracy) continue;
      // البطاقة بمستوى الطالب إن وُجدت، وإلا بأدنى مستوى يولّد النوع
      final levels = [abg.level, ...AbgLevel.values];
      for (final l in levels) {
        if (bank.contains('abg:${k.code}:L${l.number}')) {
          put('abg:${k.code}:L${l.number}', 1);
          break;
        }
      }
    }
  }
  state.imported = true;
  return n;
}

// ── المجالات الضعيفة من الخادم ──────────────────────────────────────────────

/// يجلب صفوف الأدلة (GET /students/me/weak-areas?days=30). يرمي عند فشل الشبكة.
typedef WeakRowsFetcher = Future<List<Object?>> Function(int days);

/// يجلب ويخزّن نسخة؛ عند الفشل (بلا شبكة، خطأ خادم) تبقى النسخة السابقة.
/// يُرجع true إن جاءت بيانات جديدة.
Future<bool> syncWeakRows(StudyState state, WeakRowsFetcher? fetch, {DateTime? now}) async {
  if (fetch == null) return false;
  try {
    final raw = await fetch(weakWindowDays);
    state.weakRows = [
      for (final r in raw)
        if (WeakServerRow.fromJson(r) != null) WeakServerRow.fromJson(r)!,
    ].take(StudyState.maxWeakRows).toList();
    state.weakFetchedAt = (now ?? DateTime.now()).toUtc();
    return true;
  } catch (_) {
    return false;
  }
}
