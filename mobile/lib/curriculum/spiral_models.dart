// المنهج الحلزوني: خريطة تنقّل تُقرأ من assets/curriculum/spiral.json.
// السنة ← موادها (بلا فصول)، وكل مادة موسومة بالأجهزة التي تغطيها؛ فيُعرض المنهج حسب السنة
// أو حسب الجهاز عبر السنين. لا محتوى طبي هنا: كل مادة «متاحة» تربط بوجهات موجودة في التطبيق،
// والباقي «قريبًا» مع سطر خطة.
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
  patientFirstLesson('patient_first_lesson'), // درس «المريض أولًا» بمعرّفه في patient_first/catalog.json
  interactiveLab('interactive_lab'), // مختبر تفاعلي بمعرّفه في labs/catalog.json
  // محطات OSCE: بالتخصّص، أو بمفتاح الحالة الثابت (كما في OSCE Prep). الواجهة تعرض
  // عنوان الشكوى فقط من الخادم، لا المفتاح ولا التشخيص.
  osceCases('osce_cases');

  const SpiralLinkKind(this.code);
  final String code;

  static SpiralLinkKind fromCode(Object? c) => values.firstWhere(
        (k) => k.code == c,
        orElse: () => throw FormatException('unknown link kind "$c"'),
      );
}

final RegExp _lessonKey = RegExp(r'^[a-z][a-z0-9_]{1,59}$'); // نفس قيد الخادم
final RegExp _specialty = RegExp(r'^[a-z][a-z ]{1,39}$');
final RegExp _caseKey = RegExp(r'^[a-z][a-z0-9_]{1,99}$'); // اسم ملف الحالة في backend/seeds
final RegExp _subjectId = RegExp(r'^y[1-6]-[a-z0-9]+(-[a-z0-9]+)*$');

class SpiralLink {
  const SpiralLink({
    required this.kind,
    this.title,
    this.lessonKey,
    this.lessonId,
    this.specialties = const [],
    this.caseKeys = const [],
  });

  final SpiralLinkKind kind;

  /// عنوان الوجهة. دروس OSCE Prep بلا عنوان هنا: يؤخذ من الفهرس (لا تكرار).
  final SpiralText? title;
  final String? lessonKey; // lesson
  final String? lessonId; // osce_prep_lesson و patient_first_lesson و interactive_lab
  final List<String> specialties; // osce_cases بالتخصّص (أحرف صغيرة)
  final List<String> caseKeys; // osce_cases بمفاتيح حالات محدّدة (أحدهما فقط)

  factory SpiralLink.fromJson(Map<String, dynamic> j, String where) {
    final kind = SpiralLinkKind.fromCode(j['kind']);
    final title = j['title'] == null ? null : SpiralText.fromJson(j['title'], '$where title');
    if (title == null && kind != SpiralLinkKind.prepLesson) {
      throw FormatException('$where: ${kind.code} needs a title');
    }
    String? lessonKey, lessonId;
    var specialties = const <String>[], caseKeys = const <String>[];
    List<String>? strings(Object? v, RegExp re) =>
        v is List && v.isNotEmpty && v.every((x) => x is String && re.hasMatch(x))
            ? List<String>.unmodifiable(v.cast<String>())
            : null;
    switch (kind) {
      case SpiralLinkKind.lesson:
        final k = j['lesson_key'];
        if (k is! String || !_lessonKey.hasMatch(k)) throw FormatException('$where: bad lesson_key');
        lessonKey = k;
      case SpiralLinkKind.prepLesson:
      case SpiralLinkKind.patientFirstLesson:
      case SpiralLinkKind.interactiveLab:
        final id = j['lesson_id'];
        if (id is! String || !isPrepLessonId(id)) throw FormatException('$where: bad lesson_id');
        lessonId = id;
      case SpiralLinkKind.osceCases:
        final hasS = j.containsKey('specialties'), hasK = j.containsKey('case_keys');
        if (hasS == hasK) throw FormatException('$where: needs specialties or case_keys (one of them)');
        if (hasS) {
          specialties = strings(j['specialties'], _specialty) ?? (throw FormatException('$where: bad specialties'));
        } else {
          caseKeys = strings(j['case_keys'], _caseKey) ?? (throw FormatException('$where: bad case_keys'));
        }
      case SpiralLinkKind.heartExplorer:
      case SpiralLinkKind.ecgTrainer:
      case SpiralLinkKind.abgTrainer:
        break;
    }
    return SpiralLink(
        kind: kind,
        title: title,
        lessonKey: lessonKey,
        lessonId: lessonId,
        specialties: specialties,
        caseKeys: caseKeys);
  }

  IconData get icon => switch (kind) {
        SpiralLinkKind.lesson => Icons.menu_book_outlined,
        SpiralLinkKind.heartExplorer => Icons.view_in_ar,
        SpiralLinkKind.ecgTrainer => Icons.monitor_heart_outlined,
        SpiralLinkKind.abgTrainer => Icons.science_outlined,
        SpiralLinkKind.prepLesson => Icons.fact_check_outlined,
        SpiralLinkKind.patientFirstLesson => Icons.psychology_alt_outlined,
        SpiralLinkKind.interactiveLab => Icons.touch_app_outlined,
        SpiralLinkKind.osceCases => Icons.assignment_outlined,
      };

  /// سطر فرعي يصف نوع الوجهة.
  String get kindLabel => switch (kind) {
        SpiralLinkKind.lesson => tr('درس تفاعلي', 'Interactive lesson'),
        SpiralLinkKind.heartExplorer => tr('نموذج ثلاثي الأبعاد', '3D model'),
        SpiralLinkKind.ecgTrainer || SpiralLinkKind.abgTrainer => tr('تمارين تفسير', 'Interpretation practice'),
        SpiralLinkKind.prepLesson => tr('درس تحضير OSCE', 'OSCE Prep lesson'),
        SpiralLinkKind.patientFirstLesson => tr('درس يبدأ بمريض', 'Patient-first lesson'),
        SpiralLinkKind.interactiveLab => tr('مختبر تفاعلي', 'Interactive lab'),
        SpiralLinkKind.osceCases => tr('محطات مريض افتراضي', 'Virtual-patient stations'),
      };
}

class SpiralYear {
  const SpiralYear({
    required this.id,
    required this.short,
    required this.label,
    required this.level,
    this.needsReview = false,
  });
  final String id; // y1..y6
  final String short; // Y1..Y6
  final SpiralText label; // «السنة الثانية»
  final SpiralText level; // «التشريح ووظائف الأعضاء والأحياء الدقيقة»

  /// السنة غير موجودة في المرجع (الرابعة والسادسة): تظهر بعلامة «بحاجة إلى تأكيد».
  final bool needsReview;
}

/// أيقونات خاصة بالمنهج (غير موجودة في أيقونات فهرس OSCE Prep).
const Map<String, IconData> _spiralIcons = {
  'bloodtype': Icons.bloodtype_outlined,
  'accessibility': Icons.accessibility_new,
  'school': Icons.school_outlined,
};

class SpiralSystem {
  const SpiralSystem({required this.id, required this.title, required this.iconName});
  final String id;
  final SpiralText title;
  final String iconName;

  IconData get icon => _spiralIcons[iconName] ?? prepIcon(iconName);
}

enum SpiralStatus { available, comingSoon }

/// مادة في سنة، موسومة بالأجهزة التي تغطيها.
class SpiralSubject {
  const SpiralSubject({
    required this.id,
    required this.year,
    required this.title,
    required this.systems,
    required this.status,
    this.links = const [],
    this.plan,
    this.needsReview = false,
  });
  final String id; // y2-physiology-1
  final SpiralYear year;
  final SpiralText title;
  final List<SpiralSystem> systems; // واحد على الأقل
  final SpiralStatus status;
  final List<SpiralLink> links; // available فقط
  final SpiralText? plan; // coming_soon فقط: سطر عمّا سيوضع هنا

  /// وسم الأجهزة أو المادة نفسها افتراض يراجعه الطبيب (لا يظهر للطالب).
  final bool needsReview;

  bool get available => status == SpiralStatus.available;
  bool covers(SpiralSystem s) => systems.contains(s);

  /// الأجهزة بسطر واحد: «القلب والأوعية · الجهاز التنفسي».
  String get systemsText => systems.map((s) => s.title.text).join(' · ');
}

/// يرفض أي مفتاح «semester» في الملف: المنهج حسب السنة فقط.
void _noSemesters(Object? v, String where) {
  if (v is Map) {
    for (final e in v.entries) {
      if ('${e.key}'.toLowerCase().contains('semester')) throw FormatException('$where: semesters are not used');
      _noSemesters(e.value, '$where.${e.key}');
    }
  } else if (v is List) {
    for (var i = 0; i < v.length; i++) {
      _noSemesters(v[i], '$where[$i]');
    }
  }
}

/// المنهج كاملًا: السنوات بالترتيب، ولكل سنة موادها بالترتيب.
class SpiralCurriculum {
  SpiralCurriculum._(this.legend, this.reference, this.years, this.systems, this.subjects);

  final SpiralText legend;
  final SpiralText reference; // سطر المرجع أسفل الشاشة
  final List<SpiralYear> years;
  final List<SpiralSystem> systems;
  final List<SpiralSubject> subjects; // بترتيب السنة ثم ترتيب الملف

  /// عرض «حسب السنة».
  List<SpiralSubject> subjectsOf(SpiralYear y) => [for (final s in subjects) if (s.year == y) s];

  /// عرض «حسب الجهاز»: الجهاز نفسه عبر السنين، من الأولى إلى السادسة.
  List<SpiralSubject> subjectsFor(SpiralSystem system) => [for (final s in subjects) if (s.covers(system)) s];

  SpiralSubject? subject(String id) {
    for (final s in subjects) {
      if (s.id == id) return s;
    }
    return null;
  }

  factory SpiralCurriculum.fromJson(Map<String, dynamic> j) {
    _noSemesters(j, 'spiral');
    List<Map<String, dynamic>> maps(Object? v) =>
        [for (final e in (v as List?) ?? const []) (e as Map).cast<String, dynamic>()];

    final systems = [
      for (final s in maps(j['systems']))
        SpiralSystem(
          id: s['id'] as String,
          title: SpiralText.fromJson(s['title'], 'system ${s['id']}'),
          iconName: (s['icon'] ?? '') as String,
        ),
    ];
    final systemById = {for (final s in systems) s.id: s};
    if (systems.isEmpty || systemById.length != systems.length) {
      throw const FormatException('no systems, or a duplicate system id');
    }

    final years = <SpiralYear>[];
    final subjects = <SpiralSubject>[];
    final ids = <String>{};
    for (final y in maps(j['years'])) {
      final yid = y['id'];
      if (yid is! String || !RegExp(r'^y[1-6]$').hasMatch(yid) || years.any((x) => x.id == yid)) {
        throw FormatException('bad or duplicate year id "$yid"');
      }
      final year = SpiralYear(
        id: yid,
        short: y['short'] as String,
        label: SpiralText.fromJson(y['label'], 'year $yid label'),
        level: SpiralText.fromJson(y['level'], 'year $yid level'),
        needsReview: y['needs_review'] == true,
      );
      years.add(year);
      final raw = maps(y['subjects']);
      if (raw.isEmpty) throw FormatException('year $yid: no subjects');
      for (final s in raw) {
        final where = 'subject ${s['id']}';
        final id = s['id'];
        if (id is! String || !_subjectId.hasMatch(id) || !id.startsWith('$yid-')) {
          throw FormatException('$where: id must look like "$yid-name"');
        }
        if (!ids.add(id)) throw FormatException('$where: duplicate id');
        final sys = s['systems'];
        if (sys is! List || sys.isEmpty) throw FormatException('$where: needs at least one system');
        final tagged = <SpiralSystem>[];
        for (final x in sys) {
          final found = systemById[x];
          if (found == null) throw FormatException('$where: unknown system "$x"');
          if (tagged.contains(found)) throw FormatException('$where: system "$x" twice');
          tagged.add(found);
        }
        final rawLinks = maps(s['links']);
        final links = [
          for (var i = 0; i < rawLinks.length; i++) SpiralLink.fromJson(rawLinks[i], '$where link $i'),
        ];
        final SpiralStatus status;
        SpiralText? plan;
        switch (s['status']) {
          case 'available':
            status = SpiralStatus.available;
            if (links.isEmpty) throw FormatException('$where: available without links');
            if (s['plan'] != null) throw FormatException('$where: available with a plan');
          case 'coming_soon':
            status = SpiralStatus.comingSoon;
            if (links.isNotEmpty) throw FormatException('$where: coming_soon with links');
            plan = SpiralText.fromJson(s['plan'], '$where plan');
          default:
            throw FormatException('$where: unknown status "${s['status']}"');
        }
        subjects.add(SpiralSubject(
          id: id,
          year: year,
          title: SpiralText.fromJson(s['title'], '$where title'),
          systems: List.unmodifiable(tagged),
          status: status,
          links: List.unmodifiable(links),
          plan: plan,
          needsReview: s['needs_review'] == true,
        ));
      }
    }
    if (years.isEmpty) throw const FormatException('no years');
    for (var i = 0; i < years.length; i++) {
      if (years[i].id != 'y${i + 1}') throw const FormatException('years must be y1, y2, … in order');
    }
    return SpiralCurriculum._(
      SpiralText.fromJson(j['legend'], 'legend'),
      SpiralText.fromJson(j['reference'], 'reference'),
      List.unmodifiable(years),
      List.unmodifiable(systems),
      List.unmodifiable(subjects),
    );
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

/// تقدّم الطالب المحفوظ على الجهاز (ECG، ABG، OSCE Prep) لعلامة ✓ على المواد.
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
        // دروس «المريض أولًا» والمختبرات تحفظ تقدّمها في مخزن OSCE Prep نفسه.
        SpiralLinkKind.prepLesson ||
        SpiralLinkKind.patientFirstLesson ||
        SpiralLinkKind.interactiveLab =>
          prepLessons.contains(l.lessonId),
        _ => false,
      };

  bool hasSubject(SpiralSubject s) => s.links.any(hasLink);
}
