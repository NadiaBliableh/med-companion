// 3D picture of the heart sounds lab: the app's own models, nothing drawn by hand.
//  - Heart: mobile/web/heart_explorer/heart-natural.glb with the look of the heart lessons (heart-natural-separated.html):
//    black background, the same four lights, glossy tissue material, ACES tone mapping. The walls are see-through so
//    the valve leaflets inside can be watched; the leaflets swing on their own edge (same method as
//    heart_explorer/valve-leaflet-motion.js).
//  - Chest: skin and rib cage of the body viewer (mobile/web/body_explorer/models), same colours, lights and material.
//    It never moves, so it is rendered once into a 2D canvas and costs nothing per frame.
// Bundle (three.js included): see tools/heart_sounds_lab/README.md. Output: mobile/web/heart_sounds_lab/scene.js
import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { MeshoptDecoder } from 'three/addons/libs/meshopt_decoder.module.js';

const STAGE_BG = '#050608';
const LEAFLET = '#ded2ba', LEAFLET_BAD = '#ff9d5c';
// Parts the lessons ask about (step type "find") and the model nodes that draw them.
const PARTS = {
  la: ['left atrium'], lv: ['left ventricle'], ao: ['ascending aorta', 'aortic arch', 'thoracic aorta'],
  aortic: ['left coronary leaflet', 'right coronary leaflet', 'non-coronary leaflet'],
  mitral: ['posterior leaflet of left atrioventricular valve'],
};
// Right side: drawn and moved with the same beat, never asked about.
const TRICUSPID = ['inferior leaflet of right atrioventricular valve', 'septal leaflet of right atrioventricular valve'];
const PULMONARY = ['anterior semilunar leaflet of pulmonary valve', 'left semilunar leaflet of pulmonary valve', 'right semilunar leaflet of pulmonary valve'];
const lerp = (a, b, k) => a + (b - a) * k, clamp = v => Math.max(0, Math.min(1, v));

/** One valve: every leaflet bends about its attached edge. amount 0 = shut. */
class Leaflets {
  /** cords: the leaflet mesh carries its cords down to the papillary muscles; those ends must stay where they are. */
  constructor(meshes, upstream, downstream, center, cords = false) {
    const forward = downstream.clone().sub(upstream).normalize(), midpoint = upstream.clone().lerp(downstream, .5);
    this.amount = 0;
    this.parts = meshes.map(mesh => {
      mesh.updateWorldMatrix(true, false);
      const world = mesh.matrixWorld.clone(), inverse = world.clone().invert(), original = mesh.geometry, shape = original.clone();
      const positions = shape.attributes.position;
      const vertices = Array.from({ length: positions.count }, (_, i) => new THREE.Vector3().fromBufferAttribute(positions, i).applyMatrix4(world));
      const average = vertices.reduce((sum, p) => sum.add(p), new THREE.Vector3()).multiplyScalar(1 / vertices.length);
      // One leaflet alone cannot give the centre of its ring: use the line from the chamber before to the chamber after.
      const radial = average.clone().sub(meshes.length > 1 ? center : midpoint);
      radial.addScaledVector(forward, -radial.dot(forward));
      if (radial.lengthSq() < 1e-8) radial.crossVectors(forward, Math.abs(forward.y) < .9 ? new THREE.Vector3(0, 1, 0) : new THREE.Vector3(1, 0, 0));
      radial.normalize();
      const tangential = new THREE.Vector3().crossVectors(forward, radial).normalize();
      const along = vertices.map(p => p.clone().sub(average).dot(radial));
      const min = Math.min(...along), max = Math.max(...along), width = Math.max(.0001, max - min);
      const hinge = new THREE.Vector3(); let count = 0;
      vertices.forEach((p, i) => { if (along[i] >= max - width * .18) { hinge.add(p); count++; } });
      hinge.multiplyScalar(1 / count);
      const weights = along.map(r => { const t = clamp((max - width * .18 - r) / (width * .72)); return t * t * (3 - 2 * t); });
      if (cords) { const down = vertices.map(p => p.clone().sub(hinge).dot(forward)), far = Math.max(...down, .0001); down.forEach((d, i) => { const t = clamp((d / far - .3) / .6); weights[i] *= 1 - t * t * (3 - 2 * t); }); }
      mesh.geometry = shape;
      return { original, shape, positions, vertices, inverse, hinge, tangential, weights, scratch: new THREE.Vector3() };
    });
  }
  set(amount) {
    if (Math.abs(amount - this.amount) < .004) return;
    this.amount = amount;
    for (const { vertices, hinge, tangential, weights, inverse, positions, scratch, shape, original } of this.parts) {
      if (amount === 0) positions.copyArray(original.attributes.position.array);
      else vertices.forEach((p, i) => { scratch.copy(p).sub(hinge).applyAxisAngle(tangential, amount * weights[i] * 1.9).add(hinge).applyMatrix4(inverse); positions.setXYZ(i, scratch.x, scratch.y, scratch.z); });
      positions.needsUpdate = true; shape.computeVertexNormals();
    }
  }
}

/**
 * @param heartCanvas  WebGL canvas of the heart pane
 * @param chestCanvas  2D canvas of the chest pane
 * @returns null when WebGL is not available. Otherwise the stage; `heart` and `chest` resolve when each model is in.
 */
export function createStage({ heartCanvas, chestCanvas, heartUrl, bodyUrl }) {
  let R;
  try { R = new THREE.WebGLRenderer({ canvas: heartCanvas, antialias: true, alpha: true, powerPreference: 'low-power' }); } catch (e) { return null; }
  R.setPixelRatio(Math.min(devicePixelRatio || 1, 2));
  const loader = new GLTFLoader(); loader.setMeshoptDecoder(MeshoptDecoder);
  const v3 = (x, y, z) => new THREE.Vector3(x, y, z), box = new THREE.Box3();
  const cfg = { view: null, fill: 1.05, skin: .5 }; // tuned by eye, see README
  const centerOf = meshes => { box.makeEmpty(); for (const m of meshes) box.expandByObject(m); return box.getCenter(v3()); };

  // ───────────────────────── heart ─────────────────────────
  const H = { scene: new THREE.Scene(), cam: new THREE.PerspectiveCamera(30, 1, .05, 30), ready: false, parts: {}, valves: {}, w: 0, h: 0 };
  H.scene.background = new THREE.Color(STAGE_BG);
  { const add = (l, x, y, z) => { if (x != null) l.position.set(x, y, z); H.scene.add(l); };
    add(new THREE.AmbientLight('#ffffff', 1.15)); add(new THREE.DirectionalLight('#ffffff', 3.0), 1, 2, 2);
    add(new THREE.DirectionalLight('#ffffff', 1.3), -2, 1, -1); add(new THREE.DirectionalLight('#ffffff', .5), 0, -1, 1); }
  const nameOf = o => { while (o) { if (o.name && !/^(Scene|RootNode|mesh|Object_?\d*)$/i.test(o.name)) return o.name.replace(/_/g, ' ').toLowerCase(); o = o.parent; } return ''; };
  cfg.view = v3(1, .1, .2).normalize(); // from the patient's left: left ventricle in front, both left valves apart // from the front and the patient's left... see README: chosen so both left valves show
  const dots = [], dotGroup = new THREE.Group();

  const heart = loader.loadAsync(heartUrl).then(g => {
    const root = g.scene; box.setFromObject(root); const size = box.getSize(v3()), c = box.getCenter(v3()), s = 1.6 / (Math.max(size.x, size.y, size.z) || 1);
    root.scale.setScalar(s); root.position.set(-c.x * s, -c.y * s, -c.z * s); H.scene.add(root); root.updateMatrixWorld(true);
    const all = []; root.traverse(o => { if (o.isMesh) all.push(o); });
    const named = list => all.filter(o => list.includes(nameOf(o)));
    const left = new Set([...PARTS.la, ...PARTS.lv, ...PARTS.ao]);
    for (const o of all) {
      const n = nameOf(o); let color = '#990f1a', roughness = .39; const leaflet = /leaflet|valve|cusp/.test(n);
      if (leaflet) { color = LEAFLET; roughness = .38; }
      else if (/papillary/.test(n)) { color = '#ad3441'; roughness = .48; }
      else if (/^(left|right) atrium$/.test(n)) color = '#c5484d';
      else if (/aorta|aortic arch/.test(n)) { color = '#ac1020'; roughness = .34; }
      else if (/pulmonary trunk|bifurcation/.test(n)) { color = '#1266a4'; roughness = .34; }
      else if (/pulmonary vein/.test(n)) { color = '#b61d2d'; roughness = .34; }
      else if (/vena cava|coronary sinus|vein of/.test(n)) { color = '#19568c'; roughness = .34; }
      else if (/artery|arteries|circumflex/.test(n)) { color = '#b51e2d'; roughness = .34; }
      const m = new THREE.MeshPhysicalMaterial({ color, roughness, metalness: 0, clearcoat: .16, clearcoatRoughness: .4, side: THREE.DoubleSide });
      if (!leaflet) { m.transparent = true; m.depthWrite = false; m.opacity = left.has(n) ? .3 : /papillary/.test(n) ? .2 : .1; o.renderOrder = left.has(n) ? 2 : 1; }
      else { o.renderOrder = 3; if (/right atrioventricular|pulmonary/.test(n)) { m.transparent = true; m.opacity = .38; } } // the right side is drawn, the lesson is about the left
      o.material = m; o.userData.n = n;
    }
    for (const id in PARTS) H.parts[id] = named(PARTS[id]);
    const C = id => centerOf(H.parts[id]), rv = centerOf(named(['right ventricle'])), ra = centerOf(named(['right atrium'])), pt = centerOf(named(['pulmonary trunk']));
    const asc = centerOf(named(['ascending aorta'])), arch = centerOf(named(['aortic arch']));
    H.at = { la: C('la'), lv: C('lv'), ao: arch.clone().lerp(asc, .35), aortic: C('aortic'), mitral: C('mitral') };
    H.valves = {
      mitral: new Leaflets(H.parts.mitral, H.at.la, H.at.lv, H.at.mitral, true),
      aortic: new Leaflets(H.parts.aortic, H.at.lv, asc, H.at.aortic),
      tricuspid: new Leaflets(named(TRICUSPID), ra, rv, centerOf(named(TRICUSPID)), true),
      pulmonary: new Leaflets(named(PULMONARY), rv, pt, centerOf(named(PULMONARY))),
    };
    H.leafMat = { mitral: H.parts.mitral.map(o => o.material), aortic: H.parts.aortic.map(o => o.material) };
    H.wall = { lv: H.parts.lv[0].material, la: H.parts.la[0].material };
    // Blood: drops that follow the solved flow through each left valve.
    H.path = { m: new THREE.CatmullRomCurve3([H.at.la, H.at.mitral, H.at.lv.clone().lerp(H.at.mitral, .15), H.at.lv], false, 'catmullrom', .3),
      a: new THREE.CatmullRomCurve3([H.at.lv, H.at.lv.clone().lerp(H.at.aortic, .6), H.at.aortic, asc, arch], false, 'catmullrom', .3) };
    const geo = new THREE.SphereGeometry(.02, 10, 8);
    for (let i = 0; i < 28; i++) { const mesh = new THREE.Mesh(geo, new THREE.MeshBasicMaterial({ color: '#ff5a5a', transparent: true, depthTest: false, depthWrite: false, toneMapped: false })); mesh.renderOrder = 10; dotGroup.add(mesh);
      dots.push({ m: i < 14, u: (i % 14) / 14, mesh, o: ((i * 37) % 14) / 14 - .5, p: ((i * 53) % 14) / 14 - .5 }); }
    H.scene.add(dotGroup); H.pick = [...H.parts.la, ...H.parts.lv, ...H.parts.ao]; H.frameBox = new THREE.Box3(); for (const o of all.filter(o => /^(left|right) (ventricle|atrium)$|^ascending aorta$|^aortic arch$|^pulmonary trunk$/.test(o.userData.n))) H.frameBox.expandByObject(o);
    H.ready = true; frameHeart(); return true;
  });

  function frameHeart() {
    if (!H.ready || !H.w) return; const dir = cfg.view, rt = v3().crossVectors(v3(0, 1, 0), dir).normalize(), up = v3().crossVectors(dir, rt), b = H.frameBox, p = v3();
    let x0 = 9, x1 = -9, y0 = 9, y1 = -9, z1 = -9;
    for (let i = 0; i < 8; i++) { p.set(i & 1 ? b.max.x : b.min.x, i & 2 ? b.max.y : b.min.y, i & 4 ? b.max.z : b.min.z); const x = p.dot(rt), y = p.dot(up), z = p.dot(dir); x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y); z1 = Math.max(z1, z); }
    const c = rt.clone().multiplyScalar((x0 + x1) / 2).addScaledVector(up, (y0 + y1) / 2), t = Math.tan(H.cam.fov * Math.PI / 360);
    const d = Math.max((y1 - y0) / 2 / t, (x1 - x0) / 2 / (t * H.cam.aspect)) / cfg.fill + z1;
    H.cam.position.copy(c).addScaledVector(dir, d); H.cam.up.set(0, 1, 0); H.cam.lookAt(c); H.cam.updateMatrixWorld(true);
  }

  // ───────────────────────── chest ─────────────────────────
  const C = { scene: new THREE.Scene(), cam: new THREE.PerspectiveCamera(32, 1, .01, 20), ready: false, sites: {}, w: 0, h: 0 };
  { C.scene.add(new THREE.HemisphereLight('#ffffff', '#b8a99a', 1.7)); const key = new THREE.DirectionalLight('#fff6ea', 2.0); key.position.set(-.8, 1, 1.2); C.cam.add(key); C.scene.add(C.cam); }
  const BONE = /^(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth)-rib-[lr]$|^costal-cartilage-of-|^(body-of-sternum|manubrium-of-sternum|xiphoid-process)$|^clavicle-[lr]$/;
  const TINT = n => /cartilage/.test(n) ? '#BFD8DC' : /sternum|xiphoid/.test(n) ? '#DFD0AE' : '#EADFC4';
  const ORD = ['first', 'second', 'third', 'fourth', 'fifth', 'sixth', 'seventh'];
  // The body models are quantised: positions are read out as real numbers in world space (as the body viewer does).
  const part = async (file, keep, make) => { const g = await loader.loadAsync(bodyUrl + file); g.scene.updateMatrixWorld(true); const out = [], p = v3();
    g.scene.traverse(o => { if (!o.isMesh) return; const P = o.geometry.attributes.position, a = new Float32Array(P.count * 3); let lo = 9, hi = -9;
      for (let i = 0; i < P.count; i++) { p.fromBufferAttribute(P, i).applyMatrix4(o.matrixWorld).toArray(a, i * 3); if (p.y < lo) lo = p.y; if (p.y > hi) hi = p.y; }
      if (keep(o.name, lo, hi)) { const ge = new THREE.BufferGeometry(); ge.setAttribute('position', new THREE.BufferAttribute(a, 3)); ge.setIndex(new THREE.BufferAttribute(new Uint32Array(o.geometry.index.array), 1)); ge.computeVertexNormals();
        const m = new THREE.Mesh(ge, make(o.name)); m.name = o.name; out.push(m); C.scene.add(m); }
      o.geometry.dispose(); }); return out; };
  const chest = (async () => {
    const boneMat = {}, bm = n => boneMat[TINT(n)] || (boneMat[TINT(n)] = new THREE.MeshStandardMaterial({ color: TINT(n), roughness: .6, metalness: 0, side: THREE.DoubleSide }));
    const skinMat = new THREE.MeshStandardMaterial({ color: '#E7B798', roughness: .6, metalness: 0, transparent: true, depthWrite: false, opacity: cfg.skin, side: THREE.FrontSide });
    const [bones, skin] = await Promise.all([part('skeleton.glb', n => BONE.test(n), bm),
      part('skin.glb', (n, lo, hi) => hi > .98 && lo < 1.62, () => skinMat)]);
    for (const m of skin) m.renderOrder = 5; C.skin = skin; C.skinMat = skinMat; C.bones = bones;
    // Listening places, measured on this rib cage: the gap between two costal cartilages at a given distance from the
    // midline, then pushed out to the skin. +x is the patient's left.
    const ray = new THREE.Raycaster(), front = v3(0, 0, -1);
    const hitY = (list, x, y) => { ray.set(v3(x, y, 1), front); const h = ray.intersectObjects(list, false)[0]; return h && h.point.z > .03 ? h : null; }; // the front of the chest only
    const cart = (n, s) => bones.filter(m => new RegExp('^(costal-cartilage-of-' + ORD[n - 1] + '-rib|' + ORD[n - 1] + '-rib)-' + s + '$').test(m.name));
    const edge = (n, s, x, lower) => { let y = null; for (let k = 1.48; k > 1.12; k -= .001) { if (hitY(cart(n, s), x, k)) { y = k; if (!lower) break; } else if (lower && y !== null) break; } return y; };
    const space = (n, s, x) => { const a = edge(n, s, x, true), b = edge(n + 1, s, x, false); return a !== null && b !== null && a > b ? (a + b) / 2 : null; };
    const skinAt = (x, y) => { const h = hitY(skin, x, y) || hitY(bones, x, y); return v3(x, y, h ? h.point.z + .002 : .11); };
    const place = (n, s, x, fy) => { const sx = s === 'l' ? x : -x, y = space(n, s, sx); C.measured = C.measured || {}; C.measured[n + s + x] = y; return skinAt(sx, y === null ? fy : y); };
    C.sites = { aortic: place(2, 'r', .034, 1.336), pulmonary: place(2, 'l', .034, 1.336), erb: place(3, 'l', .036, 1.306), tricuspid: place(4, 'l', .034, 1.276), mitral: place(5, 'l', .084, 1.238) };
    C.ready = true; drawChest(); return true;
  })();

  function drawChest() {
    if (!C.ready || !C.w || !C.h) return; const P = Object.values(C.sites), b = new THREE.Box3().setFromPoints(P), c = b.getCenter(v3()), t = Math.tan(C.cam.fov * Math.PI / 360);
    C.cam.aspect = C.w / C.h; C.cam.updateProjectionMatrix(); c.y += .004;
    // Margin around the five places, in metres. A pane that would show under 1550 px per metre gets the small margin:
    // closer, so two neighbouring places (about 3 cm apart) stay at least 40 px apart for a finger.
    const bw = (b.max.x - b.min.x) / 2, bh = (b.max.y - b.min.y) / 2, margin = Math.min(C.w / (bw + .045), C.h / (bh + .045)) / 2 < 1550 ? .028 : .045;
    const hw = bw + margin, hh = bh + margin, d = Math.max(hh / t, hw / (t * C.cam.aspect));
    C.cam.position.set(c.x, c.y + .02, b.max.z + d); C.cam.lookAt(c.x, c.y, b.max.z); C.cam.updateMatrixWorld(true);
    // One still picture: the heart's renderer is borrowed for a moment, then given back.
    const pr = Math.min(devicePixelRatio || 1, 2), w0 = H.w, h0 = H.h; C.skinMat.opacity = cfg.skin;
    R.setSize(C.w, C.h, false); R.toneMapping = THREE.NoToneMapping; R.setClearColor(STAGE_BG, 1); R.render(C.scene, C.cam);
    chestCanvas.width = Math.round(C.w * pr); chestCanvas.height = Math.round(C.h * pr); chestCanvas.getContext('2d').drawImage(heartCanvas, 0, 0, chestCanvas.width, chestCanvas.height);
    if (w0 && h0) R.setSize(w0, h0, false); H.dirty = true;
  }

  const project = (p, cam, w, h) => { const q = p.clone().project(cam); return { x: (q.x + 1) / 2 * w, y: (1 - q.y) / 2 * h }; };
  const ray = new THREE.Raycaster();
  const stage = {
    heart, chest, cfg,
    /** Sizes in CSS pixels. Call when a pane changes size. */
    size(hw, hh, cw, ch) {
      if (hw > 0 && hh > 0 && (hw !== H.w || hh !== H.h)) { H.w = hw; H.h = hh; R.setSize(hw, hh, false); H.cam.aspect = hw / hh; H.cam.updateProjectionMatrix(); frameHeart(); }
      if (cw > 0 && ch > 0 && (cw !== C.w || ch !== C.h)) { C.w = cw; C.h = ch; drawChest(); }
    },
    reframe() { frameHeart(); drawChest(); },
    /** Where a named part of the heart is on the heart canvas (CSS px), or null before the model is in. */
    anchor: id => H.ready && H.w ? project(H.at[id], H.cam, H.w, H.h) : null,
    /** Where a listening place is on the chest canvas (CSS px). */
    site: id => C.ready && C.w ? project(C.sites[id], C.cam, C.w, C.h) : null,
    /** Which part of the left heart is under this point of the heart canvas: a valve first (they are small), then a wall. */
    pick(x, y) {
      if (!H.ready) return null; let best = null, d = 30;
      for (const id of ['aortic', 'mitral']) { const p = stage.anchor(id), k = Math.hypot(p.x - x, p.y - y); if (k < d) { d = k; best = id; } }
      if (best) return best;
      ray.setFromCamera(new THREE.Vector2(x / H.w * 2 - 1, -(y / H.h) * 2 + 1), H.cam); const h = ray.intersectObjects(H.pick, false)[0];
      if (!h) return null; const n = h.object.userData.n; return PARTS.la.includes(n) ? 'la' : PARTS.lv.includes(n) ? 'lv' : 'ao';
    },
    /**
     * One frame of the heart. f: {mitral, aortic: opening 0..1, mBad, aBad: valve is narrow or leaks, squeeze 0..1,
     * qm, qa: flow now, dt: seconds of heart time since the last frame, mNarrow, aNarrow}
     */
    frame(f) {
      if (!H.ready || !H.w) return;
      H.valves.mitral.set(.73 * f.mitral); H.valves.tricuspid.set(.73 * Math.min(1, f.mitral * 1.4)); H.valves.aortic.set(.73 * f.aortic); H.valves.pulmonary.set(.73 * Math.min(1, f.aortic * 1.4));
      for (const [k, bad] of [['mitral', f.mBad], ['aortic', f.aBad]]) for (const m of H.leafMat[k]) m.color.set(bad ? LEAFLET_BAD : LEAFLET);
      H.wall.lv.emissive.setRGB(.5 * f.squeeze, .12 * f.squeeze, .04 * f.squeeze);
      for (const d of dots) { const q = d.m ? f.qm : f.qa, back = q < -4; d.u += f.dt * q / 420; if (d.u > 1) d.u -= 1; if (d.u < 0) d.u += 1;
        const narrow = (d.m ? f.mNarrow : f.aNarrow) && Math.abs(d.u - (d.m ? .34 : .5)) < .16, wide = (d.m ? .16 : .11) * (narrow ? .3 : 1), mid = Math.abs(d.u - .5) * 2;
        const P = (d.m ? H.path.m : H.path.a).getPoint(clamp(d.u), d.mesh.position); P.x += d.o * wide * (.55 + mid * .6); P.y += d.p * wide * .5; P.z += d.o * d.p * wide;
        const leak = back && Math.abs(d.u - .42) < .34; d.mesh.material.color.set(leak ? '#ffd84a' : '#ff5a5a'); d.mesh.material.opacity = Math.min(1, d.u * 8, (1 - d.u) * 8) * (Math.abs(q) > 2 || leak ? 1 : .55); }
      R.toneMapping = THREE.ACESFilmicToneMapping; R.toneMappingExposure = 1.05; R.render(H.scene, H.cam);
    },
    dispose() { R.dispose(); },
    _dbg: { H, C, R, THREE },
  };
  return stage;
}
