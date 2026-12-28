// buildQuiz: الحتمية، المزيج، التجاور، النطاق، البنك الفارغ، سقف وضع الامتحان.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/study/card_bank.dart';
import 'package:mobile/study/leitner.dart';
import 'package:mobile/study/quiz_builder.dart';

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(File(key).readAsBytesSync());
}

List<String> _ids(List<StudyCard> q) => [for (final c in q) c.id];

void _expectNoAdjacentSameGroup(List<StudyCard> q) {
  for (var i = 1; i < q.length; i++) {
    expect(q[i].group, isNot(q[i - 1].group), reason: 'position $i in ${_ids(q)}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const today = 20500;
  late CardBank bank;

  setUpAll(() async => bank = await CardBankLoader(bundle: _DiskBundle()).load());

  test('same seed -> same quiz; a different seed differs', () {
    final s = LeitnerState();
    const p = QuizParams(today: today);
    final a = buildQuiz(bank, s, p, 42);
    expect(a, hasLength(10));
    expect(_ids(buildQuiz(bank, s, p, 42)), _ids(a));
    final others = [for (final seed in [1, 2, 3, 4, 5]) _ids(buildQuiz(bank, s, p, seed))];
    expect(others.any((o) => o.join() != _ids(a).join()), isTrue);
  });

  test('default seed is the same all day and changes the next day', () {
    expect(studySeed(7, today), studySeed(7, today));
    expect(studySeed(7, today), isNot(studySeed(7, today + 1)));
    expect(studySeed(7, today), isNot(studySeed(8, today)));
  });

  test('mix: 50% due, 30% top weak area, 20% new', () {
    final s = LeitnerState();
    // due: respiratory viva cards, overdue
    final due = bank.cards.where((c) => c.source == CardSource.viva && c.systems.first == 'respiratory').toList();
    for (final c in due) {
      s.entries[c.id] = const LeitnerEntry(2, today - 2);
    }
    // weak: cardiovascular investigations, seen and not due
    final weak = bank.cards.where((c) => matchesWeak(c, const WeakKey('cardiovascular', 'investigations'))).toList();
    for (final c in weak) {
      s.entries[c.id] = const LeitnerEntry(3, today + 5);
    }
    expect(due.length, greaterThanOrEqualTo(5));
    expect(weak.length, greaterThanOrEqualTo(3));
    final q = buildQuiz(
        bank, s, const QuizParams(today: today, weak: WeakKey('cardiovascular', 'investigations')), 9);
    expect(q, hasLength(10));
    expect(q.where((c) => s[c.id]?.isDue(today) ?? false).length, 5);
    expect(q.where((c) => weak.contains(c)).length, 3);
    expect(q.where((c) => !s.seen(c.id)).length, 2);
  });

  test('due cards: most overdue first', () {
    final s = LeitnerState();
    final cards = bank.cards.take(30).toList();
    for (var i = 0; i < cards.length; i++) {
      s.entries[cards[i].id] = LeitnerEntry(1, today - i); // later index = more overdue
    }
    final order = dueCards(cards, s, today, 3);
    expect(order.first.id, cards.last.id);
    expect(order.last.id, cards.first.id);
  });

  test('shortfall filled from the rest of the scope', () {
    final s = LeitnerState({for (final c in bank.cards.take(2)) c.id: const LeitnerEntry(1, today)});
    final q = buildQuiz(bank, s, const QuizParams(today: today, length: 20), 5);
    expect(q, hasLength(20));
    expect(q.toSet(), hasLength(20));
  });

  test('never two adjacent cards from the same lesson; at least 2 systems', () {
    for (var seed = 0; seed < 40; seed++) {
      for (final len in QuizParams.lengths) {
        final q = buildQuiz(bank, LeitnerState(), QuizParams(today: today, length: len), seed);
        _expectNoAdjacentSameGroup(q);
        expect({for (final c in q) c.systems.first}.length, greaterThanOrEqualTo(2), reason: 'seed $seed');
      }
    }
  });

  test('a one-system pick is widened to a second system when the scope has one', () {
    final s = LeitnerState();
    for (final c in bank.cards.where((c) => c.systems.first == 'cardiovascular')) {
      s.entries[c.id] = const LeitnerEntry(1, today - 1); // every cardiovascular card due
    }
    final other = bank.cards.firstWhere((c) => c.systems.first == 'gastrointestinal');
    s.entries[other.id] = const LeitnerEntry(4, today + 6); // one other system, seen, not due
    // final exam days: no new cards, so without the rule the quiz would be cardiovascular only
    final q = buildQuiz(bank, s, const QuizParams(today: today, length: 5, exam: ExamMode(1)), 11);
    expect(q, hasLength(5));
    expect(_ids(q), contains(other.id));
  });

  test('fixAdjacency keeps feasible orders apart and is stable when impossible', () {
    StudyCard c(String id, String g) =>
        StudyCard(id: id, source: CardSource.prep, group: g, section: 'x', systems: const ['s'], order: 0);
    final out = fixAdjacency([c('1', 'A'), c('2', 'A'), c('3', 'B'), c('4', 'A'), c('5', 'C')]);
    _expectNoAdjacentSameGroup(out);
    expect(out.first.group, 'A');
    final stuck = fixAdjacency([c('1', 'A'), c('2', 'A')]);
    expect(_ids(stuck), ['1', '2']);
  });

  test('scope filter by system, year and subject', () {
    final cvs = buildQuiz(bank, LeitnerState(),
        const QuizParams(today: today, length: 20, scope: StudyScope(systems: {'cardiovascular'})), 1);
    expect(cvs, isNotEmpty);
    expect(cvs.every((c) => c.systems.contains('cardiovascular')), isTrue);

    final y4 = buildQuiz(
        bank, LeitnerState(), const QuizParams(today: today, length: 20, scope: StudyScope(years: {'y4'})), 1);
    expect(y4, isNotEmpty);
    expect(y4.every((c) => c.source == CardSource.ecg || c.source == CardSource.abg), isTrue);

    final subject = bank.byId('prep:im.cvs.chest-pain:q1')!.subjects.first;
    final bySubject = buildQuiz(bank, LeitnerState(),
        QuizParams(today: today, length: 20, scope: StudyScope(subjects: {subject})), 1);
    expect(bySubject.every((c) => c.subjects.contains(subject)), isTrue);
  });

  test('ABG cards only at the current ABG level', () {
    final q = buildQuiz(bank, LeitnerState(),
        const QuizParams(today: today, length: 20, scope: StudyScope(years: {'y4'}), abgLevel: 3), 2);
    final abg = q.where((c) => c.source == CardSource.abg).toList();
    expect(abg, isNotEmpty);
    expect(abg.every((c) => c.abgLevel!.number == 3), isTrue);
  });

  test('empty bank / empty scope -> empty quiz', () {
    final empty = CardBank.build(lessons: const [], ecg: const [], topicMap: const TopicMap(), includeAbg: false);
    expect(buildQuiz(empty, LeitnerState(), const QuizParams(today: today), 1), isEmpty);
    expect(
        buildQuiz(bank, LeitnerState(),
            const QuizParams(today: today, scope: StudyScope(systems: {'no-such-system'})), 1),
        isEmpty);
  });

  group('exam cap', () {
    test('new cards per day capped; today\'s new reviews count against it', () {
      final pool = studyPool(bank, const QuizParams(today: today));
      const exam = ExamMode(12); // ceil(unseen / 10)
      final cap = exam.newPerDay(pool.length);
      final q = buildQuiz(bank, LeitnerState(), const QuizParams(today: today, length: 20, exam: exam), 4);
      expect(q.length, cap.clamp(0, 20));
      final q2 = buildQuiz(
          bank, LeitnerState(), QuizParams(today: today, length: 20, exam: exam, newIntroducedToday: cap - 3), 4);
      expect(q2.length, 3);
    });

    test('last 2 days: reviews only, no new cards', () {
      final s = LeitnerState({for (final c in bank.cards.take(6)) c.id: const LeitnerEntry(2, today + 3)});
      final q = buildQuiz(bank, s, const QuizParams(today: today, length: 10, exam: ExamMode(2)), 4);
      expect(q.length, 6);
      expect(q.every((c) => s.seen(c.id)), isTrue);
      expect(buildQuiz(bank, LeitnerState(), const QuizParams(today: today, exam: ExamMode(0)), 4), isEmpty);
    });
  });

  test('shuffled options keep the right answer', () {
    final q = bank.byId('prep:im.cvs.chest-pain:q1')!.question!;
    for (var seed = 0; seed < 20; seed++) {
      final s = shuffledQuestion(q, seed);
      expect(s.options[s.answer].en, q.options[q.answer].en);
      expect({for (final o in s.options) o.en}, {for (final o in q.options) o.en});
    }
    expect(shuffledQuestion(q, 3).options.map((o) => o.en), shuffledQuestion(q, 3).options.map((o) => o.en));
  });
}
