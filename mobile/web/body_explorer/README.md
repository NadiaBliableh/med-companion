# Body Explorer (version 2)

Full 3D body for the Learn section and the station. Static files, no CDN, no server code.

- `index.html`, `body-explorer.js`: the viewer (three.js bundled in)
- `body-index.json`: one record per structure: `id, name, side, sys, body (m|f), path, kind, color, c, r, d`
- `definitions.json`: short descriptions `[text, sourceUrl]`; `d` in the index points into it
- `topics.json`: the Organs and Topics tabs. **Edit this file to add a tab. No code change.**
- `cases.json`: the "inside the patient" views, one per `case_key`
- `models/*.glb`: one file per system; female files start with `f-`. Loaded only when shown.

## Add a topic
```json
{"id":"my-topic","kind":"topic","title":{"en":"...","ar":"..."},"body":"m",
 "show":["sys:heart","re:^aortic-arch$"],
 "steps":[[["left-ventricle"],"One short sentence.","#D2342E","left"]]}
```
`show`: `sys:<system>`, `re:<regex on id>`, `path:<group name>`. Optional: `not` (regex to leave out), `later`
(regex: hidden until its step), `context` (systems drawn as a ghost). A step is
`[ids, text, colour, view]`; view is `back`, `left`, `right` or absent. Female ids start with `f-`.

## URL parameters
`?lang=ar|en&body=m|f&systems=heart,skin&focus=<id>&isolate`, `?view=<topic id>&step=0`, `?case=<case_key>&step=0`
`?case=` hides the side panel. Open it only AFTER the student has submitted: it reveals the diagnosis.

`?mode=case` (added 2026-12-29): opens the viewer in the same case layout (no side panel) with nothing loaded,
and waits for a `case.load` message. Used by the station's "Inside the patient" panel: the case view is not in
this folder. It comes from the server per session, only after submission in practice mode
(`GET /osce/sessions/{id}/inside-patient`), and the station passes it in with `case.load`.
**The public `cases.json` stays empty** (`"cases": []`): a view in it would reveal the diagnosis to anyone.

## Theme (match the host app)
URL parameters or the message `theme.set`, hex without `#`: `primary, onPrimary, background, surface, text, muted, border, borderStrong`, and `radius` in px.
Example: `?lang=ar&primary=6750A4&background=FFFBFE&surface=FFFFFF&text=1D1B20&radius=16`

## Messages in (window.postMessage)
`{target:"body-explorer", type, payload}`: `structure.highlight {id}`, `structure.isolate {id}`,
`systems.show {ids}`, `view.open {id,step}`, `case.open {case_key,step}`, `body.set {body}`, `view.reset`

`structures.done {ids}` (added 2026-12-30): keeps those structures in colour and makes all others pale, for a lesson
that builds something up. `structures.only {ids}`: shows only those structures. Each returns to normal when sent
without `ids`. Answers: `structures.painted {count}` and `structures.shown {count}`. Unknown ids are ignored.

`lesson.stage {look, colors, show, frame, dir, fill, instant}` (added 2026-12-30): a lesson shows chosen parts
only, close up, with the look of the heart lesson page (`heart_explorer`). `look: "heart"` gives its background
(`#050608`), lights and glossy material. `colors` maps a structure id to `#rrggbb`. `show` lists the only
structures on show; `frame` lists the ones the camera fits in the pane (default: all of `show`). The frame is
centred in the pane and fitted to the real geometry; `fill` is the share of the pane it takes (default 0.84),
`dir` the viewing direction (default the front, slightly from one side), `instant: true` skips the camera move.
Inside a stage `view.reset` returns to the staged frame, and a tap that just misses a thin part takes the
nearest part within 12 px. Sent without `look` and `show` it switches the stage off and the default view returns.
Answer: `lesson.staged {on, shown}`. Without this message nothing changes: the default view was compared before
and after, pixel for pixel. Used by the lesson "Follow the air" (same Z-Anatomy respiratory model, no new file).

`case.load {case, step?}` (added 2026-12-29): shows a case view passed in the message itself. `case` is one
view object with the same fields as an entry of `cases.json` (`title`, `body`, `show`, `context`, `focus`,
`steps`, `zone`, `marker`); it is ignored unless `case.steps` is an array. `step` is optional (default 0).
Send it after `viewer.ready`. Nothing is fetched and nothing is stored.

## Messages out
To `window.parent`, and to a WebView channel named `BodyBridge` (JSON string):
`{source:"body-explorer", type, payload}`: `viewer.ready`, `viewer.error`, `anatomy.selected`, `view.opened`

## How the models were made
Source FBX files: github.com/LluisV/Z-Anatomy (222 MB). In Blender: removed labels, arrows and
muscle-attachment patches, applied transforms, fixed mirrored normals, decimated each mesh
(quadric edge collapse, more detail kept for small and cardiac parts), split by system.
Then gltf-transform: quantisation + EXT_meshopt_compression. In the viewer each system is one
THREE.BatchedMesh, so a whole system is a single draw call. `source/` has the scripts.

## Known gaps in the source model
Male model (Z-Anatomy): no separate ileum, caecum or rectum.
Female model (Human Reference Atlas): no muscles, no skull, ribs, arms or feet, no stomach or oesophagus.
The two bodies are separate people and are never mixed. Colours are for teaching, not clinical.
Descriptions, topics and the patient view are drafts: not medically reviewed. Most descriptions are
the first sentences of Wikipedia articles (CC BY-SA), others were written for this project without a source.

## Licence and attribution (must stay visible in the app)
- Female body: Human Reference Atlas 3D Reference Objects, HuBMAP, from the Visible Human Project (NLM), CC BY 4.0.
- Descriptions: Wikipedia contributors, CC BY-SA, collected by Z-Anatomy.
- Z-Anatomy, CC BY-SA 4.0. BodyParts3D, The Database Center for Life Science, CC BY-SA 2.1 Japan.
- Included in Z-Anatomy: kidney by lissiecowley (CC BY-NC 4.0); inner ear, University of Dundee
  (CC BY-NC-SA 4.0); cranial nerves and foramina, University of Dundee CAHID (CC BY 4.0); Brainder and
  white matter, University of Washington.
- Changes: simplified, recoloured, split by system. These model files stay CC BY-SA 4.0 and
  non-commercial because of the parts above.
