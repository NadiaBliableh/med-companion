# Advanced Cardiovascular Learning — Implementation Status

## December 3 continuation

- [x] Verified the shipped GLB contains 36 meshes, 36 materials, and zero native animations. Corrected the `Right atrium` node name in the Dart catalog.
- [x] Restricted iframe commands to the current frame, origin, and load attempt. Lesson 03 sends the active adjacent segment and playback progress from Flutter. The viewer reuses its particle while the segment is active and clears it at unsupported external anatomy. Mesh-center interpolation is illustrative.
- [x] Added a scrubbable Lesson 03 stage timeline, moved playback controls above the schematic, and made the ordering exercise require an explicit choice. Added the sinoatrial node to the Lesson 04 glossary and stacked the experiment controls on narrow screens.
- [x] Separated physiological beat duration from Lesson 05 playback speed. The ECG cursor now follows illustrative phase boundaries derived from the model's AV delay and activation timestamps.
- [x] Flutter suite passed all 22 tests. Three backend CORS tests passed. Node parsed the viewer scripts and passed direct checks for origin, source, load attempt, and missing-anatomy flow cleanup.
- [x] Chrome rendered the login screen and the standalone Heart Explorer. A same-origin iframe smoke test accepted the current-attempt command, highlighted the right atrium, and rendered a bridge particle. The app runs with `--no-web-resources-cdn` because the external CanvasKit request failed. Cached dependency resolution succeeded without changing the staged lockfile.
- [x] Staged and unstaged `git diff --check` passed. Flutter analysis reported two pre-existing library-comment notices and an unused import in `main_backup.dart`.
- [ ] Continue the lesson audit with an approved test student and a separate `med_companion_test` database. The existing backend integration suite skipped because that database is absent. Verify authenticated lesson navigation, completion, refresh, and screenshots for Lessons 01–05.
- [ ] Complete Lesson 02 comparison scenarios and valve overlays. Add independently playable pulmonary and systemic routes and localized stage explanations to Lesson 03.
- [ ] Add synchronized illustrative pressure traces to Lesson 04 and conduction pathway overlays to Lesson 05. Verify accurate overlay registration and model controls in Chrome across viewport sizes.
- [ ] Verify Android fallback on a device, and obtain medical subject-matter review of the curriculum and educational models.

This work is limited to Lessons 02–05. Lesson 01 and curriculum/database data remain untouched. The repository already contains unrelated uncommitted application, backend, and generated-file changes; keep them intact.

## Implemented in this increment

- Replaced the Lesson 02 valve button grid with an original, simplified 2D cutaway. Chamber, valve, septum, and great-vessel regions have stable IDs and direct hit testing.
- Added tap selection, contextual English/Arabic descriptions, oxygenation convention, label and flow-cue toggles, pinch zoom/pan, zoom buttons, and reset. The view states its anterior orientation; anatomical right is viewer-left.
- Added a deterministic idealized one-way valve model: a positive upstream-minus-downstream pressure gradient opens the valve; zero or reversed gradient closes it. The UI labels this as a simplification.
- Reused the heart schematic on Lessons 03–05 and filtered glossary terms by lesson.
- Corrected the failing-test scrolling helper for the lazy `SliverChildListDelegate` used by `ListView(children: ...)`: it scrolls the single Scrollable under that lesson's ListView until the target is built, allows a larger traversal for wrapped Arabic content, and then checks that the target belongs to that scrollable and is hit-testable. The responsive loop also resets the app subtree per lesson/language/width.
- Added unit coverage for anatomical region resolution, oxygenation metadata, and the pressure model.

## Simulation labs added in the continuation

- **Lesson 02:** pressure controls use `ValvePressureModel`; its positive gradient opens the selected valve and a moving particle is drawn only for forward flow. The cutaway animates the valve leaflet state. The hidden-label challenge accepts selection by anatomy ID, counts actual responses, and highlights the correct structure after an incorrect selection.
- **Lesson 03:** `CirculationModel` defines the 14 ordered postnatal stages and directed edges, with pulmonary oxygenation change at the lungs and oxygen-poor return after systemic tissue exchange. Play/pause, restart, step, speed, current stage, oxygen convention, circuit highlighting, moving route particles, anatomical selection, and a sequence ordering check are present.
- **Lesson 04:** typed five-phase state machine with phase-relative timing, synchronized chamber scale, valve states/particles, volume trace and schematic ECG cursor. Heart rate changes beat timing. EDV/ESV/HR sliders compute SV, CO and EF; presets and a predict-then-run heart-rate experiment are included. Invalid inputs return no calculated result in the pure model; UI sliders constrain values and keep ESV ≤ EDV.
- **Lesson 05:** directed conduction events carry illustrative timing and ECG regions. The anatomy view places conduction structures; playback maps elapsed time and AV delay through the event path. The ECG painter draws labeled P/PR/QRS/ST/T regions with a moving cursor, and direct waveform taps are evaluated against the current challenge target. Rate/delay, step, speed, restart, and pause controls are included.
- Simulation clocks are lifecycle-aware, disposed with their widget, and stop when the app becomes inactive or the lesson subtree is removed. No attempt or progress data is persisted.

## Architecture

```mermaid
flowchart LR
  UI[Lesson 02–05 UI] --> Heart[InteractiveHeartView and CustomPainter]
  Heart --> Geometry[Stable normalized region geometry]
  Heart --> Hit[Inverse pan/zoom transform and region hit test]
  Hit --> Selection[Selected structure metadata]
  UI --> Valve[ValvePressureModel]
  UI --> Flow[CirculationModel directed pathway]
  UI --> Cycle[CardiacCycleController and CardiacParameters]
  UI --> Conduct[ConductionController and schematic ECG]
  Valve --> Painter[Leaflet state and particle]
  Flow --> Painter[Route particles and oxygen convention]
  Cycle --> Painter[Phase, volume, and ECG cursor]
  Conduct --> Painter[Activation and ECG cursor]
```

```mermaid
stateDiagram-v2
  [*] --> Filling
  Filling --> AtrialSystole
  AtrialSystole --> IsovolumetricContraction
  IsovolumetricContraction --> Ejection
  Ejection --> IsovolumetricRelaxation
  IsovolumetricRelaxation --> Filling
```

```mermaid
flowchart LR
  SA[SA node] --> A[Atrial activation] --> AV[AV delay] --> His[Bundle of His]
  His --> RB[Right bundle] --> P[Purkinje fibers]
  His --> LB[Left bundle] --> P
  P --> V[Ventricular activation]
```

The diagram uses a normalized 1000×800 anterior-view coordinate space. The painter scales that space to the available canvas and applies the current pan/zoom transform. Pointer positions are mapped through the inverse transform before region lookup, so selection remains aligned while zoomed or panned. It is an original educational schematic, not a clinical imaging model.

## Scientific references and model boundaries

- [NHLBI — How Blood Flows through the Heart](https://www.nhlbi.nih.gov/health/heart/blood-flow): valve locations, one-way flow, route, and oxygenation conventions.
- [NHLBI — What the Heart Looks Like](https://www.nhlbi.nih.gov/health/heart/anatomy): chambers, septum, and orientation context.
- [OpenStax A&P 2e §19.1 — Heart Anatomy](https://openstax.org/books/anatomy-and-physiology-2e/pages/19-1-heart-anatomy): anatomy and pulmonary/systemic route.
- [OpenStax A&P 2e §19.2 — Cardiac Muscle and Electrical Activity](https://openstax.org/books/anatomy-and-physiology-2e/pages/19-2-cardiac-muscle-and-electrical-activity): conduction structures and ECG relationship.
- [OpenStax A&P 2e §19.3 — Cardiac Cycle](https://openstax.org/books/anatomy-and-physiology-2e/pages/19-3-cardiac-cycle): phase, pressure/flow and valve-state relationships.

Phase fractions, conduction timestamps, static pressure sliders, volume trace, and ECG waveform are educational approximations, not a validated hemodynamic/electrophysiology model. The pressure-gradient rule is an ideal one-way valve simplification. The anatomy is schematic. Medical subject-matter review remains required before external educational use.

## Remaining work and limitations

- A professional desktop workspace frame is now present at wide widths, with a learning-objectives rail, simulation area, and live physiology monitor. Narrow layouts keep the existing vertically organized controls. The Lesson 02 explorer and identification challenge now switch within one viewport, so two identical heart illustrations are not shown together.
- Lessons 02–05 now host the existing Z-Anatomy GLB in their 3D Lab alongside the corresponding physiological simulation. The versioned, same-origin message bridge synchronizes the simulation state and returns supported model selections to Flutter. See [ANATOMY_ASSET_ATTRIBUTION.md](ANATOMY_ASSET_ATTRIBUTION.md) for the message schema and verified node mapping.
- The model has no GLB animation clips and omits or incompletely segments some anatomy. In particular, conduction tissue and external lung/body structures are schematic; the mitral representation is incomplete. The Web viewer supports mesh interaction. Native builds retain the interactive educational simulation and show a text fallback; native 3D rendering is not claimed.
- The Lesson 02–05 detail workspace now offers lesson-specific Visual Lab and Review panels, removes the second “Open interactive lab” route, and expands to 1440 px on desktop. The simulation retains its existing physiology charts, playback controls, and live monitor. The full curriculum has not received medical subject-matter review.

- Valve stenosis/regurgitation scenarios and branching clinical cases are not implemented.
- Flow ordering checks the entire ordered list and reports the first wrong/missing ID; there is not yet a structured remediation question bank.
- Cardiac pressures and electrical mechanics are not coupled in a validated physiological model. The ECG challenge is schematic and limited to waveform-region identification.
- Full branching clinical cases are not implemented.
- Attempt persistence, adaptive mastery, spaced review, and activity-backed analytics. Existing authenticated learning APIs do not provide those contracts in this increment; no scores or progress are fabricated.
- Contextual source-retrieval tutor. No existing RAG/LLM service was found in the inspected learning modules; provider and source retrieval work remain separate.
- Medical subject-matter review of educational models and cases.

No backend, database, authentication, student-profile, or Lesson 01 changes were made for this increment. The anatomical drawing is original vector code; no third-party image asset or license is used.

## Verification

The Dart formatter completed. Embedded JavaScript passes `node --check`, the GLB node map was inspected against the bundled binary, and `git diff --check` passes. In this implementation turn, Flutter analyze and the targeted Flutter test produced no output within 15 seconds and were stopped; they remain unverified. Run from `mobile` in Windows CMD:

```cmd
dart format lib/learn/anatomy/interactive_heart_view.dart lib/learn/simulations lib/learn/interactive_cardiovascular_lesson.dart test/widget_test.dart test/cardiovascular_model_test.dart test/simulation_lab_widget_test.dart
flutter analyze
flutter test
```

The focused node-map test is `flutter test test/heart_structure_catalog_test.dart`.
