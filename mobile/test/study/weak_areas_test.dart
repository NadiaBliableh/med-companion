// قواعد المجالات الضعيفة على fixtures: الأوزان، الحدود، النافذة، الترتيب الحتمي، والأدلة.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/abg_trainer/abg_scoring.dart';
import 'package:mobile/ecg_trainer/ecg_models.dart';
import 'package:mobile/ecg_trainer/ecg_scoring.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/study/card_bank.dart';
import 'package:mobile/study/leitner.dart';
import 'package:mobile/study/local_weak_areas.dart';
import 'package:mobile/study/quiz_builder.dart';

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

final DateTime now = DateTime.utc(2026, 12, 28, 12);

WeakServerRow _row(int session, String key,
        {String section = 'history',
        String source = 'osce_rubric',
        bool critical = false,
        bool flagged = false,
        String? lesson = 'im.cvs.chest-pain',
        String? caseKey,
        String specialty = 'Cardiology',
        int daysAgo = 1}) =>
    WeakServerRow(
      source: source,
      sessionId: session,
      section: section,
      key: key,
      label: 'Case-file label $key',
      critical: critical,
      flagged: flagged,
      prepLessonId: lesson,
      caseKey: caseKey,
      specialty: specialty,
      occurredAt: now.subtract(Duration(days: daysAgo)),
    );

EcgAttempt _ecg(String id, {bool hr = true, bool rhythm = true}) =>
    EcgAttempt(exerciseId: id, hrAnswer: 70, rhythmAnswer: EcgRhythm.norm, hrCorrect: hr, rhythmCorrect: rhythm);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CardBank bank;
  late TopicMap map;

  setUpAll(() async {
    bank = await CardBankLoader(bundle: _DiskBundle()).load();
    map = TopicMap.fromJson(jsonDecode(File(TopicMap.asset).readAsStringSync()) as Map<String, dynamic>);
  });

  List<WeakArea> detect(WeakAreaInputs i, {bool all = false}) =>
      detectWeakAreas(bank: bank, topicMap: map, inputs: i, now: now, all: all);

  WeakArea? find(List<WeakArea> list, String system, String section) {
    for (final a in list) {
      if (a.key == WeakKey(system, section)) return a;
    }
    return null;
  }

  test('rubric misses: +1 each, weak at 3 points with 2 events', () {
    final two = detect(WeakAreaInputs(server: [_row(1, 'h1'), _row(1, 'h2')]), all: true);
    final a = find(two, 'cardiovascular', 'history')!;
    expect(a.score, 2);
    expect(a.isWeak, isFalse);
    final three = detect(WeakAreaInputs(server: [_row(1, 'h1'), _row(1, 'h2'), _row(2, 'h1')]));
    expect(three.single.key, const WeakKey('cardiovascular', 'history'));
    expect(three.single.score, 3);
    expect(three.single.events, 3);
    expect(three.single.lessonId, 'im.cvs.chest-pain');
  });

  test('rubric misses capped at 5 points per session', () {
    final rows = [for (var i = 0; i < 8; i++) _row(7, 'k$i')];
    final a = find(detect(WeakAreaInputs(server: rows), all: true), 'cardiovascular', 'history')!;
    expect(a.score, 5);
    expect(a.events, 5);
  });

  test('critical miss +3; one event alone is not weak', () {
    final one = detect(WeakAreaInputs(server: [_row(1, 'c1', critical: true)]), all: true);
    expect(one.single.score, 3);
    expect(one.single.isWeak, isFalse);
    final two = detect(WeakAreaInputs(server: [_row(1, 'c1', critical: true), _row(1, 'h1')]));
    expect(two.single.score, 4);
  });

  test('probe: missed key point +1, flagged "said it in other words" half', () {
    final rows = [
      _row(3, 'q1:a', source: 'osce_probe', section: 'management'),
      _row(3, 'q1:b', source: 'osce_probe', section: 'management', flagged: true),
      _row(4, 'q2:a', source: 'osce_probe', section: 'diagnosis'),
      _row(4, 'q2:b', source: 'osce_probe', section: 'management', flagged: true),
    ];
    final a = detect(WeakAreaInputs(server: rows)).single;
    expect(a.key, const WeakKey('cardiovascular', 'management'));
    expect(a.score, 3); // 1 + 0.5 + 1 + 0.5
  });

  test('case without prep lesson maps by case key, then specialty; no-card sections flagged', () {
    final rows = [
      _row(5, 'comm1', section: 'communication', lesson: null, caseKey: 'rana_sah', specialty: 'Neurology'),
      _row(5, 'comm2', section: 'communication', lesson: null, caseKey: 'rana_sah', specialty: 'Neurology'),
      _row(6, 'comm3', section: 'communication', lesson: null, caseKey: 'new_case', specialty: 'Gastroenterology'),
    ];
    final list = detect(WeakAreaInputs(server: rows), all: true);
    final neuro = find(list, 'neurology', 'communication')!;
    expect(neuro.score, 2);
    expect(find(list, 'gastrointestinal', 'communication'), isNotNull);
    expect(weakAreaHasCards(bank, neuro.key), isFalse);
    expect(weakAreaHasCards(bank, const WeakKey('cardiovascular', 'history')), isTrue);
    expect(weakSectionOf('physical_exam'), StudySection.examination);
    expect(weakSectionOf('clinical_reasoning'), StudySection.management);
  });

  test('ECG trainer: wrong rhythm +2, wrong rate +1', () {
    final one = detect(WeakAreaInputs(ecg: {'ptbxl-00003': _ecg('ptbxl-00003', hr: false, rhythm: false)}), all: true);
    expect(one.single.key, const WeakKey('cardiovascular', 'ecg'));
    expect(one.single.score, 3);
    expect(one.single.isWeak, isFalse); // one event
    final two = detect(WeakAreaInputs(ecg: {
      'ptbxl-00003': _ecg('ptbxl-00003', rhythm: false),
      'ptbxl-00012': _ecg('ptbxl-00012', hr: false),
      'ptbxl-00014': _ecg('ptbxl-00014'),
    }));
    expect(two.single.score, 3);
    expect(two.single.events, 2);
  });

  test('ABG trainer: wrong steps +1, capped per step, on respiratory and renal', () {
    final p = AbgProgress();
    p.steps[AbgStepId.acidity] = AbgTally(20, 2); // 18 wrong -> capped at 5
    p.steps[AbgStepId.finalDx] = AbgTally(4, 3);
    final list = detect(WeakAreaInputs(abg: p));
    expect([for (final a in list) a.key.toString()], ['renal/abg', 'respiratory/abg']);
    expect(list.first.score, 6);
  });

  test('prep wrong answer, then a correct card review takes a point off', () {
    final q1 = bank.byId('prep:im.cvs.chest-pain:q1')!;
    final q2 = bank.byId('prep:im.cvs.chest-pain:q2')!;
    final c = bank.byId('prep:im.cvs.chest-pain:c-${q1.section}');
    final prep = PrepProgress();
    prep.of('im.cvs.chest-pain').answers
      ..['quiz-q1'] = (q1.question!.answer + 1) % q1.question!.options.length
      ..['quiz-q2'] = q2.question!.answer; // right: no evidence
    final log = [
      StudyReview(cardId: q1.id, correct: false, boxAfter: 1, at: now.subtract(const Duration(days: 3))),
      if (c != null)
        StudyReview(cardId: c.id, correct: false, boxAfter: 1, at: now.subtract(const Duration(days: 2))),
    ];
    final before = find(detect(WeakAreaInputs(prep: prep, log: log), all: true), 'cardiovascular', q1.section)!;
    final after = find(
        detect(
            WeakAreaInputs(prep: prep, log: [
              ...log,
              StudyReview(cardId: q1.id, correct: true, boxAfter: 2, at: now.subtract(const Duration(days: 1))),
            ]),
            all: true),
        'cardiovascular',
        q1.section)!;
    expect(after.score, before.score - 1);
    expect(after.evidence.last.kind, 'study_card_correct');
  });

  test('viva "missed it" (review later) counts in the viva section', () {
    final prep = PrepProgress();
    prep.of('im.resp.acute-asthma').reviewLater.addAll(['e1', 'e2', 'e3']);
    final a = detect(WeakAreaInputs(prep: prep)).single;
    expect(a.key, const WeakKey('respiratory', StudySection.viva));
    expect(a.score, 3);
  });

  test('30-day window for server rows and the review log; retired cards ignored', () {
    final list = detect(
        WeakAreaInputs(server: [
          _row(1, 'h1', daysAgo: 31),
          _row(1, 'h2', daysAgo: 31),
          _row(1, 'h3', daysAgo: 31),
        ], log: [
          StudyReview(cardId: 'prep:retired.lesson:q9', correct: false, boxAfter: 1, at: now),
          StudyReview(
              cardId: 'ecg:ptbxl-00003', correct: false, boxAfter: 1, at: now.subtract(const Duration(days: 40))),
        ]),
        all: true);
    expect(list, isEmpty);
  });

  test('deterministic order: score, then most recent, then key', () {
    final rows = [
      for (final k in ['a', 'b', 'c']) _row(1, k, section: 'history', daysAgo: 5),
      for (final k in ['a', 'b', 'c']) _row(2, k, section: 'physical_exam', daysAgo: 2),
      for (final k in ['a', 'b', 'c'])
        _row(3, k, section: 'history', lesson: 'im.resp.acute-asthma', specialty: 'Respiratory', daysAgo: 2),
    ];
    final list = detect(WeakAreaInputs(server: rows));
    expect([for (final a in list) a.key.toString()],
        ['cardiovascular/examination', 'respiratory/history', 'cardiovascular/history']);
    final again = detect(WeakAreaInputs(server: rows.reversed.toList()));
    expect([for (final a in again) a.key.toString()], [for (final a in list) a.key.toString()]);
  });

  test('evidence rows explain the area and carry no case key', () {
    final a = detect(WeakAreaInputs(server: [
      _row(1, 'h1', caseKey: 'abu_ahmad_stemi'),
      _row(1, 'h2', caseKey: 'abu_ahmad_stemi'),
      _row(2, 'h3', caseKey: 'abu_ahmad_stemi'),
    ])).single;
    expect(a.evidence, hasLength(3));
    expect(a.evidence.every((e) => e.label!.startsWith('Case-file label')), isTrue);
    for (final e in a.evidence) {
      expect(e.ref.contains('abu_ahmad_stemi'), isFalse);
      expect((e.label ?? '').contains('abu_ahmad_stemi'), isFalse);
    }
  });

  test('server row parsing: bad rows dropped, long labels trimmed', () {
    expect(WeakServerRow.fromJson({'source': 'osce_rubric'}), isNull);
    final r = WeakServerRow.fromJson({
      'source': 'osce_probe',
      'session_id': 4,
      'section': 'management',
      'key': 'q:a',
      'label': 'x' * 400,
      'critical': false,
      'flagged': true,
      'occurred_at': '2026-12-27T10:00:00Z',
      'specialty': 'Cardiology',
    })!;
    expect(r.label!.length, WeakServerRow.maxLabel);
    expect(WeakServerRow.fromJson(r.toJson())!.toJson(), r.toJson());
  });
}
