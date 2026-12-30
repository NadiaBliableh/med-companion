// "Inside the patient" after the station: pure helpers (lib/inside-view.mjs) and the in-world view
// (lib/inside-vr.mjs) with a small fake of three.js. No browser, no network, no case file in the page.
//
// Run (from the repo root):
//   node --test tools/station_tests/inside_view.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync, readdirSync, statSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

import { INSIDE_TEXT, INSIDE_LAYOUT, insideOfferable, viewSteps, viewTitle, createStepper, placeInFront,
         placePanelBeside, turnByStick, insidePanelHtml, wrapText, bodyViewerUrl, viewerMessage,
         caseLoadMessage } from '../../mobile/web/patient_station/lib/inside-view.mjs';
import { createInsideVrView, insidePanelCss } from '../../mobile/web/patient_station/lib/inside-vr.mjs';
import { createInsideVrEntry, vrRefusalKey, INSIDE_VR_SESSION } from '../../mobile/web/patient_station/lib/inside-vr-entry.mjs';
import { createInsidePatient } from '../../mobile/web/patient_station/lib/inside-patient-3d.mjs';

const path = (p) => fileURLToPath(new URL(p, import.meta.url));
const read = (p) => readFileSync(path(p), 'utf8');
const STATION_HTML = read('../../mobile/web/patient_station/index.html');
const VIEW = {
  case_key: 'demo_case', body: 'm', title: { en: 'Inside the patient', ar: 'داخل جسم المريض' },
  steps: [[['a'], 'Step one text.', '#111111'], [['zone'], 'Step two text.', '#222222'], [['zone'], 'Step three text.', '#333333']],
};

// ------------------------------------------------------------------ fakes
class V3 { constructor(x = 0, y = 0, z = 0) { this.x = x; this.y = y; this.z = z; } set(x, y, z) { this.x = x; this.y = y; this.z = z; return this; } }
class Obj {
  constructor() { this.children = []; this.parent = null; this.position = new V3(); this.rotation = { x: 0, y: 0, z: 0 };
    this.scale = { x: 1, y: 1, z: 1, setScalar: (s) => { this.scale.x = this.scale.y = this.scale.z = s; } }; this.name = ''; this.visible = true; }
  add(o) { o.parent = this; this.children.push(o); return this; }
  remove(o) { const i = this.children.indexOf(o); if (i >= 0) { this.children.splice(i, 1); o.parent = null; } return this; }
  removeFromParent() { if (this.parent) this.parent.remove(this); }
}
const THREE = { Group: Obj };
const flush = async (n = 8) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };

function rig(over = {}) {
  const r = { scene: new Obj(), disposed: { inside: 0, panel: 0 }, steps: [], updates: 0, avatar: [], states: [], closes: 0,
    loadViewCalls: 0, loadModelCalls: 0, failModel: 0, failView: 0, reduced: false, live: { inside: 0, panels: 0 } };
  r.panelEl = { innerHTML: '', dir: '' };
  r.deps = {
    THREE, scene: r.scene, lang: 'en', panelEl: r.panelEl,
    getCamera: () => ({ position: { x: 0, y: 1.6, z: 1.5 }, forward: { x: 0, z: -1 } }),
    loadView: async () => { r.loadViewCalls++; if (r.failView > 0) { r.failView--; throw new Error('view'); } return VIEW; },
    loadModel: async () => { r.loadModelCalls++; if (r.failModel > 0) { r.failModel--; throw new Error('model'); } return { scene: new Obj() }; },
    createInsidePatient: (T, gltf) => {
      r.live.inside++;
      const group = gltf.scene;
      return { group, setStep: (i) => r.steps.push(i), update: () => { r.updates++; },
        dispose: () => { r.disposed.inside++; r.live.inside--; group.removeFromParent(); } };
    },
    makePanel: () => { r.live.panels++; const m = new Obj(); m.geometry = { parameters: { width: 2 }, dispose() {} };
      m.material = { map: { dispose() {} }, dispose() {} }; m.dispose = () => { r.disposed.panel++; r.live.panels--; }; return m; },
    refreshPanel: () => {},
    setAvatarVisible: (on) => r.avatar.push(on),
    reducedMotion: () => r.reduced,
    onState: (s) => r.states.push(s.status),
    onClose: () => { r.closes++; },
    ...over,
  };
  r.v = createInsideVrView(r.deps);
  return r;
}

// ------------------------------------------------------------------ offer
test('offer: practice mode and only when the server says a view exists', () => {
  assert.equal(insideOfferable({ mode: 'practice', inside_patient_available: true }), true);
  assert.equal(insideOfferable({ mode: 'exam', inside_patient_available: true }), false, 'exam mode never offers it');
  assert.equal(insideOfferable({ mode: 'practice', inside_patient_available: false }), false);
  assert.equal(insideOfferable({ mode: 'practice' }), false);
  assert.equal(insideOfferable(null), false);
});

test('page: the offer is set only when the report is shown, and cleared with the case', () => {
  const show = STATION_HTML.slice(STATION_HTML.indexOf('function showReport(rep)'), STATION_HTML.indexOf('function offerProbeOrReport'));
  assert.match(show, /insideSetOffer\(rep\);/);
  assert.match(show, /repInsideBtn/);
  const offer = STATION_HTML.slice(STATION_HTML.indexOf('function offerProbeOrReport'), STATION_HTML.indexOf('function probeNote'));
  assert.doesNotMatch(offer, /insideSetOffer|repInsideBtn/, 'not before the examiner questions: the view reveals the diagnosis');
  const back = STATION_HTML.slice(STATION_HTML.indexOf('function backToCases()'), STATION_HTML.indexOf('function backToCases()') + 400);
  assert.match(back, /insideClear\(\);/);
  assert.match(STATION_HTML, /if \(_insideOffer && _insideOffer\.sid !== st\.session_id\) insideClear\(\);/);
});

test('page: view and model come from the session endpoints with authorisation, never from a static path', () => {
  assert.match(STATION_HTML, /\/osce\/sessions\/\$\{o\.sid\}\/inside-patient`, \{ headers: authHeader\(\) \}/);
  assert.match(STATION_HTML, /\/osce\/sessions\/\$\{o\.sid\}\/inside-patient\/model`, \{ headers: authHeader\(\) \}/);
  assert.match(STATION_HTML, /new GLTFLoader\(\)\.parseAsync\(buf, ''\)/);
  assert.doesNotMatch(STATION_HTML, /\.inside\.glb|\.view\.json|abu_ahmad/);
});

test('no case view or model file anywhere under mobile/web, and the public cases.json is empty', () => {
  const web = path('../../mobile/web');
  const bad = [];
  const walk = (d) => { for (const f of readdirSync(d)) { const p = join(d, f); const s = statSync(p);
    if (s.isDirectory()) walk(p); else if (/\.inside\.glb$|\.view\.json$/i.test(f)) bad.push(p); } };
  walk(web);
  assert.deepEqual(bad, []);
  const cases = JSON.parse(read('../../mobile/web/body_explorer/cases.json'));
  assert.deepEqual(cases.cases, []);
  assert.ok(existsSync(path('../../backend/app/osce/inside_patient/abu_ahmad_stemi.view.json')), 'the view lives in the private backend folder');
});

// ------------------------------------------------------------------ steps and texts
test('steps: read from the view file; a malformed file gives none', () => {
  const s = viewSteps(VIEW);
  assert.equal(s.length, 3);
  assert.deepEqual(s[1], { ids: ['zone'], text: 'Step two text.', color: '#222222' });
  assert.deepEqual(viewSteps({ steps: [[['a'], '']] }), []);
  assert.deepEqual(viewSteps({ steps: 'x' }), []);
  assert.deepEqual(viewSteps(null), []);
  assert.equal(viewTitle(VIEW, 'ar'), 'داخل جسم المريض');
  assert.equal(viewTitle({}, 'en', INSIDE_TEXT.en), 'Inside the patient');
});

test('stepper: Previous and Next stop at the ends', () => {
  const s = createStepper(5);
  assert.equal(s.canPrev, false); assert.equal(s.prev(), 0);
  for (let i = 0; i < 9; i++) s.next();
  assert.equal(s.index, 4); assert.equal(s.canNext, false);
  assert.equal(s.set(99), 4); assert.equal(s.set(-3), 0);
  assert.equal(createStepper(0).next(), 0);
});

test('texts: same keys in Arabic and English, and the note is exactly as asked', () => {
  assert.deepEqual(Object.keys(INSIDE_TEXT.ar).sort(), Object.keys(INSIDE_TEXT.en).sort());
  assert.equal(INSIDE_TEXT.ar.open, 'داخل جسم المريض');
  assert.equal(INSIDE_TEXT.en.open, 'Inside the patient');
  assert.equal(INSIDE_TEXT.ar.note, 'رسم توضيحي للتعلّم، وليس صورة لجسم المريض.');
  assert.equal(INSIDE_TEXT.en.note, "A teaching illustration, not an image of the patient's body.");
});

test('wrapText: lines never longer than asked, no word lost', () => {
  const t = 'A step text of ordinary length for the panel. It has two sentences and is cut into short lines here.';
  const lines = wrapText(t, 34);
  assert.ok(lines.length >= 3);
  assert.ok(lines.every(l => l.length <= 34));
  assert.equal(lines.join(' '), t);
  assert.deepEqual(wrapText('', 10), []);
});

// ------------------------------------------------------------------ placement
test('placement: 1.2 m in front at chest height, scaled 1.8, facing the student, wherever the student looks', () => {
  assert.equal(INSIDE_LAYOUT.distance, 1.2); assert.equal(INSIDE_LAYOUT.scale, 1.8);
  for (const [fx, fz] of [[0, -1], [1, 0], [-0.6, 0.8], [0.3, -0.2]]) {
    const cam = { x: 0.4, y: 1.62, z: -0.3 };
    const p = placeInFront(cam, { x: fx, z: fz });
    const dx = p.position[0] - cam.x, dz = p.position[2] - cam.z;
    assert.ok(Math.abs(Math.hypot(dx, dz) - 1.2) < 1e-9, 'distance');
    const l = Math.hypot(fx, fz);
    assert.ok(Math.abs(dx / 1.2 - fx / l) < 1e-9 && Math.abs(dz / 1.2 - fz / l) < 1e-9, 'in the look direction');
    assert.ok(Math.abs(p.position[1] - 1.27) < 1e-9, 'chest height below the eyes');
    // the model's +Z (the patient's front) points back to the student
    assert.ok(Math.abs(Math.sin(p.rotationY) - (-dx / 1.2)) < 1e-9 && Math.abs(Math.cos(p.rotationY) - (-dz / 1.2)) < 1e-9);
  }
  assert.equal(placeInFront({ x: 0, y: 3, z: 0 }, { x: 0, z: -1 }).position[1], INSIDE_LAYOUT.maxY, 'clamped for a very tall pose');
  assert.equal(placeInFront({ x: 0, y: 1.0, z: 0 }, { x: 0, z: -1 }).position[1], INSIDE_LAYOUT.minY, 'clamped when seated');
  assert.equal(placeInFront({ x: 0, y: 1.6, z: 0 }, { x: 0, z: 0 }).position[2], -1.2, 'no direction: straight ahead');
});

test('panel: beside the model on the right, not in front of it, facing the student', () => {
  for (const [fx, fz] of [[0, -1], [1, 0], [-0.6, 0.8]]) {
    const cam = { x: 0, y: 1.6, z: 0 };
    const place = placeInFront(cam, { x: fx, z: fz });
    const p = placePanelBeside(cam, place);
    const f = place.forward, right = { x: -f.z, z: f.x };
    const off = { x: p.position[0] - place.position[0], z: p.position[2] - place.position[2] };
    const side = off.x * right.x + off.z * right.z;
    assert.ok(side > 0.8, 'to the right');
    // angle between the two as seen by the student: wider than half the scaled model plus half the panel
    const a = Math.atan2(place.position[0], place.position[2]), b = Math.atan2(p.position[0], p.position[2]);
    let diff = Math.abs(a - b); if (diff > Math.PI) diff = 2 * Math.PI - diff;
    const modelHalf = Math.atan2(0.18 * INSIDE_LAYOUT.scale, 1.2), panelHalf = Math.atan2(INSIDE_LAYOUT.panelWidth / 2, Math.hypot(p.position[0], p.position[2]));
    assert.ok(diff > modelHalf + panelHalf, 'the panel does not cover the model');
    assert.equal(p.position[1], place.position[1]);
    const d = Math.hypot(p.position[0], p.position[2]);
    assert.ok(Math.abs(Math.sin(p.rotationY) - (-p.position[0] / d)) < 1e-9, 'turned to the student');
  }
});

test('thumbstick: turns only outside the dead zone; no stick, no spin', () => {
  assert.equal(turnByStick(0.5, 0, 0.016), 0.5);
  assert.equal(turnByStick(0.5, 0.1, 0.016), 0.5);
  assert.ok(turnByStick(0, 1, 0.016) > 0);
  assert.ok(turnByStick(0, -1, 0.016) < 0);
  assert.ok(Math.abs(turnByStick(0, 1, 5)) <= INSIDE_LAYOUT.turnRate * 0.1 + 1e-9, 'a long frame cannot jump');
  assert.equal(turnByStick(1, NaN, 0.016), 1);
});

// ------------------------------------------------------------------ panel
test('panel: step text, step number, Previous, Next, Close and the note, in both languages', () => {
  for (const lang of ['ar', 'en']) {
    const T = INSIDE_TEXT[lang];
    const h = insidePanelHtml({ title: 'T', steps: viewSteps(VIEW), index: 1, status: 'ready' }, T);
    assert.ok(h.includes('Step two text.'));
    assert.ok(h.includes(T.step.replace('{n}', '2').replace('{N}', '3')));
    for (const a of ['prev', 'next', 'close', 'left', 'right']) assert.ok(h.includes('data-in="' + a + '"'), a);
    assert.ok(wrapText(T.note, 40).every(l => h.includes(l.replace(/'/g, "'"))), 'note');
    assert.ok(!h.includes('data-in="retry"'));
  }
  const first = insidePanelHtml({ steps: viewSteps(VIEW), index: 0, status: 'ready' }, INSIDE_TEXT.en);
  assert.match(first, /data-in="prev" data-off="1"/);
  const last = insidePanelHtml({ steps: viewSteps(VIEW), index: 2, status: 'ready' }, INSIDE_TEXT.en);
  assert.match(last, /data-in="next" data-off="1"/);
});

test('panel: model failure shows every step as text with a retry button; text is escaped', () => {
  const steps = [{ ids: [], text: '<b>x</b> & y', color: '' }, { ids: [], text: 'second', color: '' }];
  const h = insidePanelHtml({ steps, index: 0, status: 'modelFailed' }, INSIDE_TEXT.en);
  assert.ok(h.includes('data-in="retry"'));
  assert.ok(h.includes('&lt;b&gt;x&lt;/b&gt; &amp; y'));
  assert.ok(h.includes('second'));
  assert.ok(!h.includes('<b>x</b>'));
  assert.ok(h.includes('data-in="close"'));
  const f = insidePanelHtml({ steps: [], index: 0, status: 'failed' }, INSIDE_TEXT.en);
  assert.ok(f.includes('data-in="retry"') && f.includes('data-in="close"'));
});

// ------------------------------------------------------------------ in-world view
test('view: open puts the model and the panel in the scene, hides the avatar, shows step 1', async () => {
  const r = rig();
  assert.equal(r.v.open(), true);
  assert.equal(r.v.open(), false, 'a second open does nothing');
  await flush();
  const s = r.v.getState();
  assert.equal(s.status, 'ready'); assert.equal(s.count, 3); assert.equal(s.index, 0); assert.equal(s.hasModel, true);
  assert.equal(r.scene.children.length, 2, 'model holder and panel only');
  const holder = r.scene.children[0];
  assert.equal(holder.scale.x, 1.8);
  assert.ok(Math.abs(holder.position.z - 0.3) < 1e-9 && Math.abs(holder.position.y - 1.25) < 1e-9);
  assert.equal(holder.children.length, 1, 'the model is inside the holder');
  assert.deepEqual(r.avatar, [false]);
  assert.deepEqual(r.steps, [0]);
  assert.ok(r.panelEl.innerHTML.includes('Step one text.'));
});

test('view: Next and Previous change the model step and the panel text together', async () => {
  const r = rig(); r.v.open(); await flush();
  r.v.act('next'); r.v.act('next'); r.v.act('next'); r.v.act('next');
  assert.equal(r.v.getState().index, 2);
  assert.ok(r.panelEl.innerHTML.includes('Step three text.'));
  r.v.act('prev');
  assert.deepEqual(r.steps, [0, 1, 2, 2, 2, 1]);
  assert.ok(r.panelEl.innerHTML.includes('Step two text.'));
});

test('view: turning moves only the model; the update pulse is skipped for reduced motion', async () => {
  const r = rig(); r.v.open(); await flush();
  const holder = r.scene.children[0], y0 = holder.rotation.y, pos = { ...holder.position };
  r.v.update(1); r.v.update(2);
  assert.equal(holder.rotation.y, y0, 'no automatic spinning');
  assert.equal(r.updates, 2);
  r.v.act('left'); assert.ok(holder.rotation.y > y0);
  r.v.turnStick(1, 0.016); r.v.turnStick(0.05, 0.016);
  assert.deepEqual({ ...holder.position }, pos, 'the model stays where it was put');
  r.reduced = true; r.v.update(3);
  assert.equal(r.updates, 2, 'reduced motion: no pulse');
});

test('view: model fails -> steps as text with retry; retry loads it', async () => {
  const r = rig(); r.failModel = 1;
  r.v.open(); await flush();
  assert.equal(r.v.getState().status, 'modelFailed');
  assert.ok(r.panelEl.innerHTML.includes('data-in="retry"'));
  for (const s of ['Step one text.', 'Step two text.', 'Step three text.']) assert.ok(r.panelEl.innerHTML.includes(s));
  r.v.act('retry'); await flush();
  assert.equal(r.v.getState().status, 'ready');
  assert.equal(r.loadModelCalls, 2);
  assert.equal(r.live.inside, 1);
});

test('view: the view itself fails -> message with retry and Close', async () => {
  const r = rig(); r.failView = 1;
  r.v.open(); await flush();
  assert.equal(r.v.getState().status, 'failed');
  assert.ok(r.panelEl.innerHTML.includes('data-in="retry"') && r.panelEl.innerHTML.includes('data-in="close"'));
  r.v.act('retry'); await flush();
  assert.equal(r.v.getState().status, 'ready');
});

test('view: close disposes everything and restores the avatar; five rounds leave nothing behind', async () => {
  const r = rig();
  for (let i = 0; i < 5; i++) {
    r.v.open(); await flush();
    assert.equal(r.scene.children.length, 2);
    assert.equal(r.live.inside, 1); assert.equal(r.live.panels, 1);
    assert.equal(r.v.close(), true);
    assert.equal(r.v.close(), false, 'closing twice is safe');
    assert.equal(r.scene.children.length, 0, 'round ' + (i + 1));
    assert.equal(r.live.inside, 0); assert.equal(r.live.panels, 0);
    assert.equal(r.panelEl.innerHTML, '');
  }
  assert.equal(r.disposed.inside, 5); assert.equal(r.disposed.panel, 5); assert.equal(r.closes, 5);
  assert.deepEqual(r.avatar, [false, true, false, true, false, true, false, true, false, true]);
});

test('view: closed while the model is still loading -> the late model is thrown away', async () => {
  let give;
  const r = rig({ loadModel: () => new Promise(res => { give = res; }) });
  r.v.open(); await flush();
  r.v.close();
  const late = new Obj(); let disposed = 0;
  late.traverse = (f) => f({ geometry: { dispose() { disposed++; } }, material: { dispose() { disposed++; } } });
  give({ scene: late }); await flush();
  assert.equal(r.scene.children.length, 0);
  assert.equal(r.live.inside, 0);
  assert.equal(disposed, 2);
});

test('page (VR): in-world choice on the chat panel, panel clicks by the trigger, thumbstick turns the model, leaving VR closes it', () => {
  assert.match(STATION_HTML, /data-inside="open"/);
  assert.match(STATION_HTML, /if \(hit\.dataset\.inside\) \{ insideOpenVr\(\); return true; \}/);
  assert.match(STATION_HTML, /if \(p\.which === 'inside'\) return clickInsideAtUV\(p\.uv\);/);
  assert.match(STATION_HTML, /_insideVr\.turnStick\(sx, dt\);/);
  assert.match(STATION_HTML, /try \{ insideVrTick\(t\); \} catch \(e\) \{\}/);
  const end = STATION_HTML.slice(STATION_HTML.indexOf("r.xr.addEventListener('sessionend', () => {"));
  assert.match(end.slice(0, 1600), /insideCloseVr\(\);/);
  assert.match(STATION_HTML, /prefers-reduced-motion: reduce/);
});

test('page (screen): full panel with a close button, station rendering paused and resumed, the frame is removed', () => {
  const open = STATION_HTML.slice(STATION_HTML.indexOf('async function insideOpen2d()'), STATION_HTML.indexOf('function insideClose2d()'));
  assert.match(open, /head\.stop\(\)/);
  assert.match(open, /viewer\.ready/);
  assert.match(open, /caseLoadMessage\(view\.case, 0\)/);
  const close = STATION_HTML.slice(STATION_HTML.indexOf('function insideClose2d()'), STATION_HTML.indexOf('function insideCameraPose()'));
  assert.match(close, /st\.frame\.remove\(\)/);
  assert.match(close, /st\.box\.remove\(\)/);
  assert.match(close, /head\.start\(\)/);
});

test('viewer address and messages', () => {
  assert.equal(bodyViewerUrl('', 'https://x.example', 'ar'), 'https://x.example/body/?mode=case&lang=ar');
  assert.equal(bodyViewerUrl('http://127.0.0.1:8000/', 'https://x.example', 'en'), 'http://127.0.0.1:8000/body/?mode=case&lang=en');
  const win = {};
  assert.equal(viewerMessage({ source: {}, data: { source: 'body-explorer', type: 'viewer.ready' } }, win), null, 'another window is ignored');
  assert.equal(viewerMessage({ source: win, data: { source: 'body-explorer', type: 'viewer.ready' } }, win).type, 'viewer.ready');
  assert.equal(viewerMessage({ source: win, data: JSON.stringify({ source: 'body-explorer', type: 'viewer.error' }) }, win).type, 'viewer.error');
  assert.equal(viewerMessage({ source: win, data: 'not json' }, win), null);
  assert.deepEqual(caseLoadMessage(VIEW, 2), { target: 'body-explorer', type: 'case.load', payload: { case: VIEW, step: 2 } });
  assert.match(insidePanelCss('inside3d'), /#inside3d \{/);
});

test('body viewer: the two additions are in the shipped viewer and in its source', () => {
  for (const f of ['../../mobile/web/body_explorer/body-explorer.js', '../../tools/body_explorer/source/main.js']) {
    const src = read(f);
    assert.ok(/['"]case\.load['"]:/.test(src), f + ' case.load');
    assert.ok(/get\(['"]mode['"]\)===['"]case['"]/.test(src.replace(/\s/g, '')), f + ' ?mode=case');
  }
  const readme = read('../../mobile/web/body_explorer/README.md');
  assert.ok(readme.includes('?mode=case') && readme.includes('case.load {case, step?}'));
});

// ------------------------------------------------------------------ neutral part names (public code says nothing about the diagnosis)
const MODEL_PARTS = ['organ', 'part', 'bones', 'around', 'area', 'mark'];

test('model builder: part names are neutral, and the public file names no organ, vessel or finding', () => {
  const src = read('../../mobile/web/patient_station/lib/inside-patient-3d.mjs');
  for (const n of MODEL_PARTS) assert.ok(src.includes("'" + n + "'"), n);
  assert.doesNotMatch(src, /heart|\blad\b|lung|blockage|blocked|ventric|pulmonary|coronary|artery|infarct|stemi|zone/i);
  for (const f of ['../../mobile/web/patient_station/lib/inside-view.mjs', '../../mobile/web/patient_station/lib/inside-vr.mjs',
                   '../../mobile/web/patient_station/lib/inside-vr-entry.mjs', '../../mobile/web/patient_station/inside_preview.html']) {
    assert.doesNotMatch(read(f), /\blad\b|blockage|ventric|pulmonary trunk|coronary|infarct|stemi/i, f);
  }
});

test('model builder: the private model has exactly the parts the builder asks for', () => {
  const glb = readFileSync(path('../../backend/app/osce/inside_patient/abu_ahmad_stemi.inside.glb'));
  assert.equal(glb.toString('latin1', 0, 4), 'glTF');
  const json = JSON.parse(glb.toString('utf8', 20, 20 + glb.readUInt32LE(12)));
  const names = json.nodes.map(n => n.name).filter(Boolean);
  for (const n of MODEL_PARTS) assert.ok(names.includes(n), 'model part ' + n);
  for (const old of ['heart', 'lad', 'lungs', 'zone', 'blockage']) assert.ok(!names.includes(old), 'old name ' + old);
});

test('model builder: step 0 shows the marked part alone, later steps add the area; a missing part is an error', () => {
  const mk = () => { const o = new Obj(); o.material = { clone() { return { color: { set(c) { this.v = c; } }, dispose() {} }; } };
    o.geometry = { computeBoundingSphere() {}, boundingSphere: { center: { clone: () => ({}) } }, dispose() {} }; return o; };
  const parts = Object.fromEntries(MODEL_PARTS.map(n => [n, mk()]));
  const scene = new Obj(); scene.getObjectByName = (n) => parts[n];
  class Mesh extends Obj { constructor(g, m) { super(); this.geometry = g; this.material = m;
    this.position.copy = () => ({ multiplyScalar() {} }); } }
  const T3 = { Mesh, MeshBasicMaterial: class { constructor() {} dispose() {} } };
  const v = createInsidePatient(T3, { scene });
  assert.equal(parts.area.visible, false, 'step 0: no area');
  v.setStep(2);
  assert.equal(parts.area.visible, true);
  assert.equal(v.step, 2);
  v.setStep(0);
  assert.equal(parts.area.visible, false);
  const fresh = Object.fromEntries(MODEL_PARTS.map(n => [n, mk()]));
  const broken = new Obj(); broken.getObjectByName = (n) => (n === 'mark' ? undefined : fresh[n]);
  assert.throws(() => createInsidePatient(T3, { scene: broken }), /missing part mark/);
});

// ------------------------------------------------------------------ "See it in VR" from the report
function vrRig(over = {}) {
  const r = { log: [], states: [], returns: 0, asked: [], viewOpen: false, canStart: true, openResult: true };
  r.session = { listeners: [], ended: 0,
    addEventListener(n, f) { if (n === 'end') this.listeners.push(f); },
    removeEventListener(n, f) { const i = this.listeners.indexOf(f); if (i >= 0) this.listeners.splice(i, 1); },
    end() { this.ended++; const l = [...this.listeners]; return Promise.resolve().then(() => l.forEach(f => f())); },
    _drop() { [...this.listeners].forEach(f => f()); } };              // the headset was taken off
  r.xr = { requestSession: (mode, init) => { r.log.push('request'); r.asked.push([mode, init]); return r.request ? r.request() : Promise.resolve(r.session); } };
  r.e = createInsideVrEntry({
    xr: () => r.xr,
    canStart: () => r.canStart,
    bindSession: async () => { r.log.push('bind'); if (r.failBind) throw new Error('bind'); },
    waitPose: async () => { r.log.push('pose'); },
    prepare: () => r.log.push('prepare'),
    restore: () => r.log.push('restore'),
    openView: async () => { r.log.push('open'); r.viewOpen = r.openResult; return r.openResult; },
    closeView: () => { if (r.viewOpen) { r.viewOpen = false; r.log.push('close'); r.e.viewClosed(); } },
    onReturn: () => { r.returns++; },
    onState: (s, key) => r.states.push(key ? s + ':' + key : s),
    ...over,
  });
  return r;
}

test('VR from the report: the session is asked for inside the tap itself, then the view opens directly', async () => {
  const r = vrRig();
  const p = r.e.enter();
  assert.deepEqual(r.log, ['request'], 'requestSession before anything is awaited');
  assert.deepEqual(r.asked[0], ['immersive-vr', INSIDE_VR_SESSION]);
  assert.equal(r.e.state, 'starting');
  assert.equal(await p, 'open');
  assert.deepEqual(r.log, ['request', 'prepare', 'bind', 'pose', 'open']);
  assert.deepEqual(r.states, ['starting', 'open']);
  assert.equal(r.returns, 0);
});

test('VR from the report: a second tap while it starts or is open does nothing', async () => {
  const r = vrRig();
  const p = r.e.enter();
  assert.equal(await r.e.enter(), 'busy');
  await p;
  assert.equal(await r.e.enter(), 'busy');
  assert.equal(r.asked.length, 1, 'one session only');
});

test('VR from the report: closing the view leaves VR and returns to the report', async () => {
  const r = vrRig();
  await r.e.enter();
  r.viewOpen = false; r.e.viewClosed();                 // the Close button on the in-world panel
  assert.equal(r.session.ended, 1);
  await flush();
  assert.equal(r.e.state, 'idle');
  assert.equal(r.returns, 1);
  assert.deepEqual(r.log.slice(-1), ['restore']);
  assert.equal(r.session.listeners.length, 0, 'no listener left on the session');
  assert.equal(await r.e.enter(), 'open', 'it can be opened again');
});

test('VR from the report: leaving VR any other way closes the view and returns to the report', async () => {
  const r = vrRig();
  await r.e.enter();
  r.session._drop();
  assert.equal(r.viewOpen, false);
  assert.deepEqual(r.log.slice(-2), ['close', 'restore']);
  assert.equal(r.session.ended, 0, 'an ended session is not ended again');
  assert.equal(r.e.state, 'idle'); assert.equal(r.returns, 1);
  assert.deepEqual(r.states, ['starting', 'open', 'idle']);
});

test('VR from the report: a refused session keeps the report, says why, and nothing of the station is touched', async () => {
  for (const [name, key] of [['NotAllowedError', 'vrRefused'], ['SecurityError', 'vrRefused'], ['InvalidStateError', 'vrRefused'], ['NotSupportedError', 'vrNotSupported']]) {
    const r = vrRig(); r.request = () => Promise.reject(Object.assign(new Error('x'), { name }));
    assert.equal(await r.e.enter(), 'refused');
    assert.deepEqual(r.log, ['request'], 'no prepare, no view');
    assert.deepEqual(r.states, ['starting', 'idle:' + key]);
    assert.ok(INSIDE_TEXT.ar[key] && INSIDE_TEXT.en[key]);
    assert.equal(r.e.state, 'idle');
    r.request = null;
    assert.equal(await r.e.enter(), 'open', 'a later tap works');
  }
  const t = vrRig(); t.request = () => { throw Object.assign(new Error('x'), { name: 'SecurityError' }); };
  assert.equal(await t.e.enter(), 'refused');
  assert.deepEqual(t.states, ['idle:vrRefused']);
  assert.equal(vrRefusalKey(null), 'vrRefused');
});

test('VR from the report: no WebXR, or the page is not ready -> nothing is asked', async () => {
  const a = vrRig({ xr: () => undefined });
  assert.equal(await a.e.enter(), 'unavailable');
  const b = vrRig(); b.canStart = false;
  assert.equal(await b.e.enter(), 'unavailable');
  assert.deepEqual(b.log, []);
  assert.deepEqual(b.states, ['idle:vrFailed']);
});

test('VR from the report: the renderer or the view fails -> VR is left and the report is back with a message', async () => {
  const a = vrRig(); a.failBind = true;
  assert.equal(await a.e.enter(), 'failed'); await flush();
  assert.equal(a.session.ended, 1);
  assert.deepEqual(a.log, ['request', 'prepare', 'bind', 'restore']);
  assert.deepEqual(a.states, ['starting', 'idle:vrFailed']);
  assert.equal(a.returns, 1);
  const b = vrRig(); b.openResult = false;
  assert.equal(await b.e.enter(), 'failed'); await flush();
  assert.equal(b.session.ended, 1);
  assert.deepEqual(b.states, ['starting', 'idle:vrFailed']);
  assert.deepEqual(b.log.slice(-1), ['restore']);
});

test('VR from the report: the session ends while it is still starting -> clean, and a late view is closed', async () => {
  let go;
  const r = vrRig({ waitPose: () => new Promise(res => { go = res; }) });
  const p = r.e.enter(); await flush();
  r.session._drop();
  assert.equal(r.e.state, 'idle'); assert.equal(r.returns, 1);
  go();
  assert.equal(await p, 'ended');
  assert.ok(!r.log.includes('open'), 'the view is not opened after VR ended');
  assert.deepEqual(r.states, ['starting', 'idle']);
});

test('page (report): "See it in VR" beside the screen button, only on a device with immersive VR, entered from the tap', () => {
  assert.equal(INSIDE_TEXT.ar.seeInVr, 'شوفه بالـVR');
  assert.equal(INSIDE_TEXT.en.seeInVr, 'See it in VR');
  const show = STATION_HTML.slice(STATION_HTML.indexOf('function showReport(rep)'), STATION_HTML.indexOf('function offerProbeOrReport'));
  assert.match(show, /insideVrOffer\(row, m, counts\.node\);/);
  assert.match(show, /m\.insertBefore\(row, counts\.node\);/, 'above both report blocks, so it is visible without opening one');
  const offer = STATION_HTML.slice(STATION_HTML.indexOf('function insideVrOffer('), STATION_HTML.indexOf("if (_params.get('dev') === '1') window.__inside"));
  assert.match(offer, /btn\.hidden = true;/, 'hidden until the browser says VR is supported');
  assert.match(offer, /immersiveVrSupported\(\)\.then\(ok => \{ if \(ok && btn\.isConnected && insideVrCanStart\(\)\) btn\.hidden = false; \}\);/);
  assert.match(offer, /btn\.addEventListener\('click', \(\) => \{ _insideVrUi = \{ btn, note \}; _insideEntry\.enter\(\); \}\);/, 'no await before the request');
  const css = read('../../mobile/web/patient_station/ui-web.css');
  assert.match(css, /\.repInsideBtn\[hidden\], \.repInsideNote\[hidden\] \{ display: none; \}/);
});

test('page (VR from the report): no station, timer or microphone; the view closes back to the report', () => {
  const can = STATION_HTML.slice(STATION_HTML.indexOf('function insideVrCanStart()'), STATION_HTML.indexOf('function insideWaitPose('));
  assert.match(can, /!_probe && !sessionId/, 'only after the station has ended');
  assert.match(can, /!r\.xr\.isPresenting/);
  const entry = STATION_HTML.slice(STATION_HTML.indexOf('const _insideEntry = createInsideVrEntry({'), STATION_HTML.indexOf('function insideVrOffer('));
  assert.match(entry, /stopAllAudio\('inside-vr'\);/);
  assert.match(entry, /\[_monitorGroup, _chatGroup, _exitConfirm\]/, 'the station panels are hidden');
  assert.match(entry, /overlay\(\)\.hidden = false;/);
  assert.match(STATION_HTML, /if \(_insideOnly\) objs\.length = 0;/, 'only the view panel answers the trigger');
  // the grip taps the talk button, and there is none without a session (the entry needs the station to be over)
  const target = STATION_HTML.slice(STATION_HTML.indexOf('function talkTarget()'), STATION_HTML.indexOf('function talkTap()'));
  assert.match(target, /if \(!sessionId\) return null;/);
  assert.match(STATION_HTML, /c\.userData\.stethUsed = !_insideOnly && \(sanitizerVrSelect\(c\) \|\| stethVrSelect\(c\)\);/);
  assert.match(STATION_HTML, /if \(_insideOnly\) _insideEntry\.viewClosed\(\);/);
  // the submit and examiner flow is as it was
  const end = STATION_HTML.slice(STATION_HTML.indexOf('function endStationFlow()'), STATION_HTML.indexOf('function studentDir()'));
  assert.match(end, /try \{ ses\.end\(\); \} catch \(e\) \{ once\(\); \}/);
  assert.doesNotMatch(end, /inside/i);
  const submit = STATION_HTML.slice(STATION_HTML.indexOf('async function submitStation()'), STATION_HTML.indexOf('function lessonLink('));
  assert.doesNotMatch(submit, /inside/i);
});
