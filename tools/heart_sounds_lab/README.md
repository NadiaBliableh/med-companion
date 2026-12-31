# Heart sounds lab: source of the 3D stage

`source/scene.js` is the 3D heart and chest of the heart sounds lab. It is bundled with three.js into
`mobile/web/heart_sounds_lab/scene.js`, which is the file the page loads. Edit the source, never the bundle.

## Rebuild
Needs Node, `three` 0.188 and `esbuild` (the same versions as the body viewer, `tools/body_explorer/source`).
In a folder that has both in `node_modules`:

    npx esbuild <repo>/tools/heart_sounds_lab/source/scene.js --bundle --minify --format=esm \
      --outfile=<repo>/mobile/web/heart_sounds_lab/scene.js

Then run `node --test test/lab/lab_sounds_page_test.mjs` from `mobile/`.

## What it does
- `createStage({heartCanvas, chestCanvas, heartUrl, bodyUrl})` returns `null` without WebGL.
- Heart: `heart-natural.glb` with the look of the heart lessons (`mobile/web/heart_explorer/heart-natural-separated.html`):
  background `#050608`, the same four lights, the same physical material and colours by part name, ACES tone mapping.
  Walls are made see-through; the leaflets are hinged at run time (same idea as `valve-leaflet-motion.js`, with the cord
  ends of the mitral and tricuspid leaflets kept in place); blood drops follow two paths through the left heart.
- Chest: ribs 1 to 10, costal cartilages, breastbone and collar bones from `skeleton.glb`, and the skin of the trunk
  from `skin.glb`, with the body viewer's light and colours. It is drawn once and copied to a 2D canvas.
- Listening places: found on the rib cage by ray casts from the front (the gaps between ribs 2/3, 3/4, 4/5, 5/6), then
  moved out to the skin. `site(id)` gives their position in the chest picture.
- `frame({mitral, aortic, mBad, aBad, mNarrow, aNarrow, squeeze, qm, qa, dt})` is called by the page for every frame
  with the valve openings and flows that `heart-model.js` solved.
