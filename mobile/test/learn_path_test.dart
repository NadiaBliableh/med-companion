// ترتيب «تعلّم» (مهمة learn1): سنة الطالب، بطاقة «المتابعة»، قاعدة الخطوة التالية، الوصول إلى
// كل درس، وأن شاشة «كل المواد» تعرض بفلترَيها ما كانت تعرضه قبل المهمة.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/curriculum/learn_kind.dart';
import 'package:mobile/curriculum/learn_path.dart';
import 'package:mobile/curriculum/spiral_models.dart';
import 'package:mobile/l10n/app_language.dart';
import 'package:mobile/lab/lab_models.dart';
import 'package:mobile/osce_prep/prep_models.dart';
import 'package:mobile/patient_first/pf_models.dart';

Map<String, dynamic> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

SpiralCurriculum _curriculum() => SpiralCurriculum.fromJson(_json(SpiralRepository.asset));

/// دروس الخادم الخمسة التي كانت في قائمة المواد القديمة على صفحة Learn.
const _serverLessons = [
  'cv_heart_chambers',
  'cv_valves_great_vessels',
  'cv_blood_flow',
  'cv_cardiac_cycle',
  'cv_conduction_system',
];

/// تقدّم: [finished] منتهية، و[opened] مفتوحة (id ← وقت الفتح).
SpiralLocalProgress _progress({
  Set<String> finished = const {},
  Map<String, int> opened = const {},
  bool ecg = false,
  bool abg = false,
}) =>
    SpiralLocalProgress(
      ecg: ecg,
      abg: abg,
      finished: finished,
      opened: {for (final id in finished) id: 0, ...opened},
    );

Set<String> _lessonIds(SpiralCurriculum c, SpiralYear y) => {
      for (final s in learnOpenSubjects(c, y))
        for (final l in s.links)
          if (l.finishable) l.progressId!,
    };

void main() {
  setUp(() => appLanguage.value = 'en');
  tearDown(() => appLanguage.value = 'en');

  group('the year of the student', () {
    test('year_1 … year_6 open their own year; intern uses Year 6; anything else is unknown', () {
      final c = _curriculum();
      for (var n = 1; n <= 6; n++) {
        expect(learnYearFor(c, 'year_$n')!.id, 'y$n');
      }
      expect(learnYearFor(c, 'intern')!.id, 'y6');
      for (final unknown in [null, '', 'year_0', 'year_7', 'year_x', 'Year 2', 'resident']) {
        expect(learnYearFor(c, unknown), isNull, reason: '$unknown');
      }
    });

    test('every year has its one line in the curriculum file, in both languages, gender-neutral', () {
      final c = _curriculum();
      expect({for (final y in c.years) y.id: (y.aim!.ar, y.aim!.en)}, {
        'y1': ('معرفة الجسم', 'Know the body'),
        'y2': ('فهم كيف يعمل', 'Understand how it works'),
        'y3': ('معرفة ما يتعطّل', 'See what goes wrong'),
        'y4': ('قراءة الفحوصات والتفكير', 'Read the tests and think'),
        'y5': ('قراءة الفحوصات والتفكير', 'Read the tests and think'),
        'y6': ('لقاء المريض', 'Meet the patient'),
      });
    });

    test('the student never reads "spiral" or "locked"', () {
      final raw = File(SpiralRepository.asset).readAsStringSync();
      final c = _curriculum();
      for (final t in [c.legend, c.reference, for (final y in c.years) ...[y.label, y.level, y.aim!]]) {
        for (final text in [t.ar, t.en]) {
          expect(text.toLowerCase(), isNot(anyOf(contains('spiral'), contains('locked'))));
          expect(text, isNot(anyOf(contains('الحلزوني'), contains('مقفل'), contains('مغلق'))));
        }
      }
      expect(raw, isNot(contains('الحلزوني')));
    });

    test('subjects of the year: the open ones as cards, the others as a number', () {
      final c = _curriculum();
      expect({for (final y in c.years) y.id: [for (final s in learnOpenSubjects(c, y)) s.id]}, {
        'y1': ['y1-intro-anatomy'],
        'y2': ['y2-anatomy-thorax-abdomen-pelvis', 'y2-physiology-1'],
        'y3': ['y3-pathology-1'],
        'y4': ['y4-internal-medicine', 'y4-surgery'],
        'y5': ['y5-anesthesia', 'y5-neurology'],
        'y6': ['y6-internal-medicine', 'y6-surgery', 'y6-osce-cvs', 'y6-osce-respiratory', 'y6-osce-gi', 'y6-osce-minor'],
      });
      expect({for (final y in c.years) y.id: learnSoonCount(c, y)},
          {'y1': 12, 'y2': 10, 'y3': 10, 'y4': 2, 'y5': 8, 'y6': 2});
      for (final y in c.years) {
        expect(learnOpenSubjects(c, y).length + learnSoonCount(c, y), c.subjectsOf(y).length);
      }
    });
  });

  group('one word for the kind, one mark for the state', () {
    test('kinds of the links', () {
      final c = _curriculum();
      final kinds = <SpiralLinkKind, LearnKind>{
        for (final s in c.subjects)
          for (final l in s.links) l.kind: l.learnKind,
      };
      expect(kinds, {
        SpiralLinkKind.lesson: LearnKind.lesson,
        SpiralLinkKind.patientFirstLesson: LearnKind.lesson,
        SpiralLinkKind.interactiveLab: LearnKind.lab,
        SpiralLinkKind.ecgTrainer: LearnKind.practice,
        SpiralLinkKind.abgTrainer: LearnKind.practice,
        SpiralLinkKind.prepLesson: LearnKind.oscePrep,
        SpiralLinkKind.osceCases: LearnKind.patient,
        SpiralLinkKind.heartExplorer: LearnKind.model3d,
      });
    });

    test('the words, in both languages', () {
      List<String> words() => [for (final k in LearnKind.values) k.label, for (final s in LearnState.values) s.label];
      expect(words(), ['Lesson', 'Lab', 'Practice', 'OSCE Prep', 'Patient', '3D model', 'New', 'Started', 'Finished']);
      appLanguage.value = 'ar';
      expect(words(), ['درس', 'مختبر', 'تدريب', 'تحضير OSCE', 'مريض', 'نموذج 3D', 'جديد', 'تم البدء', 'مكتمل']);
    });

    test('new, started, finished', () {
      final c = _curriculum();
      final anatomy = c.subject('y2-anatomy-thorax-abdomen-pelvis')!;
      final chambers = anatomy.links[0], valves = anatomy.links[1], model = anatomy.links[4];
      final ecg = c.subject('y4-internal-medicine')!.links[0];
      final p = _progress(finished: {'cv_heart_chambers'}, opened: {'cv_valves_great_vessels': 5});
      expect([p.stateOf(chambers), p.stateOf(valves), p.stateOf(model), p.stateOf(ecg)],
          [LearnState.finished, LearnState.started, LearnState.fresh, LearnState.fresh]);
      // النموذج والمحطات والمدرّبان بلا نهاية: «تم البدء» فقط
      final q = _progress(finished: {'open.heart-explorer'}, ecg: true);
      expect([q.stateOf(model), q.stateOf(ecg), q.isFinished(model)], [LearnState.started, LearnState.started, false]);
    });
  });

  group('continue where you stopped', () {
    test('a new student: the first lesson of the year (a year without lessons: its first item)', () {
      final c = _curriculum();
      final starts = <String, (LearnContinueKind, String, String)>{};
      for (final year in ['year_1', 'year_2', 'year_3', 'year_4', 'year_5', 'year_6', 'intern']) {
        final next = learnContinue(c, learnYearFor(c, year), const SpiralLocalProgress());
        starts[year] = (next.kind, next.item!.subject.id, next.item!.link.progressId ?? next.item!.link.kind.code);
      }
      expect(starts, {
        'year_1': (LearnContinueKind.start, 'y1-intro-anatomy', 'bs.anat.where-is-it'),
        'year_2': (LearnContinueKind.start, 'y2-anatomy-thorax-abdomen-pelvis', 'cv_heart_chambers'),
        'year_3': (LearnContinueKind.start, 'y3-pathology-1', 'bs.cvs.broken-valve-lab'),
        'year_4': (LearnContinueKind.start, 'y4-internal-medicine', 'ecg_trainer'),
        'year_5': (LearnContinueKind.start, 'y5-anesthesia', 'abg_trainer'),
        'year_6': (LearnContinueKind.start, 'y6-osce-cvs', 'im.cvs.examination'),
        'intern': (LearnContinueKind.start, 'y6-osce-cvs', 'im.cvs.examination'),
      });
    });

    test('unknown year: nothing to suggest, but an opened lesson is still offered', () {
      final c = _curriculum();
      expect(learnContinue(c, null, const SpiralLocalProgress()).kind, LearnContinueKind.none);
      final next = learnContinue(c, null, _progress(opened: {'bs.cvs.conduction-lab': 9}));
      expect((next.kind, next.item!.link.progressId), (LearnContinueKind.resume, 'bs.cvs.conduction-lab'));
    });

    test('the last opened unfinished lesson or lab wins, from any year; a finished one never comes back', () {
      final c = _curriculum();
      final y2 = learnYearFor(c, 'year_2');
      var next = learnContinue(
          c, y2, _progress(opened: {'cv_blood_flow': 100, 'bs.cvs.ecg-basics-lab': 300, 'im.gi.examination': 200}));
      expect((next.kind, next.item!.link.progressId), (LearnContinueKind.resume, 'bs.cvs.ecg-basics-lab'));

      next = learnContinue(
          c,
          y2,
          _progress(
              finished: {'bs.cvs.ecg-basics-lab'},
              opened: {'cv_blood_flow': 100, 'bs.cvs.ecg-basics-lab': 300, 'im.gi.examination': 200}));
      expect(next.item!.link.progressId, 'im.gi.examination'); // درس من السنة السادسة فتحه الطالب

      // درس بدأ قبل تسجيل وقت الفتح (0) يُعرض، وأي درس له وقت يسبقه
      next = learnContinue(c, y2, _progress(opened: {'cv_cardiac_cycle': 0}));
      expect((next.kind, next.item!.link.progressId), (LearnContinueKind.resume, 'cv_cardiac_cycle'));
      next = learnContinue(c, y2, _progress(opened: {'cv_cardiac_cycle': 0, 'cv_blood_flow': 1}));
      expect(next.item!.link.progressId, 'cv_blood_flow');

      // النموذج والمحطات والمدرّبان ليست دروسًا: فتحها لا يصير «متابعة»
      next = learnContinue(c, y2, _progress(opened: {'open.heart-explorer': 999}, ecg: true));
      expect((next.kind, next.item!.link.progressId), (LearnContinueKind.start, 'cv_heart_chambers'));
    });

    test('nothing open: the first unfinished lesson of the year, in the order of the file', () {
      final c = _curriculum();
      final y2 = learnYearFor(c, 'year_2');
      final next = learnContinue(
          c, y2, _progress(finished: {'cv_heart_chambers', 'cv_valves_great_vessels', 'cv_blood_flow'}));
      expect((next.kind, next.item!.link.progressId), (LearnContinueKind.start, 'bs.cvs.coronary-circulation'));
    });

    test('the whole year finished: the next year is suggested; after Year 6, all subjects', () {
      final c = _curriculum();
      for (final (year, after) in [('year_1', 'y2'), ('year_2', 'y3'), ('year_3', 'y4'), ('year_6', null), ('intern', null)]) {
        final y = learnYearFor(c, year)!;
        final next = learnContinue(c, y, _progress(finished: _lessonIds(c, y)));
        expect((next.kind, next.item, next.year!.id, next.nextYear?.id), (LearnContinueKind.yearDone, null, y.id, after),
            reason: year);
      }
      // درس واحد باقٍ: السنة لم تنتهِ
      final y1 = learnYearFor(c, 'year_1')!;
      final left = learnContinue(c, y1, _progress(finished: _lessonIds(c, y1)..remove('bs.anat.joints')));
      expect((left.kind, left.item!.link.progressId), (LearnContinueKind.start, 'bs.anat.joints'));
    });
  });

  group('the next step after a lesson', () {
    LearnItem at(SpiralCurriculum c, String subject, String id) => learnLocate(c, id, subjectId: subject)!;

    test('1: the next unfinished item of the same subject, after the lesson and then before it', () {
      final c = _curriculum();
      var next = learnNext(c, at(c, 'y2-physiology-1', 'cv_blood_flow'), const SpiralLocalProgress());
      expect((next.kind, next.item!.subject.id, next.item!.link.progressId),
          (LearnNextKind.item, 'y2-physiology-1', 'cv_cardiac_cycle'));

      // ما بعده منتهٍ: يتخطّاه
      next = learnNext(c, at(c, 'y2-physiology-1', 'cv_blood_flow'),
          _progress(finished: {'cv_cardiac_cycle', 'bs.cvs.heart-sounds-lab'}));
      expect(next.item!.link.progressId, 'cv_conduction_system');

      // آخر درس في المادة وما قبله باقٍ: يرجع إلى أول باقٍ
      next = learnNext(c, at(c, 'y2-physiology-1', 'bs.cvs.ecg-basics-lab'), _progress(finished: {'cv_blood_flow'}));
      expect(next.item!.link.progressId, 'cv_cardiac_cycle');

      // الدرس الحالي لا يُقترح على نفسه حتى لو لم يُحفظ إنهاؤه بعد
      next = learnNext(c, at(c, 'y1-intro-anatomy', 'bs.anat.joints'),
          _progress(finished: _lessonIds(c, c.years.first)..remove('bs.anat.joints')));
      expect(next.kind, LearnNextKind.allSubjects);
    });

    test('a model or stations not opened yet count as the next item; once opened they do not', () {
      final c = _curriculum();
      final done = {
        'cv_heart_chambers', 'cv_valves_great_vessels', 'bs.cvs.coronary-circulation', 'bs.anat.follow-the-air', //
      };
      final here = at(c, 'y2-anatomy-thorax-abdomen-pelvis', 'bs.anat.follow-the-air');
      var next = learnNext(c, here, _progress(finished: done));
      expect((next.kind, next.item!.link.kind), (LearnNextKind.item, SpiralLinkKind.heartExplorer));
      next = learnNext(c, here, _progress(finished: done, opened: {'open.heart-explorer': 1}));
      expect((next.kind, next.subject!.id), (LearnNextKind.subject, 'y2-physiology-1'));
    });

    test('2: then the next subject of the same year with something left, after the subject and then before it', () {
      final c = _curriculum();
      final anatomy = {
        'cv_heart_chambers', 'cv_valves_great_vessels', 'bs.cvs.coronary-circulation', 'bs.anat.follow-the-air',
        'open.heart-explorer', //
      };
      final physiology = {
        'cv_blood_flow', 'cv_cardiac_cycle', 'bs.cvs.heart-sounds-lab', 'cv_conduction_system',
        'bs.cvs.conduction-lab', 'bs.cvs.ecg-basics-lab', //
      };
      // المادة الثانية انتهت والأولى باقية: يرجع إلى الأولى
      var next = learnNext(c, at(c, 'y2-physiology-1', 'bs.cvs.ecg-basics-lab'), _progress(finished: physiology));
      expect((next.kind, next.subject!.id), (LearnNextKind.subject, 'y2-anatomy-thorax-abdomen-pelvis'));
      // السنة السادسة: المادة التالية بالترتيب، لا الأولى
      next = learnNext(
          c,
          at(c, 'y6-osce-respiratory', 'im.resp.acute-asthma'),
          _progress(
              finished: {'im.resp.examination', 'im.resp.copd-exacerbation', 'im.resp.acute-asthma'},
              opened: {'open.stations.respiratory+pulmonology': 1}));
      expect((next.kind, next.subject!.id), (LearnNextKind.subject, 'y6-osce-gi'));
      // لا يقترح مادة من سنة أخرى
      next = learnNext(c, at(c, 'y2-physiology-1', 'bs.cvs.ecg-basics-lab'), _progress(finished: {...anatomy, ...physiology}));
      expect(next.kind, LearnNextKind.allSubjects);
    });

    test('3: then All subjects', () {
      final c = _curriculum();
      // السنة الثالثة: مادة واحدة ودرس واحد
      final next = learnNext(c, at(c, 'y3-pathology-1', 'bs.cvs.broken-valve-lab'), const SpiralLocalProgress());
      expect((next.kind, next.item, next.subject), (LearnNextKind.allSubjects, null, null));
    });

    test('a lesson is found in the subject it was opened from', () {
      final c = _curriculum();
      expect(learnLocate(c, 'cv_cardiac_cycle')!.subject.id, 'y2-physiology-1');
      expect(learnLocate(c, 'im.cvs.chest-pain', subjectId: 'y6-osce-cvs')!.subject.id, 'y6-osce-cvs');
      expect(learnLocate(c, 'not.a.lesson'), isNull);
    });
  });

  group('every lesson has a place', () {
    test('the five server lessons of the old list are under Year 2 subject cards', () {
      final c = _curriculum();
      expect({for (final key in _serverLessons) key: learnLocate(c, key)!.subject.id}, {
        'cv_heart_chambers': 'y2-anatomy-thorax-abdomen-pelvis',
        'cv_valves_great_vessels': 'y2-anatomy-thorax-abdomen-pelvis',
        'cv_blood_flow': 'y2-physiology-1',
        'cv_cardiac_cycle': 'y2-physiology-1',
        'cv_conduction_system': 'y2-physiology-1',
      });
    });

    test('every lesson of the app is on an open subject card', () {
      final c = _curriculum();
      final linked = {
        for (final s in c.subjects)
          if (s.available)
            for (final l in s.links)
              if (l.finishable) l.progressId!,
      };
      final lessons = {
        ..._serverLessons,
        for (final l in PrepCatalog.fromJson(_json('assets/osce_prep/catalog.json')).allLessons)
          if (l.available) l.id,
        for (final l in PfCatalog.fromJson(_json(PfRepository.catalogAsset)).lessons)
          if (l.available) l.id,
        for (final l in LabCatalog.fromJson(_json(LabRepository.catalogAsset)).lessons) l.id,
      };
      expect(lessons.difference(linked), isEmpty, reason: 'a lesson that no subject card opens');
      expect(linked.difference(lessons), isEmpty, reason: 'a card that opens no lesson');
      expect(lessons, hasLength(32)); // 5 + 13 + 10 + 4
    });

    test('from the Learn page of its own year: two taps at most (the limit is three)', () {
      final c = _curriculum();
      for (final y in c.years) {
        for (final s in learnOpenSubjects(c, y)) {
          for (final l in s.links) {
            // بطاقة المادة، ثم الدرس؛ مادة بدرس واحد تفتحه مباشرة
            final taps = s.links.length == 1 ? 1 : 2;
            expect(taps, lessThanOrEqualTo(3), reason: '${s.id} ${l.progressId}');
          }
        }
      }
    });

    test('from any other year through All subjects: three taps in the heart system, four elsewhere', () {
      final c = _curriculum();
      final first = c.systems.first; // يُفتح عليه «حسب النظام»
      final three = <String>{}, four = <String>{};
      for (final s in c.subjects.where((s) => s.available)) {
        for (final l in s.links.where((l) => l.finishable)) {
          // كل المواد، [اختيار النظام]، المادة، [الدرس]
          final taps = 1 + (s.covers(first) ? 0 : 1) + 1 + (s.links.length == 1 ? 0 : 1);
          expect(taps, lessThanOrEqualTo(4));
          (taps <= 3 ? three : four).add(l.progressId!);
        }
      }
      // معروف ومكتوب في التقرير: الفلتران بقيا كما هما، فالدروس خارج جهاز القلب تحتاج ضغطة اختيار النظام.
      expect(four, {
        'bs.anat.where-is-it', 'bs.anat.bones-by-shape', 'bs.anat.build-the-skeleton', 'bs.anat.fractures-and-healing',
        'bs.anat.follow-the-blood', 'bs.anat.the-lymphatic-system', 'bs.anat.muscles-only-pull', 'bs.anat.joints',
        'im.resp.examination', 'im.resp.copd-exacerbation', 'im.resp.acute-asthma', //
        'im.gi.examination', 'im.gi.cirrhosis-ascites', 'im.gi.upper-gi-bleed', //
        'im.minor.lower-limb-neuro', 'im.minor.thyroid', 'im.minor.osa', //
      });
      expect(three, containsAll(_serverLessons));
      expect(three.length + four.length, 32);
    });
  });

  group('All subjects shows what it showed before', () {
    test('both filters: the same subjects in the same order, with the same state and the same links', () {
      final before = _json('test/fixtures/all_subjects_before_learn1.json');
      final c = _curriculum();
      expect({for (final y in c.years) y.id: [for (final s in c.subjectsOf(y)) s.id]}, before['by_year']);
      expect({for (final s in c.systems) s.id: [for (final x in c.subjectsFor(s)) x.id]}, before['by_system']);
      expect({
        for (final s in c.subjects)
          s.id: {
            'status': s.available ? 'available' : 'coming_soon',
            'links': [
              for (final l in s.links)
                '${l.kind.code}:${l.lessonKey ?? l.lessonId ?? [...l.caseKeys, ...l.specialties].join('+')}',
            ],
          },
      }, before['subjects']);
    });
  });
}
