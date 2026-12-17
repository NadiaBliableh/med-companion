import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/circulation_lesson_lab.dart';
import 'package:mobile/learn/circulation_lesson_review.dart';
import 'package:mobile/learn/simulations/circulation_model.dart';

void main() {
  testWidgets('clinical cases require submission before comparing the result', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: FlowClinicalCases())),
      ),
    );
    await tester.tap(find.text('Aortic stenosis'));
    await tester.pump();
    await tester.tap(find.text('Forward outflow meets greater resistance'));
    await tester.pump();
    expect(find.text('Correct'), findsNothing);
    await tester.tap(find.text('Submit prediction'));
    await tester.pumpAndSettle();
    expect(find.text('Correct'), findsOneWidget);
    final compare = find.text('Compare with normal circulation');
    await tester.ensureVisible(compare);
    await tester.tap(compare);
    await tester.pumpAndSettle();
    expect(find.text('Open · forward flow'), findsOneWidget);
  });
  testWidgets('path builder checks order and preserves the prefix on retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: FlowPathBuilder())),
      ),
    );
    await tester.tap(find.text('Pulmonary circulation'));
    await tester.pump();
    Future<void> tapLabel(String label) async {
      final finder = find.text(label);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pump();
    }

    expect(find.text('Right ventricle'), findsOneWidget);
    expect(find.text('Left atrium'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Check Sequence'),
          )
          .onPressed,
      isNull,
    );
    Future<void> append(String label) async {
      await tapLabel('Select the next structure');
      await tester.enterText(find.byType(TextField), label);
      await tester.pump();
      final option = find.widgetWithText(ListTile, label);
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pump();
    }

    await append('Left atrium');
    for (final label in [
      'Pulmonary trunk and arteries',
      'Pulmonary capillaries and gas exchange',
      'Pulmonary veins',
      'Pulmonary valve',
    ]) {
      await append(label);
    }
    await tapLabel('Check Sequence');
    expect(find.textContaining('Check step 2'), findsOneWidget);
    await tapLabel('Retry from mismatch');
    for (final label in [
      'Pulmonary valve',
      'Pulmonary trunk and arteries',
      'Pulmonary capillaries and gas exchange',
      'Pulmonary veins',
      'Left atrium',
    ]) {
      await append(label);
    }
    await tapLabel('Check Sequence');
    expect(find.text('Sequence correct'), findsOneWidget);
  });
  test(
    'all circuits follow the canonical loop and exchange oxygen at two stations',
    () {
      List<String> ids(CirculationCircuit mode) =>
          CirculationModel.route(mode).map((node) => node.id).toList();
      expect(ids(CirculationCircuit.full), [
        'body',
        'venae_cavae',
        'right_atrium',
        'tricuspid',
        'right_ventricle',
        'pulmonary_valve',
        'pulmonary_arteries',
        'lungs',
        'pulmonary_veins',
        'left_atrium',
        'mitral',
        'left_ventricle',
        'aortic_valve',
        'aorta',
        'body',
      ]);
      expect(ids(CirculationCircuit.pulmonary), [
        'right_ventricle',
        'pulmonary_valve',
        'pulmonary_arteries',
        'lungs',
        'pulmonary_veins',
        'left_atrium',
      ]);
      expect(ids(CirculationCircuit.systemic), [
        'left_ventricle',
        'aortic_valve',
        'aorta',
        'body',
        'venae_cavae',
        'right_atrium',
      ]);
      expect(
        circulationPath
            .where(
              (node) => CirculationModel.arrivingAt(node) != node.oxygenation,
            )
            .map((node) => node.id),
        ['body', 'lungs'],
      );
      for (final mode in CirculationCircuit.values) {
        final sequence = ids(mode);
        expect(CirculationModel.firstMistake(mode, sequence), isNull);
        expect(
          CirculationModel.firstMistake(mode, sequence.take(2).toList()),
          2,
        );
        expect(
          CirculationModel.firstMistake(mode, sequence.reversed.toList()),
          mode == CirculationCircuit.full ? 1 : 0,
        );
      }
    },
  );

  testWidgets(
    'narrow simulator plays, pauses, changes speed, seeks and restarts',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: FlowLab(simulator: true)),
          ),
        ),
      );
      double timeline() => tester
          .widget<Slider>(find.byKey(const ValueKey('flow-journey-timeline')))
          .value;
      final fast = find.text('2.0×');
      await tester.tap(fast);
      await tester.tap(find.text('Play'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(timeline(), greaterThan(.07));
      expect(find.text('2 / 15 · Venae cavae'), findsOneWidget);
      await tester.tap(find.text('Pause'));
      await tester.pump();
      final paused = timeline();
      await tester.pump(const Duration(seconds: 1));
      expect(timeline(), paused);
      await tester.tap(find.byKey(const ValueKey('flow-playback-restart')));
      await tester.pump();
      expect(timeline(), 0);
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(find.text('2 / 15 · Venae cavae'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Dismiss guide'));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: FlowLab(simulator: true)),
          ),
        ),
      );
      expect(find.byTooltip('Dismiss guide'), findsNothing);
    },
  );

  testWidgets('twelve wrong review answers score zero and stay in retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: FlowReview())),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.tap(find.byKey(const ValueKey('flow-answer-distractor')));
      await tester.pump();
      await tester.tap(find.text('Check Answer'));
      await tester.pump();
      expect(find.text('Incorrect'), findsOneWidget);
      await tester.tap(find.text('Next Question'));
      await tester.pump();
    }
    expect(find.text('Score 0 / 12'), findsOneWidget);
    final retry = find.text('Retry Missed Questions');
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pump();
    expect(find.text('1 / 12'), findsOneWidget);
  });
}
