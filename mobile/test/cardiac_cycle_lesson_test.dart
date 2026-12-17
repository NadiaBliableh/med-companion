import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/cardiac_cycle_lesson.dart';
import 'package:mobile/learn/cardiac_review.dart';
import 'package:mobile/learn/simulations/cardiac_cycle_model.dart';
import 'package:mobile/learn/simulations/cardiac_timeline.dart';

void main() {
  test('phase boundaries, valves and volume agree across a beat', () {
    final timeline = CardiacTimeline(restingCycle);
    expect(timeline.seconds, .8);
    final valves = [
      (true, false),
      (true, false),
      (false, false),
      (false, true),
      (false, false),
    ];
    for (final (index, phase) in CardiacPhase.values.indexed) {
      final start = timeline.starts[index], end = timeline.starts[index + 1];
      final a = timeline.at(start);
      final b = timeline.at((start + end) / 2);
      expect(a.phase.phase, phase);
      expect((b.phase.avOpen, b.phase.semiluarsOpen), valves[index]);
      switch (index) {
        case 0 || 1:
          expect(b.volume, greaterThan(a.volume));
        case 2:
          expect(b.volume, restingCycle.edv);
        case 3:
          expect(b.volume, lessThan(a.volume));
          expect(b.ventricularPressure, greaterThan(b.aorticPressure));
        case 4:
          expect(b.volume, restingCycle.esv);
      }
    }
    final rapid = CardiacTimeline(
      const CardiacParameters(heartRate: 150, edv: 120, esv: 50),
    );
    expect(rapid.seconds, .4);
    expect(rapid.starts[1], lessThan(timeline.starts[1]));
    expect(restingCycle.strokeVolume, 70);
    expect(restingCycle.cardiacOutputLitersPerMinute, 5.25);
    expect(restingCycle.ejectionFractionPercent, closeTo(58.3333, .001));
  });

  for (final questions in [chamberQuestions, cycleQuestions]) {
    testWidgets(
      '${questions.length} wrong answers score zero and can be retried',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: CardiacReview(questions: questions),
              ),
            ),
          ),
        );
        for (final (i, question) in questions.indexed) {
          expect(
            tester
                .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Check Answer'),
                )
                .onPressed,
            isNull,
          );
          await tester.tap(find.byKey(ValueKey('${question.$1}-1')));
          await tester.pump();
          await tester.tap(find.text('Check Answer'));
          await tester.pump();
          expect(find.text('Incorrect'), findsOneWidget);
          expect(find.text(question.$4), findsOneWidget);
          await tester.tap(
            find.text(
              i + 1 == questions.length ? 'See Results' : 'Next Question',
            ),
          );
          await tester.pump();
        }
        expect(find.text('Score 0 / ${questions.length}'), findsOneWidget);
        final retry = find.text('Retry Missed Questions');
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.pump();
        expect(find.text(questions.first.$2), findsOneWidget);
      },
    );
  }

  testWidgets(
    'narrow simulator steps through phases and exposes the current volume',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CardiacCycleLesson(workspace: CardiacWorkspace.simulator),
            ),
          ),
        ),
      );
      expect(find.text('Synchronized Wiggers diagram'), findsOneWidget);
      final next = find.byTooltip('Next phase');
      await tester.tap(next);
      await tester.pump();
      await tester.tap(next);
      await tester.pump();
      expect(
        find.text('AV valves · Closed    Semilunar · Closed'),
        findsOneWidget,
      );
      expect(find.text('120 mL'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
}
