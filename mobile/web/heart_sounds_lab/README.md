# Heart sounds lab (two interactive lessons and an ear-training mode)

`heart-sounds.json` (Year 2: S1, S2, split, S3, S4, listening places) and `broken-valve.json` (Year 3: four murmurs and
one rule). `ear-training.json` is the practice mode "Train your ear". Static files, no CDN, **no recorded sounds**.
Content is English; only the buttons and labels follow `lang`. Not medically reviewed: every file has `needs_review: true`.

## Files
- `heart-model.js`: the left heart as equations. Ventricle and atrium are time-varying elastances, the aorta a
  two-element Windkessel, valves an orifice equation with inertia, dP = (Q / 44.3 A)^2. Solved every 0.5 ms for 14 beats,
  the last beat is used. Narrow = smaller area; leak = an area that never closes. **Do not change its numbers.**
- `heart-audio.js`: S1 and S2 start when the solved valves close; S3 at early filling, S4 at the atrial kick; a murmur is
  band-passed noise whose loudness follows the jet speed v = sqrt(dP/4). `render(sim, {real:true})` gives the tuning that
  was fitted to patient recordings; without it the clearer teaching tuning. **Do not change its sound values.**
- `lab.js`: the page, the steps and the ear training.
- `scene.js`: the 3D stage, bundled with three.js (MIT). Source and rebuild recipe: `tools/heart_sounds_lab/`.
- `index.html`: layout and style, copied from the app's lesson screens (step bar, cards, black 3D stage, wide buttons).

## Pictures
- **3D heart**: `heart-natural.glb`, the model of the heart lessons, with the same background, lights and materials.
  The walls are see-through so the valves show. The leaflets of that model are hinged and open and close with the solved
  flow; blood drops follow the flow. The right-side valves move too, dimmed.
- **Cut-away of the left side**: the model has a single mitral leaflet with its cords in one mesh, and a narrow or leaking
  valve cannot be read from it. So a small section drawing in the same colours sits beside the 3D heart: both valves,
  a narrow opening, a leak (yellow drops going back) and the thick wall of aortic stenosis are shown there.
- **Chest**: ribs, cartilages, breastbone, collar bones and skin from the body viewer (`skeleton.glb`, `skin.glb`).
  The five listening places are measured on the rib cage itself (second right space, second, third and fourth left
  spaces at the sternal edge, fifth left space towards the mid-clavicular line), then pushed out to the skin.
- The models are not copied here. The page reads them from `../heart/` and `../body/models/` (the API server), or from
  `../heart_explorer/` and `../body_explorer/models/` when it is opened from the repo's `web` folder (Flutter web).
  Without WebGL or without the models the lesson still works: cut-away, chest places at fixed positions, sound, graph.
- Under 560 px one picture shows at a time (tabs Heart / Chest), so the listening places stay easy to tap.

## Sound
- Starts only after a tap. Stops when the page is hidden (`visibilitychange`), left (`pagehide`), frozen (`freeze`),
  when Finish is pressed, and when the app sends `sound.stop`.
- **Clear / Realistic**: every page load starts on Clear. Realistic calls `render(..., {real:true})` and shows
  "Use earphones. Real heart sounds are low and quiet." The line "Simulated sound for learning" is always shown.
- **Volume**: 70 = as rendered, 100 = twice the amplitude, 0 = silent. A limiter after it prevents clipping.
- **Diaphragm / Bell** are filters in `lab.js` (`HEAD`), chosen by hand, not fitted. Clear: as in the first version of
  the lab. Realistic: the diaphragm plays the fitted sound unchanged; the bell cuts above 180 Hz and is 8 dB louder.

## Train your ear
Opens from the chip in the page header and from the last step of both lessons. One random sound, no picture, no name;
five choices: normal, aortic stenosis, mitral regurgitation, aortic regurgitation, mitral stenosis. Each is heard where
the lesson teaches it (`set` in `ear-training.json`). The heart rate is 62 to 80 a minute, never the same sound twice in
a row, no time limit. Feedback at once; after a miss the right sound and the chosen one are played in turn with one line
from `differences` (key: the two ids, sorted, joined by `|`). Every line repeats facts of the two lessons.
The count "Right answers: x of y" is for the round only: nothing is sent to the app and nothing is stored.

## URL
`index.html?lesson=heart-sounds&lang=ar&step=0`, same parameters as the break-it lab.
Theme, hex without `#`: `primary, onPrimary, background, surface, text, muted, border`.
`station=1`: the app can open the station library, so a lesson with `"station_link": true` shows
"Practise listening in the station" on its last step. The link names no disease and no case.

## In the app
Served at `/lab-sounds/` (`LAB_SOUNDS_DIR` in Docker). A lesson with `"engine": "heart_sounds"` opens this page
(`mobile/lib/lab/`, `LabEngine`); everything else is shared with the break-it lab: screen, progress, cards after Finish,
`mobile/assets/labs/catalog.json`, `pubspec.yaml`, an `interactive_lab` link in `spiral.json`.
Tests: `flutter test --no-pub test/lab`, `node --test test/lab/lab_sounds_page_test.mjs` (this page in headless Chrome),
`backend/tests/test_lab_sounds_static.py`.

## Messages out: `{source:"break-it-lab", type, payload}` to `window.parent`, and as a JSON string to the channel `LabBridge`
- `lab.ready {id, version}`, `lab.step {id,index,total}`, `lab.error {reason}`
- `lab.completed {id, predictions:{stepId:bool}, challenge:[bool]}` when Finish is pressed. Ungraded.
- `lab.open {target:"station"}` when the station link is pressed.
## Messages in: `{target:"break-it-lab", type, payload}`
- `step.open {index}`
- `sound.stop`: the app sends it on screen lock, on leaving the app and when another screen opens above the lesson.

## Lesson JSON
`id, engine, year, system, version, title, steps[], cards[], sources[], needs_review, scope_note, station_link?`. Step types:
- `watch {do, beats, wait, why}`: listen for some beats
- `find {do, target, hint, why}`; targets: `mitral, aortic, la, lv, ao` (tap the 3D heart or the cut-away)
- `site {do, target:[places], hint, why}`: move the stethoscope to one of the right places
- `compare {do, try:["head" | "site:<place>"], why}`: the reason appears after each thing was tried
- `predict {q, options, answer, action, set, beats, wait, why}`
- `challenge {do, options, rounds:[{set, where?, answer, why}]}`: by ear, the pictures are hidden
- `free {do, valves?}`; `valves:true` gives the valve sliders, otherwise breathing and extra sounds
- `summary {points}`
Any step may have `start` (state before the step), `slow`, and `lock` (the stethoscope cannot be moved).
`set` and `start`: `case` (`normal, as, mr, ar, ms`), `site` (`aortic, pulmonary, erb, tricuspid, mitral`),
`head` (`dia, bell`), `split` (`none, breath, in`), `s3`, `s4`.
The validator is `mobile/lib/lab/lab_validator.dart`. `cards` are for the spaced-repetition deck (front/back).

## Model output
Normal 110/77 mmHg, EF about 59%, narrow aortic valve 0.75 cm2 with a mean gradient of 65 mmHg, leaking aortic valve
with a wide pulse pressure, narrow mitral valve 1.0 cm2 with a gradient of about 14 mmHg. The right heart is not solved:
the pulmonary part of S2 is placed 12 ms after the aortic part, 55 ms when breathing in.

## Licence and attribution
- Chest: Z-Anatomy, CC BY-SA 4.0; BodyParts3D, The Database Center for Life Science, CC BY-SA 2.1 Japan (see
  `../body_explorer/README.md`). The credit line is on the last step of each lesson.
- Heart: the GLB of the heart lessons; its licence is unconfirmed (see `../heart_explorer/README.md`).
- three.js, MIT (notice at the end of `scene.js`).

## Not verified
A doctor must listen to every sound and read every line. Checked in headless desktop Chrome (360x640, 768x1024,
1133x744, 1366x1024) and in the Flutter web build; not on a real phone, a real iPad or inside the Android / iOS WebView.
Nobody has listened to Realistic or to the bell filter with earphones.
