import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/anatomy/valve_review_session.dart';
import 'package:mobile/learn/valve_lesson_lab.dart';

void main() {
  testWidgets(
    'all eleven shuffled cards score actual submissions and retry only misses',
    (tester) async {
      const ids = [
        'right-av',
        'semilunar',
        'pulmonary-outlet',
        'aortic-gradient',
        'equal-pressure',
        'pulmonary-oxygenation',
        'pulmonary-return',
        'caval-drainage',
        'stenosis-workload',
        'mitral-leak',
        'systemic-outflow',
      ];
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ValveReview())),
        ),
      );
      for (final (index, id) in ids.indexed) {
        final correct = index != 4 && index != 9;
        final option = find.byKey(
          ValueKey('$id:${correct ? 'correct' : 'extra-b'}'),
        );
        await tester.ensureVisible(option);
        await tester.tap(option);
        await tester.pump();
        expect(find.text('Correct'), findsNothing);
        expect(find.text('Incorrect'), findsNothing);
        final check = find.text('Check Answer');
        await tester.ensureVisible(check);
        await tester.tap(check);
        await tester.pump();
        expect(find.text(correct ? 'Correct' : 'Incorrect'), findsOneWidget);
        expect(find.text('Check Answer'), findsNothing);
        final next = find.text('Next Question');
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pump();
      }
      expect(find.text('Score 9 / 11'), findsOneWidget);
      await tester.tap(find.text('Retry Missed Questions'));
      await tester.pump();
      expect(find.text('1 / 2'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('equal-pressure:correct')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  const key = {'anatomy': 'valve', 'flow': 'artery', 'pressure': 'gradient'};
  for (final correctIds in [
    key.keys.toSet(),
    <String>{},
    {'flow'},
  ]) {
    test('score and missed retry reflect $correctIds', () {
      final session = ValveReviewSession(key);
      for (final question in key.keys) {
        final correct = correctIds.contains(question);
        final options = [key[question]!, 'wrong-a', 'wrong-b', 'wrong-c']
          ..shuffle(Random(question.length));
        final choice = options.firstWhere(
          (option) => (option == key[question]) == correct,
        );
        session.next(question);
        expect(session.currentId, question);
        session.submit(question, choice);
        session.submit(question, correct ? 'wrong-b' : key[question]!);
        expect(session.currentCorrect, correct);
        expect(session.submittedAnswer, choice);
        session.next(question);
        session.next(question);
      }
      expect(session.finished, isTrue);
      expect(session.score, correctIds.length);
      final missed = key.keys.where((id) => !correctIds.contains(id)).toList();
      expect(session.missed, missed);
      session.retryMissed();
      if (missed.isEmpty) {
        expect(session.finished, isTrue);
      } else {
        expect(session.length, missed.length);
        expect(session.currentId, missed.first);
        expect(session.score, 0);
        expect(session.submittedAnswer, isNull);
        for (final id in missed) {
          expect(session.currentId, id);
          session.submit(id, key[id]!);
          session.next(id);
        }
        expect(session.score, missed.length);
        expect(session.finished, isTrue);
      }
    });
  }
}
