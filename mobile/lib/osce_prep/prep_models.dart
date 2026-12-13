import 'package:flutter/material.dart';

import '../l10n/app_language.dart';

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

  /// النص بلغة التطبيق الحالية.
  String get text => tr(ar, en);
  bool get isEmpty => ar.trim().isEmpty && en.trim().isEmpty;
}

bool _available(Object? status) => status == 'available';

String? _source(Map m) {
  final s = m['source'];
  return s is String && s.trim().isNotEmpty ? s.trim() : null;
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
  });
  final String id;
  final PrepText question;
  final List<PrepText> options;
  final int answer; // فهرس الخيار الصحيح
  final PrepText explanation;

  factory PrepQuestion.fromJson(Map<String, dynamic> j) => PrepQuestion(
        id: (j['id'] ?? '') as String,
        question: PrepText.fromJson(j['question']),
        options: ((j['options'] as List?) ?? const []).map(PrepText.fromJson).toList(),
        answer: j['answer'] as int,
        explanation: PrepText.fromJson(j['explanation']),
      );
}

/// الحالة المرتبطة بالدرس. الربط بعنوان الحالة على الخادم (مفتاحها الطبيعي الثابت)،
/// لأن رقمها يختلف بين خادم وآخر. [stationTitle] عنوان محايد لا يذكر التشخيص.
class PrepPractice {
  PrepPractice({required this.caseTitle, required this.stationTitle});
  final String caseTitle;
  final PrepText stationTitle;

  static PrepPractice? fromJson(Object? j) {
    if (j is! Map) return null;
    final title = (j['case_title'] ?? '') as String;
    if (title.trim().isEmpty) return null;
    return PrepPractice(
      caseTitle: title,
      stationTitle: PrepText.fromJson(j['station_title']),
    );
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
      );
}
