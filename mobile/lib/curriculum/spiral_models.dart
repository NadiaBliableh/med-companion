// المنهج الحلزوني: خريطة تنقّل (سنة × نظام) تُقرأ من assets/curriculum/spiral.json.
// لا محتوى طبي هنا: كل خلية «متاحة» تربط بوجهات موجودة في التطبيق، والباقي «قريبًا» مع سطر خطة.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../abg_trainer/abg_repository.dart';
import '../ecg_trainer/ecg_repository.dart';
import '../l10n/app_language.dart';
import '../osce_prep/prep_lesson_link.dart' show isPrepLessonId;
import '../osce_prep/prep_models.dart' show prepIcon;
import '../osce_prep/prep_progress.dart';

/// نص واجهة بلغتين (عناوين التنقّل تتبع لغة التطبيق).
class SpiralText {
  const SpiralText(this.ar, this.en);
  final String ar;
  final String en;

  factory SpiralText.fromJson(Object? j, String where) {
    final m = j is Map ? j : const {};
    final ar = m['ar'], en = m['en'];
    if (ar is! String || en is! String || ar.trim().isEmpty || en.trim().isEmpty) {
      throw FormatException('$where: needs "ar" and "en"');
    }
    return SpiralText(ar, en);
  }

  String get text => tr(ar, en);
}

/// أنواع الوجهات. كل نوع = شاشة موجودة في التطبيق. [code] هو القيمة في JSON.
enum SpiralLinkKind {
  lesson('lesson'), // درس من الخادم بمفتاحه الثابت lesson_key
  heartExplorer('heart_explorer'), // مستكشف القلب ثلاثي الأبعاد
  ecgTrainer('ecg_trainer'),
  abgTrainer('abg_trainer'),
  prepLesson('osce_prep_lesson'), // درس OSCE Prep بمعرّفه في catalog.json
  osceCases('osce_cases'); // محطات OSCE لتخصّص (بالتخصّص فقط، بلا مفاتيح حالات ولا تشخيص)

  const SpiralLinkKind(this.code);
  final String code;

  static SpiralLinkKind fromCode(Object? c) => values.firstWhere(
        (k) => k.code == c,
        orElse: () => throw FormatException('unknown link kind "$c"'),
      );
}

final RegExp _lessonKey = RegExp(r'^[a-z][a-z0-9_]{1,59}$'); // نفس قيد الخادم
final RegExp _specialty = RegExp(r'^[a-z][a-z ]{1,39}$');

class SpiralLink {
  const SpiralLink({
    required this.kind,
    this.title,
    this.lessonKey,
    this.lessonId,
    this.specialties = const [],
  });

  final SpiralLinkKind kind;

  /// عنوان الوجهة. دروس OSCE Prep بلا عنوان هنا: يؤخذ من الفهرس (لا تكرار).
  final SpiralText? title;
  final String? lessonKey; // lesson
  final String? lessonId; // osce_prep_lesson
  final List<String> specialties; // osce_cases (أحرف صغيرة)

  factory SpiralLink.fromJson(Map<String, dynamic> j, String where) {
    final kind = SpiralLinkKind.fromCode(j['kind']);
    final title = j['title'] == null ? null : SpiralText.fromJson(j['title'], '$where title');
    if (title == null && kind != SpiralLinkKind.prepLesson) {
      throw FormatException('$where: ${kind.code} needs a title');
    }
    String? lessonKey, lessonId;
    var specialties = const <String>[];
    switch (kind) {
      case SpiralLinkKind.lesson:
        final k = j['lesson_key'];
        if (k is! String || !_lessonKey.hasMatch(k)) throw FormatException('$where: bad lesson_key');
        lessonKey = k;
      case SpiralLinkKind.prepLesson:
        final id = j['lesson_id'];
        if (id is! String || !isPrepLessonId(id)) throw FormatException('$where: bad lesson_id');
        lessonId = id;
      case SpiralLinkKind.osceCases:
        final s = j['specialties'];
        if (s is! List || s.isEmpty || s.any((x) => x is! String || !_specialty.hasMatch(x))) {
          throw FormatException('$where: bad specialties');
        }
        specialties = List<String>.unmodifiable(s.cast<String>());
      case SpiralLinkKind.heartExplorer:
      case SpiralLinkKind.ecgTrainer:
      case SpiralLinkKind.abgTrainer:
        break;
    }
    return SpiralLink(
        kind: kind, title: title, lessonKey: lessonKey, lessonId: lessonId, specialties: specialties);
  }

  IconData get icon => switch (kind) {
        SpiralLinkKind.lesson => Icons.menu_book_outlined,
        SpiralLinkKind.heartExplorer => Icons.view_in_ar,
        SpiralLinkKind.ecgTrainer => Icons.monitor_heart_outlined,
        SpiralLinkKind.abgTrainer => Icons.science_outlined,
        SpiralLinkKind.prepLesson => Icons.fact_check_outlined,
        SpiralLinkKind.osceCases => Icons.assignment_outlined,
      };

  /// سطر فرعي يصف نوع الوجهة.
  String get kindLabel => switch (kind) {
        SpiralLinkKind.lesson => tr('درس تفاعلي', 'Interactive lesson'),
        SpiralLinkKind.heartExplorer => tr('نموذج ثلاثي الأبعاد', '3D model'),
        SpiralLinkKind.ecgTrainer || SpiralLinkKind.abgTrainer => tr('تمارين تفسير', 'Interpretation practice'),
        SpiralLinkKind.prepLesson => tr('درس تحضير OSCE', 'OSCE Prep lesson'),
        SpiralLinkKind.osceCases => tr('محطات مريض افتراضي', 'Virtual-patient stations'),
      };
}

class SpiralYear {
  const SpiralYear({required this.id, required this.short, required this.label, required this.level});
  final String id; // y1..y6
  final String short; // Y1..Y6
  final SpiralText label; // «السنة الثانية»
  final SpiralText level; // «التشريح وعلم وظائف الأعضاء»
}

class SpiralSystem {
  const SpiralSystem({required this.id, required this.title, required this.iconName});
  final String id;
  final SpiralText title;
  final String iconName;

  IconData get icon => iconName == 'bloodtype' ? Icons.bloodtype_outlined : prepIcon(iconName);
}

enum SpiralStatus { available, comingSoon }

class SpiralCell {
  const SpiralCell({
    required this.year,
    required this.system,
    required this.title,
    required this.status,
    this.links = const [],
    this.plan,
  });
  final SpiralYear year;
  final SpiralSystem system;
  final SpiralText title;
  final SpiralStatus status;
  final List<SpiralLink> links; // available فقط
  final SpiralText? plan; // coming_soon فقط: سطر عمّا سيوضع هنا

  String get id => '${year.id}-${system.id}';
  bool get available => status == SpiralStatus.available;

  /// وصف المستوى (يأتي من السنة: نفس المستوى لكل أنظمة السنة).
  SpiralText get level => year.level;
}

/// الخريطة كاملة: كل (سنة، نظام) له خلية واحدة بالضبط.
class SpiralCurriculum {
  SpiralCurriculum._(this.legend, this.years, this.systems, this._cells);

  final SpiralText legend;
  final List<SpiralYear> years;
  final List<SpiralSystem> systems;
  final Map<String, SpiralCell> _cells;

  Iterable<SpiralCell> get cells => _cells.values;
  SpiralCell cell(SpiralYear y, SpiralSystem s) => _cells['${y.id}-${s.id}']!;

  factory SpiralCurriculum.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> maps(Object? v) =>
        [for (final e in (v as List?) ?? const []) (e as Map).cast<String, dynamic>()];

    final years = [
      for (final y in maps(j['years']))
        SpiralYear(
          id: y['id'] as String,
          short: y['short'] as String,
          label: SpiralText.fromJson(y['label'], 'year ${y['id']} label'),
          level: SpiralText.fromJson(y['level'], 'year ${y['id']} level'),
        ),
    ];
    final systems = [
      for (final s in maps(j['systems']))
        SpiralSystem(
          id: s['id'] as String,
          title: SpiralText.fromJson(s['title'], 'system ${s['id']}'),
          iconName: (s['icon'] ?? '') as String,
        ),
    ];
    if (years.isEmpty || systems.isEmpty) throw const FormatException('no years or systems');
    final yearById = {for (final y in years) y.id: y};
    final systemById = {for (final s in systems) s.id: s};
    if (yearById.length != years.length || systemById.length != systems.length) {
      throw const FormatException('duplicate year or system id');
    }

    final cells = <String, SpiralCell>{};
    for (final c in maps(j['cells'])) {
      final where = 'cell ${c['year']}/${c['system']}';
      final year = yearById[c['year']], system = systemById[c['system']];
      if (year == null || system == null) throw FormatException('$where: unknown year or system');
      final rawLinks = maps(c['links']);
      final links = [
        for (var i = 0; i < rawLinks.length; i++) SpiralLink.fromJson(rawLinks[i], '$where link $i'),
      ];
      final SpiralStatus status;
      SpiralText? plan;
      switch (c['status']) {
        case 'available':
          status = SpiralStatus.available;
          if (links.isEmpty) throw FormatException('$where: available without links');
        case 'coming_soon':
          status = SpiralStatus.comingSoon;
          if (links.isNotEmpty) throw FormatException('$where: coming_soon with links');
          plan = SpiralText.fromJson(c['plan'], '$where plan');
        default:
          throw FormatException('$where: unknown status "${c['status']}"');
      }
      final cell = SpiralCell(
        year: year,
        system: system,
        title: SpiralText.fromJson(c['title'], '$where title'),
        status: status,
        links: List.unmodifiable(links),
        plan: plan,
      );
      if (cells.containsKey(cell.id)) throw FormatException('$where: duplicate cell');
      cells[cell.id] = cell;
    }
    for (final y in years) {
      for (final s in systems) {
        if (!cells.containsKey('${y.id}-${s.id}')) throw FormatException('missing cell ${y.id}/${s.id}');
      }
    }
    return SpiralCurriculum._(SpiralText.fromJson(j['legend'], 'legend'), years, systems, cells);
  }
}

class SpiralRepository {
  SpiralRepository({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  static const String asset = 'assets/curriculum/spiral.json';

  final AssetBundle _bundle;
  SpiralCurriculum? _curriculum;

  Future<SpiralCurriculum> load() async => _curriculum ??=
      SpiralCurriculum.fromJson(jsonDecode(await _bundle.loadString(asset)) as Map<String, dynamic>);
}

/// تقدّم الطالب المحفوظ على الجهاز (ECG، ABG، OSCE Prep) لعلامة ✓ على الخلايا.
/// دروس الخادم ومحطات OSCE لا تُقرأ هنا (تحتاج شبكة).
class SpiralLocalProgress {
  const SpiralLocalProgress({this.ecg = false, this.abg = false, this.prepLessons = const {}});

  final bool ecg; // حُلّ تمرين ECG واحد على الأقل
  final bool abg; // حُلّت حالة ABG واحدة على الأقل
  final Set<String> prepLessons; // دروس OSCE Prep التي بُدئت

  static Future<SpiralLocalProgress> load({
    EcgProgressStore? ecgStore,
    AbgProgressStore? abgStore,
    PrepProgressStore? prepStore,
  }) async {
    Future<T> safe<T>(Future<T> Function() read, T fallback) async {
      try {
        return await read();
      } catch (_) {
        return fallback; // ✓ تلميح فقط: خطأ القراءة لا يوقف الشاشة
      }
    }

    final ecg = await safe(() async => (await (ecgStore ?? SecureEcgProgressStore()).load()).isNotEmpty, false);
    final abg = await safe(() async => (await (abgStore ?? SecureAbgProgressStore()).load()).totalCases > 0, false);
    final prep = await safe(() async {
      final p = await (prepStore ?? SecurePrepProgressStore()).load();
      return {for (final e in p.lessons.entries) if (e.value.started) e.key};
    }, <String>{});
    return SpiralLocalProgress(ecg: ecg, abg: abg, prepLessons: prep);
  }

  bool hasLink(SpiralLink l) => switch (l.kind) {
        SpiralLinkKind.ecgTrainer => ecg,
        SpiralLinkKind.abgTrainer => abg,
        SpiralLinkKind.prepLesson => prepLessons.contains(l.lessonId),
        _ => false,
      };

  bool hasCell(SpiralCell c) => c.links.any(hasLink);
}
