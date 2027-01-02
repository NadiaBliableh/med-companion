// تقدّم المتعلّم في دروس OSCE Prep: أين وصل، هل أكمل الدرس، وقائمة «للمراجعة لاحقًا»
// من نشاط «أسئلة الممتحن». يُحفظ على الجهاز بنفس التخزين الذي يستعمله مدرّبا ECG وABG.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/account_scope.dart';

/// تقدّم درس واحد.
class PrepLessonProgress {
  PrepLessonProgress({
    this.furthest = 0,
    this.total = 0,
    this.completed = false,
    this.lastStep,
    Map<String, int>? answers,
    Set<String>? checked,
    Set<String>? reviewLater,
    this.quizCorrect,
    this.quizTotal,
    Map<String, String>? texts,
    this.openedAt,
  })  : answers = answers ?? {},
        checked = checked ?? {},
        reviewLater = reviewLater ?? {},
        texts = texts ?? {};

  int furthest; // أبعد شاشة وصلها (من صفر)
  int total; // عدد شاشات الدرس وقت الحفظ
  bool completed; // وصل شاشة النتيجة مرة على الأقل
  String? lastStep; // id الشاشة التي يُستأنف منها
  final Map<String, int> answers; // id الشاشة -> الخيار المختار
  final Set<String> checked; // خطوات الفحص المعلَّمة
  final Set<String> reviewLater; // أسئلة الممتحن التي قيّمها المتعلّم بـ«لم أعرفها»
  int? quizCorrect;
  int? quizTotal;

  /// نصوص كتبها المتعلّم بكلماته (دروس «المريض أولًا»: خطوة «لماذا؟»). id الخطوة -> النص.
  final Map<String, String> texts;

  /// آخر مرة فُتح فيها الدرس (بالميلي ثانية)، لبطاقة «المتابعة» في Learn. null = قبل هذا الحقل.
  int? openedAt;

  /// يسجّل فتح الدرس الآن.
  void markOpened([DateTime? now]) => openedAt = (now ?? DateTime.now()).millisecondsSinceEpoch;

  /// نسبة التقدّم 0–1. الدرس المكتمل = 1 حتى لو أعيد من أوله.
  double get fraction {
    if (completed) return 1;
    if (total <= 1) return 0;
    return (furthest / (total - 1)).clamp(0, 1).toDouble();
  }

  bool get started => completed || furthest > 0;

  /// إعادة الدرس: تُمسح الإجابات وموضع الاستئناف، ويبقى «مكتمل» وقائمة المراجعة.
  void restart() {
    answers.clear();
    checked.clear();
    texts.clear();
    lastStep = null;
    furthest = 0;
  }

  Map<String, dynamic> toJson() => {
        'furthest': furthest,
        'total': total,
        'completed': completed,
        if (lastStep != null) 'last_step': lastStep,
        'answers': answers,
        'checked': checked.toList()..sort(),
        'review_later': reviewLater.toList()..sort(),
        if (quizCorrect != null) 'quiz_correct': quizCorrect,
        if (quizTotal != null) 'quiz_total': quizTotal,
        if (texts.isNotEmpty) 'texts': texts,
        if (openedAt != null) 'opened_at': openedAt,
      };

  factory PrepLessonProgress.fromJson(Map<String, dynamic> j) => PrepLessonProgress(
        furthest: (j['furthest'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        completed: j['completed'] == true,
        lastStep: j['last_step'] as String?,
        answers: {
          for (final e in ((j['answers'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toInt(),
        },
        checked: {for (final v in (j['checked'] as List?) ?? const []) v as String},
        reviewLater: {for (final v in (j['review_later'] as List?) ?? const []) v as String},
        quizCorrect: (j['quiz_correct'] as num?)?.toInt(),
        quizTotal: (j['quiz_total'] as num?)?.toInt(),
        texts: {
          for (final e in ((j['texts'] as Map?) ?? const {}).entries)
            if (e.value is String) e.key as String: e.value as String,
        },
        openedAt: (j['opened_at'] as num?)?.toInt(),
      );
}

/// سؤال محفوظ للمراجعة لاحقًا (تستعمله خطة الدراسة).
class PrepReviewItem {
  const PrepReviewItem(this.lessonId, this.questionId);
  final String lessonId;
  final String questionId;

  @override
  bool operator ==(Object other) =>
      other is PrepReviewItem && other.lessonId == lessonId && other.questionId == questionId;

  @override
  int get hashCode => Object.hash(lessonId, questionId);

  @override
  String toString() => '$lessonId/$questionId';
}

/// تقدّم كل الدروس (المفتاح: id الدرس الثابت).
class PrepProgress {
  PrepProgress([Map<String, PrepLessonProgress>? lessons]) : lessons = lessons ?? {};
  final Map<String, PrepLessonProgress> lessons;

  PrepLessonProgress of(String lessonId) => lessons.putIfAbsent(lessonId, PrepLessonProgress.new);

  /// للقراءة فقط: لا يُنشئ سجلًا لدرس لم يُفتح.
  PrepLessonProgress? peek(String lessonId) => lessons[lessonId];

  /// كل أسئلة «للمراجعة لاحقًا» مرتّبة بالدرس ثم السؤال.
  List<PrepReviewItem> get reviewLater {
    final ids = lessons.keys.toList()..sort();
    return [
      for (final id in ids)
        for (final q in lessons[id]!.reviewLater.toList()..sort()) PrepReviewItem(id, q),
    ];
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'lessons': {for (final e in lessons.entries) e.key: e.value.toJson()},
      };

  factory PrepProgress.fromJson(Map<String, dynamic> j) => PrepProgress({
        for (final e in ((j['lessons'] as Map?) ?? const {}).entries)
          e.key as String: PrepLessonProgress.fromJson((e.value as Map).cast<String, dynamic>()),
      });
}

/// أين يُحفظ التقدّم. يُستبدَل في الاختبارات.
abstract class PrepProgressStore {
  Future<PrepProgress> load();
  Future<void> save(PrepProgress progress);
}

class MemoryPrepProgressStore implements PrepProgressStore {
  MemoryPrepProgressStore([PrepProgress? initial])
      : _json = initial == null ? null : jsonEncode(initial.toJson());
  String? _json;

  @override
  Future<PrepProgress> load() async => _json == null
      ? PrepProgress()
      : PrepProgress.fromJson(jsonDecode(_json!) as Map<String, dynamic>);

  @override
  Future<void> save(PrepProgress progress) async => _json = jsonEncode(progress.toJson());
}

/// نفس التخزين الآمن الذي يستعمله مدرّبا ECG وABG (flutter_secure_storage)، بمفتاح خاص.
/// التقدّم على هذا الجهاز، لكل حساب مفتاحه (AccountScope).
class SecurePrepProgressStore implements PrepProgressStore {
  SecurePrepProgressStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'mc_osce_prep_progress_v1';
  static const _timeout = Duration(seconds: 2); // منصّة بلا دعم: لا نعلّق الشاشة

  final FlutterSecureStorage _storage;

  @override
  Future<PrepProgress> load() async {
    try {
      final raw = await _storage.read(key: await AccountScope.instance.keyFor(_key)).timeout(_timeout);
      if (raw != null) return PrepProgress.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
    return PrepProgress();
  }

  @override
  Future<void> save(PrepProgress progress) async {
    try {
      await _storage
          .write(key: await AccountScope.instance.keyFor(_key), value: jsonEncode(progress.toJson()))
          .timeout(_timeout);
    } catch (_) {}
  }
}
