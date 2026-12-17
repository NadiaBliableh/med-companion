import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/anatomy/valve_lesson_model.dart';
import 'package:mobile/learn/simulations/valve_pressure_model.dart';
import 'package:mobile/learn/valve_lesson_lab.dart';

void main() {
  for (final width in [390.0, 1200.0]) {
    testWidgets('pressure selector synchronizes every valve at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ValveLab(pressureLab: true)),
          ),
        ),
      );
      for (final item in [
        ...LessonValve.values.reversed,
        ...LessonValve.values,
      ]) {
        final choice = find.byKey(ValueKey('pressure-valve-${item.id}'));
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(choice).selected, isTrue);
        final (inlet, outlet) = item.pressures(ValvePhase.filling);
        expect(
          find.textContaining('ΔP = ${(inlet - outlet).round()} mmHg'),
          findsOneWidget,
        );
        final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
        expect(
          [sliders[0].max, sliders[1].max],
          [item.upstreamMax, item.downstreamMax],
        );
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('narrow pressure lab switches from closed to a leaking valve', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: ValveLab(pressureLab: true)),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Isovolumetric contraction'));
    await tester.tap(find.text('Isovolumetric contraction'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Closed in the ideal model'), findsOneWidget);
    await tester.ensureVisible(find.text('Regurgitation'));
    await tester.tap(find.text('Regurgitation'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('reverse gradient drives leakage'),
      findsOneWidget,
    );
    expect(find.text('Incomplete closure · reverse leakage'), findsOneWidget);
    await tester.ensureVisible(find.text('Filling'));
    await tester.tap(find.text('Filling'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Stenosis'));
    await tester.tap(find.text('Stenosis'));
    await tester.pumpAndSettle();
    expect(find.text('Stenosis · restricted forward flow'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review gives feedback and advances the question', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ValveReview())),
    );
    await tester.tap(find.text('Mitral'));
    await tester.pump();
    expect(find.text('Incorrect'), findsNothing);
    await tester.tap(find.text('Check Answer'));
    await tester.pump();
    expect(find.text('Incorrect'), findsOneWidget);
    expect(find.text('Correct'), findsNothing);
    await tester.tap(find.text('Next Question'));
    await tester.pump();
    expect(find.text('2 / 11'), findsOneWidget);
    await tester.tap(find.text('Pulmonary and aortic'));
    await tester.pump();
    await tester.tap(find.text('Check Answer'));
    await tester.pump();
    expect(find.text('Correct'), findsOneWidget);
  });
  test(
    'each phase gives consistent ideal valve states within slider ranges',
    () {
      for (final valve in LessonValve.values) {
        for (final phase in ValvePhase.values) {
          final (upstream, downstream) = valve.pressures(phase);
          expect(upstream, inInclusiveRange(0, valve.upstreamMax));
          expect(downstream, inInclusiveRange(0, valve.downstreamMax));
          final atrioventricular =
              valve == LessonValve.tricuspid || valve == LessonValve.mitral;
          expect(
            ValvePressureModel(
              upstream: upstream,
              downstream: downstream,
            ).isOpen,
            phase ==
                (atrioventricular ? ValvePhase.filling : ValvePhase.ejection),
          );
        }
        expect(valve.route(backward: true), valve.route().reversed.toList());
      }
    },
  );

  test('normal, stenotic and leaking valves respect gradient direction', () {
    for (final condition in ValveCondition.values) {
      expect(
        lessonValveFlow(
          const ValvePressureModel(upstream: 8, downstream: 8),
          condition,
        ),
        ValveFlow.none,
      );
      expect(
        lessonValveFlow(
          const ValvePressureModel(upstream: 8, downstream: 12),
          condition,
        ),
        condition == ValveCondition.regurgitation
            ? ValveFlow.backward
            : ValveFlow.none,
      );
      expect(
        lessonValveFlow(
          const ValvePressureModel(upstream: 12, downstream: 8),
          condition,
        ),
        condition == ValveCondition.stenosis
            ? ValveFlow.restricted
            : ValveFlow.forward,
      );
    }
  });
}
