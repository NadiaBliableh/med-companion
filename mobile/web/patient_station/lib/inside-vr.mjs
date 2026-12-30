// "Inside the patient" as a floating model in an existing three.js scene: immersive VR, where a web
// page cannot be shown, and the normal-screen preview (inside_preview.html). Everything from the page
// comes in through `deps` (three.js, scene, camera, loaders, the panel element), so this file never
// imports three.js itself and runs in node tests with small fakes (tools/station_tests/inside_view.test.mjs).
//
// What it does: puts the model in front of the student at chest height, a panel beside it (never in
// front of it), steps Previous / Next, turning by thumbstick or panel buttons, a text fallback with a
// retry button when the model does not load, and a full clean-up on close. It never moves the camera
// and never spins the model by itself.

import { INSIDE_TEXT, INSIDE_LAYOUT, viewSteps, viewTitle, createStepper, placeInFront, placePanelBeside,
         turnByStick, insidePanelHtml } from './inside-view.mjs';

/**
 * deps:
 *   THREE                         the page's own three.js
 *   scene                         where the model and the panel are added (world space)
 *   getCamera()                   -> {position:{x,y,z}, forward:{x,z}} of the student's head, read once on open
 *   loadView()                    -> Promise<view file object>          (session authorisation is the page's job)
 *   loadModel()                   -> Promise<gltf>                      (the page's GLTFLoader)
 *   createInsidePatient(THREE, gltf)                                    (lib/inside-patient-3d.mjs)
 *   makePanel(el)                 -> mesh drawn from the element (HTMLMesh), with geometry.parameters.width
 *   panelEl                       a live DOM element for the panel (created and removed by the page)
 *   refreshPanel(mesh)            redraw the panel texture after its HTML changed
 *   afterRender(el)               optional: the page's line splitter for panel text
 *   setAvatarVisible(bool)        hide / restore the patient avatar; returns nothing
 *   reducedMotion()               -> true to skip the pulse animation
 *   lang, text                    'ar' | 'en', and optional text overrides
 *   onState(state)                optional: called after every change (tests, debug)
 *   layout                        optional overrides of INSIDE_LAYOUT
 */
export function createInsideVrView(deps) {
  const d = deps, THREE = d.THREE;
  const L = Object.assign({}, INSIDE_LAYOUT, d.layout || {});
  const lang = d.lang === 'en' ? 'en' : 'ar';
  const T = Object.assign({}, INSIDE_TEXT[lang], d.text || {});
  const st = { open: false, status: 'closed', steps: [], index: 0, title: T.open, angle: 0, loads: 0 };
  let holder = null, panelGroup = null, panel = null, inside = null, stepper = createStepper(0);
  let token = 0, baseAngle = 0, avatarHidden = false;

  const emit = () => { try { if (d.onState) d.onState(getState()); } catch (e) {} };
  const getState = () => ({ open: st.open, status: st.status, index: st.index, count: st.steps.length,
    title: st.title, angle: st.angle, hasModel: !!inside, text: st.steps[st.index] ? st.steps[st.index].text : '' });

  function draw() {
    if (!d.panelEl) return;
    d.panelEl.innerHTML = insidePanelHtml({ title: st.title, steps: st.steps, index: st.index, status: st.status }, T);
    d.panelEl.dir = lang === 'ar' ? 'rtl' : 'ltr';
    try { if (d.afterRender) d.afterRender(d.panelEl); } catch (e) {}
    try { if (panel && d.refreshPanel) d.refreshPanel(panel); } catch (e) {}
    emit();
  }

  function applyStep() {
    st.index = stepper.index;
    if (inside) { try { inside.setStep(st.index); } catch (e) { console.warn('[inside] step:', e); } }
    draw();
  }

  async function load() {
    const my = ++token;
    st.loads++;
    st.status = 'loading'; draw();
    let view;
    try { view = await d.loadView(); }
    catch (e) { if (my === token && st.open) { console.warn('[inside] view failed:', e); st.status = 'failed'; draw(); } return; }
    if (my !== token || !st.open) return;
    const keep = st.index;
    st.steps = viewSteps(view); st.title = viewTitle(view, lang, T);
    if (!st.steps.length) { st.status = 'failed'; draw(); return; }
    stepper = createStepper(st.steps.length); stepper.set(keep); st.index = stepper.index;
    draw();                                             // texts are readable while the model loads
    let made = null;
    try {
      const gltf = await d.loadModel();
      if (my !== token || !st.open) { disposeLate(gltf); return; }
      made = d.createInsidePatient(THREE, gltf);
    } catch (e) {
      if (my === token && st.open) { console.warn('[inside] model failed:', e); st.status = 'modelFailed'; draw(); }
      return;
    }
    if (my !== token || !st.open) { try { made.dispose(); } catch (e) {} return; }
    inside = made;
    holder.add(inside.group);
    st.status = 'ready';
    applyStep();
  }
  function disposeLate(gltf) {                          // closed while the model was still coming
    try {
      gltf.scene.traverse(o => { if (o.geometry) o.geometry.dispose(); if (o.material) [].concat(o.material).forEach(m => m.dispose && m.dispose()); });
    } catch (e) {}
  }

  /** Opens the view where the student stands and looks now. Returns false if it was already open. */
  function open() {
    if (st.open) return false;
    st.open = true; st.index = 0; st.steps = []; st.title = T.open; st.angle = 0; stepper = createStepper(0);
    const cam = d.getCamera();
    const place = placeInFront(cam.position, cam.forward, L);
    holder = new THREE.Group();
    holder.name = 'inside-patient';
    holder.position.set(place.position[0], place.position[1], place.position[2]);
    baseAngle = place.rotationY;
    holder.rotation.y = baseAngle;
    holder.scale.setScalar(L.scale);
    d.scene.add(holder);
    // the panel: beside the model, facing the student
    draw();
    panel = d.makePanel(d.panelEl);
    const w = (panel.geometry && panel.geometry.parameters && panel.geometry.parameters.width) || 1;
    panel.scale.setScalar(1 / w);
    panelGroup = new THREE.Group();
    panelGroup.name = 'inside-patient-panel';
    panelGroup.add(panel);
    panelGroup.scale.setScalar(L.panelWidth);
    const pp = placePanelBeside(cam.position, place, L);
    panelGroup.position.set(pp.position[0], pp.position[1], pp.position[2]);
    panelGroup.rotation.y = pp.rotationY;
    d.scene.add(panelGroup);
    try { if (d.setAvatarVisible) { d.setAvatarVisible(false); avatarHidden = true; } } catch (e) {}
    load();
    return true;
  }

  /** Closes and frees everything it created. Safe to call twice. */
  function close() {
    if (!st.open) return false;
    st.open = false; token++;
    if (inside) { try { inside.dispose(); } catch (e) { console.warn('[inside] dispose:', e); } inside = null; }
    if (holder) { try { d.scene.remove(holder); } catch (e) {} holder = null; }
    if (panel) {
      try { if (panel.dispose) panel.dispose(); } catch (e) {}
      try { if (panel.material && panel.material.map && panel.material.map.dispose) panel.material.map.dispose(); } catch (e) {}
      try { if (panel.material && panel.material.dispose) panel.material.dispose(); } catch (e) {}
      try { if (panel.geometry && panel.geometry.dispose) panel.geometry.dispose(); } catch (e) {}
      panel = null;
    }
    if (panelGroup) { try { d.scene.remove(panelGroup); } catch (e) {} panelGroup = null; }
    if (avatarHidden) { avatarHidden = false; try { d.setAvatarVisible(true); } catch (e) {} }
    if (d.panelEl) d.panelEl.innerHTML = '';
    st.status = 'closed'; st.steps = []; st.index = 0;
    emit();
    try { if (d.onClose) d.onClose(); } catch (e) {}
    return true;
  }

  function next() { if (!st.open || !st.steps.length) return; stepper.next(); applyStep(); }
  function prev() { if (!st.open || !st.steps.length) return; stepper.prev(); applyStep(); }
  function setStep(i) { if (!st.open || !st.steps.length) return; stepper.set(i); applyStep(); }
  function retry() { if (st.open && (st.status === 'failed' || st.status === 'modelFailed')) load(); }

  /** Turn by an angle (panel buttons) or from the thumbstick each frame. Only the model turns. */
  function turn(delta) { if (!holder) return; st.angle += delta; holder.rotation.y = baseAngle + st.angle; }
  function turnStick(stickX, dt) { if (!holder) return; const a = turnByStick(st.angle, stickX, dt, L); if (a !== st.angle) { st.angle = a; holder.rotation.y = baseAngle + a; } }

  /** Each frame: t in seconds. Only the soft pulse of the model; skipped for reduced motion. */
  function update(t) {
    if (!inside) return;
    let reduced = false;
    try { reduced = !!(d.reducedMotion && d.reducedMotion()); } catch (e) {}
    if (!reduced) inside.update(t);
  }

  /** A click on the panel at a button action (data-in). Returns true when it did something. */
  function act(action) {
    if (!st.open) return false;
    if (action === 'close') { close(); return true; }
    if (action === 'next') { next(); return true; }
    if (action === 'prev') { prev(); return true; }
    if (action === 'retry') { retry(); return true; }
    if (action === 'left') { turn(L.turnButtonStep); return true; }
    if (action === 'right') { turn(-L.turnButtonStep); return true; }
    return false;
  }

  return { open, close, next, prev, setStep, retry, turn, turnStick, update, act, getState,
           get isOpen() { return st.open; }, get panel() { return panel; }, get holder() { return holder; } };
}

/** Finds the panel button under a UV hit (the same way the station's other panels do). */
export function panelActionAtUV(panelEl, uv) {
  if (!panelEl || !uv) return null;
  const pr = panelEl.getBoundingClientRect();
  const px = pr.left + uv.x * pr.width, py = pr.top + (1 - uv.y) * pr.height;
  let hit = null;
  panelEl.querySelectorAll('button[data-in]').forEach(b => {
    const br = b.getBoundingClientRect();
    if (px >= br.left && px <= br.right && py >= br.top && py <= br.bottom) hit = b;
  });
  if (!hit || hit.dataset.off) return null;
  return hit.dataset.in;
}

/** CSS of the panel element (fixed pixel size: it is drawn to a texture, like the chat panel). */
export function insidePanelCss(id, o) {
  const q = Object.assign({ width: 900, height: 1000, pad: 34, title: 40, text: 44, small: 28, button: 34 }, o || {});
  return `
#${id} { position:fixed; left:0; top:0; z-index:-1; opacity:0; pointer-events:none;
  width:${q.width}px; height:${q.height}px; overflow:hidden; box-sizing:border-box; padding:${q.pad}px;
  background:var(--panel, #252a32); color:var(--text, #e8eaed);
  font-family:"Segoe UI",Tahoma,Arial,sans-serif; display:flex; flex-direction:column; gap:18px; }
#${id} .i3-title { font-size:${q.title}px; font-weight:700; }
#${id} .i3-count { font-size:${q.small + 4}px; font-weight:600; color:var(--muted, #9aa3ad); }
#${id} .i3-text { font-size:${q.text}px; line-height:1.4; text-align:left; flex:1 1 auto;
  padding:22px 26px; border-radius:16px; background:var(--surface, #1c2026); border:1px solid var(--rule, #3a414b); }
#${id} .i3-msg { font-size:${q.small + 6}px; padding:18px 22px; border-radius:14px;
  background:var(--surface, #1c2026); border:2px dashed var(--rule, #3a414b); }
#${id} .i3-list { font-size:${q.small + 4}px; line-height:1.3; text-align:left; flex:1 1 auto; }
#${id} .i3-item { margin-bottom:12px; }
#${id} .i3-row { display:flex; gap:16px; }
#${id} .i3-btn { flex:1 1 0; font-size:${q.button}px; font-weight:600; padding:18px 14px; border-radius:14px;
  background:var(--accent, #0f8f80); color:#fff; border:2px solid #fff; white-space:nowrap; }
#${id} .i3-btn.off { background:var(--surface, #1c2026); color:var(--muted, #9aa3ad); border:2px dashed var(--rule, #3a414b); }
#${id} .i3-hint { font-size:${q.small}px; color:var(--muted, #9aa3ad); }
#${id} .i3-foot { display:flex; gap:16px; align-items:center; margin-top:auto; }
#${id} .i3-note { flex:1 1 auto; font-size:${q.small}px; color:var(--muted, #9aa3ad); }
#${id} .i3-foot .i3-btn { flex:0 0 auto; background:var(--surface, #1c2026); color:var(--text, #e8eaed); border:2px solid var(--text, #e8eaed); padding:18px 26px; }
`;
}
