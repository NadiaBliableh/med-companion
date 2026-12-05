# Heart Explorer (standalone demo)

A self-contained 3D viewer for the real heart model (`heart-natural.glb`),
built to demo in front of the project supervisor. It is **not** connected to
login or to the rest of the app, and needs no backend.

## Run

It must be served over HTTP (ES modules + GLB won't load from `file://`).
No Node needed — use Python's static server from this folder:

```
cd heart-explorer
python -m http.server 5500
```

Then open: **http://localhost:5500/**

- The 3D model is served locally from `public/models/heart-natural.glb`.
- `three.js` (r0.160.0) is loaded from a CDN, so the **first** load needs
  internet; it is then cached. (Can be vendored locally later for full
  offline use.)

Works on laptop and phone (same Wi‑Fi: open `http://<laptop-ip>:5500/`).

## What it does

- Loads and frames the heart; drag to rotate, scroll/pinch to zoom.
- Select a chamber from the list **or** by clicking it on the model.
- Selected chamber is highlighted in a clear blue (no wireframe); natural
  colours are restored on deselect.
- Info card per chamber: name, abbreviation, short explanation, receives /
  sends blood, key point, and openable source links.
- Hide selected · re-show hidden parts · Show all · Reset view.
- Focus on selected (smooth camera move; it does **not** cut away walls).
- Ask AI — Coming soon (disabled placeholder, no fake answers).
- Sources & Model Credits dialog.

## Chamber → model-part mapping

Verified by inspecting the GLB node/mesh names. Each chamber is the chamber
**wall** mesh; valves and papillary muscles are deliberately excluded.

| Chamber key      | Node name in GLB | Abbr |
|------------------|------------------|------|
| `right_atrium`   | `Right atrium`   | RA   |
| `right_ventricle`| `Right ventricle`| RV   |
| `left_atrium`    | `Left atrium`    | LA   |
| `left_ventricle` | `Left ventricle` | LV   |

The data layer supports **multiple** meshes per chamber (the `nodes` array in
`src/chambers.js`), even though each chamber here is a single mesh.

## Code structure

- `index.html` — markup + three.js import map.
- `styles.css` — responsive layout (info card moves below the model on mobile).
- `src/chambers.js` — **DATA ONLY**: chamber→node mapping, educational text,
  per-chamber sources, and model credits. Separated from the viewer on purpose.
- `src/main.js` — the viewer: load, controls, selection (click-vs-drag),
  highlight, hide/show/reset/focus, info card, sources dialog.

## How Nadia wires the backend later

`src/chambers.js` mirrors the Core Anatomy content from
`GET /learning/lessons/{id}` (chamber blocks + `terms` + `sources`). To make it
live, replace the hard-coded `chambers`/`modelCredits` with a fetch and map:

- each `content_type: "chamber"` block → `{ key: block.structure_key,
  name: block.title, abbr: block.abbreviation, description: block.text,
  keyPoint: block.key_point, nodes: [...] }`
- `sendsTo` / `receivesFrom` can come from the comparison table rows, and
  `sources` from the lesson's `sources`.

The **`structure_key`** values in the backend (`right_atrium`, …) already match
the chamber keys here, which is the intended 3D-linkage point. The `nodes`
(actual GLB part names) stay in the frontend — the backend does not store mesh
names.

## Notes / unverified

- Educational text is summarised in our own words (not copied) and is **not**
  medically reviewed — the UI never claims otherwise.
- Source verification: the NHLBI and SEER pages were fetched and confirm the
  core blood-flow facts. **StatPearls (NBK470256) was blocked by a bot
  check and could not be verified**; the coronary-sinus / venae-cavae naming
  and the "left ventricle wall is thickest" detail are standard anatomy but
  were not confirmed from a reachable page.
- Model attribution: the GLB has no embedded license/author metadata; naming
  matches Z-Anatomy (CC BY-SA 4.0, unconfirmed). Confirm before any public
  release — see the Sources & Model Credits dialog.
