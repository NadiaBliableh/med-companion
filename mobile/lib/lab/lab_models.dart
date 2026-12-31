// دروس المختبر التفاعلي (web/break_it_lab): الفهرس في assets/labs/catalog.json، وملف الدرس هو
// نفسه الذي تقرأه الصفحة. التطبيق يحتاج منه الخطوات (للاستئناف) والبطاقات فقط.
import 'dart:convert';

import 'package:flutter/services.dart';

import '../osce_prep/prep_lesson_link.dart' show isPrepLessonId;
import '../osce_prep/prep_models.dart';
import 'lab_url.dart' show LabEngine;
import 'lab_validator.dart';

class LabLessonRef {
  const LabLessonRef({required this.id, required this.title, required this.available, required this.asset});
  final String id;
  final String title; // محتوى: إنجليزي دائمًا
  final bool available;
  final String asset;

  /// اسم الملف بلا امتداد: معامل `lesson` في عنوان الصفحة.
  String get page => asset.split('/').last.replaceAll('.json', '');
}

class LabCatalog {
  const LabCatalog(this.lessons);
  final List<LabLessonRef> lessons;

  LabLessonRef? byId(String id) {
    for (final l in lessons) {
      if (l.id == id) return l;
    }
    return null;
  }

  factory LabCatalog.fromJson(Map<String, dynamic> j) {
    final lessons = <LabLessonRef>[];
    for (final e in (j['lessons'] as List?) ?? const []) {
      final m = (e as Map).cast<String, dynamic>();
      final id = m['id'], title = m['title'], asset = m['asset'];
      if (id is! String || !isPrepLessonId(id) || lessons.any((l) => l.id == id)) {
        throw FormatException('labs catalog: bad or duplicate id "$id"');
      }
      if (title is! String || title.trim().isEmpty) throw FormatException('labs catalog: $id needs a title');
      if (asset is! String || !RegExp(r'^[a-z0-9_/-]+\.json$').hasMatch(asset)) {
        throw FormatException('labs catalog: $id has a bad asset');
      }
      lessons.add(LabLessonRef(id: id, title: title, available: m['status'] == 'available', asset: asset));
    }
    return LabCatalog(List.unmodifiable(lessons));
  }
}

class LabCard {
  const LabCard(this.id, this.front, this.back);
  final String id;
  final String front;
  final String back;
}

class LabLesson {
  const LabLesson({
    required this.id,
    required this.title,
    required this.stepIds,
    required this.cards,
    this.engine = LabEngine.conduction,
    this.stationLink = false,
  });
  final String id;
  final String title;
  final LabEngine engine; // أي صفحة تعرض الدرس
  final bool stationLink; // رابط اختياري في خاتمة الدرس إلى مكتبة المحطات
  final List<String> stepIds;
  final List<LabCard> cards;

  factory LabLesson.fromJson(Map<String, dynamic> j) {
    final problems = validateLabJson(j);
    if (problems.isNotEmpty) throw FormatException('lab lesson: ${problems.first}');
    return LabLesson(
      id: j['id'] as String,
      title: j['title'] as String,
      stepIds: [for (final s in j['steps'] as List) (s as Map)['id'] as String],
      cards: [
        for (final c in j['cards'] as List)
          LabCard((c as Map)['id'] as String, c['front'] as String, c['back'] as String),
      ],
      engine: LabEngine.of(j['engine']),
      stationLink: j['station_link'] == true,
    );
  }

  /// بطاقات الدرس كأسئلة «كشف الإجابة»، فيحوّلها مزوّد البطاقات الموجود (VivaCardProvider).
  PrepLesson asPrepLesson() => PrepLesson(
        id: id,
        title: PrepText(title, title),
        summary: PrepText(title, title),
        objectives: const [],
        history: const [],
        examination: const [],
        investigations: const [],
        pitfalls: const [],
        quiz: const [],
        sources: const [],
        examiner: PrepExaminer(
          questions: [
            for (final c in cards)
              PrepExaminerQuestion(
                id: c.id,
                question: PrepText(c.front, c.front),
                answer: PrepText(c.back, c.back),
                asked: false,
              ),
          ],
          mistakes: const [],
          seconds: prepVivaSeconds,
        ),
      );
}

class LabRepository {
  LabRepository({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  static const String catalogAsset = 'assets/labs/catalog.json';

  final AssetBundle _bundle;

  // بلا cache: الـbundle يحفظ التحميل الفاشل أيضًا، فلا تنجح «إعادة المحاولة» بعده.
  Future<Map<String, dynamic>> _json(String asset) async =>
      jsonDecode(await _bundle.loadString(asset, cache: false)) as Map<String, dynamic>;

  Future<LabCatalog> catalog() async => LabCatalog.fromJson(await _json(catalogAsset));

  Future<LabLesson> lesson(LabLessonRef ref) async {
    final lesson = LabLesson.fromJson(await _json(ref.asset));
    if (lesson.id != ref.id) throw StateError('lab file id "${lesson.id}" does not match "${ref.id}"');
    return lesson;
  }
}
