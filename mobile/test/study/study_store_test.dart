// الاستيراد الأول من التقدّم الموجود، حفظ الحالة، مستوى ABG، ونسخة المجالات الضعيفة.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/abg_trainer/abg_models.dart';
import 'package:mobile/abg_trainer/abg_scoring.dart';
import 'package:mobile/ecg_trainer/ecg_models.dart';
import 'package:mobile/ecg_trainer/ecg_scoring.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/study/card_bank.dart';
import 'package:mobile/study/leitner.dart';
import 'package:mobile/study/quiz_builder.dart';
import 'package:mobile/study/study_store.dart';

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const today = 20800;
  late CardBank bank;

  setUpAll(() async => bank = await CardBankLoader(bundle: _DiskBundle()).load());

  group('first-run import', () {
    test('prep answers, review later, ECG and ABG become boxes', () {
      final pre = bank.byId('prep:im.cvs.chest-pain:pre')!;
      final ch = bank.byId('prep:im.cvs.chest-pain:c-history')!;
      final q1 = bank.byId('prep:im.cvs.chest-pain:q1')!;
      final prep = PrepProgress();
      prep.of('im.cvs.chest-pain')
        ..answers['pre'] = pre.question!.answer
        ..answers['check-history'] = (ch.question!.answer + 1) % ch.question!.options.length
        ..answers['quiz-q1'] = q1.question!.answer
        ..answers['quiz-unknown'] = 0
        ..reviewLater.add('e2');
      prep.of('no.such.lesson').answers['pre'] = 0;
      final ecg = {
        'ptbxl-00003': const EcgAttempt(
            exerciseId: 'ptbxl-00003', hrAnswer: 60, rhythmAnswer: EcgRhythm.norm, hrCorrect: true, rhythmCorrect: true),
        'ptbxl-00012': const EcgAttempt(
            exerciseId: 'ptbxl-00012', hrAnswer: 60, rhythmAnswer: EcgRhythm.norm, hrCorrect: true, rhythmCorrect: false),
      };
      final abg = AbgProgress(level: AbgLevel.compensation);
      abg.kinds[AbgKind.metAlk] = AbgTally(4, 1); // low
      abg.kinds[AbgKind.metAcidHighAg] = AbgTally(4, 4); // fine
      abg.kinds[AbgKind.respAlkAcute] = AbgTally(1, 0); // too few attempts
      abg.kinds[AbgKind.mixHagRespAcid] = AbgTally(3, 0); // low, not generated at L2 -> L3

      final s = StudyState();
      final n = importExistingProgress(state: s, bank: bank, today: today, prep: prep, ecg: ecg, abg: abg);
      expect(n, 8);
      expect(s.leitner[pre.id], const LeitnerEntry(2, today + 2));
      expect(s.leitner[ch.id], const LeitnerEntry(1, today));
      expect(s.leitner[q1.id], const LeitnerEntry(2, today + 2));
      expect(s.leitner['viva:im.cvs.chest-pain:e2'], const LeitnerEntry(1, today));
      expect(s.leitner['ecg:ptbxl-00003']!.box, 2);
      expect(s.leitner['ecg:ptbxl-00012']!.box, 1);
      expect(s.leitner['abg:MALK:L2'], const LeitnerEntry(1, today));
      expect(s.leitner['abg:MIX_HAG_RA:L3'], const LeitnerEntry(1, today));
      expect(s.leitner.seen('abg:MA_HAG:L2'), isFalse);
      expect(s.leitner.seen('abg:RALK_ACUTE:L2'), isFalse);
      expect(s.abg.level, 2);
      expect(s.imported, isTrue);
      expect(s.log, isEmpty); // import writes boxes only, no review log
    });

    test('runs once and never overwrites a box', () {
      final s = StudyState();
      s.leitner.entries['ecg:ptbxl-00003'] = const LeitnerEntry(5, today + 9);
      final ecg = {
        'ptbxl-00003': const EcgAttempt(
            exerciseId: 'ptbxl-00003', hrAnswer: 60, rhythmAnswer: EcgRhythm.norm, hrCorrect: false, rhythmCorrect: false),
      };
      expect(importExistingProgress(state: s, bank: bank, today: today, ecg: ecg), 0);
      expect(s.leitner['ecg:ptbxl-00003'], const LeitnerEntry(5, today + 9));
      s.leitner.entries.clear();
      expect(importExistingProgress(state: s, bank: bank, today: today, ecg: ecg), 0); // already imported
      expect(s.leitner.entries, isEmpty);
    });

    test('nothing to import still marks it done', () {
      final s = StudyState();
      expect(importExistingProgress(state: s, bank: bank, today: today), 0);
      expect(s.imported, isTrue);
    });
  });

  group('state', () {
    test('record: Leitner box, log entry, first review flag, exam gap cap', () {
      final s = StudyState();
      final card = bank.byId('prep:im.cvs.chest-pain:q1')!;
      final t = DateTime(2026, 12, 28, 10);
      final r1 = s.record(card, correct: true, now: t);
      expect(r1.first, isTrue);
      expect(s.leitner[card.id], LeitnerEntry(2, studyDay(t) + 2));
      final r2 = s.record(card, correct: true, now: t);
      expect(r2.first, isFalse);
      expect(s.newIntroducedOn(studyDay(t)), 1);
      s.examDay = studyDay(t) + 4; // gap cap 2
      s.record(card, correct: true, now: t);
      expect(s.leitner[card.id], LeitnerEntry(4, studyDay(t) + 2));
    });

    test('log keeps the last 500 reviews only', () {
      final s = StudyState();
      final card = bank.cards.first;
      for (var i = 0; i < 520; i++) {
        s.record(card, correct: i.isEven, now: DateTime.utc(2026, 12, 1).add(Duration(minutes: i)));
      }
      expect(s.log, hasLength(StudyState.maxLog));
      expect(s.log.first.at, DateTime.utc(2026, 12, 1).add(const Duration(minutes: 20)));
    });

    test('JSON round trip through the store; corrupt JSON falls back', () async {
      final store = MemoryStudyStore();
      final s = StudyState(salt: 77)
        ..scope = const StudyScope(systems: {'respiratory'}, years: {'y6'})
        ..examDay = today + 10
        ..length = 20;
      s.record(bank.cards.first, correct: false, now: DateTime.utc(2026, 12, 28, 8));
      await store.save(s);
      final back = await store.load();
      expect(back.salt, 77);
      expect(back.scope.systems, {'respiratory'});
      expect(back.scope.years, {'y6'});
      expect(back.examDay, today + 10);
      expect(back.length, 20);
      expect(back.leitner.entries, s.leitner.entries);
      expect(back.log.single.cardId, bank.cards.first.id);
      expect(store.raw, contains('"v":1'));

      final broken = StudyState.fromJson({'boxes': 'x', 'log': [1, 'a'], 'length': 7, 'exam': 'nope'});
      expect(broken.leitner.entries, isEmpty);
      expect(broken.log, isEmpty);
      expect(broken.length, 10);
      expect(broken.examDay, isNull);
    });

    test('ABG ladder: up after 5 right in a row, down after 2 wrong', () {
      final l = AbgLadder();
      for (var i = 0; i < 4; i++) {
        l.record(true);
      }
      expect(l.level, 1);
      l.record(true);
      expect(l.level, 2);
      l.record(false);
      l.record(true); // a right answer resets the wrong run
      l.record(false);
      expect(l.level, 2);
      l.record(false);
      expect(l.level, 1);
      l.record(false);
      l.record(false);
      expect(l.level, 1); // floor
      final top = AbgLadder(level: 3);
      for (var i = 0; i < 6; i++) {
        top.record(true);
      }
      expect(top.level, 3); // ceiling
    });

    test('ABG review at another level does not move the ladder', () {
      final s = StudyState()..abg.level = 1;
      final l2 = bank.byId('abg:MALK:L2')!;
      s.record(l2, correct: false, now: DateTime.utc(2026, 12, 28));
      s.record(l2, correct: false, now: DateTime.utc(2026, 12, 28));
      expect(s.abg.wrongRun, 0);
    });
  });

  group('weak-areas cache (offline)', () {
    final rows = [
      {
        'source': 'osce_rubric',
        'session_id': 9,
        'case_key': 'abu_ahmad_stemi',
        'prep_lesson_id': 'im.cvs.chest-pain',
        'specialty': 'Cardiology',
        'section': 'history',
        'key': 'h1',
        'label': 'Asks about onset',
        'critical': false,
        'flagged': false,
        'occurred_at': '2026-12-27T09:00:00Z',
      }
    ];

    test('a successful fetch replaces the cache; a failed one keeps it', () async {
      final s = StudyState();
      expect(await syncWeakRows(s, (days) async => rows, now: DateTime.utc(2026, 12, 28)), isTrue);
      expect(s.weakRows.single.key, 'h1');
      expect(s.weakFetchedAt, DateTime.utc(2026, 12, 28));
      expect(await syncWeakRows(s, (days) async => throw const SocketException('offline')), isFalse);
      expect(s.weakRows.single.key, 'h1');
      expect(await syncWeakRows(s, null), isFalse);
      final back = StudyState.fromJson(s.toJson());
      expect(back.weakRows.single.label, 'Asks about onset');
      expect(back.weakFetchedAt, DateTime.utc(2026, 12, 28));
    });

    test('the fetcher is asked for 30 days', () async {
      int? asked;
      await syncWeakRows(StudyState(), (days) async {
        asked = days;
        return const [];
      });
      expect(asked, 30);
    });
  });
}
