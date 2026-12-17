import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:mobile/learn/anatomy/interactive_heart_view.dart';
import 'package:mobile/learn/simulations/valve_pressure_model.dart';
import 'package:mobile/learn/simulations/cardiac_cycle_model.dart';
import 'package:mobile/learn/simulations/circulation_model.dart';
import 'package:mobile/learn/simulations/conduction_model.dart';

void main() {
  group('heart schematic region hit testing', () {
    test(
      'resolves representative chambers, valves, and vessels by stable ID',
      () {
        expect(heartRegionAt(const Offset(300, 300))?.id, 'right_atrium');
        expect(heartRegionAt(const Offset(405, 400))?.id, 'tricuspid');
        expect(heartRegionAt(const Offset(320, 40))?.id, 'svc');
        expect(heartRegionAt(const Offset(900, 780)), isNull);
      },
    );

    test('oxygenation metadata follows normal postnatal circulation', () {
      expect(
        heartRegions.firstWhere((r) => r.id == 'pulmonary_arteries').oxygenated,
        isFalse,
      );
      expect(
        heartRegions.firstWhere((r) => r.id == 'pulmonary_veins').oxygenated,
        isTrue,
      );
      expect(
        heartRegions.firstWhere((r) => r.id == 'aorta').oxygenated,
        isTrue,
      );
    });
  });

  group('idealized valve pressure model', () {
    test('positive upstream gradient opens valve for forward flow', () {
      final model = ValvePressureModel(upstream: 90, downstream: 80);
      expect(model.gradient, 10);
      expect(model.isOpen, isTrue);
      expect(model.permitsForwardFlow, isTrue);
    });

    test('zero or reversed gradient closes valve', () {
      expect(ValvePressureModel(upstream: 80, downstream: 80).isOpen, isFalse);
      expect(ValvePressureModel(upstream: 70, downstream: 90).isOpen, isFalse);
    });

    test('validates finite nonnegative educational pressures', () {
      expect(ValvePressureModel.isValid(0, 20), isTrue);
      expect(ValvePressureModel.isValid(-1, 20), isFalse);
      expect(ValvePressureModel.isValid(double.infinity, 20), isFalse);
    });
  });

  group('deterministic circulation model', () {
    test('directed edges preserve the full normal postnatal route', () {
      expect(CirculationModel.nodeIds.first, 'body');
      expect(CirculationModel.nodeIds.last, 'aorta');
      expect(CirculationModel.edges.last, ('aorta', 'body'));
      expect(CirculationModel.nodeIds.length, 14);
      expect(CirculationModel.nextIndex(13), 0);
      expect(CirculationModel.previousIndex(0), 13);
    });

    test('oxygen convention transitions at lung exchange and body tissues', () {
      expect(
        CirculationModel.nodeAt(6).oxygenation,
        OxygenationState.oxygenPoor,
      );
      expect(
        CirculationModel.nodeAt(7).oxygenation,
        OxygenationState.oxygenRich,
      );
      expect(
        CirculationModel.nodeAt(13).oxygenation,
        OxygenationState.oxygenRich,
      );
      expect(
        CirculationModel.nodeAt(0).oxygenation,
        OxygenationState.oxygenPoor,
      );
    });

    test(
      'ordering validator identifies first transition and missing nodes',
      () {
        expect(
          CirculationModel.firstIncorrectTransition(CirculationModel.nodeIds),
          isNull,
        );
        expect(
          CirculationModel.firstIncorrectTransition(['body', 'right_atrium']),
          contains('venae_cavae'),
        );
        expect(
          CirculationModel.firstIncorrectTransition(['body']),
          contains('venae_cavae'),
        );
        expect(
          CirculationModel.firstIncorrectTransition([
            ...CirculationModel.nodeIds,
            'body',
          ]),
          contains('Unexpected extra step'),
        );
      },
    );
  });

  group('cardiac cycle model', () {
    test(
      'phase controller advances, reverses, and resets deterministically',
      () {
        final controller = CardiacCycleController();
        expect(controller.state.phase, CardiacPhase.ventricularFilling);
        expect(controller.next().phase, CardiacPhase.atrialSystole);
        expect(controller.previous().phase, CardiacPhase.ventricularFilling);
        expect(controller.reset().avOpen, isTrue);
        expect(cardiacCycle[2].avOpen, isFalse);
        expect(cardiacCycle[3].semiluarsOpen, isTrue);
      },
    );

    test('calculates SV, CO, EF and rejects invalid inputs', () {
      const normal = CardiacParameters(heartRate: 72, edv: 120, esv: 50);
      expect(normal.strokeVolume, 70);
      expect(normal.cardiacOutputLitersPerMinute, closeTo(5.04, .001));
      expect(normal.ejectionFractionPercent, closeTo(58.333, .01));
      expect(
        const CardiacParameters(heartRate: 0, edv: 120, esv: 50).isValid,
        isFalse,
      );
      expect(
        const CardiacParameters(heartRate: 70, edv: 0, esv: 0).isValid,
        isFalse,
      );
      expect(
        const CardiacParameters(
          heartRate: 70,
          edv: 100,
          esv: 101,
        ).cardiacOutputLitersPerMinute,
        isNull,
      );
      expect(
        const CardiacParameters(heartRate: 70, edv: 100, esv: -1).isValid,
        isFalse,
      );
    });
  });

  group('conduction model', () {
    test(
      'directed activation timing is ordered and controller is reversible',
      () {
        for (var i = 1; i < conductionEvents.length; i++) {
          expect(
            conductionEvents[i].timeMs,
            greaterThanOrEqualTo(conductionEvents[i - 1].timeMs),
          );
        }
        final controller = ConductionController();
        expect(controller.current.id, 'sa_node');
        expect(controller.next().id, 'atria');
        expect(controller.previous().id, 'sa_node');
        expect(controller.reset().timeMs, 0);
        expect(conductionEdges, contains(('sa_node', 'atria')));
        expect(conductionEdges, contains(('av_node', 'his')));
        expect(
          schematicEcg.map((point) => point.$1),
          orderedEquals(schematicEcg.map((point) => point.$1).toList()..sort()),
        );
      },
    );
  });

  testWidgets('anatomy selection follows direct canvas taps', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: InteractiveHeartView())),
    );

    final canvas = find.byKey(const ValueKey('interactive-heart-canvas'));
    expect(canvas, findsOneWidget);
    final origin = tester.getTopLeft(canvas);
    final size = tester.getSize(canvas);
    // Tricuspid valve center in the normalized 1000 x 800 anatomy canvas.
    await tester.tapAt(origin + Offset(size.width * .44, size.height * .50625));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('heart-selection-tricuspid')),
      findsOneWidget,
    );
  });
}
