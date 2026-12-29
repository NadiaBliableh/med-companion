// بنك بطاقات خطة الدراسة: يُبنى من المحتوى الموجود فقط (دروس OSCE Prep، تمارين ECG، أنواع ABG)،
// بلا محتوى طبي جديد. كل بطاقة لها id ثابت (اختبار snapshot يحرسه).
//
// قابل للتوسيع: «مزوّدو البطاقات» (LessonCardProvider) يقرؤون ملف الدرس بمخطّطه القياسي
// (pre_question / checkpoints / quiz / examiner.questions / spot.segments، وكل بند له id ثابت).
// درس جديد يُضاف لاحقًا إلى catalog.json يصير بطاقات تلقائيًا بلا تعديل كود؛ يكفي وسم جهازه
// في assets/study/topic_map.json (أو بادئة تغطيه) وربطه في spiral.json.
import 'dart:convert';

import 'package:flutter/services.dart';

import '../abg_trainer/abg_models.dart';
import '../curriculum/spiral_models.dart';
import '../ecg_trainer/ecg_models.dart';
import '../ecg_trainer/ecg_repository.dart';
import '../lab/lab_models.dart';
import '../osce_prep/prep_models.dart';
import '../osce_prep/prep_repository.dart';
import '../patient_first/pf_models.dart';

/// مصدر البطاقة. [code] ثابت (يُحفظ في السجل وفي الـid).
enum CardSource {
  prep('prep'), // MCQ من الدرس: السؤال الافتتاحي، أسئلة التحقق، الكويز
  viva('viva'), // سؤال ممتحن: كشف الإجابة ثم تقييم ذاتي
  spot('spot'), // جملة من «اكتشاف الخطأ» (المرحلة 2: المزوّد جاهز لكنه غير مفعّل افتراضيًا)
  ecg('ecg'), // تمرين ECG: النظم من 4 خيارات
  abg('abg'); // نوع ABG × مستوى: التفسير النهائي من 4 خيارات

  const CardSource(this.code);
  final String code;
}

/// قسم البطاقة لمفتاح المجال الضعيف (system, section).
class StudySection {
  static const history = 'history';
  static const examination = 'examination';
  static const investigations = 'investigations';
  static const pitfalls = 'pitfalls';
  static const management = 'management';
  static const general = 'general'; // السؤال الافتتاحي بلا قسم
  static const viva = 'viva';
  static const ecg = 'ecg';
  static const abg = 'abg';
  static const lab = 'lab'; // بطاقات المختبر التفاعلي
}

/// النظام الافتراضي لما لا يطابق أي وسم في topic_map.
const String studyGeneralSystem = 'general';

/// بطاقة مراجعة واحدة. [group] للتجاور: لا بطاقتان متتاليتان من نفس الدرس/المدرّب.
class StudyCard {
  const StudyCard({
    required this.id,
    required this.source,
    required this.group,
    required this.section,
    required this.systems,
    required this.order,
    this.lessonId,
    this.screenId,
    this.subjects = const {},
    this.years = const {},
    this.question,
    this.viva,
    this.spot,
    this.ecg,
    this.abgKind,
    this.abgLevel,
  });

  final String id;
  final CardSource source;
  final String group;
  final String section;
  final List<String> systems; // أنظمة المنهج (واحد على الأقل)
  final int order; // ترتيب المنهج (سنة ← مادة ← رابط ← ترتيب الملف): «أول موضوع جديد»
  final String? lessonId;

  /// id شاشة الدرس التي تحفظ إجابته في prep_progress (pre / `check-<section>` / `quiz-<id>`).
  final String? screenId;
  final Set<String> subjects; // مواد المنهج التي تربط بمصدر البطاقة
  final Set<String> years;

  final PrepQuestion? question;
  final PrepExaminerQuestion? viva;
  final PrepSpotSegment? spot;
  final EcgExercise? ecg;
  final AbgKind? abgKind;
  final AbgLevel? abgLevel;

  StudyCard located({required int order, required Set<String> subjects, required Set<String> years}) => StudyCard(
        id: id,
        source: source,
        group: group,
        section: section,
        systems: systems,
        order: order,
        lessonId: lessonId,
        screenId: screenId,
        subjects: subjects,
        years: years,
        question: question,
        viva: viva,
        spot: spot,
        ecg: ecg,
        abgKind: abgKind,
        abgLevel: abgLevel,
      );

  @override
  String toString() => id;
}

// ── topic_map.json ───────────────────────────────────────────────────────────

/// وسوم التنقّل: درس/مدرّب/حالة ⇒ نظام. لا محتوى طبي (needs_review في الملف).
class TopicMap {
  const TopicMap({
    this.lessonIds = const {},
    this.lessonPrefixes = const [],
    this.trainers = const {},
    this.cases = const {},
    this.specialties = const {},
  });

  final Map<String, List<String>> lessonIds;
  final List<(String, List<String>)> lessonPrefixes; // الأطول أولًا
  final Map<String, List<String>> trainers; // ecg / abg
  final Map<String, String> cases; // case_key ⇒ نظام
  final Map<String, String> specialties; // تخصّص بأحرف صغيرة ⇒ نظام

  static const String asset = 'assets/study/topic_map.json';

  factory TopicMap.fromJson(Map<String, dynamic> j) {
    List<String> list(Object? v) => [for (final x in (v as List?) ?? const []) x as String];
    final ids = <String, List<String>>{};
    final prefixes = <(String, List<String>)>[];
    for (final e in (j['lessons'] as List?) ?? const []) {
      final m = (e as Map).cast<String, dynamic>();
      final systems = list(m['systems']);
      if (systems.isEmpty) throw const FormatException('topic_map: a lesson entry has no systems');
      if (m['id'] is String) {
        ids[m['id'] as String] = systems;
      } else if (m['prefix'] is String) {
        prefixes.add((m['prefix'] as String, systems));
      } else {
        throw const FormatException('topic_map: a lesson entry needs "id" or "prefix"');
      }
    }
    prefixes.sort((a, b) => b.$1.length.compareTo(a.$1.length));
    return TopicMap(
      lessonIds: ids,
      lessonPrefixes: prefixes,
      trainers: {
        for (final e in ((j['trainers'] as Map?) ?? const {}).entries) e.key as String: list(e.value),
      },
      cases: {
        for (final e in ((j['cases'] as Map?) ?? const {}).entries) e.key as String: e.value as String,
      },
      specialties: {
        for (final e in ((j['specialties'] as Map?) ?? const {}).entries)
          (e.key as String).toLowerCase(): e.value as String,
      },
    );
  }

  /// نظام الدرس: id مطابق أولًا، ثم أطول بادئة، وإلا «عام».
  List<String> systemsForLesson(String lessonId) {
    final exact = lessonIds[lessonId];
    if (exact != null) return exact;
    for (final p in lessonPrefixes) {
      if (lessonId.startsWith(p.$1)) return p.$2;
    }
    return const [studyGeneralSystem];
  }

  List<String> systemsForTrainer(String trainer) => trainers[trainer] ?? const [studyGeneralSystem];

  /// نظام حالة OSCE: درسها في OSCE Prep أولًا، ثم مفتاحها، ثم تخصّصها.
  List<String> systemsForCase({String? prepLessonId, String? caseKey, String? specialty}) {
    if (prepLessonId != null && prepLessonId.isNotEmpty) return systemsForLesson(prepLessonId);
    final byKey = caseKey == null ? null : cases[caseKey];
    if (byKey != null) return [byKey];
    final bySpecialty = specialty == null ? null : specialties[specialty.trim().toLowerCase()];
    if (bySpecialty != null) return [bySpecialty];
    return const [studyGeneralSystem];
  }
}

// ── المزوّدون ────────────────────────────────────────────────────────────────

/// يحوّل درسًا (بمخطّطه القياسي) إلى بطاقات. بند بلا id لا يصير بطاقة (لا id ثابت).
abstract class LessonCardProvider {
  const LessonCardProvider();
  CardSource get source;
  List<StudyCard> cards(PrepLesson lesson, List<String> systems);
}

/// MCQ: السؤال الافتتاحي + سؤال تحقق لكل قسم + الكويز. id = `prep:<lesson>:<item>`.
class McqCardProvider extends LessonCardProvider {
  const McqCardProvider();

  @override
  CardSource get source => CardSource.prep;

  @override
  List<StudyCard> cards(PrepLesson lesson, List<String> systems) {
    StudyCard card(PrepQuestion q, String screenId) => StudyCard(
          id: 'prep:${lesson.id}:${q.id}',
          source: source,
          group: lesson.id,
          section: q.section ?? StudySection.general,
          systems: systems,
          order: 0,
          lessonId: lesson.id,
          screenId: screenId,
          question: q,
        );
    final pre = lesson.preQuestion;
    return [
      if (pre != null && pre.id.isNotEmpty) card(pre, 'pre'),
      for (final q in lesson.checkpoints)
        if (q.id.isNotEmpty && q.section != null) card(q, 'check-${q.section}'),
      for (final q in lesson.quiz)
        if (q.id.isNotEmpty) card(q, 'quiz-${q.id}'),
    ];
  }
}

/// أسئلة الممتحن. id = `viva:<lesson>:<item>`.
class VivaCardProvider extends LessonCardProvider {
  const VivaCardProvider({this.section = StudySection.viva});
  final String section;

  @override
  CardSource get source => CardSource.viva;

  @override
  List<StudyCard> cards(PrepLesson lesson, List<String> systems) => [
        for (final q in lesson.examiner?.questions ?? const <PrepExaminerQuestion>[])
          if (q.id.isNotEmpty)
            StudyCard(
              id: 'viva:${lesson.id}:${q.id}',
              source: source,
              group: lesson.id,
              section: section,
              systems: systems,
              order: 0,
              lessonId: lesson.id,
              viva: q,
            ),
      ];
}

/// «اكتشاف الخطأ»: كل جملة بطاقة («خطأ أم سليمة؟»). id = `spot:<lesson>:<seg>`.
/// المرحلة 2 حسب التصميم: غير موجود في [defaultLessonProviders].
class SpotCardProvider extends LessonCardProvider {
  const SpotCardProvider();

  @override
  CardSource get source => CardSource.spot;

  @override
  List<StudyCard> cards(PrepLesson lesson, List<String> systems) => [
        for (final s in lesson.spot?.segments ?? const <PrepSpotSegment>[])
          if (s.id.isNotEmpty)
            StudyCard(
              id: 'spot:${lesson.id}:${s.id}',
              source: source,
              group: lesson.id,
              section: StudySection.pitfalls,
              systems: systems,
              order: 0,
              lessonId: lesson.id,
              spot: s,
            ),
      ];
}

/// مزوّدو المرحلة 1.
const List<LessonCardProvider> defaultLessonProviders = [McqCardProvider(), VivaCardProvider()];

/// بطاقات ECG: تمرين واحد = بطاقة. id = `ecg:<exercise_id>`.
List<StudyCard> ecgCards(List<EcgExercise> exercises, TopicMap map) => [
      for (final e in exercises)
        StudyCard(
          id: 'ecg:${e.id}',
          source: CardSource.ecg,
          group: 'ecg',
          section: StudySection.ecg,
          systems: map.systemsForTrainer('ecg'),
          order: 0,
          ecg: e,
        ),
    ];

/// بطاقات ABG: كل نوع يولّده المولّد في كل مستوى. id = `abg:<KIND>:L<n>`.
/// الحالة نفسها تُولَّد عند العرض (generate(kind, level, seed)).
List<StudyCard> abgCards(TopicMap map) => [
      for (final level in AbgLevel.values)
        for (final kind in level.kinds)
          StudyCard(
            id: 'abg:${kind.code}:L${level.number}',
            source: CardSource.abg,
            group: 'abg',
            section: StudySection.abg,
            systems: map.systemsForTrainer('abg'),
            order: 0,
            abgKind: kind,
            abgLevel: level,
          ),
    ];

// ── البنك ────────────────────────────────────────────────────────────────────

class CardBank {
  CardBank._(this.cards, this.problems, this.systemOrder, [this.afterFinish = const {}]) : _byId = {for (final c in cards) c.id: c};

  final List<StudyCard> cards; // بترتيب المنهج
  final List<String> problems; // ids مكرّرة (تُتجاهل الثانية)؛ فارغة في المحتوى الحالي
  final List<String> systemOrder; // ترتيب أنظمة المنهج (للعرض)
  final Set<String> afterFinish; // دروس لا تظهر بطاقاتها إلا بعد إنهائها (المختبرات)
  final Map<String, StudyCard> _byId;

  /// البنك كما يراه الطالب: بلا بطاقات المختبرات التي لم تُنهَ. [completed] ids الدروس المكتملة.
  CardBank openedBy(Set<String> completed) => afterFinish.every(completed.contains)
      ? this
      : CardBank._(
          List.unmodifiable([
            for (final c in cards)
              if (!afterFinish.contains(c.lessonId) || completed.contains(c.lessonId)) c,
          ]),
          problems,
          systemOrder,
          afterFinish,
        );

  StudyCard? byId(String id) => _byId[id];
  bool contains(String id) => _byId.containsKey(id);
  int count(CardSource s) => cards.where((c) => c.source == s).length;

  /// يبني البنك (دالة خالصة). [spiral] اختياري: بدونه لا سنوات ولا مواد على البطاقات.
  /// [labs]: بطاقاتها عبر مزوّد كشف الإجابة نفسه، ولا تظهر قبل إنهاء الدرس ([openedBy]).
  factory CardBank.build({
    required List<PrepLesson> lessons,
    required List<EcgExercise> ecg,
    required TopicMap topicMap,
    SpiralCurriculum? spiral,
    List<LessonCardProvider> providers = defaultLessonProviders,
    List<PrepLesson> labs = const [],
    bool includeAbg = true,
  }) {
    final raw = <StudyCard>[
      for (final lesson in lessons)
        for (final p in providers) ...p.cards(lesson, topicMap.systemsForLesson(lesson.id)),
      for (final lab in labs)
        ...const VivaCardProvider(section: StudySection.lab).cards(lab, topicMap.systemsForLesson(lab.id)),
      ...ecgCards(ecg, topicMap),
      if (includeAbg) ...abgCards(topicMap),
    ];

    // موضع مصدر البطاقة في المنهج: أول رابط يشير إليه (سنة ← مادة ← رابط).
    final firstLink = <String, int>{};
    final subjectsOf = <String, Set<String>>{};
    final yearsOf = <String, Set<String>>{};
    var linkIndex = 0;
    for (final s in spiral?.subjects ?? const <SpiralSubject>[]) {
      for (final l in s.links) {
        final key = switch (l.kind) {
          SpiralLinkKind.prepLesson ||
          SpiralLinkKind.patientFirstLesson ||
          SpiralLinkKind.interactiveLab =>
            'lesson:${l.lessonId}',
          SpiralLinkKind.ecgTrainer => 'ecg',
          SpiralLinkKind.abgTrainer => 'abg',
          _ => null,
        };
        linkIndex++;
        if (key == null) continue;
        firstLink.putIfAbsent(key, () => linkIndex);
        (subjectsOf[key] ??= {}).add(s.id);
        (yearsOf[key] ??= {}).add(s.year.id);
      }
    }
    String keyOf(StudyCard c) => switch (c.source) {
          CardSource.ecg => 'ecg',
          CardSource.abg => 'abg',
          _ => 'lesson:${c.lessonId}',
        };

    // ترتيب ثابت: موضع المنهج (غير المربوط في الآخر)، ثم ترتيب البناء.
    final indexed = [for (var i = 0; i < raw.length; i++) (i, raw[i])];
    indexed.sort((a, b) {
      final pa = firstLink[keyOf(a.$2)] ?? 1 << 30, pb = firstLink[keyOf(b.$2)] ?? 1 << 30;
      return pa != pb ? pa.compareTo(pb) : a.$1.compareTo(b.$1);
    });

    final seen = <String>{};
    final problems = <String>[];
    final cards = <StudyCard>[];
    for (final (_, c) in indexed) {
      if (!seen.add(c.id)) {
        problems.add('duplicate card id ${c.id}');
        continue;
      }
      final k = keyOf(c);
      cards.add(c.located(
        order: cards.length,
        subjects: Set.unmodifiable(subjectsOf[k] ?? const <String>{}),
        years: Set.unmodifiable(yearsOf[k] ?? const <String>{}),
      ));
    }
    final systemOrder = [
      for (final s in spiral?.systems ?? const <SpiralSystem>[]) s.id,
      for (final c in cards)
        for (final s in c.systems) s,
    ];
    final uniqueSystems = <String>[];
    for (final s in systemOrder) {
      if (!uniqueSystems.contains(s)) uniqueSystems.add(s);
    }
    return CardBank._(List.unmodifiable(cards), List.unmodifiable(problems), List.unmodifiable(uniqueSystems),
        {for (final lab in labs) lab.id});
  }
}

/// يحمّل البنك من assets: فهرس OSCE Prep ← كل درس متاح، دروس «المريض أولًا» (كويز الخاتمة
/// عبر المزوّدين أنفسهم)، المختبرات التفاعلية، تمارين ECG، topic_map، المنهج.
class CardBankLoader {
  CardBankLoader({AssetBundle? bundle, this.providers = defaultLessonProviders})
      : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;
  final List<LessonCardProvider> providers;
  CardBank? _bank;
  TopicMap? _topicMap;
  PrepCatalog? _catalog;
  PfCatalog? _pfCatalog;
  LabCatalog? _labCatalog;
  SpiralCurriculum? _spiral;

  /// متاحة بعد [load].
  TopicMap? get topicMap => _topicMap;
  PrepCatalog? get catalog => _catalog;
  PfCatalog? get pfCatalog => _pfCatalog; // null إن لم يوجد فهرس «المريض أولًا»
  LabCatalog? get labCatalog => _labCatalog;
  SpiralCurriculum? get spiral => _spiral;

  Future<CardBank> load() async {
    final cached = _bank;
    if (cached != null) return cached;
    final topicMap = _topicMap ??=
        TopicMap.fromJson(jsonDecode(await _bundle.loadString(TopicMap.asset)) as Map<String, dynamic>);
    final prep = PrepRepository(bundle: _bundle);
    final catalog = _catalog = await prep.catalog();
    final lessons = <PrepLesson>[];
    for (final ref in catalog.allLessons) {
      if (!ref.available) continue;
      try {
        lessons.add(await prep.lesson(ref));
      } catch (_) {} // درس تالف لا يُسقط البنك كله
    }
    // دروس «المريض أولًا»: فهرس غائب أو درس تالف لا يُسقط البنك.
    try {
      final pf = PfRepository(bundle: _bundle);
      final pfCatalog = _pfCatalog = await pf.catalog();
      for (final ref in pfCatalog.lessons) {
        if (!ref.available) continue;
        try {
          lessons.add((await pf.lesson(ref)).asPrepLesson());
        } catch (_) {}
      }
    } catch (_) {}
    final labs = <PrepLesson>[];
    try {
      final repo = LabRepository(bundle: _bundle);
      final labCatalog = _labCatalog = await repo.catalog();
      for (final ref in labCatalog.lessons) {
        if (!ref.available) continue;
        try {
          labs.add((await repo.lesson(ref)).asPrepLesson());
        } catch (_) {}
      }
    } catch (_) {}
    List<EcgExercise> ecg;
    try {
      ecg = await EcgRepository(bundle: _bundle).exercises();
    } catch (_) {
      ecg = const [];
    }
    SpiralCurriculum? spiral;
    try {
      spiral = _spiral = await SpiralRepository(bundle: _bundle).load();
    } catch (_) {}
    return _bank = CardBank.build(
        lessons: lessons, labs: labs, ecg: ecg, topicMap: topicMap, spiral: spiral, providers: providers);
  }
}
