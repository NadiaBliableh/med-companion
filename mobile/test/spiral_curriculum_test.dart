// المنهج الحلزوني (v2: السنة ← المواد، بلا فصول): سلامة spiral.json (المواد كما في المرجع،
// كل مادة لها سنة وأجهزة، كل رابط يصل لوجهة موجودة فعلًا)، ثم الشاشة: العرضان، ورقة «قريبًا»،
// شارة «بحاجة إلى تأكيد»، سطر المرجع، علامة التقدّم، والعربية.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/abg_trainer/abg_models.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/abg_trainer/abg_scoring.dart';
import 'package:mobile/abg_trainer/abg_screens.dart';
import 'package:mobile/curriculum/spiral_destinations.dart';
import 'package:mobile/curriculum/spiral_models.dart';
import 'package:mobile/curriculum/spiral_screens.dart';
import 'package:mobile/ecg_trainer/ecg_models.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/ecg_trainer/ecg_scoring.dart';
import 'package:mobile/ecg_trainer/ecg_screens.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/learn/learn_home_screen.dart';
import 'package:mobile/learn/lesson_detail_screen.dart';
import 'package:mobile/osce/osce_specialty.dart';
import 'package:mobile/osce_prep/prep_lesson_link.dart';
import 'package:mobile/osce_prep/prep_models.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/osce_prep/prep_repository.dart';
import 'package:mobile/lab/lab_models.dart';
import 'package:mobile/lab/lab_screen.dart';
import 'package:mobile/patient_first/pf_lesson_screen.dart';
import 'package:mobile/patient_first/pf_models.dart';
import 'package:mobile/profile/profile_api.dart';

/// يقرأ ملفات assets الحقيقية من القرص.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

Map<String, dynamic> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _raw() => _json(SpiralRepository.asset);
SpiralCurriculum _curriculum() => SpiralCurriculum.fromJson(_raw());
PrepCatalog _catalog() => PrepCatalog.fromJson(_json(PrepRepository.catalogAsset));

typedef _SeedCase = ({String key, String title, String display, String specialty});

/// حالات OSCE في backend/seeds: المفتاح، العنوان الكامل بالتشخيص، عنوان الشكوى، التخصّص.
List<_SeedCase> _seedCases() => [
      for (final f in Directory('../backend/seeds').listSync().whereType<File>())
        if (f.path.endsWith('.json'))
          () {
            final c = _json(f.path)['case'] as Map;
            return (
              key: c['case_key'] as String,
              title: c['title'] as String,
              display: c['display_title'] as String,
              specialty: (c['specialty'] as String).trim().toLowerCase(),
            );
          }(),
    ];

/// مفاتيح الدروس الثابتة كما يزرعها الخادم (migration 015).
final String _lessonKeySql = File('../backend/sql/015_ai_tutor_advanced.sql').readAsStringSync();

/// المواد كما في المرجع (خطة النجاح، قناة الطلاب الرسمية)، بالترتيب.
/// السنة الرابعة والسادسة ليستا في المرجع: needs_review.
const Map<String, List<String>> _referenceSubjects = {
  'y1': [
    'Introduction to Anatomy', 'General Biology', 'Cell Biology', 'Biophysics', 'General Chemistry',
    'First Aid', 'Biostatistics', 'Anatomy of the Back and Limbs', 'Histology', 'Organic Chemistry',
    'Biochemistry', 'Introduction to Clinical Medicine (1)', 'Philosophy in Medicine', //
  ],
  'y2': [
    'Anatomy (Thorax, Abdomen, Pelvis)', 'Microbiology', 'Physiology (1)', 'Molecular Biology', 'Public Health',
    'Medical Behavior', 'Introduction to Clinical Medicine (2)', 'Anatomy of the Head and Neck',
    'Medical Microbiology', 'Genetics', 'Pharmacology', 'Physiology (2)', //
  ],
  'y3': [
    'Pharmacology (2)', 'Pathology (1)', 'Hematology', 'Neuroanatomy', 'Nutrition Science', 'Immunology',
    'Histology (2)', 'Pathology (2)', 'Laboratory Methods', 'Psychology', 'Hospital', //
  ],
  'y4': ['Internal Medicine', 'Surgery', 'Paediatrics', 'Obstetrics & Gynaecology'],
  'y5': [
    'Radiology', 'Anesthesia', 'Dermatology', 'Family Medicine', 'Orthopedics', 'Trauma', 'Neurosurgery', 'ENT',
    'Ophthalmology', 'Neurology', //
  ],
  'y6': [
    'Internal Medicine', 'Surgery', 'Paediatrics', 'Obstetrics & Gynaecology',
    'Internal Medicine OSCE: CVS room', 'Internal Medicine OSCE: Respiratory room',
    'Internal Medicine OSCE: GI room', 'Internal Medicine OSCE: Minor room', //
  ],
};

/// المواد المتاحة الآن. أي مادة تُفتح أو تُغلق تُعدَّل هنا عن قصد.
const Set<String> _availableSubjects = {
  'y1-intro-anatomy',
  'y2-anatomy-thorax-abdomen-pelvis',
  'y2-physiology-1',
  'y3-pathology-1',
  'y4-internal-medicine',
  'y4-surgery',
  'y5-anesthesia',
  'y5-neurology',
  'y6-internal-medicine',
  'y6-surgery',
  'y6-osce-cvs',
  'y6-osce-respiratory',
  'y6-osce-gi',
  'y6-osce-minor',
};

const String _referenceEn = 'Reference: An-Najah MD study plan; other universities may order subjects differently. '
    'Years 4 and 6 to be confirmed.';

ProfileApi _api([http.Client? client]) => ProfileApi(
      baseUrl: 'http://test.invalid',
      readToken: () async => 't',
      clearToken: () async {},
      client: client ?? MockClient((_) async => http.Response('{}', 200)),
    );

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  setUp(() => appLanguage.value = 'en');

  group('spiral.json', () {
    final c = _curriculum();
    final catalog = _catalog();
    final pfCatalog = PfCatalog.fromJson(
        jsonDecode(File(PfRepository.catalogAsset).readAsStringSync()) as Map<String, dynamic>);
    final labCatalog = LabCatalog.fromJson(
        jsonDecode(File(LabRepository.catalogAsset).readAsStringSync()) as Map<String, dynamic>);
    SpiralSubject subject(String id) => c.subject(id)!;
    List<SpiralLink> linksOf(SpiralLinkKind k) => [
          for (final s in c.subjects)
            for (final l in s.links)
              if (l.kind == k) l,
        ];
    Set<String> subjectsWith(bool Function(SpiralLink) f) => {
          for (final s in c.subjects)
            if (s.links.any(f)) s.id,
        };

    test('years Y1–Y6 hold the reference subjects, in order; Arabic + English everywhere', () {
      expect([for (final y in c.years) y.id], ['y1', 'y2', 'y3', 'y4', 'y5', 'y6']);
      expect([for (final y in c.years) y.short], ['Y1', 'Y2', 'Y3', 'Y4', 'Y5', 'Y6']);
      expect({for (final y in c.years) y.id: [for (final s in c.subjectsOf(y)) s.title.en]}, _referenceSubjects);
      expect(c.subjects, hasLength(58));
      expect({for (final y in c.years) if (y.needsReview) y.id}, {'y4', 'y6'});
      // Year 4 and the Year 6 rotations are not in the source; the four OSCE rooms come from the
      // An-Najah OSCE reports summary
      for (final s in c.subjects) {
        if (s.year.needsReview) {
          expect(s.needsReview, !s.id.startsWith('y6-osce-'), reason: '${s.id}: is it to be confirmed?');
        }
      }
      expect(_raw()['needs_review'], isTrue);
      expect(_raw()['version'], 2);
      expect(c.reference.en, _referenceEn);
      expect([for (final s in c.systems) s.id], [
        'cardiovascular', 'respiratory', 'gastrointestinal', 'renal', 'neurology', 'endocrine', 'haematology',
        'musculoskeletal', 'general', //
      ]);
      for (final t in [
        c.legend,
        c.reference,
        for (final y in c.years) ...[y.label, y.level],
        for (final s in c.systems) s.title,
        for (final s in c.subjects) ...[s.title, ?s.plan],
      ]) {
        expect(t.ar, isNot(t.en), reason: 'Arabic text missing: ${t.en}');
        expect(t.ar, matches(RegExp('[\u0600-\u06FF]')), reason: t.en);
      }
    });

    test('no semesters: by year only', () {
      expect(File(SpiralRepository.asset).readAsStringSync().toLowerCase(), isNot(contains('semester')));
      expect(_raw().containsKey('cells'), isFalse);
      final j = _raw();
      ((j['years'] as List).first as Map)['semesters'] = [];
      expect(() => SpiralCurriculum.fromJson(j), throwsFormatException);
      final k = _raw();
      (((k['years'] as List)[1] as Map)['subjects'] as List).first['semester'] = 1;
      expect(() => SpiralCurriculum.fromJson(k), throwsFormatException);
    });

    test('every subject has its year, at least one known system, and an honest status', () {
      final systemIds = {for (final s in c.systems) s.id};
      for (final s in c.subjects) {
        expect(s.id, startsWith('${s.year.id}-'), reason: s.id);
        expect(s.systems, isNotEmpty, reason: s.id);
        expect(s.systems.every((x) => systemIds.contains(x.id)), isTrue, reason: s.id);
        expect(s.systems.toSet(), hasLength(s.systems.length), reason: '${s.id}: system twice');
        if (s.available) {
          expect(s.links, isNotEmpty, reason: s.id);
          expect(s.plan, isNull, reason: s.id);
        } else {
          expect(s.links, isEmpty, reason: s.id);
          expect(s.plan!.en.trim(), isNotEmpty, reason: s.id);
          expect(s.plan!.en, isNot(contains('\n')), reason: '${s.id}: one line');
        }
      }
      expect({for (final s in c.subjects) if (s.available) s.id}, _availableSubjects);
      // the user's example tag, and the obvious single-system subjects
      expect([for (final x in subject('y2-anatomy-thorax-abdomen-pelvis').systems) x.id],
          ['cardiovascular', 'respiratory', 'gastrointestinal', 'renal']);
      expect([for (final x in subject('y3-hematology').systems) x.id], ['haematology']);
      expect([for (final x in subject('y3-neuroanatomy').systems) x.id], ['neurology']);
      // every system is revisited across several years (the spiral idea)
      for (final sys in c.systems) {
        expect({for (final s in c.subjectsFor(sys)) s.year.id}.length, greaterThanOrEqualTo(3), reason: sys.id);
      }
    });

    test('every link resolves to a known lesson, trainer, OSCE Prep lesson, OSCE specialty or case', () {
      final seeds = _seedCases();
      final seedSpecialties = {for (final s in seeds) s.specialty};
      final seedKeys = {for (final s in seeds) s.key};
      final api = _api();
      for (final s in c.subjects) {
        for (final link in s.links) {
          final where = '${s.id} ${link.kind.code}';
          final screen = spiralDestination(link, title: 'T', api: api);
          switch (link.kind) {
            case SpiralLinkKind.lesson:
              // the server seeds this key, and the app knows the lesson (1 = plain, 2–5 = interactive)
              expect(_lessonKeySql, contains("'${link.lessonKey}'"), reason: where);
              expect(['cv_heart_chambers', ...interactiveLessonNumbers.keys], contains(link.lessonKey),
                  reason: where);
              expect(screen, isA<SpiralLessonByKeyScreen>());
            case SpiralLinkKind.heartExplorer:
              expect(screen, isA<SpiralHeartExplorerScreen>());
            case SpiralLinkKind.ecgTrainer:
              expect(File(EcgRepository.exercisesAsset).existsSync(), isTrue);
              expect(screen, isA<EcgExerciseListScreen>());
            case SpiralLinkKind.abgTrainer:
              expect(File(AbgRepository.guideAsset).existsSync(), isTrue);
              expect(screen, isA<AbgHomeScreen>());
            case SpiralLinkKind.prepLesson:
              final ref = catalog.lessonById(link.lessonId!);
              expect(ref, isNotNull, reason: where);
              expect(ref!.available, isTrue, reason: '$where ${link.lessonId}');
              expect(File(ref.asset!).existsSync(), isTrue, reason: ref.asset);
              expect(spiralLinkTitle(link, catalog), ref.title.text);
              expect(screen, isA<PrepLessonByIdScreen>());
            case SpiralLinkKind.patientFirstLesson:
              // a "patient first" lesson: listed in its own catalog, file on disk, same title
              final ref = pfCatalog.byId(link.lessonId!);
              expect(ref, isNotNull, reason: where);
              expect(ref!.available, isTrue, reason: '$where ${link.lessonId}');
              expect(File(ref.asset!).existsSync(), isTrue, reason: ref.asset);
              expect(link.title!.en, ref.title, reason: where);
              expect(screen, isA<PatientFirstLessonByIdScreen>());
            case SpiralLinkKind.interactiveLab:
              // an interactive lab: listed in its own catalog, file on disk, same title
              final ref = labCatalog.byId(link.lessonId!);
              expect(ref, isNotNull, reason: where);
              expect(ref!.available, isTrue, reason: '$where ${link.lessonId}');
              expect(File(ref.asset).existsSync(), isTrue, reason: ref.asset);
              expect(link.title!.en, ref.title, reason: where);
              expect(screen, isA<LabLessonScreen>());
            case SpiralLinkKind.osceCases:
              expect(link.specialties.isEmpty, isNot(link.caseKeys.isEmpty), reason: '$where: one of the two');
              for (final sp in link.specialties) {
                expect(specialtyMeta(sp).order, lessThan(99), reason: '$where: "$sp" unknown to the OSCE library');
              }
              if (link.specialties.isNotEmpty) {
                expect(link.specialties.any(seedSpecialties.contains), isTrue,
                    reason: '$where: no seeded case for ${link.specialties}');
              }
              for (final key in link.caseKeys) {
                expect(seedKeys, contains(key), reason: where);
              }
              expect(screen, isA<SpiralOsceCasesScreen>());
          }
          if (link.kind != SpiralLinkKind.prepLesson) expect(link.title, isNotNull, reason: where);
        }
      }
    });

    test('existing content goes where the plan says', () {
      final anatomy = subject('y2-anatomy-thorax-abdomen-pelvis'), physio = subject('y2-physiology-1');
      // the five heart lessons and the 3D explorer: Year 2 anatomy + physiology, both cardiovascular
      expect([for (final l in anatomy.links) l.lessonKey ?? l.kind.code],
          ['cv_heart_chambers', 'cv_valves_great_vessels', 'patient_first_lesson', 'patient_first_lesson', 'heart_explorer']);
      expect(linksOf(SpiralLinkKind.interactiveLab).map((l) => l.lessonId),
          ['bs.cvs.heart-sounds-lab', 'bs.cvs.conduction-lab', 'bs.cvs.ecg-basics-lab', 'bs.cvs.broken-valve-lab']);
      expect(linksOf(SpiralLinkKind.patientFirstLesson).map((l) => l.lessonId),
          [
            'bs.anat.where-is-it',
            'bs.anat.bones-by-shape',
            'bs.anat.build-the-skeleton',
            'bs.anat.fractures-and-healing',
            'bs.anat.follow-the-blood',
            'bs.anat.the-lymphatic-system',
            'bs.anat.muscles-only-pull',
            'bs.anat.joints',
            'bs.cvs.coronary-circulation',
            'bs.anat.follow-the-air'
          ]);
      expect([for (final l in physio.links) ?l.lessonKey], ['cv_blood_flow', 'cv_cardiac_cycle', 'cv_conduction_system']);
      // the interactive labs are physiology: Lub and dub follows the cardiac cycle lesson, the two
      // conduction labs follow the three physiology lessons
      expect([for (final l in physio.links) l.lessonId ?? l.lessonKey],
          ['cv_blood_flow', 'cv_cardiac_cycle', 'bs.cvs.heart-sounds-lab', 'cv_conduction_system', 'bs.cvs.conduction-lab', 'bs.cvs.ecg-basics-lab']);
      // The broken valve: Year 3 Pathology (1), which it opens
      final pathology = subject('y3-pathology-1');
      expect([for (final l in pathology.links) l.lessonId], ['bs.cvs.broken-valve-lab']);
      expect(pathology.needsReview, isTrue);
      expect([for (final x in pathology.systems) x.id], ['general', 'cardiovascular']);
      expect(anatomy.links.where((l) => l.kind == SpiralLinkKind.interactiveLab), isEmpty);
      for (final s in [anatomy, physio]) {
        expect(s.systems.map((x) => x.id), contains('cardiovascular'));
      }
      expect(linksOf(SpiralLinkKind.lesson), hasLength(5));
      expect(linksOf(SpiralLinkKind.heartExplorer), hasLength(1));

      // ECG: Year 4 Internal Medicine + Year 6 OSCE CVS room
      expect(subjectsWith((l) => l.kind == SpiralLinkKind.ecgTrainer), {'y4-internal-medicine', 'y6-osce-cvs'});
      // ABG: Year 5 Anesthesia + Years 4 and 6 Internal Medicine, each tagged respiratory and renal
      final abg = subjectsWith((l) => l.kind == SpiralLinkKind.abgTrainer);
      expect(abg, {'y5-anesthesia', 'y4-internal-medicine', 'y6-internal-medicine'});
      for (final id in abg) {
        expect(subject(id).systems.map((x) => x.id), containsAll(['respiratory', 'renal']), reason: id);
      }

      // every OSCE Prep lesson once, in the Year 6 OSCE room of its own system
      final prep = [for (final l in linksOf(SpiralLinkKind.prepLesson)) l.lessonId!]..sort();
      expect(prep, [for (final l in catalog.allLessons) if (l.available) l.id]..sort());
      for (final s in c.subjects) {
        for (final l in s.links.where((l) => l.kind == SpiralLinkKind.prepLesson)) {
          final room = switch (l.lessonId!.split('.')[1]) {
            'cvs' => 'y6-osce-cvs',
            'resp' => 'y6-osce-respiratory',
            'gi' => 'y6-osce-gi',
            _ => 'y6-osce-minor',
          };
          expect(s.id, room, reason: l.lessonId);
        }
      }

      // OSCE stations: Year 6 rooms by specialty; Year 5 Neurology; acute medical stations
      // (pneumothorax, anaphylaxis) under Internal Medicine; general surgery under Surgery
      Set<String> casesBy(String sp) => subjectsWith((l) => l.specialties.contains(sp));
      expect(casesBy('cardiology'), {'y6-osce-cvs'});
      expect(casesBy('respiratory'), {'y6-osce-respiratory'});
      expect(casesBy('gastroenterology'), {'y6-osce-gi'});
      expect(casesBy('endocrinology'), {'y6-osce-minor'});
      expect(casesBy('neurology'), {'y5-neurology', 'y6-osce-minor'});
      expect(casesBy('emergency'), {'y4-internal-medicine', 'y6-internal-medicine'});
      expect(subjectsWith((l) => l.caseKeys.contains('qusai_pneumothorax')),
          {'y4-internal-medicine', 'y6-internal-medicine'});
      expect(casesBy('general surgery'), {'y4-surgery', 'y6-surgery'});
      // Trauma: no station is a trauma case yet
      expect(subject('y5-trauma').available, isFalse);
      expect(subject('y5-trauma').links, isEmpty);
      expect(subject('y5-trauma').plan, isNotNull);
      // every seeded specialty is linked somewhere and known to the OSCE library
      final linked = {for (final l in linksOf(SpiralLinkKind.osceCases)) ...l.specialties};
      expect({for (final s in _seedCases()) s.specialty}.difference(linked), isEmpty);
      for (final s in _seedCases()) {
        expect(specialtyMeta(s.specialty).order, lessThan(99), reason: s.specialty);
      }
      expect(specialtyMeta('general surgery').en, 'General Surgery');
      expect(specialtyMeta('general surgery').ar, 'الجراحة العامة');
    });

    test('no diagnosis leaks: no full case title; case keys only inside case_keys', () {
      final text = File(SpiralRepository.asset).readAsStringSync();
      final j = _raw();
      for (final y in j['years'] as List) {
        for (final s in (y as Map)['subjects'] as List) {
          for (final l in ((s as Map)['links'] as List?) ?? const []) {
            (l as Map).remove('case_keys');
          }
        }
      }
      final withoutKeys = jsonEncode(j);
      for (final seed in _seedCases()) {
        expect(text, isNot(contains(seed.title)), reason: seed.title);
        expect(withoutKeys, isNot(contains(seed.key)), reason: seed.key);
      }
      // titles of case links never name the diagnosis (the part of the full title after the complaint)
      for (final seed in _seedCases()) {
        expect(seed.title, startsWith(seed.display), reason: seed.key);
        final dx = seed.title.substring(seed.display.length).replaceFirst(RegExp(r'^\W+'), '').toLowerCase();
        expect(dx, isNotEmpty, reason: seed.key);
        for (final l in linksOf(SpiralLinkKind.osceCases)) {
          expect(l.title!.en.toLowerCase(), isNot(contains(dx)), reason: '${l.title!.en} / $dx');
        }
      }
    });

    test('bad files are rejected', () {
      Map<String, dynamic> edit(void Function(Map<String, dynamic> j) f) {
        final j = _raw();
        f(j);
        return j;
      }

      Map<String, dynamic> sub(Map<String, dynamic> j, String id) => [
            for (final y in j['years'] as List)
              for (final s in (y as Map)['subjects'] as List) s as Map<String, dynamic>,
          ].firstWhere((s) => s['id'] == id);

      void bad(void Function(Map<String, dynamic> j) f, String why) =>
          expect(() => SpiralCurriculum.fromJson(edit(f)), throwsFormatException, reason: why);

      bad((j) => (j['years'] as List).removeAt(2), 'year missing');
      bad((j) => (j['years'] as List).add((j['years'] as List).first), 'duplicate year');
      bad((j) => j.remove('reference'), 'no reference line');
      bad((j) => sub(j, 'y1-histology')['systems'] = [], 'no system');
      bad((j) => sub(j, 'y1-histology').remove('systems'), 'no systems key');
      bad((j) => sub(j, 'y1-histology')['systems'] = ['skin'], 'unknown system');
      bad((j) => sub(j, 'y1-histology')['systems'] = ['general', 'general'], 'system twice');
      bad((j) => sub(j, 'y1-histology')['id'] = 'y2-histology', 'id from another year');
      bad((j) => sub(j, 'y1-histology')['id'] = 'y1-biophysics', 'duplicate id');
      bad((j) => sub(j, 'y1-histology').remove('plan'), 'coming_soon without plan');
      bad((j) => sub(j, 'y1-histology')['status'] = 'done', 'unknown status');
      bad((j) => sub(j, 'y5-anesthesia')['links'] = [], 'available without links');
      bad(
          (j) => sub(j, 'y1-histology')['links'] = [
                {'kind': 'ecg_trainer', 'title': {'ar': 'ا', 'en': 'a'}}
              ],
          'coming_soon with links');
      for (final link in [
        {'kind': 'web_page', 'title': {'ar': 'ا', 'en': 'a'}},
        {'kind': 'ecg_trainer'},
        {'kind': 'lesson', 'lesson_key': 'Bad Key', 'title': {'ar': 'ا', 'en': 'a'}},
        {'kind': 'osce_prep_lesson', 'lesson_id': '../x'},
        {'kind': 'osce_cases', 'specialties': [], 'title': {'ar': 'ا', 'en': 'a'}},
        {'kind': 'osce_cases', 'case_keys': ['Bad Key'], 'title': {'ar': 'ا', 'en': 'a'}},
        {'kind': 'osce_cases', 'title': {'ar': 'ا', 'en': 'a'}},
        {
          'kind': 'osce_cases',
          'specialties': ['neurology'],
          'case_keys': ['rana_sah'],
          'title': {'ar': 'ا', 'en': 'a'}
        },
      ]) {
        bad((j) => sub(j, 'y5-anesthesia')['links'] = [link], '$link');
      }
    });

    test('the asset folder is declared in pubspec.yaml', () {
      expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/curriculum/'));
    });

    test('lessons.suggested_year script agrees with the years here', () {
      final script = File('../backend/scripts/set_lesson_suggested_year.py').readAsStringSync();
      for (final s in c.subjects) {
        for (final l in s.links.where((l) => l.kind == SpiralLinkKind.lesson)) {
          expect(script, contains('"${l.lessonKey}": ${s.year.id.substring(1)},'), reason: l.lessonKey);
        }
      }
    });
  });

  group('local progress', () {
    test('✓ only where a local store has progress', () async {
      final c = _curriculum();
      final none = await SpiralLocalProgress.load(
          ecgStore: MemoryEcgProgressStore(), abgStore: MemoryAbgProgressStore(), prepStore: MemoryPrepProgressStore());
      expect(c.subjects.where(none.hasSubject), isEmpty);

      final abg = AbgProgress()..levels[AbgLevel.simple]!.cases = 1;
      final prep = PrepProgress()
        ..of('im.gi.examination').furthest = 2
        ..of('im.cvs.chest-pain'); // opened record, never started
      final some = await SpiralLocalProgress.load(
        ecgStore: MemoryEcgProgressStore({
          'x': EcgAttempt(
              exerciseId: 'x', hrAnswer: 60, rhythmAnswer: EcgRhythm.values.first, hrCorrect: true, rhythmCorrect: true),
        }),
        abgStore: MemoryAbgProgressStore(abg),
        prepStore: MemoryPrepProgressStore(prep),
      );
      expect({for (final s in c.subjects) if (some.hasSubject(s)) s.id}, {
        'y4-internal-medicine', // ECG + ABG
        'y5-anesthesia', // ABG
        'y6-internal-medicine', // ABG
        'y6-osce-cvs', // ECG
        'y6-osce-gi', // OSCE Prep started
      });
      expect(some.hasSubject(c.subject('y2-physiology-1')!), isFalse); // server lessons are not read here
    });
  });

  group('OSCE stations by case key', () {
    testWidgets('one case by its key: shows the complaint title, never the key', (tester) async {
      final seed = _seedCases().firstWhere((s) => s.key == 'qusai_pneumothorax');
      final asked = <String>[];
      final api = _api(MockClient((req) async {
        asked.add(req.url.query);
        return http.Response(
            jsonEncode({
              'cases': [
                {
                  'id': 7,
                  'title': seed.display,
                  'specialty': 'Respiratory',
                  'difficulty': 'medium',
                  'case_key': seed.key,
                }
              ]
            }),
            200);
      }));
      await tester.pumpWidget(MaterialApp(
          home: SpiralOsceCasesScreen(api: api, caseKeys: [seed.key], title: 'OSCE station: respiratory')));
      await tester.pumpAndSettle();
      expect(asked, ['case_key=${seed.key}']);
      expect(find.text(seed.display), findsOneWidget);
      expect(find.textContaining(seed.key), findsNothing);
      expect(find.textContaining('neumothorax'), findsNothing);
    });

    testWidgets('an older server that ignores ?case_key= shows "no stations", not other cases', (tester) async {
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode({
            'cases': [
              {'id': 1, 'title': 'Breathlessness', 'specialty': 'Respiratory', 'difficulty': 'medium'}
            ]
          }),
          200)));
      await tester.pumpWidget(
          MaterialApp(home: SpiralOsceCasesScreen(api: api, caseKeys: const ['qusai_pneumothorax'], title: 'T')));
      await tester.pumpAndSettle();
      expect(_k('spiral-cases-empty'), findsOneWidget);
      expect(find.text('Breathlessness'), findsNothing);
    });
  });

  group('screen', () {
    final opened = <SpiralLink>[];

    Future<void> pump(WidgetTester tester,
        {EcgProgressStore? ecg, AbgProgressStore? abg, PrepProgressStore? prep}) async {
      opened.clear();
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: SpiralCurriculumScreen(
          repository: SpiralRepository(bundle: _DiskBundle()),
          prepRepository: PrepRepository(bundle: _DiskBundle()),
          ecgStore: ecg ?? MemoryEcgProgressStore(),
          abgStore: abg ?? MemoryAbgProgressStore(),
          prepStore: prep ?? MemoryPrepProgressStore(),
          openLink: (_, link, _) async => opened.add(link),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.ensureVisible(_k(key));
      await tester.pumpAndSettle();
      await tester.tap(_k(key));
      await tester.pumpAndSettle();
    }

    Future<void> back(WidgetTester tester) async {
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
    }

    testWidgets('by system: the system across Y1–Y6, in year order; available subjects open', (tester) async {
      await pump(tester);
      // عنوان الشاشة «كل المواد»: اسم «المنهج الحلزوني» لا يظهر للطالب.
      expect(find.text('All subjects'), findsOneWidget);
      expect(find.textContaining('Spiral'), findsNothing);
      expect(
          find.descendant(
              of: _k('spiral-legend'),
              matching: find.text('The same system is revisited each year at greater depth.')),
          findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Cardiovascular');
      final c = _curriculum();
      final ids = [for (final s in c.subjectsFor(c.systems.first)) s.id];
      expect(ids, [
        'y1-first-aid',
        'y2-anatomy-thorax-abdomen-pelvis',
        'y2-physiology-1',
        'y3-pharmacology-2',
        'y3-pathology-1',
        'y3-pathology-2',
        'y4-internal-medicine',
        'y6-internal-medicine',
        'y6-osce-cvs',
      ]);
      // ترتيب القراءة: عمودان على هذا العرض (600)، فالصف ثم البداية إلى النهاية.
      for (var i = 1; i < ids.length; i++) {
        final a = tester.getTopLeft(_k('spiral-subject-${ids[i - 1]}'));
        final b = tester.getTopLeft(_k('spiral-subject-${ids[i]}'));
        expect(b.dy > a.dy || (b.dy == a.dy && b.dx > a.dx), isTrue, reason: ids[i]);
      }
      expect(_k('spiral-subject-y5-neurology'), findsNothing);
      expect(find.text('Year 2 · Anatomy, physiology and microbiology'), findsNWidgets(2));
      expect(_k('spiral-soon-y1-first-aid'), findsOneWidget);
      expect(_k('spiral-soon-y2-physiology-1'), findsNothing);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(find.text(_referenceEn), findsOneWidget);

      // several destinations: a list, each opens its own
      await tap(tester, 'spiral-subject-y2-anatomy-thorax-abdomen-pelvis');
      expect(find.text('Anatomy (Thorax, Abdomen, Pelvis)'), findsOneWidget);
      expect(find.text('Heart Chambers'), findsOneWidget);
      expect(find.text('3D heart explorer'), findsOneWidget);
      expect(find.text('Coronary circulation'), findsOneWidget); // the "patient first" lesson
      expect(find.text('Follow the air'), findsOneWidget); // the Year 2 lesson on the 3D body
      // one short word for the kind: the two server lessons and the two "patient first" lessons are lessons
      expect(find.text('Lesson'), findsNWidgets(4));
      expect(find.text('3D model'), findsOneWidget);
      expect(find.text('Lab'), findsNothing); // the labs are under Physiology (1)
      expect(find.text('New'), findsNWidgets(5));
      expect(_k('spiral-link-4'), findsOneWidget);
      expect(_k('spiral-link-5'), findsNothing);
      await tap(tester, 'spiral-link-0');
      expect(opened.last.lessonKey, 'cv_heart_chambers');
      await back(tester);
      await tap(tester, 'spiral-subject-y2-physiology-1');
      expect(find.text('Who sets the beat?'), findsOneWidget); // the labs, with their label
      expect(find.text('Read the line'), findsOneWidget);
      expect(find.text('Lub and dub: what do you hear?'), findsOneWidget);
      expect(find.text('Lab'), findsNWidgets(3));
      expect(_k('spiral-link-5'), findsOneWidget);
      expect(_k('spiral-link-6'), findsNothing);
      await tap(tester, 'spiral-link-1');
      expect(opened.last.lessonKey, 'cv_cardiac_cycle');
      await back(tester);
      await tap(tester, 'spiral-subject-y2-physiology-1');
      await tap(tester, 'spiral-link-2'); // Lub and dub comes right after the cardiac cycle lesson
      expect(opened.last.lessonId, 'bs.cvs.heart-sounds-lab');
      await back(tester);

      // one destination: opens it directly
      await tap(tester, 'spiral-pick-renal');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Renal');
      await tap(tester, 'spiral-subject-y5-anesthesia');
      expect(opened.last.kind, SpiralLinkKind.abgTrainer);

      // the general subjects have their own entry
      await tap(tester, 'spiral-pick-general');
      expect(_k('spiral-subject-y1-biostatistics'), findsOneWidget);
    });

    testWidgets('by year: the year and its subjects; Years 4 and 6 to be confirmed', (tester) async {
      await pump(tester);
      await tap(tester, 'spiral-mode-year');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Year 1');
      expect(find.text('Basic sciences'), findsOneWidget);
      expect(find.byType(SpiralSoonBadge), findsNWidgets(12)); // Year 1: only Introduction to Anatomy has a lesson
      expect(find.byType(SpiralConfirmBadge), findsNothing);
      expect(find.text('Anatomy of the Back and Limbs'), findsOneWidget);
      expect(find.text('Musculoskeletal · Neurology'), findsOneWidget); // its systems

      await tap(tester, 'spiral-pick-y4');
      expect(_k('spiral-confirm-y4'), findsOneWidget);
      expect(find.text('To be confirmed'), findsOneWidget);
      expect(find.byType(SpiralSoonBadge), findsNWidgets(2)); // paediatrics, O&G
      await tap(tester, 'spiral-subject-y4-surgery');          // one destination: opens directly
      expect(opened.last.specialties, ['general surgery']);
      expect(opened.last.title!.en, 'OSCE stations: general surgery');
      await tap(tester, 'spiral-subject-y4-internal-medicine');
      expect(find.text('OSCE station: respiratory'), findsOneWidget);
      expect(find.text('OSCE stations: general emergencies'), findsOneWidget);
      await tap(tester, 'spiral-link-2');
      expect(opened.last.caseKeys, ['qusai_pneumothorax']);
      expect(find.textContaining('qusai'), findsNothing);
      await back(tester);

      await tap(tester, 'spiral-pick-y5');
      expect(find.byType(SpiralConfirmBadge), findsNothing);
      final before = opened.length;
      await tap(tester, 'spiral-subject-y5-trauma');            // coming soon: plan only, nothing opens
      expect(_k('spiral-soon-sheet'), findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-soon-plan')).data,
          'Trauma: the primary survey of an injured patient (ABCDE) and common trauma stations.');
      await tap(tester, 'spiral-soon-close');
      expect(opened.length, before);

      await tap(tester, 'spiral-pick-y6');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Year 6');
      expect(_k('spiral-confirm-y6'), findsOneWidget);
      await tap(tester, 'spiral-subject-y6-osce-minor');
      expect(find.text('Lower limb neurological examination (UMNL)'), findsOneWidget);
      expect(find.text('OSCE stations: neurology'), findsOneWidget);
      expect(find.text('OSCE stations: endocrinology'), findsOneWidget);
      await tap(tester, 'spiral-link-4');
      expect(opened.last.specialties, ['endocrinology']);

      // back, then to the system view: the choice is kept
      await back(tester);
      await tap(tester, 'spiral-mode-system');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Cardiovascular');
      await tap(tester, 'spiral-mode-year');
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'Year 6');
    });

    testWidgets('coming soon: badge on the subject, sheet with the plan, nothing opens', (tester) async {
      await pump(tester);
      await tap(tester, 'spiral-pick-haematology');
      expect(_k('spiral-soon-y3-hematology'), findsOneWidget);
      await tap(tester, 'spiral-subject-y3-hematology');
      expect(_k('spiral-soon-sheet'), findsOneWidget);
      expect(find.descendant(of: _k('spiral-soon-sheet'), matching: find.text('Coming soon')), findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-soon-where')).data, 'Year 3 · Haematology');
      expect(find.text('Planned content'), findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-soon-plan')).data,
          'Blood cells, anaemia, and bleeding and clotting disorders.');
      expect(find.textContaining('not available yet'), findsOneWidget);
      expect(opened, isEmpty);
      await tap(tester, 'spiral-soon-close');
      expect(_k('spiral-soon-sheet'), findsNothing);
      expect(opened, isEmpty);
    });

    testWidgets('✓ on subjects with local progress, refreshed after coming back', (tester) async {
      final prep = MemoryPrepProgressStore();
      await pump(tester, prep: prep);
      await tap(tester, 'spiral-mode-year');
      await tap(tester, 'spiral-pick-y6');
      expect(_k('spiral-done-y6-osce-respiratory'), findsNothing);

      // progress saved while the destination was open
      await prep.save(PrepProgress()..of('im.resp.acute-asthma').completed = true);
      await tap(tester, 'spiral-subject-y6-osce-respiratory');
      expect(find.text('Finished'), findsOneWidget);
      expect(find.text('Started'), findsNothing);
      await tap(tester, 'spiral-link-0');
      await back(tester);
      expect(_k('spiral-done-y6-osce-respiratory'), findsOneWidget);
      expect(_k('spiral-done-y6-osce-cvs'), findsNothing);
    });

    testWidgets('Arabic: RTL, Arabic labels and reference, lesson titles stay English', (tester) async {
      appLanguage.value = 'ar';
      await pump(tester);
      expect(find.text('كل المواد'), findsOneWidget);
      expect(find.textContaining('الحلزوني'), findsNothing);
      expect(find.text('حسب السنة'), findsOneWidget);
      expect(find.text('حسب النظام'), findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-heading')).data, 'القلب والأوعية');
      expect(Directionality.of(tester.element(_k('spiral-legend'))), TextDirection.rtl);
      expect(Directionality.of(tester.element(_k('spiral-reference'))), TextDirection.rtl);
      expect(find.text(_curriculum().reference.ar), findsOneWidget);
      expect(find.descendant(of: _k('spiral-soon-y1-first-aid'), matching: find.text('قريبًا')), findsOneWidget);
      expect(find.text('التشريح (الصدر والبطن والحوض)'), findsOneWidget);

      await tap(tester, 'spiral-subject-y3-pathology-2');
      expect(find.text('المحتوى المخطَّط'), findsOneWidget);
      expect(tester.widget<Text>(_k('spiral-soon-plan')).data, 'أمراض كل جهاز من أجهزة الجسم.');
      await tap(tester, 'spiral-soon-close');

      await tap(tester, 'spiral-subject-y6-osce-cvs');
      expect(find.text('Chest pain assessment'), findsOneWidget); // medical lesson content stays English
      expect(find.text('محطات OSCE: القلب'), findsOneWidget);
      await back(tester);

      await tap(tester, 'spiral-mode-year');
      await tap(tester, 'spiral-pick-y6');
      expect(find.text('بحاجة إلى تأكيد'), findsOneWidget);
      expect(find.text('الدورات المتقدمة وامتحان OSCE النهائي'), findsOneWidget);
    });
  });

  group('Learn home', () {
    testWidgets('the All subjects card comes last, after Practise and the review', (tester) async {
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _api(MockClient((_) async => http.Response('{"subjects": []}', 200)));
      await tester.pumpWidget(MaterialApp(home: LearnHomeScreen(api: api, onSignedOut: () {})));
      await tester.pumpAndSettle();
      expect(_k('osce-prep-entry'), findsOneWidget);
      expect(_k('practise-ecg'), findsOneWidget);
      expect(_k('practise-abg'), findsOneWidget);
      expect(_k('spiral-entry'), findsOneWidget);
      expect(find.descendant(of: _k('spiral-entry'), matching: find.text('All subjects')), findsOneWidget);
      expect(find.descendant(of: _k('spiral-entry'), matching: find.text('By year or by system')), findsOneWidget);
      expect(find.textContaining('Spiral'), findsNothing);
      // ترتيب القراءة: التدريب، ثم مراجعة اليوم، ثم «كل المواد».
      final prep = tester.getTopLeft(_k('osce-prep-entry'));
      final plan = tester.getTopLeft(_k('study-plan-entry'));
      final spiral = tester.getTopLeft(_k('spiral-entry'));
      expect(plan.dy, greaterThan(prep.dy));
      expect(spiral.dy > plan.dy || (spiral.dy == plan.dy && spiral.dx > plan.dx), isTrue);
    });
  });
}
