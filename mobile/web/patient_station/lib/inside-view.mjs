// "Inside the patient" after the station (practice mode, after submission): pure helpers.
// No DOM, no three.js, no network: tested with node --test (tools/station_tests/inside_view.test.mjs).
// The view and the model come from the server per session (GET /osce/sessions/{id}/inside-patient
// and .../inside-patient/model). Nothing about a case lives in this file.

/** UI texts, gender-neutral. The step texts themselves come from the case's view file (English). */
export const INSIDE_TEXT = {
  ar: {
    open: 'داخل جسم المريض',
    close: 'إغلاق',
    prev: 'السابق',
    next: 'التالي',
    step: 'الخطوة {n} من {N}',
    note: 'رسم توضيحي للتعلّم، وليس صورة لجسم المريض.',
    loading: 'جارٍ التحميل…',
    unavailable: 'العرض غير متاح الآن.',
    modelFailed: 'تعذّر تحميل النموذج. الخطوات مكتوبة هنا.',
    viewerFailed: 'تعذّر فتح العارض. الخطوات مكتوبة هنا.',
    retry: 'إعادة المحاولة',
    turnLeft: 'تدوير لليسار',
    turnRight: 'تدوير لليمين',
    turnHint: 'العصا اليمنى تدير النموذج.',
    offerVr: 'داخل جسم المريض',
    seeInVr: 'شوفه بالـVR',
    vrStarting: 'جارٍ الدخول إلى VR…',
    vrRefused: 'لم يُفتح VR. العرض متاح على الشاشة من زر «داخل جسم المريض».',
    vrNotSupported: 'هذا الجهاز لا يفتح VR الآن. العرض متاح على الشاشة من زر «داخل جسم المريض».',
    vrFailed: 'تعذّر فتح العرض داخل VR. العرض متاح على الشاشة من زر «داخل جسم المريض».',
  },
  en: {
    open: 'Inside the patient',
    close: 'Close',
    prev: 'Previous',
    next: 'Next',
    step: 'Step {n} of {N}',
    note: 'A teaching illustration, not an image of the patient\'s body.',
    loading: 'Loading…',
    unavailable: 'The view is not available now.',
    modelFailed: 'The model could not be loaded. The steps are written here.',
    viewerFailed: 'The viewer could not be opened. The steps are written here.',
    retry: 'Try again',
    turnLeft: 'Turn left',
    turnRight: 'Turn right',
    turnHint: 'The right thumbstick turns the model.',
    offerVr: 'Inside the patient',
    seeInVr: 'See it in VR',
    vrStarting: 'Entering VR…',
    vrRefused: 'VR did not open. The view is available on the screen with the "Inside the patient" button.',
    vrNotSupported: 'This device cannot open VR now. The view is available on the screen with the "Inside the patient" button.',
    vrFailed: 'The view could not be opened in VR. It is available on the screen with the "Inside the patient" button.',
  },
};

/** Numbers of the in-world layout (metres, radians). */
export const INSIDE_LAYOUT = {
  distance: 1.2,        // model centre in front of the student
  scale: 1.8,           // the model is real size; shown 1.8 times larger
  chestDrop: 0.35,      // below eye height
  minY: 0.95, maxY: 1.45,
  panelOffset: 0.85,    // panel centre to the student's right of the model centre
  panelWidth: 0.62,
  panelToward: 0.10,    // panel slightly nearer to the student than the model
  turnRate: 1.6,        // rad/s at full thumbstick
  turnButtonStep: Math.PI / 8,
  stickDeadzone: 0.2,
};

/** Does this report offer the view? Practice mode only, and only when the server says a view exists. */
export function insideOfferable(rep) {
  return !!rep && rep.mode === 'practice' && rep.inside_patient_available === true;
}

/** Steps of a view file as [{ids, text, color}]. Anything malformed gives []. */
export function viewSteps(view) {
  const steps = view && Array.isArray(view.steps) ? view.steps : [];
  const out = [];
  for (const s of steps) {
    if (!Array.isArray(s) || typeof s[1] !== 'string' || !s[1].trim()) return [];
    out.push({ ids: Array.isArray(s[0]) ? s[0].slice() : [], text: s[1], color: typeof s[2] === 'string' ? s[2] : '' });
  }
  return out;
}

/** Title of a view in a language, with a fallback to the UI text. */
export function viewTitle(view, lang, text) {
  const t = view && view.title;
  return (t && (t[lang] || t.en || t.ar)) || (text || INSIDE_TEXT.ar).open;
}

/** Step position with clamped moves. */
export function createStepper(count) {
  let i = 0; const n = Math.max(0, count | 0);
  return {
    get index() { return i; }, get count() { return n; },
    get canPrev() { return i > 0; }, get canNext() { return i < n - 1; },
    set(k) { i = Math.max(0, Math.min(n - 1, k | 0)); if (n === 0) i = 0; return i; },
    next() { if (i < n - 1) i++; return i; },
    prev() { if (i > 0) i--; return i; },
  };
}

/**
 * Where the model goes: `distance` in front of the student (horizontal direction of the look), at chest height.
 * cam = {x,y,z} world position of the head, fwd = {x,z} look direction (any length). The model's +Z is the
 * patient's front, so rotationY turns +Z toward the student. The camera is never moved.
 */
export function placeInFront(cam, fwd, opts) {
  const o = Object.assign({}, INSIDE_LAYOUT, opts || {});
  let fx = fwd ? fwd.x : 0, fz = fwd ? fwd.z : -1;
  const l = Math.hypot(fx, fz);
  if (l < 1e-5) { fx = 0; fz = -1; } else { fx /= l; fz /= l; }
  const x = cam.x + fx * o.distance, z = cam.z + fz * o.distance;
  const y = Math.max(o.minY, Math.min(o.maxY, cam.y - o.chestDrop));
  return { position: [x, y, z], rotationY: Math.atan2(cam.x - x, cam.z - z), forward: { x: fx, z: fz } };
}

/** The panel: to the student's right of the model, a little nearer, turned to face the student. Never in front of the model. */
export function placePanelBeside(cam, place, opts) {
  const o = Object.assign({}, INSIDE_LAYOUT, opts || {});
  const f = place.forward, rx = -f.z, rz = f.x;                    // right of the look direction
  const x = place.position[0] + rx * o.panelOffset - f.x * o.panelToward;
  const z = place.position[2] + rz * o.panelOffset - f.z * o.panelToward;
  return { position: [x, place.position[1], z], rotationY: Math.atan2(cam.x - x, cam.z - z) };
}

/** New model angle from the thumbstick: no movement inside the dead zone, no automatic spin. */
export function turnByStick(angle, stickX, dt, opts) {
  const o = Object.assign({}, INSIDE_LAYOUT, opts || {});
  if (!isFinite(stickX) || Math.abs(stickX) < o.stickDeadzone) return angle;
  return angle + stickX * o.turnRate * Math.max(0, Math.min(0.1, dt || 0));
}

/** Breaks a text into lines of at most `max` characters at spaces. The panel is drawn to a texture
 *  that paints each text node on one line, so the lines are made here, not by the browser. */
export function wrapText(text, max) {
  const words = String(text == null ? '' : text).split(/\s+/).filter(Boolean), lines = [];
  let cur = '';
  for (const w of words) {
    if (cur && (cur + ' ' + w).length > max) { lines.push(cur); cur = w; }
    else cur = cur ? cur + ' ' + w : w;
  }
  if (cur) lines.push(cur);
  return lines;
}

const esc = (t) => String(t == null ? '' : t).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/**
 * Inner HTML of the in-world panel (drawn to a texture). state: {title, steps, index, status}
 * status: 'loading' | 'ready' | 'modelFailed' | 'failed'. Buttons carry data-in="prev|next|close|retry|left|right".
 * The note is always there, in the chosen language.
 */
export function insidePanelHtml(state, text) {
  const t = text || INSIDE_TEXT.ar;
  const steps = state.steps || [], n = steps.length, i = Math.max(0, Math.min(n - 1, state.index | 0));
  const lines = (txt, max) => wrapText(txt, max).map(l => '<div class="i3-line">' + esc(l) + '</div>').join('');
  const btn = (act, label, off) => '<button class="i3-btn' + (off ? ' off' : '') + '" data-in="' + act + '"'
    + (off ? ' data-off="1"' : '') + '>' + esc(label) + '</button>';
  let body;
  if (state.status === 'failed') {
    body = '<div class="i3-msg">' + lines(t.unavailable, 44) + '</div><div class="i3-row">' + btn('retry', '↻ ' + t.retry) + '</div>';
  } else if (state.status === 'loading' && !n) {
    body = '<div class="i3-msg">' + lines(t.loading, 44) + '</div>';
  } else if (state.status === 'modelFailed') {
    // no model: every step as text, with a way to try again
    body = '<div class="i3-msg">' + lines(t.modelFailed, 44) + '</div><div class="i3-list" dir="ltr">'
      + steps.map((s, k) => '<div class="i3-item">' + lines((k + 1) + '. ' + s.text, 46) + '</div>').join('') + '</div>'
      + '<div class="i3-row">' + btn('retry', '↻ ' + t.retry) + '</div>';
  } else {
    body = '<div class="i3-count">' + esc(t.step.replace('{n}', String(i + 1)).replace('{N}', String(n)))
      + (state.status === 'loading' ? ' · ' + esc(t.loading) : '') + '</div>'
      + '<div class="i3-text" dir="ltr">' + lines(steps[i] ? steps[i].text : '', 34) + '</div>'
      + '<div class="i3-row">' + btn('prev', t.prev, i <= 0) + btn('next', t.next, i >= n - 1) + '</div>'
      + '<div class="i3-row">' + btn('left', '⟲ ' + t.turnLeft) + btn('right', t.turnRight + ' ⟳') + '</div>'
      + '<div class="i3-hint">' + esc(t.turnHint) + '</div>';
  }
  return '<div class="i3-title">' + esc(state.title || t.open) + '</div>' + body
    + '<div class="i3-foot"><div class="i3-note">' + lines(t.note, 40) + '</div>' + btn('close', '✕ ' + t.close) + '</div>';
}

/** Address of the body viewer in case mode. apiBase '' = same origin as the page. */
export function bodyViewerUrl(apiBase, pageOrigin, lang, override) {
  if (override) return override;
  const base = (apiBase || pageOrigin || '').replace(/\/+$/, '');
  return base + '/body/?mode=case&lang=' + (lang === 'en' ? 'en' : 'ar');
}

/** A message from the body viewer inside our frame, or null. Accepts the object or its JSON text. */
export function viewerMessage(ev, frameWindow) {
  if (!ev || ev.source !== frameWindow) return null;
  let m = ev.data;
  if (typeof m === 'string') { try { m = JSON.parse(m); } catch (e) { return null; } }
  return (m && m.source === 'body-explorer' && typeof m.type === 'string') ? m : null;
}

/** The message that loads a case into the viewer. */
export function caseLoadMessage(view, step) {
  return { target: 'body-explorer', type: 'case.load', payload: { case: view, step: step | 0 } };
}
