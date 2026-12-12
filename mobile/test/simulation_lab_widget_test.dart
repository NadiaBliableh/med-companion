import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/simulations/simulation_lab_view.dart';
import 'package:mobile/l10n/app_language.dart';

void main() {
  testWidgets(
    'valve lab pressure state and direct anatomical challenge respond',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => changeAppLanguage('en'));
      changeAppLanguage('en');
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: SimulationLabView(lessonId: 2)),
          ),
        ),
      );
      final upstream = find.byKey(const ValueKey('valve-upstream-slider'));
      await tester.ensureVisible(upstream);
      await tester.tap(upstream);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('valve-pressure-result')))
            .data,
        contains('Valve closed'),
      );

      final challengeCanvas = find.byKey(
        const ValueKey('interactive-heart-canvas-valve-challenge'),
      );
      expect(challengeCanvas, findsOneWidget);
      expect(
        find.byKey(const ValueKey('interactive-heart-canvas-valve-explorer')),
        findsNothing,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('valve-view-mode')));
      await tester.tap(find.text('Explore'));
      await tester.pumpAndSettle();
      expect(challengeCanvas, findsNothing);
      expect(
        find.byKey(const ValueKey('interactive-heart-canvas-valve-explorer')),
        findsOneWidget,
      );
      await tester.tap(find.text('Identify'));
      await tester.pumpAndSettle();
      expect(challengeCanvas, findsOneWidget);
      await tester.ensureVisible(challengeCanvas);
      final origin = tester.getTopLeft(challengeCanvas);
      final size = tester.getSize(challengeCanvas);
      await tester.tapAt(
        origin + Offset(size.width * .44, size.height * .50625),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('valve-challenge-feedback')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('blood flow controls play, pause, step, and restart', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => changeAppLanguage('en'));
    changeAppLanguage('en');
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: SimulationLabView(lessonId: 3)),
        ),
      ),
    );
    expect(find.textContaining('Body tissues'), findsOneWidget);

    final play = find.byKey(const ValueKey('simulation-play-3'));
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    final moved = tester
        .widget<Text>(find.byKey(const ValueKey('flow-current-structure')))
        .data;
    expect(moved, isNot(contains('Body tissues')));

    await tester.tap(find.byKey(const ValueKey('simulation-play-3')));
    await tester.pump();
    final paused = tester
        .widget<Text>(find.byKey(const ValueKey('flow-current-structure')))
        .data;
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('flow-current-structure')))
          .data,
      paused,
    );

    await tester.tap(find.byTooltip('Restart'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Body tissues'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('simulation-next-3')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Venae cavae'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('simulation-previous-3')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Body tissues'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cardiac parameters and conduction waveform controls are exposed in Arabic',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => changeAppLanguage('en'));
      changeAppLanguage('ar');
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SimulationLabView(key: ValueKey('lab-4'), lessonId: 4),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('cardiac-heart-rate')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cardiac-calculations')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cardiac-run-experiment')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SimulationLabView(key: ValueKey('lab-5'), lessonId: 5),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('conduction-rate')), findsOneWidget);
      expect(find.byKey(const ValueKey('conduction-delay')), findsOneWidget);
      expect(find.byKey(const ValueKey('ecg-waveform')), findsOneWidget);
      expect(tester.takeException(), isNull);
      changeAppLanguage('en');
    },
  );
}
