# Break-it lab (interactive lesson type)

Predict, Observe, Explain: the student predicts, breaks one part of the heart's electrical system, waits and watches the
heart and a live ECG, then reads why. Static files, no library, no CDN: `index.html`, `lab.js`, one JSON per lesson.
Serve over http(s). Content is English; only the buttons follow `lang`.

## URL
`index.html?lesson=conduction&lang=ar&step=0`
Theme, hex without `#`: `primary, onPrimary, background, surface, text, muted, border`.
`motion=reduce` turns movement down, like the `prefers-reduced-motion` setting of the device: the trace is written in
place instead of sliding, and nothing pulses or flickers.

## In the app
Served at `/lab/` (`LAB_DIR` in Docker). `mobile/lib/lab/` opens it; `mobile/assets/labs/catalog.json` lists the lessons.
The same JSON files are app assets, so the study plan can read `cards` (they appear only after Finish).
A new lesson: a JSON here, a line in the catalog and in `pubspec.yaml`, and an `interactive_lab` link in `spiral.json`.
Tests: `flutter test --no-pub test/lab` (validator, screen, cards) and `node --test test/lab/lab_page_test.mjs` (this page).

## Messages out: `{source:"break-it-lab", type, payload}` to `window.parent`, and as a JSON string to the WebView channel `LabBridge`
- `lab.ready {id, version}`, `lab.step {id,index,total}`, `lab.error {reason}`
- `lab.completed {id, predictions:{stepId:bool}, challenge:[bool]}` when Finish is pressed. Ungraded.
## Message in: `{target:"break-it-lab", type:"step.open", payload:{index}}`

## Lesson JSON
`id, year, system, title, steps[], cards[], sources[], needs_review, scope_note`. Step types:
- `watch {do, beats, wait, why, slow?, mark?}`
- `find {do, target, hint, why, mark?}`; targets: `sa, av, bundle, atria, ventricles`
- `predict {q, options, answer, action, set?, beats, wait, why, timer?, slow?, mark?}`; without `set` nothing is broken, the student only watches
- `challenge {do, options, rounds:[{set, skip, answer, why}]}`
- `free {do, tools?, mark?}`; `tools: [{label, set}]` replaces the four default buttons (Repair is always added)
- `summary {points}`
`set` is what is broken: `sa` (rate per minute, 0 = silent), `link:false` (AV bundle cut), `atria:"af"`,
`pr` (delay from atria to ventricles in seconds, default 0.16).
`mark` highlights and names one part of the trace: `p, pr, qrs, st, t`, or `rr` (the large boxes between two QRS peaks).
The validator is `mobile/lib/lab/lab_validator.dart`.
`cards` are for the spaced-repetition deck (front/back).

## Simulation (lab.js)
Events, not a recorded trace: SA node timer, 0.16 s PR delay (or `pr`), junctional escape after 3 s at 50/min (narrow QRS),
ventricular escape after 6.5 s at 32/min (wide QRS), irregular conduction in atrial fibrillation (mean about 115/min).
The ECG is drawn from those events as a sum of Gaussians at 25 mm/s. It is a teaching simplification, not a clinical model.
Not medically reviewed. Tested in desktop Chrome at 1180x820 and 390x800; not on a real iPad, phone or Flutter WebView.
