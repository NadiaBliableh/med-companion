// بنك بطاقات خطة الدراسة: الأعداد الذهبية، snapshot للـids، الأنظمة، والتوسّع بدرس JSON جديد.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/osce_prep/prep_models.dart';
import 'package:mobile/study/card_bank.dart';

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

Map<String, dynamic> _json(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CardBank bank;
  late TopicMap topicMap;

  setUpAll(() async {
    bank = await CardBankLoader(bundle: _DiskBundle()).load();
    topicMap = TopicMap.fromJson(_json(TopicMap.asset));
  });

  test('golden counts from existing assets (174 MCQ, 112 viva, 12 ECG, 26 ABG)', () {
    // 124 من دروس OSCE Prep + 5 من كويز كل درس «المريض أولًا» (bs.cvs.coronary-circulation، bs.anat.where-is-it، bs.anat.bones-by-shape، bs.anat.build-the-skeleton، bs.anat.follow-the-blood، bs.anat.muscles-only-pull، bs.anat.joints، bs.anat.fractures-and-healing، bs.anat.the-lymphatic-system، bs.anat.follow-the-air).
    expect(bank.count(CardSource.prep), 174);
    // 92 سؤال ممتحن + 20 بطاقة من المختبرات التفاعلية الأربعة (تظهر بعد إنهاء الدرس فقط).
    expect(bank.count(CardSource.viva), 112);
    expect(bank.count(CardSource.ecg), 12);
    expect(bank.count(CardSource.abg), 26); // 7 + 7 + 12 (MIX_NAG_RALK is never generated)
    expect(bank.count(CardSource.spot), 0); // phase 2
    expect(bank.cards.length, 324);
    expect(bank.openedBy(const {}).cards.length, 304);
    expect(bank.problems, isEmpty);
  });

  test('ids are unique and match the snapshot', () {
    final ids = [for (final c in bank.cards) c.id];
    expect(ids.toSet().length, ids.length);
    final snapshot = File('test/study/card_ids_snapshot.txt')
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty && !l.startsWith('#'))
        .toList();
    expect([...ids]..sort(), snapshot);
  });

  test('every card has spiral systems; lessons tagged as in topic_map', () {
    final spiral = _json('assets/curriculum/spiral.json');
    final known = {for (final s in spiral['systems'] as List) (s as Map)['id'] as String};
    for (final c in bank.cards) {
      expect(c.systems, isNotEmpty, reason: c.id);
      expect(known.containsAll(c.systems), isTrue, reason: '${c.id} ${c.systems}');
    }
    expect(bank.byId('prep:im.cvs.chest-pain:q1')!.systems, ['cardiovascular']);
    expect(bank.byId('prep:im.minor.thyroid:pre')!.systems, ['endocrine']);
    expect(bank.byId('viva:im.minor.osa:e1')!.systems, ['respiratory']);
    expect(bank.byId('ecg:ptbxl-00003')!.systems, ['cardiovascular']);
    expect(bank.byId('abg:MA_HAG:L1')!.systems, ['respiratory', 'renal']);
  });

  test('cards carry spiral years/subjects and stable spiral order', () {
    final chest = bank.byId('prep:im.cvs.chest-pain:pre')!;
    expect(chest.years, contains('y6'));
    expect(chest.subjects, isNotEmpty);
    expect(bank.byId('ecg:ptbxl-00003')!.years, containsAll(['y4', 'y6']));
    for (var i = 0; i < bank.cards.length; i++) {
      expect(bank.cards[i].order, i);
    }
  });

  test('prep cards keep the lesson screen id used by prep_progress', () {
    expect(bank.byId('prep:im.cvs.chest-pain:pre')!.screenId, 'pre');
    expect(bank.byId('prep:im.cvs.chest-pain:c-history')!.screenId, 'check-history');
    expect(bank.byId('prep:im.cvs.chest-pain:q1')!.screenId, 'quiz-q1');
  });

  test('topic_map is navigation-only and needs review', () {
    final raw = _json(TopicMap.asset);
    expect(raw['needs_review'], isTrue);
    final spiral = _json('assets/curriculum/spiral.json');
    final known = {for (final s in spiral['systems'] as List) (s as Map)['id'] as String};
    final used = <String>{
      for (final e in topicMap.lessonIds.values) ...e,
      for (final p in topicMap.lessonPrefixes) ...p.$2,
      for (final e in topicMap.trainers.values) ...e,
      ...topicMap.cases.values,
      ...topicMap.specialties.values,
    };
    expect(known.containsAll(used), isTrue, reason: '$used');
  });

  test('every OSCE case maps to a system (prep lesson, case key or specialty)', () {
    for (final f in Directory('../backend/seeds').listSync().whereType<File>()) {
      if (!f.path.endsWith('.json')) continue;
      final j = _json(f.path);
      final c = (j['case'] as Map?)?.cast<String, dynamic>() ?? j;
      final key = f.uri.pathSegments.last.replaceAll('.json', '');
      final systems = topicMap.systemsForCase(
          prepLessonId: c['prep_lesson'] as String?, caseKey: key, specialty: c['specialty'] as String?);
      expect(systems, isNotEmpty, reason: key);
    }
    expect(topicMap.systemsForCase(prepLessonId: 'im.cvs.chest-pain'), ['cardiovascular']);
    expect(topicMap.systemsForCase(caseKey: 'rana_sah', specialty: 'Neurology'), ['neurology']);
    expect(topicMap.systemsForCase(specialty: ' Cardiology '), ['cardiovascular']);
    expect(topicMap.systemsForCase(caseKey: 'unknown', specialty: 'unknown'), [studyGeneralSystem]);
  });

  group('extensibility: a new lesson JSON becomes cards with no code change', () {
    final fixture = PrepLesson.fromJson(_json('test/study/fixtures/lesson_fixture.json'));

    test('fixture lesson yields cards with correct ids, sections and systems', () {
      final b = CardBank.build(
        lessons: [fixture],
        ecg: const [],
        topicMap: topicMap,
        providers: const [...defaultLessonProviders, SpotCardProvider()],
        includeAbg: false,
      );
      expect([for (final c in b.cards) c.id], [
        'prep:im.renal.fixture-new:pre',
        'prep:im.renal.fixture-new:c-history', // the checkpoint with an empty id is skipped
        'prep:im.renal.fixture-new:q1',
        'prep:im.renal.fixture-new:q2',
        'viva:im.renal.fixture-new:e1',
        'viva:im.renal.fixture-new:e2',
        'spot:im.renal.fixture-new:s1',
        'spot:im.renal.fixture-new:s2',
      ]);
      for (final c in b.cards) {
        expect(c.systems, ['renal'], reason: c.id); // from the "im.renal." prefix
        expect(c.group, 'im.renal.fixture-new');
      }
      expect(b.byId('prep:im.renal.fixture-new:q1')!.section, 'investigations');
      expect(b.byId('prep:im.renal.fixture-new:pre')!.section, StudySection.general);
      expect(b.byId('viva:im.renal.fixture-new:e1')!.section, StudySection.viva);
    });

    test('untagged lesson goes to "general"; a topic_map tag alone retags it', () {
      final raw = _json('test/study/fixtures/lesson_fixture.json')..['id'] = 'xx.new.topic';
      final lesson = PrepLesson.fromJson(raw);
      var b = CardBank.build(lessons: [lesson], ecg: const [], topicMap: topicMap, includeAbg: false);
      expect(b.cards.first.systems, [studyGeneralSystem]);
      final tagged = _json(TopicMap.asset);
      (tagged['lessons'] as List).add({
        'id': 'xx.new.topic',
        'systems': ['haematology']
      });
      b = CardBank.build(
          lessons: [lesson], ecg: const [], topicMap: TopicMap.fromJson(tagged), includeAbg: false);
      expect(b.cards.first.systems, ['haematology']);
      expect(b.cards.length, 6); // 4 MCQ + 2 viva
    });

    test('a duplicate id is reported and kept once', () {
      final b = CardBank.build(lessons: [fixture, fixture], ecg: const [], topicMap: topicMap, includeAbg: false);
      expect(b.cards.length, 6);
      expect(b.problems, hasLength(6));
    });
  });
}
