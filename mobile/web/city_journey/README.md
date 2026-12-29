# City journey (study-hours reward)

Static three.js page. Each catalogue item unlocks at a stated number of total study hours. Once unlocked it can be placed
freely, any number of times, in any open city. A new city opens every 40 hours and brings its own project
(four buildings, one every 10 hours) and two local items. These can be placed only in that city. The app owns the hours and the saved layouts.
Files: `index.html`, `journey.js`, `data.json`, `three.min.js` (r128, MIT). Serve over http(s). No CDN.

## URL
`index.html?hours=12&lang=ar`; `lang`: `ar` | `en`. Theme, hex without `#`:
`primary, onPrimary, background, surface, text, muted, border`.
`demo=1` adds a "+5 hours" button. Development only, never pass it from the app.

## Start-up
Wait for `journey.ready`, then send `state.set` with the hours and all saved layouts.

## Messages in (window.postMessage): `{target:"city-journey", type, payload}`
- `state.set {hours, prevHours?, city?, cities:{nablus:[{item,x,z,r}], ...}}` (replaces the state).
  `prevHours`: the total before the last session; the page shows a "new city" card when a city opened in between. Send it once.
- `snapshot.get {}`: asks for a picture of the current city, for the profile card
- `map.open {}` / `city.open {id}`

## Messages out: `{source:"city-journey", type, payload}` to `window.parent`, and as a JSON string to the WebView channel `JourneyBridge`
- `journey.ready {hours}`
- `layout.changed {city, items:[{item,x,z,r}]}`: the full layout of that city, sent 0.4 s after the last change
- `journey.snapshot {city, items, image}`: `image` is a 640x360 JPEG data URL, usually 40 to 90 KB. Raise any message size limit for it
- `project.completed {city}`: all four project buildings are placed
- `journey.error {reason}` (`webgl` | `data`)

## data.json
- `items`: id, names, category, optional `city` (local item), `hours` to unlock, footprint `w` x `d` in grid cells. `grid`: limits. `max_items_per_city`: 80.
- `x`,`z` are the lower corner of the footprint (integers); `r` is 0..3 quarter turns and odd values swap `w` and `d`.
- Items cannot overlap or leave the grid. Only `people` and `move` may stand on the road rows (`road_z`).
- Safe to change later: names, new items, new cities at the END of the list, lower unlock hours.
  Do not rename ids or raise hours once students have saved data.
- Project buildings need no code: `project: true` and `model {style, wall, roof, top}`. Styles: step, dome, twin, tall, barrel,
  plant, college. Tops: cross, heart, drop, pill, flask, leaf, book, cap, bone, eye, bear, gear, lungs, brain, dna.
- Any other item without a model function in `MK` (`journey.js`) is drawn as a plain grey box.

All models are generated in code. City positions and the map outline are simplified.
Tested in desktop Chrome at phone and desktop sizes. Not tested on a real phone or in a Flutter WebView.
