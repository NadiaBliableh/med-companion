import 'package:flutter/material.dart';

import '../learn/learn_cards.dart' show LearnResource;

/// نص بلغتين من ملفات المحتوى: {"ar": "...", "en": "..."}.
class PrepText {
  const PrepText(this.ar, this.en, {this.source});
  final String ar;
  final String en;

  /// مصدر القيم الرقمية في النص (إن ذُكر في الملف): تُعرض قيمه بارزة.
  final String? source;

  factory PrepText.fromJson(Object? j) {
    if (j is String) return PrepText(j, j);
    final m = (j as Map?) ?? const {};
    final ar = (m['ar'] ?? '') as String;
    final en = (m['en'] ?? '') as String;
    return PrepText(ar.isEmpty ? en : ar, en.isEmpty ? ar : en, source: _source(m));
  }

  /// النص المعروض: الإنجليزي دائمًا. محتوى الدروس طبي ولا يُترجم مهما كانت لغة
  /// التطبيق؛ النص العربي يبقى في الملف وفي [ar] (لا يُحذف) لكنه لا يُعرض.
  /// الأزرار والتنقّل تتبع لغة التطبيق عبر tr() في الشاشات نفسها.
  String get text => en;
  bool get isEmpty => ar.trim().isEmpty && en.trim().isEmpty;
}

bool _available(Object? status) => status == 'available';

String? _source(Map m) {
  final s = m['source'];
  return s is String && s.trim().isNotEmpty ? s.trim() : null;
}

/// أقسام الدرس المرقّمة (①–④) بترتيب عرضها. كل سؤال يحمل `section` من هذه القائمة،
/// وتحت كل قسم مصادر «للتعمق» وسؤال تحقق واحد.
const List<String> prepSectionIds = [
  'history',
  'examination',
  'investigations',
  'pitfalls',
];

/// الأقسام التي تقبل صورة توضيحية (الأقسام المرقّمة + شاشة الأهداف).
const List<String> prepFigureSections = ['objectives', ...prepSectionIds];

/// مدة «أسئلة الممتحن» بالثواني (جزء النقاش في غرفة النجاح) إن لم يحددها الملف.
const int prepVivaSeconds = 150;

/// مجلد الصور التوضيحية للأقسام (ملفات SVG).
const String prepFigureDir = 'assets/osce_prep/figures/';

final RegExp _figureName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]*\.svg$');

// "figure": {"examination": "chest-zones.svg"} — اسم ملف فقط، بلا مسار.
Map<String, String> _figures(Object? j) {
  final out = <String, String>{};
  if (j is Map) {
    j.forEach((k, v) {
      if (k is String && v is String && prepFigureSections.contains(k) && _figureName.hasMatch(v)) {
        out[k] = v;
      }
    });
  }
  return out;
}

List<Map<String, dynamic>> _maps(Object? j) =>
    ((j as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

/// أيقونات الفهرس بالاسم (الملف لا يحمل كودًا).
const Map<String, IconData> _prepIcons = {
  'medical_services': Icons.medical_services_outlined,
  'healing': Icons.healing_outlined,
  'child_care': Icons.child_care_outlined,
  'pregnant_woman': Icons.pregnant_woman_outlined,
  'self_improvement': Icons.self_improvement_outlined,
  'favorite': Icons.favorite_border,
  'air': Icons.air,
  'restaurant': Icons.restaurant_outlined,
  'psychology': Icons.psychology_outlined,
  'water_drop': Icons.water_drop_outlined,
  'science': Icons.science_outlined,
};

IconData prepIcon(String? name) => _prepIcons[name] ?? Icons.menu_book_outlined;

/// درس في الفهرس. [id] ثابت ولا يتغيّر: به يُربط الدرس لاحقًا ببنود المحطات.
class PrepLessonRef {
  PrepLessonRef({
    required this.id,
    required this.title,
    required this.available,
    this.minutes,
    this.asset,
  });
  final String id;
  final PrepText title;
  final bool available;
  final int? minutes;
  final String? asset;

  factory PrepLessonRef.fromJson(Map<String, dynamic> j) => PrepLessonRef(
        id: j['id'] as String,
        title: PrepText.fromJson(j['title']),
        available: _available(j['status']) && j['asset'] is String,
        minutes: j['minutes'] as int?,
        asset: j['asset'] as String?,
      );
}

class PrepSystem {
  PrepSystem({
    required this.id,
    required this.title,
    required this.available,
    required this.lessons,
    this.short,
    this.iconName,
  });
  final String id;
  final PrepText title;
  final String? short;
  final String? iconName;
  final bool available;
  final List<PrepLessonRef> lessons;

  factory PrepSystem.fromJson(Map<String, dynamic> j) => PrepSystem(
        id: j['id'] as String,
        title: PrepText.fromJson(j['title']),
        short: j['short'] as String?,
        iconName: j['icon'] as String?,
        available: _available(j['status']),
        lessons: _maps(j['lessons']).map(PrepLessonRef.fromJson).toList(),
      );

  int get availableLessons => lessons.where((l) => l.available).length;
}

class PrepSpecialty {
  PrepSpecialty({
    required this.id,
    required this.title,
    required this.available,
    required this.systems,
    this.iconName,
  });
  final String id;
  final PrepText title;
  final String? iconName;
  final bool available;
  final List<PrepSystem> systems;

  factory PrepSpecialty.fromJson(Map<String, dynamic> j) => PrepSpecialty(
        id: j['id'] as String,
        title: PrepText.fromJson(j['title']),
        iconName: j['icon'] as String?,
        available: _available(j['status']),
        systems: _maps(j['systems']).map(PrepSystem.fromJson).toList(),
      );
}

class PrepCatalog {
  PrepCatalog(this.specialties);
  final List<PrepSpecialty> specialties;

  factory PrepCatalog.fromJson(Map<String, dynamic> j) =>
      PrepCatalog(_maps(j['specialties']).map(PrepSpecialty.fromJson).toList());

  /// كل دروس الفهرس (للبحث بالـid).
  Iterable<PrepLessonRef> get allLessons =>
      specialties.expand((s) => s.systems).expand((s) => s.lessons);

  PrepLessonRef? lessonById(String id) {
    for (final l in allLessons) {
      if (l.id == id) return l;
    }
    return null;
  }
}

/// مجموعة أسئلة في التاريخ المرضي (عنوان + بنود).
class PrepGroup {
  PrepGroup({required this.id, required this.title, required this.items});
  final String id;
  final PrepText title;
  final List<PrepText> items;

  factory PrepGroup.fromJson(Map<String, dynamic> j) => PrepGroup(
        id: (j['id'] ?? '') as String,
        title: PrepText.fromJson(j['title']),
        items: ((j['items'] as List?) ?? const []).map(PrepText.fromJson).toList(),
      );
}

/// خطوة فحص أو فحص مخبري (عنوان + تفصيل).
class PrepStep {
  PrepStep({required this.id, required this.title, required this.detail, this.source});
  final String id;
  final PrepText title;
  final PrepText detail;
  final String? source; // مصدر القيم الرقمية في التفصيل

  factory PrepStep.fromJson(Map<String, dynamic> j) => PrepStep(
        id: (j['id'] ?? '') as String,
        title: PrepText.fromJson(j['title']),
        detail: PrepText.fromJson(j['detail']),
        source: _source(j),
      );
}

class PrepQuestion {
  PrepQuestion({
    required this.id,
    required this.question,
    required this.options,
    required this.answer,
    required this.explanation,
    this.section,
    this.source,
  });
  final String id;
  final PrepText question;
  final List<PrepText> options;
  final int answer; // فهرس الخيار الصحيح
  final PrepText explanation;

  /// القسم الذي يراجَع عند الخطأ (من [prepSectionIds]). السؤال الافتتاحي بلا قسم.
  final String? section;
  final String? source; // مصدر القيم الرقمية في السؤال

  factory PrepQuestion.fromJson(Map<String, dynamic> j) => PrepQuestion(
        id: (j['id'] ?? '') as String,
        question: PrepText.fromJson(j['question']),
        options: ((j['options'] as List?) ?? const []).map(PrepText.fromJson).toList(),
        answer: j['answer'] as int,
        explanation: PrepText.fromJson(j['explanation']),
        section: j['section'] as String?,
        source: _source(j),
      );
}

/// الحالة المرتبطة بالدرس. [caseKey] مفتاح الحالة الثابت (اسم ملفها في backend/seeds)،
/// والمطابقة به أولًا (GET /osce/cases?case_key=...؛ رقم الحالة يختلف بين خادم وآخر).
/// [caseTitle] احتياط لخادم أقدم لا يعرف case_key (كان يُرجع العنوان الكامل).
/// [stationTitle] عنوان محايد لا يذكر التشخيص.
class PrepPractice {
  PrepPractice({required this.caseKey, required this.caseTitle, required this.stationTitle});
  final String caseKey;
  final String caseTitle;
  final PrepText stationTitle;

  static PrepPractice? fromJson(Object? j) {
    if (j is! Map) return null;
    final title = (j['case_title'] ?? '') as String;
    if (title.trim().isEmpty) return null;
    return PrepPractice(
      caseKey: (j['case_key'] ?? '') as String,
      caseTitle: title,
      stationTitle: PrepText.fromJson(j['station_title']),
    );
  }
}

/// بطاقة السيناريو: مريض قصير الوصف، ما سيطلبه الممتحن، ووقت الغرفة.
class PrepScenario {
  PrepScenario({required this.vignette, required this.task, this.minutes, this.note, this.source});
  final PrepText vignette;
  final PrepText task;
  final int? minutes;
  final PrepText? note; // توزيع العلامات كما ورد في التقارير
  final String? source;

  static PrepScenario? fromJson(Object? j) {
    if (j is! Map) return null;
    final vignette = PrepText.fromJson(j['vignette']);
    if (vignette.isEmpty) return null;
    return PrepScenario(
      vignette: vignette,
      task: PrepText.fromJson(j['task']),
      minutes: (j['minutes'] as num?)?.toInt(),
      note: j['note'] is Map ? PrepText.fromJson(j['note']) : null,
      source: _source(j),
    );
  }
}

/// سؤال ممتحن مع إجابته المختصرة. [asked]: سُئل فعلًا في النجاح، وإلا «سؤال متوقع».
class PrepExaminerQuestion {
  PrepExaminerQuestion({
    required this.id,
    required this.question,
    required this.answer,
    required this.asked,
    this.source,
  });
  final String id;
  final PrepText question;
  final PrepText answer;
  final bool asked;
  final String? source;

  factory PrepExaminerQuestion.fromJson(Map<String, dynamic> j) => PrepExaminerQuestion(
        id: (j['id'] ?? '') as String,
        question: PrepText.fromJson(j['question']),
        answer: PrepText.fromJson(j['answer']),
        asked: j['asked'] == true,
        source: _source(j),
      );
}

/// «ماذا يسأل الممتحنون في النجاح»: أسئلة النقاش وأخطاء الطلاب الحقيقية.
class PrepExaminer {
  PrepExaminer({
    required this.questions,
    required this.mistakes,
    required this.seconds,
    this.source,
  });
  final List<PrepExaminerQuestion> questions;
  final List<PrepText> mistakes;
  final int seconds; // مدة نشاط «أسئلة الممتحن»
  final String? source;

  static PrepExaminer? fromJson(Object? j) {
    if (j is! Map) return null;
    return PrepExaminer(
      questions: _maps(j['questions']).map(PrepExaminerQuestion.fromJson).toList(),
      mistakes: ((j['mistakes'] as List?) ?? const []).map(PrepText.fromJson).toList(),
      seconds: (j['seconds'] as num?)?.toInt() ?? prepVivaSeconds,
      source: _source(j),
    );
  }
}

/// جملة من أداء طالب مكتوب في نشاط «اكتشاف الخطأ».
class PrepSpotSegment {
  PrepSpotSegment({required this.id, required this.text, required this.mistake, this.explanation});
  final String id;
  final PrepText text;
  final bool mistake;
  final PrepText? explanation; // لماذا هي خطأ

  factory PrepSpotSegment.fromJson(Map<String, dynamic> j) => PrepSpotSegment(
        id: (j['id'] ?? '') as String,
        text: PrepText.fromJson(j['text']),
        mistake: j['mistake'] == true,
        explanation: j['explanation'] is Map ? PrepText.fromJson(j['explanation']) : null,
      );
}

class PrepSpot {
  PrepSpot({required this.intro, required this.segments});
  final PrepText intro;
  final List<PrepSpotSegment> segments;

  int get mistakeCount => segments.where((s) => s.mistake).length;

  static PrepSpot? fromJson(Object? j) {
    if (j is! Map) return null;
    final segments = _maps(j['segments']).map(PrepSpotSegment.fromJson).toList();
    if (segments.isEmpty) return null;
    return PrepSpot(intro: PrepText.fromJson(j['intro']), segments: segments);
  }
}

/// درس كامل بأقسامه الثابتة.
class PrepLesson {
  PrepLesson({
    required this.id,
    required this.title,
    required this.summary,
    required this.objectives,
    required this.history,
    required this.examination,
    required this.investigations,
    required this.pitfalls,
    required this.quiz,
    required this.sources,
    this.practice,
    this.preQuestion,
    this.keyPoints = const [],
    this.figures = const {},
    this.scenario,
    this.checkpoints = const [],
    this.examiner,
    this.spot,
    this.orderSteps = const [],
    this.resources = const {},
  });
  final String id;
  final PrepText title;
  final PrepText summary;
  final List<PrepText> objectives;
  final List<PrepGroup> history;
  final List<PrepStep> examination;
  final List<PrepStep> investigations;
  final List<PrepText> pitfalls;
  final PrepPractice? practice;
  final PrepQuestion? preQuestion; // سؤال واحد قبل الدرس
  final List<PrepText> keyPoints; // أهم نقاط الدرس
  final List<PrepQuestion> quiz;
  final List<String> sources;

  /// صورة توضيحية اختيارية لكل قسم: id القسم -> اسم ملف SVG في [prepFigureDir].
  final Map<String, String> figures;

  final PrepScenario? scenario;

  /// سؤال تحقق واحد لكل قسم (غير أسئلة الكويز النهائي [quiz]).
  final List<PrepQuestion> checkpoints;
  final PrepExaminer? examiner;
  final PrepSpot? spot;

  /// نشاط «رتّب الخطوات»: ids من [examination] بترتيبها الصحيح (دروس الفحص فقط).
  final List<String> orderSteps;

  /// مصادر «للتعمق» لكل قسم: id القسم -> قائمة المصادر.
  final Map<String, List<LearnResource>> resources;

  PrepQuestion? checkpointFor(String section) {
    for (final q in checkpoints) {
      if (q.section == section) return q;
    }
    return null;
  }

  /// مدرّبات التفسير الموجودة في التطبيق: id خطوة الفحوصات (ثابت في JSON) ⇒ المدرّب.
  static const List<String> trainerIds = ['ecg', 'abg'];

  /// روابط «تمارين ECG / ABG» تحت قسم الفحوصات: كل مدرّب له خطوة فحوصات بنفس الـid
  /// في هذا الدرس (مثل ألم الصدر ⇒ ecg، الربو ⇒ abg). بلا خطوة ⇒ بلا رابط.
  List<String> get trainers => [
        for (final id in trainerIds)
          if (investigations.any((s) => s.id == id)) id,
      ];

  PrepStep? examinationStep(String id) {
    for (final s in examination) {
      if (s.id == id) return s;
    }
    return null;
  }

  String? figureAsset(String section) {
    final name = figures[section];
    return name == null ? null : '$prepFigureDir$name';
  }

  factory PrepLesson.fromJson(Map<String, dynamic> j) => PrepLesson(
        id: j['id'] as String,
        title: PrepText.fromJson(j['title']),
        summary: PrepText.fromJson(j['summary']),
        objectives: ((j['objectives'] as List?) ?? const []).map(PrepText.fromJson).toList(),
        history: _maps(j['history']).map(PrepGroup.fromJson).toList(),
        examination: _maps(j['examination']).map(PrepStep.fromJson).toList(),
        investigations: _maps(j['investigations']).map(PrepStep.fromJson).toList(),
        pitfalls: ((j['pitfalls'] as List?) ?? const []).map(PrepText.fromJson).toList(),
        practice: PrepPractice.fromJson(j['practice']),
        preQuestion: j['pre_question'] is Map
            ? PrepQuestion.fromJson((j['pre_question'] as Map).cast<String, dynamic>())
            : null,
        keyPoints: ((j['key_points'] as List?) ?? const []).map(PrepText.fromJson).toList(),
        quiz: _maps(j['quiz']).map(PrepQuestion.fromJson).toList(),
        sources: ((j['sources'] as List?) ?? const []).map((e) => e as String).toList(),
        figures: _figures(j['figure']),
        scenario: PrepScenario.fromJson(j['scenario']),
        checkpoints: _maps(j['checkpoints']).map(PrepQuestion.fromJson).toList(),
        examiner: PrepExaminer.fromJson(j['examiner']),
        spot: PrepSpot.fromJson(j['spot']),
        orderSteps: j['order'] is Map
            ? (((j['order'] as Map)['steps'] as List?) ?? const []).map((e) => e as String).toList()
            : const [],
        resources: {
          if (j['resources'] is Map)
            for (final e in (j['resources'] as Map).entries)
              e.key as String: LearnResource.listFromJson(e.value),
        },
      );
}
