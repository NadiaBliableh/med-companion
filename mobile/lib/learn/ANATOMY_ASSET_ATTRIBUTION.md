# Cardiovascular anatomy asset review

## Existing teammate implementation in this branch

- **Asset:** `mobile/web/heart_explorer/heart-natural.glb`, loaded by the adjacent bundled A-Frame/Three.js page.
- **Source and author:** Z-Anatomy, by Lluís Vinent Juanico, as credited in `heart-natural-separated.html`.
- **License:** CC BY-SA 4.0. The page provides the attribution, license link, and change note in its “About the colors & references” disclosure. The page says the original geometry is preserved and that colors, lighting, and interaction were changed. Preserve that credit when reusing the page/model; distribute any adapted model under the applicable ShareAlike terms.
- **Model inspection:** The GLB contains 36 mesh records, 79 nodes, and zero glTF animation clips. Meshes include independently named atria, ventricles, selected valve leaflets, aortic segments, pulmonary trunk, SVC, pulmonary veins, coronary vessels, and papillary muscles. The model does not contain a separately named IVC, an explicit interventricular septum, or separately named chamber-cavity surfaces. The valve leaflet groups are incomplete: the HTML itself notes that the mitral set is empty/inconsistently grouped in its valve scenario. The viewer should not be described as complete coverage of all requested structures.
- **Attribution file:** `mobile/assets/IMAGE_CREDITS.md` credits the separate CC BY-SA 4.0 SVG used by the Lesson 01 Visual Lab; it does not list the GLB. The GLB credit currently resides inside the HTML page, not in that Markdown file.
- **Runtime and controls:** Flutter Web embeds the local page in an `HtmlElementView` iframe. Android/non-Web builds retain a labeled 2D educational fallback and the same simulation controls; native 3D rendering is not claimed. Mesh selection uses a Three.js raycaster in the HTML. The GLB contains no authored animation; rendered blood particles are illustrative path markers, not validated fluid simulation.
- **Flutter bridge:** Lessons 02–05 now exchange version 1 JSON envelopes (`channel: med-companion-heart`) using `postMessage`. Flutter accepts messages only from the owned iframe and same origin, validates channel/version/payload, and removes its message subscription with the widget. The HTML checks the parent source and its own origin, validates command types and structure IDs, emits readiness/errors/selection events, and supports simulation updates, selection/highlighting, clear, focus/reset, labels, visibility, and opacity commands. See the implementation in `heart_explorer_view_web.dart` and the bridge listener in the HTML page.
- **Verified model map:** `anatomy/heart_structure_catalog.dart` maps simulation IDs to names found in the shipped GLB's glTF node table; `test/heart_structure_catalog_test.dart` checks those names against the actual binary. The embedded JavaScript keeps the corresponding aliases in `STRUCTURE_NODES`. The IVC, lung/body tissue, SA/AV nodes, His bundle, bundle branches, and Purkinje fibers are not GLB meshes; conduction structures and external circulation are presented only as schematic/educational overlays. The mitral leaflet representation is incomplete, and the model page's valve scenario documents segmentation limitations.

### Lesson 02–05 integration update

The lesson detail screen's 3D Lab now hosts its corresponding simulation beside the actual GLB viewer, replacing the prior “Open interactive lab” second route. Valve pressure values/states, circulation stage/path/playback, cardiac-cycle phase/parameters, and conduction/ECG phase are sent as simulation updates. Anatomical model selection returns to Flutter; mapped valve selections select the corresponding valve control, and mapped circulation structures select their corresponding pathway stage. Selecting model structures that are not represented as GLB nodes is intentionally not offered. The Flutter 3D viewer is prioritized on Web; native builds display the documented fallback and keep the simulations usable.

## Reuse assessment for Lessons 02–05

The teammate's page can be embedded in another Flutter Web screen, but today it cannot report selections to the simulation engine, receive live simulation phase/valve/conduction state, or render on Android. Integrating it as a live lab viewport would require a defined two-way JS bridge on Web, a supported Android renderer/bridge, and an agreed mapping between named GLB meshes and the existing anatomy IDs. Missing anatomy and incomplete valve leaflets must remain explicit limitations; those structures cannot be presented as selectable model meshes.

## Candidate reviewed, not integrated

- **Asset:** `heart.glb` from the OrganUI `heart-3d` project (the project's readme describes a 2.5 MB bundled GLB).
- **Original data source and attribution:** BodyParts3D, © The Database Center for Life Science (DBCLS), Japan. The official BodyParts3D archive currently specifies Creative Commons Attribution 4.0 International (CC BY 4.0) and requests the attribution above.
- **Candidate derivative:** The OrganUI project says the model is a curated subset of BodyParts3D 4.0. Its published preparation notes describe selecting and grouping source meshes, transforming coordinates, recomputing normals, and applying colors. OrganUI's model license page identifies its heart model as CC BY 4.0. No asset bytes were copied into this repository, so there are no local modifications.
- **Source references:**
  - https://github.com/organui/heart-3d
  - https://dbarchive.biosciencedbc.jp/data/bodyparts3d/LATEST/README_e.html
  - https://organui.com/docs/licences
- **Inspection status:** Repository documentation and published model metadata were inspected. The binary itself was not downloaded or independently inspected in this environment.
- **Suitability:** Not adequate for the requested lab. The project documents two atrial walls, one combined ventricular wall, two ventricular cavity surfaces, four major vessel segments, and two coronary artery trees. It states that valves, atrial cavities, most veins, and surrounding organs are omitted; the ventricular wall is not separately selectable by side. It therefore cannot supply the requested four valves, chamber cavities, full great vessels, and independent structure selection.
- **Clinical review:** The source project states expert anatomical review is pending and documents simplifications. No medical validation is claimed here.
- **Decision:** Not integrated. A visually attractive but incomplete model would falsely imply that the requested anatomy and mesh interactions were implemented.

## Rendering capability review

- The `interactive_3d` Flutter package documents named-part selection and camera controls with Android Filament and iOS SceneKit, but its published platform support omits Web.
- `flutter_3d_controller` documents Android and Web model viewing, but wraps `<model-viewer>` and does not document per-mesh raycasting or mesh selection.
- The reviewed OrganUI Three.js explorer documents web mesh selection but is a standalone React web app, not a Flutter Android renderer.

No renderer was added because the reviewed options do not provide the required mesh-picking behavior on both current Flutter targets. No asset license is asserted for files in this repository.
