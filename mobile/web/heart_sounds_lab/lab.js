// Heart sounds lab: predict, listen, explain. The page only draws and plays what heart-model.js solves.
// Pictures: the app's 3D heart and the body viewer's chest (scene.js), and a small cut-away of the left heart for the valves.
import { simulate, CASES } from './heart-model.js';
import { render, SR } from './heart-audio.js';
const Q = new URLSearchParams(location.search), AR = Q.get('lang') === 'ar', $ = i => document.getElementById(i);
// Buttons and labels follow `lang`. Lesson content (titles, questions, feedback, sound names) is English.
const U = AR ? { next: 'التالي', back: 'رجوع', slow: 'حركة بطيئة', norm: 'سرعة عادية', fin: 'إنهاء', play: '▶ تشغيل الصوت', stop: '❚❚ إيقاف الصوت', hidden: 'بالسماعة فقط', dia: 'Diaphragm', bell: 'Bell', err: 'تعذّر تحميل الدرس.',
  first: '▶ تشغيل الصوت أولًا', clear: 'واضح', real: 'واقعي', vol: 'مستوى الصوت', sim: 'صوت محاكى للتعلّم', realNote: 'يُفضَّل استعمال سماعات الأذن. أصوات القلب الحقيقية منخفضة وهادئة.',
  train: 'تدريب الأذن', tabHeart: 'القلب', tabChest: 'الصدر', capHeart: 'القلب ثلاثي الأبعاد', capCut: 'مقطع: الجهة اليسرى', capChest: 'أماكن السماعة', load: 'جارٍ تحميل النموذج…', noModel: 'تعذّر تحميل النموذج ثلاثي الأبعاد.',
  hint: 'تُفتح الخطوة التالية بعد إكمال هذه الخطوة.', station: 'تدريب على الاستماع في المحطة', earIntro: 'صوت واحد بلا صورة وبلا اسم. ما هذا الصوت؟', earStop: 'إنهاء التدريب', earNext: 'الصوت التالي', earAgain: '▶ إعادة الصوت', earPause: '❚❚ إيقاف',
  earScore: (r, n) => `الإجابات الصحيحة: ${r} من ${n}`, earRound: 'لهذه الجولة فقط، ولا تدخل في أي درجة.', earCount: n => `الصوت ${n}`,
  kind: { watch: 'استماع', find: 'تحديد', site: 'السماعة', compare: 'مقارنة', predict: 'توقّع', challenge: 'بالسمع', free: 'استكشاف', summary: 'الخلاصة' } }
  : { next: 'Next', back: 'Back', slow: 'Slow motion', norm: 'Normal speed', fin: 'Finish', play: '▶ Play sound', stop: '❚❚ Stop sound', hidden: 'By ear only', dia: 'Diaphragm', bell: 'Bell', err: 'The lesson could not load.',
    first: '▶ Play the sound first', clear: 'Clear', real: 'Realistic', vol: 'Volume', sim: 'Simulated sound for learning', realNote: 'Use earphones. Real heart sounds are low and quiet.',
    train: 'Train your ear', tabHeart: 'Heart', tabChest: 'Chest', capHeart: '3D heart', capCut: 'Cut-away: left side', capChest: 'Listening places', load: 'Loading the model…', noModel: 'The 3D model could not load.',
    hint: 'Finish this step to continue.', station: 'Practise listening in the station', earIntro: 'One sound, no picture, no name. What do you hear?', earStop: 'Stop', earNext: 'Next sound', earAgain: '▶ Play again', earPause: '❚❚ Stop sound',
    earScore: (r, n) => `Right answers: ${r} of ${n}`, earRound: 'This round only. It does not count towards any score.', earCount: n => `Sound ${n}`,
    kind: { watch: 'Listen', find: 'Find', site: 'Stethoscope', compare: 'Compare', predict: 'Predict', challenge: 'By ear', free: 'Explore', summary: 'Summary' } };
for (const [k, v] of [['primary', '--p'], ['onPrimary', '--op'], ['background', '--bg'], ['surface', '--s'], ['text', '--t'], ['muted', '--m'], ['border', '--b']]) { const c = Q.get(k); if (/^[0-9a-f]{6}$/i.test(c || '')) document.documentElement.style.setProperty(v, '#' + c); }
const send = (type, payload = {}) => { const m = { source: 'break-it-lab', type, payload }; try { window.LabBridge && window.LabBridge.postMessage(JSON.stringify(m)); } catch (e) { } if (parent !== window) parent.postMessage(m, '*'); };
const name = (Q.get('lesson') || 'heart-sounds').replace(/[^a-z0-9_-]/gi, '');
const B = $('body'); let D; try { D = window.LAB_DATA ? window.LAB_DATA[name] : await (await fetch(name + '.json')).json(); if (!D.steps.length) throw 0; } catch (e) { B.textContent = U.err; send('lab.error', { reason: 'data' }); throw e; }
const el = (t, c, s) => { const e = document.createElement(t); if (c) e.className = c; if (s !== undefined) e.textContent = s; return e; }, btn = (s, f, c) => { const b = el('button', c, s); b.type = 'button'; b.onclick = f; return b; };
const ICON = '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 12h4l2-6 4 12 2-6h6"/></svg>';

// ───────────────────────── state, sound ─────────────────────────
const S = { case: 'normal', site: 'mitral', split: 'none', s3: false, s4: false, head: 'dia', slow: 1, custom: null };
let real = false; // sound tuning: false = Clear (teaching), true = Realistic (fitted to recordings). Every page load starts on Clear.
let sim, snd, ctx, src, gain, lo, hi, hi2, vol, t0 = performance.now() / 1000, on = false;
// Stethoscope head as filters: [high-pass, high-pass, low-pass (Hz), gain]. Teaching values chosen by hand.
// Clear: unchanged from the first version of this lab. Realistic: the diaphragm plays the fitted sound as it is; the bell loses
// what is above 180 Hz and is 8 dB louder below it, so "low sounds need the bell" can still be heard.
const HEAD = { clear: { dia: [150, 120, 2000, 1.1], bell: [20, 20, 180, 1] }, real: { dia: [20, 20, 2000, 1], bell: [20, 20, 180, 2.5] } };
const now = () => on && ctx ? ctx.currentTime - (ctx.outputLatency || ctx.baseLatency || 0) : performance.now() / 1000;
const level = () => { const v = +$('vol').value / 70; return v * v; }; // 70 on the slider = as rendered, 100 = twice as loud
function solve() { sim = simulate(S.custom || CASES[S.case]); hear(); }
function hear() { snd = render(sim, { site: S.site, split: S.split, s3: S.s3, s4: S.s4, slow: S.slow, real }); if (on) start(); else t0 = now(); shape = null; draw(); }
function audio() { if (ctx) return true; const C = window.AudioContext || window.webkitAudioContext; if (!C) return false; ctx = new C();
  hi = ctx.createBiquadFilter(); hi.type = 'highpass'; hi2 = ctx.createBiquadFilter(); hi2.type = 'highpass'; lo = ctx.createBiquadFilter(); lo.type = 'lowpass'; gain = ctx.createGain(); vol = ctx.createGain();
  const lim = ctx.createDynamicsCompressor(); lim.threshold.value = -4; lim.knee.value = 4; lim.ratio.value = 14; lim.attack.value = .003; lim.release.value = .12; // never clips at full volume
  hi.connect(hi2); hi2.connect(lo); lo.connect(gain); gain.connect(vol); vol.connect(lim); lim.connect(ctx.destination); vol.gain.value = level(); return true; }
function filters(kind, at) { const [a, b, c, g] = HEAD[real ? 'real' : 'clear'][kind], t = at || ctx.currentTime; hi.frequency.setValueAtTime(a, t); hi2.frequency.setValueAtTime(b, t); lo.frequency.setValueAtTime(c, t); gain.gain.setValueAtTime(g, t); }
function buffer(pcm) { const b = ctx.createBuffer(1, pcm.length, SR); b.copyToChannel(pcm, 0); return b; }
function quiet() { if (src) { src.onended = null; try { src.stop(); } catch (e) { } } src = null; }
function start() { quiet(); src = ctx.createBufferSource(); src.buffer = buffer(snd.pcm); src.loop = true; src.connect(hi); filters(S.head); t0 = ctx.currentTime + .03; src.start(t0); }
function head() { if (ctx && !E.open) filters(S.head); for (const k of ['dia', 'bell']) $(k).setAttribute('aria-pressed', S.head === k); cue(); }
function sound(v) { on = !!v && audio(); if (on) { ctx.resume(); start(); } else { quiet(); t0 = now(); } head(); $('play').textContent = on ? U.stop : U.play; $('play').classList.toggle('on', on); if (on && heard) { const f = heard; heard = null; f(); } }
/** Everything silent: the lesson and the ear training. Called when the page is hidden, left, or told to by the app. */
function silence() { if (E.open) earQuiet(); if (on) sound(false); else quiet(); }
$('play').onclick = () => sound(!on); $('dia').textContent = U.dia; $('bell').textContent = U.bell; $('dia').onclick = () => { S.head = 'dia'; head(); tried('head'); }; $('bell').onclick = () => { S.head = 'bell'; head(); tried('head'); };
document.addEventListener('visibilitychange', () => { if (document.hidden) silence(); }); addEventListener('pagehide', silence); addEventListener('freeze', silence);
const setSlow = v => { S.slow = v; $('slow').textContent = v > 1 ? U.norm : U.slow; $('slow').setAttribute('aria-pressed', v > 1); $('slow').classList.toggle('on', v > 1); }; $('slow').onclick = () => { setSlow(S.slow > 1 ? 1 : 3.5); hear(); };
// Clear / Realistic, volume
function tune(v) { real = !!v; $('clear').setAttribute('aria-pressed', !real); $('real').setAttribute('aria-pressed', real); $('realNote').textContent = real ? ' ' + U.realNote : ''; if (E.open) earTune(); else { hear(); if (ctx) filters(S.head); } }
$('clear').textContent = U.clear; $('real').textContent = U.real; $('clear').onclick = () => tune(false); $('real').onclick = () => tune(true); $('simNote').textContent = U.sim;
$('volLabel').textContent = U.vol; $('vol').setAttribute('aria-label', U.vol); $('vol').oninput = () => { if (vol) vol.gain.setTargetAtTime(level(), ctx.currentTime, .02); };

// ───────────────────────── chest: the five listening places ─────────────────────────
// [x, y] in hundredths of the pane until the 3D chest is in (then they sit on the real rib spaces), letter, name.
const SP = { aortic: [36, 30, 'A', 'Aortic area: right side, second space'], pulmonary: [58, 30, 'P', 'Pulmonary area: left side, second space'], erb: [59, 44, 'E', 'Left sternal edge, third space'], tricuspid: [58, 58, 'T', 'Tricuspid area: left sternal edge, lower down'], mitral: [76, 72, 'M', 'Mitral area: the apex, fifth space'] };
const siteBtn = {};
for (const k in SP) { const b = el('button', 'site'); b.type = 'button'; b.setAttribute('aria-label', SP[k][3]); b.append(el('i', '', SP[k][2])); b.onclick = () => { if (lockSite) return; move(k); tried('site:' + k); if (onSite) onSite(k); }; siteBtn[k] = b; $('sites').append(b); }
function move(k) { S.site = k; for (const q in siteBtn) { siteBtn[q].classList.toggle('on', q === k); siteBtn[q].setAttribute('aria-pressed', q === k); } cue(); hear(); }
function cue() { const live = !!run; $('cue').classList.toggle('live', live); $('cueText').textContent = live ? run.text : vis ? SP[S.site][3] + ' · ' + (S.head === 'dia' ? U.dia : U.bell) : ''; if (!live) $('cueBar').style.width = '0'; }

// ───────────────────────── 3D stage ─────────────────────────
let stage = null, panes = '', live3d = false; // live3d: the 3D heart is on screen now
for (const [i, s] of [['capHeart', U.capHeart], ['capCut', U.capCut], ['capChest', U.capChest], ['tabHeart', U.tabHeart], ['tabChest', U.tabChest], ['loadHeart', U.load], ['loadChest', U.load]]) $(i).textContent = s;
const tab = v => { $('hw').dataset.tab = v; $('tabHeart').setAttribute('aria-pressed', v === 'heart'); $('tabChest').setAttribute('aria-pressed', v === 'chest'); layout(); }; $('tabHeart').onclick = () => tab('heart'); $('tabChest').onclick = () => tab('chest');
function layout() { const h = $('h3d'), c = $('c2d'); live3d = h.clientWidth > 0 && getComputedStyle($('heartPane')).visibility !== 'hidden'; const key = [h.clientWidth, h.clientHeight, c.clientWidth, c.clientHeight].join(); if (stage && key !== panes) { panes = key; stage.size(h.clientWidth, h.clientHeight, c.clientWidth, c.clientHeight); }
  for (const k in SP) { const p = stage && stage.site(k); siteBtn[k].style.left = p ? p.x + 'px' : SP[k][0] + '%'; siteBtn[k].style.top = p ? p.y + 'px' : SP[k][1] + '%'; } }
const no3d = () => { document.body.classList.add('no3d'); $('loadChest').textContent = U.noModel; stage = null; shape = null; };
(async () => { try {
  const repo = /\/heart_sounds_lab\//.test(location.pathname); // served from the repo's web folder (Flutter web) or by the API at /lab-sounds/
  const { createStage } = await import('./scene.js');
  stage = createStage({ heartCanvas: $('h3d'), chestCanvas: $('c2d'), heartUrl: repo ? '../heart_explorer/heart-natural.glb' : '../heart/heart-natural.glb', bodyUrl: repo ? '../body_explorer/models/' : '../body/models/' });
  if (!stage) return no3d(); const st = stage; layout();
  st.heart.then(() => { $('loadHeart').hidden = true; }, () => { if (stage === st) { document.body.classList.add('no3d'); shape = null; } });
  st.chest.then(() => { $('loadChest').hidden = true; panes = ''; layout(); }, () => { $('loadChest').textContent = U.noModel; });
} catch (e) { no3d(); } })();
new ResizeObserver(() => layout()).observe($('hw'));
$('h3d').addEventListener('click', e => { if (!find || !stage) return; const r = $('h3d').getBoundingClientRect(), p = stage.pick(e.clientX - r.left, e.clientY - r.top); if (p) find(p); });

// ───────────────────────── drawing ─────────────────────────
const NS = 'http://www.w3.org/2000/svg', mk = (t, a, p) => { const e = document.createElementNS(NS, t); for (const k in a) e.setAttribute(k, a[k]); p && p.append(e); return e; };
const dots = []; for (let i = 0; i < 34; i++) dots.push({ m: i < 17, u: (i % 17) / 17, e: mk('circle', { r: 5, fill: '#ff5a5a' }, $('dots')), o: ((i * 37) % 17) / 17 - .5 });
const lerp = (a, b, k) => a + (b - a) * k, cl = v => Math.max(0, Math.min(1, v)); let oa = 0, om = 0, vis = true, shape = null;
const MP = [[330, 84], [290, 110], [267, 150], [250, 205], [205, 262]], AP = [[205, 262], [186, 205], [173, 150], [160, 96], [112, 20]];
const at = (P, u, o, w) => { const f = cl(u) * (P.length - 1), i = Math.min(P.length - 2, Math.floor(f)), k = f - i, x = lerp(P[i][0], P[i + 1][0], k), y = lerp(P[i][1], P[i + 1][1], k), mid = Math.abs(cl(u) - .5) * 2; return [x + o * w * (.55 + mid * .6), y + o * 8]; };
const LEAF = '#ded2ba', LEAF_BAD = '#ff9d5c'; // same leaflet colour as the 3D heart; orange = this valve is narrow or leaks
function heart(i, dt) { const p = sim.params, qa = sim.qa[i], qm = sim.qm[i], k = Math.min(1, dt * 28 / S.slow + .05); oa += ((qa > 4 ? 1 : 0) - oa) * k; om += ((qm > 4 ? 1 : 0) - om) * k;
  const na = p.avArea < 2 ? .3 : 1, nm = p.mvArea < 2 ? .3 : 1, ga = Math.max(oa * na, p.avLeak ? .16 : 0), gm = Math.max(om * nm, p.mvLeak ? .18 : 0), aBad = na < 1 || p.avLeak > 0, mBad = nm < 1 || p.mvLeak > 0;
  $('a1').setAttribute('d', `M145 152Q${lerp(158, 146, ga)} ${lerp(158, 138, ga)} ${lerp(173, 150, ga)} ${lerp(148, 122, ga)}`); $('a2').setAttribute('d', `M202 152Q${lerp(188, 200, ga)} ${lerp(158, 138, ga)} ${lerp(173, 198, ga)} ${lerp(148, 122, ga)}`);
  $('m1').setAttribute('d', `M236 154Q${lerp(250, 238, gm)} ${lerp(160, 174, gm)} ${lerp(267, 240, gm)} ${lerp(168, 194, gm)}`); $('m2').setAttribute('d', `M298 156Q${lerp(284, 296, gm)} ${lerp(162, 172, gm)} ${lerp(267, 292, gm)} ${lerp(168, 190, gm)}`);
  for (const [a, bad, narrow] of [['a1', aBad, na < 1], ['a2', aBad, na < 1], ['m1', mBad, nm < 1], ['m2', mBad, nm < 1]]) { $(a).setAttribute('stroke', bad ? LEAF_BAD : LEAF); $(a).setAttribute('stroke-width', narrow ? 10 : 6); }
  const v = (sim.v[i] - 50) / 90, sc = .9 + .1 * cl(v), e = cl(sim.lv[i] / 120); $('LVg').setAttribute('transform', `translate(${210 * (1 - sc)} ${150 * (1 - sc)}) scale(${sc})`); $('LV').setAttribute('stroke', e > .35 ? '#ff5f45' : '#b3202c'); $('LV').setAttribute('stroke-width', p.avArea < 1.2 ? 25 : 16);
  for (const d of dots) { const q = d.m ? qm : qa, back = q < -4; d.u += dt / S.slow * q / 420; if (d.u > 1) d.u -= 1; if (d.u < 0) d.u += 1; const [x, y] = at(d.m ? MP : AP, d.u, d.o, d.m ? 64 * (nm < 1 && Math.abs(d.u - .5) < .2 ? .35 : 1) : 54 * (na < 1 && Math.abs(d.u - .5) < .2 ? .35 : 1)); d.e.setAttribute('cx', x); d.e.setAttribute('cy', y); const leak = back && Math.abs(d.u - .45) < .3; d.e.setAttribute('fill', leak ? '#ffd84a' : '#ff5a5a'); d.e.setAttribute('opacity', Math.min(1, d.u * 8, (1 - d.u) * 8)); }
  if (stage && live3d) stage.frame({ mitral: gm, aortic: ga, mBad, aBad, mNarrow: nm < 1, aNarrow: na < 1, squeeze: e > .35 ? e : 0, qm, qa, dt: dt / S.slow }); }
const cv = $('tr'), x = cv.getContext('2d'); let marks = true;
function base() { const w = cv.clientWidth, h = cv.clientHeight, d = Math.min(devicePixelRatio || 1, 2); cv.width = Math.round(w * d); cv.height = Math.round(h * d); shape = [0, 1].map(pg => { const o = document.createElement('canvas'); o.width = cv.width; o.height = cv.height; const y = o.getContext('2d'); y.scale(d, d); paint(y, w, h, pg); return o; }); return shape; }
function paint(g, w, h, pg) { const top = 22, ph = h * .52, mx = Math.max(130, sim.lvMax * 1.06), Y = p => top + ph - (p / mx) * (ph - 4), N = sim.n, W = w / 2;
  g.fillStyle = 'rgba(127,182,255,.07)'; for (let b = 0; b < 2; b++) { g.fillRect(b * W + sim.mc / sim.T * W, 0, (sim.ac - sim.mc) / sim.T * W, h); }
  g.font = '600 12px Roboto,Segoe UI,Arial'; g.lineWidth = 2; for (const [k, c] of [['la', '#7fb6ff'], ['ao', '#ff7a6b'], ['lv', '#ffb14a']]) { g.strokeStyle = c; g.beginPath(); for (let i = 0; i <= w; i += 1) { const v = sim[k][Math.floor(i / W * N) % N]; i ? g.lineTo(i, Y(v)) : g.moveTo(i, Y(v)); } g.stroke(); }
  const lab = (s, c, yy, xx) => { g.fillStyle = c; g.strokeStyle = '#091020'; g.lineWidth = 4; g.strokeText(s, xx, yy); g.fillText(s, xx, yy); }; let lx = 8; for (const [n, c] of [['Ventricle', '#ffc575'], ['Aorta', '#ff9d8f'], ['Atrium', '#a5ccff']]) { lab(n, c, 15, lx); lx += g.measureText(n).width + 16; }
  const m = top + ph + (h - top - ph) * .56, a = (h - top - ph) * .36, P = snd.pcm, len = P.length / 2; g.strokeStyle = '#dfe9f5'; g.lineWidth = 1; g.beginPath(); const step = len / w; for (let i = 0; i < w; i++) { let hiV = -1, loV = 1; for (let j = Math.floor(pg * len + i * step); j < pg * len + (i + 1) * step; j++) { const v = P[j]; if (v > hiV) hiV = v; if (v < loV) loV = v; } g.moveTo(i + .5, m - hiV * a * 1.25 - .5); g.lineTo(i + .5, m - loV * a * 1.25 + .5); } g.stroke();
  if (marks) { const E = snd.events.filter(e => Math.floor(e.t / snd.beat / 2) === pg); const n = { s1: 'S1', a2: 'S2', s3: 'S3', s4: 'S4' }; for (const e of E) if (n[e.kind]) lab(n[e.kind], '#4fd1c5', top + ph + 13, Math.min(w - 18, Math.max(2, (e.t / snd.beat - pg * 2) * W - 2))); if (S.split !== 'none') lab(pg && S.split === 'breath' ? 'breathing out' : 'breathing in', '#a3b3c4', h - 4, w / 2 - 34); } }
function draw() { if (!vis || !cv.clientWidth) return; const s = shape || base(), pos = ((now() - t0) % snd.dur + snd.dur) % snd.dur / snd.beat, pg = pos >= 2 ? 1 : 0; x.setTransform(1, 0, 0, 1, 0, 0); x.clearRect(0, 0, cv.width, cv.height); x.drawImage(s[pg], 0, 0); x.fillStyle = '#fff'; x.fillRect((pos - pg * 2) / 2 * cv.width - 1, 0, 2.5, cv.height); }
addEventListener('resize', () => { shape = null; draw(); });

// ───────────────────────── steps ─────────────────────────
let k = Math.max(0, Math.min(D.steps.length - 1, +Q.get('step') || 0)), run = null, find = null, score = {}, chal = [], heard = null, onSite = null, lockSite = false, need = null; const done = {};
const list = a => { const o = el(a.length > 1 ? 'ol' : 'p'); if (a.length > 1) a.forEach(s => o.append(el('li', '', s))); else o.textContent = a[0]; return o; };
const allow = v => { $('next').disabled = !v; $('hint').textContent = v ? '' : U.hint; if (v) done[k] = 1; };
const veil = v => { vis = !v; $('hide').style.display = v ? 'flex' : 'none'; $('hide').textContent = U.hidden; cv.style.visibility = v ? 'hidden' : ''; shape = null; cue(); };
const apply = (o = {}, reset) => { if (reset) Object.assign(S, { case: 'normal', site: 'mitral', split: 'none', s3: false, s4: false, head: 'dia', custom: null }); const { slow, ...r } = o; Object.assign(S, r); head(); sim = simulate(S.custom || CASES[S.case]); move(S.site); };
function why(s, h, ok) { const w = el('div', 'why'); if (h) w.append(el('p', 'res ' + (ok ? 'ok' : 'no'), h)); w.append(el('p', '', s.why)); B.append(w); w.scrollIntoView({ block: 'nearest' }); }
// While the student waits and listens, the instruction and its progress sit under the pictures, where the eyes are.
function waitFor(beats, text, then) { run = { left: beats * sim.T * S.slow, all: beats * sim.T * S.slow, text, then }; cue(); $('hw').scrollIntoView({ block: 'nearest' }); }
function tried(a) { if (need) { need.delete(a); if (!need.size) { const f = need.done; need = null; f(); } } }
const listen = f => { if (on) f(); else { const b = btn(U.first, () => sound(true), 'go'); B.append(b); heard = () => { b.remove(); f(); }; } };
function show() { const s = D.steps[k]; B.innerHTML = ''; B.scrollTop = 0; run = find = heard = onSite = need = null; lockSite = !!s.lock; marks = s.marks !== false; veil(false); setSlow(s.slow ? 3.5 : 1); apply(s.start, true); tab(s.type === 'site' ? 'chest' : 'heart');
  for (const q in siteBtn) siteBtn[q].disabled = lockSite;
  $('kind').textContent = U.kind[s.type] || ''; $('ttl').textContent = D.title; $('pb').style.width = (k + 1) / D.steps.length * 100 + '%'; $('pn').textContent = (k + 1) + '/' + D.steps.length; $('back').hidden = !k; $('back').textContent = '← ' + U.back; $('next').textContent = k === D.steps.length - 1 ? U.fin : U.next + ' →';
  const h = el('div', 'head'), ic = el('div', 'ico'); ic.innerHTML = ICON; h.append(ic, el('h1', '', s.title)); B.append(h); if (s.do) B.append(list(s.do)); allow(!!done[k]); send('lab.step', { id: s.id, index: k, total: D.steps.length }); ({ watch, find: findStep, site: siteStep, compare, predict, challenge, free, summary })[s.type](s); }
function watch(s) { listen(() => waitFor(s.beats, s.wait, () => { why(s); allow(true); })); }
function findStep(s) { let n = 0; const m = el('p', 'res', ''); B.append(m); const N = { mitral: 'mitral valve', aortic: 'aortic valve', la: 'left atrium', lv: 'left ventricle', ao: 'aorta' }; find = p => { if (p === s.target) { find = null; m.className = 'res ok'; m.textContent = 'Correct: the ' + N[p] + '.'; why(s); allow(true); } else { n++; m.className = 'res no'; m.textContent = 'That is the ' + N[p] + '. ' + (n > 1 ? s.hint : 'Try again.'); m.scrollIntoView({ block: 'nearest' }); } }; }
function siteStep(s) { listen(() => { let n = 0; const m = el('p', '', ''), b = btn('This is the place', () => { if (s.target.includes(S.site)) { onSite = null; b.remove(); m.className = 'res ok'; m.textContent = 'Correct: ' + SP[S.site][3] + '.'; why(s); allow(true); } else { n++; m.className = 'res no'; m.textContent = n > 1 ? s.hint : 'It can be louder than that. Keep moving.'; } }, 'go'); onSite = q => { m.className = ''; m.textContent = SP[q][3]; }; m.textContent = SP[S.site][3]; B.append(m, b); }); }
function compare(s) { listen(() => { const st = new Set(s.try); need = st; need.done = () => { why(s); allow(true); }; }); }
function predict(s) { B.append(el('p', 'q', s.q)); const o = el('div', 'opts'); let pick = -1; const go = btn(s.action, () => { go.remove(); [...o.children].forEach(b => b.disabled = true); apply(s.set); score[s.id] = pick === s.answer; listen(() => waitFor(s.beats, s.wait, () => { [...o.children].forEach((b, i) => { b.classList.remove('pick'); if (i === s.answer) b.classList.add('right'); else if (i === pick) b.classList.add('wrong'); }); why(s, pick === s.answer ? 'Your prediction was right.' : 'Now you have heard it. Answer: ' + s.options[s.answer] + '.', pick === s.answer); allow(true); })); }, 'go'); go.style.display = 'none';
  s.options.forEach((t, i) => o.append(btn(t, () => { pick = i; [...o.children].forEach((b, j) => b.classList.toggle('pick', j === i)); go.style.display = ''; go.scrollIntoView({ block: 'nearest' }); }))); B.append(o, go); }
function challenge(s) { const box = el('div'); B.append(box); let r = 0; chal = []; lockSite = true; const round = () => { const R = s.rounds[r]; box.innerHTML = ''; apply(R.set, true); veil(true); box.append(el('p', 'q', 'Sound ' + (r + 1) + ' of ' + s.rounds.length + (R.where ? '. ' + R.where : ''))); const o = el('div', 'opts'); s.options.forEach((t, i) => o.append(btn(t, () => { [...o.children].forEach((b, j) => { b.disabled = true; if (j === R.answer) b.classList.add('right'); else if (j === i) b.classList.add('wrong'); }); chal.push(i === R.answer); veil(false); draw(); box.append(el('p', 'res ' + (i === R.answer ? 'ok' : 'no'), i === R.answer ? 'Correct.' : 'Not this one. Look at the trace while you listen again.'), el('p', '', R.why)); if (++r < s.rounds.length) box.append(btn('Next sound', round, 'go')); else { allow(true); } box.lastChild.scrollIntoView({ block: 'nearest' }); }))); box.append(o); }; veil(true); listen(round); }
function free(s) { const F = (label, arr, get, set) => { B.append(el('p', 'q', label)); const r = el('div', 'row'); arr.forEach(([t, v]) => { const b = btn(t, () => { set(v); [...r.children].forEach(c => c.classList.toggle('on', c === b)); }, 'sm' + (get() === v ? ' on' : '')); r.append(b); }); B.append(r); };
  if (s.valves) { const P = { hr: 72, avArea: 3.2, avLeak: 0, mvArea: 4.8, mvLeak: 0 }, go = () => { S.custom = { ...P, emax: P.avArea < 1.2 ? 4.2 : P.avArea < 2 ? 3.1 : 2.4, stiff: P.avArea < 1.2 ? 1.15 : 1, ppv: 9.5 + (P.mvLeak ? 5.5 : 0) + (P.avLeak ? 2.5 : 0) + (P.mvArea < 1.3 ? 10 : P.mvArea < 2 ? 5 : 0), r: P.avLeak ? .85 : 1.05 }; sim = simulate(S.custom); hear(); };
    F('Aortic valve opening', [['Normal', 3.2], ['Narrow', 1.4], ['Very narrow', .75]], () => 3.2, v => { P.avArea = v; go(); }); F('Aortic valve closing', [['Tight', 0], ['Leaks', .14], ['Leaks a lot', .32]], () => 0, v => { P.avLeak = v; go(); }); F('Mitral valve opening', [['Normal', 4.8], ['Narrow', 1.6], ['Very narrow', 1]], () => 4.8, v => { P.mvArea = v; go(); }); F('Mitral valve closing', [['Tight', 0], ['Leaks', .18], ['Leaks a lot', .38]], () => 0, v => { P.mvLeak = v; go(); }); F('Heart rate', [['60', 60], ['72', 72], ['100', 100]], () => 72, v => { P.hr = v; go(); }); }
  else { F('Breathing', [['Hold out', 'none'], ['Breathe', 'breath'], ['Hold in', 'in']], () => S.split, v => { S.split = v; hear(); }); F('Extra sound', [['None', 0], ['S3', 3], ['S4', 4]], () => 0, v => { S.s3 = v === 3; S.s4 = v === 4; hear(); }); } allow(true); }
// The chest comes from the body viewer's models, whose licence asks for this line to stay visible.
const CREDIT = '3D chest: Z-Anatomy (CC BY-SA 4.0) and BodyParts3D, The Database Center for Life Science (CC BY-SA 2.1 Japan), simplified and recoloured. 3D heart: the model of the heart lessons.';
function summary(s) { const v = Object.values(score), u = el('ul'); s.points.forEach(p => u.append(el('li', '', p))); B.append(u); if (v.length || chal.length) B.append(el('p', 'res', (v.length ? 'Predictions right: ' + v.filter(Boolean).length + ' of ' + v.length + '. ' : '') + (chal.length ? 'Sounds named correctly: ' + chal.filter(Boolean).length + ' of ' + chal.length + '. ' : '') + 'This is not graded.'));
  const more = el('div', 'row'); more.append(btn(U.train, openEar, 'chip')); if (D.station_link && Q.get('station') === '1') more.append(btn(U.station, () => { silence(); send('lab.open', { target: 'station' }); }, 'chip')); B.append(more);
  const d = el('div', 'src'); d.append(el('p', 'src', 'The sounds and pressures are computed by a simplified model of the left heart. They are not recordings of patients. Not medically reviewed yet. Sources:')); D.sources.forEach(q => { const p = el('p', 'src'), a = el('a', '', q.title); a.href = q.url; a.target = '_blank'; a.rel = 'noopener'; p.append(a); d.append(p); }); d.append(el('p', 'src', CREDIT)); B.append(d); allow(true); }
$('next').onclick = () => { if (k < D.steps.length - 1) { k++; show(); } else { silence(); send('lab.completed', { id: D.id, predictions: score, challenge: chal }); } }; $('back').onclick = () => { if (k) { k--; show(); } };
document.querySelectorAll('.pt').forEach(e => { const f = () => find && find(e.dataset.p); e.addEventListener('click', f); e.addEventListener('keydown', v => { if (v.key === 'Enter' || v.key === ' ') { v.preventDefault(); f(); } }); });
addEventListener('message', e => { const m = e.data; if (!m || m.target !== 'break-it-lab') return; if (m.type === 'step.open') { if (E.open) closeEar(); k = Math.max(0, Math.min(D.steps.length - 1, +(m.payload || {}).index || 0)); show(); } else if (m.type === 'sound.stop') silence(); });

// ───────────────────────── Train your ear ─────────────────────────
// A random sound with no picture and no name. Feedback at once; after a wrong answer the right sound and the chosen one are
// played in turn. Right answers are counted for this round only: nothing is sent to the app and nothing is stored.
const E = { open: false, data: null, n: 0, right: 0, cur: null, last: null, playing: null, seq: 0 }, EB = $('earBody');
$('earOpen').textContent = U.train; $('earOpen').onclick = openEar; $('earTitle').textContent = U.train; $('earClose').textContent = U.earStop; $('earClose').onclick = closeEar; $('earIntro').textContent = U.earIntro;
function earQuiet() { E.seq++; E.playing = null; quiet(); earUi(); }
function earUi() { $('earPlay').textContent = E.playing === 'q' ? U.earPause : U.earAgain; $('earPlay').classList.toggle('on', E.playing === 'q'); for (const b of EB.querySelectorAll('[data-play]')) b.classList.toggle('on', b.dataset.play === E.playing); }
const earSound = (def, hr) => render(simulate({ ...CASES[def.set.case], hr }), { site: def.set.site, real }).pcm;
/** Plays these sounds one after the other. Each: {pcm, head, tag, loop}. */
function earPlay(listOf) { if (!audio()) return; ctx.resume(); quiet(); const my = ++E.seq; let i = 0; const go = () => { if (my !== E.seq) return; const a = listOf[i++]; if (!a) { E.playing = null; src = null; earUi(); return; }
  src = ctx.createBufferSource(); src.buffer = buffer(a.pcm); src.loop = !!a.loop; src.connect(hi); filters(a.head); src.onended = go; src.start(ctx.currentTime + .03); E.playing = a.tag; earUi(); }; go(); }
const earItem = (def, tag, loop) => ({ pcm: earSound(def, E.cur.hr), head: def.set.head || 'dia', tag, loop });
function earTune() { if (!E.cur) return; const was = E.playing; earQuiet(); if (was === 'q') earPlay([earItem(E.cur.def, 'q', true)]); }
function earRound() { const pool = E.data.sounds.filter(s => s.id !== E.last), def = pool[Math.floor(Math.random() * pool.length)]; E.last = def.id; E.cur = { def, hr: 62 + Math.floor(Math.random() * 19), answered: false }; E.n++; // 62 to 80 beats a minute
  $('earCount').textContent = U.earCount(E.n); EB.innerHTML = ''; const o = el('div', 'opts'); E.data.sounds.forEach(s => o.append(btn(s.name, () => earAnswer(s, o)))); EB.append(o); earPlay([earItem(def, 'q', true)]); }
function earAnswer(s, o) { const def = E.cur.def, ok = s.id === def.id; E.cur.answered = true; if (ok) E.right++; [...o.children].forEach((b, j) => { b.disabled = true; const id = E.data.sounds[j].id; if (id === def.id) b.classList.add('right'); else if (id === s.id) b.classList.add('wrong'); });
  $('earScore').textContent = U.earScore(E.right, E.n) + '. ' + U.earRound;
  if (ok) EB.append(el('p', 'res ok', 'Correct: ' + def.name.toLowerCase() + '.'), el('p', '', def.why));
  else { EB.append(el('p', 'res no', 'Not this one. It was ' + def.name.toLowerCase() + '.'), el('p', '', E.data.differences[[def.id, s.id].sort().join('|')]));
    const r = el('div', 'row'); for (const [d, tag] of [[def, 'right'], [s, 'chosen']]) { const b = btn('▶ ' + d.name, () => earPlay([earItem(d, tag)]), 'sm'); b.dataset.play = tag; r.append(b); } EB.append(r);
    earPlay([earItem(def, 'right'), earItem(s, 'chosen')]); } // the right sound, then the chosen one
  const nx = btn(U.earNext, earRound, 'go'); EB.append(nx); nx.scrollIntoView({ block: 'nearest' }); }
$('earPlay').onclick = () => { if (!E.cur) return; if (E.playing === 'q') earQuiet(); else earPlay([earItem(E.cur.def, 'q', true)]); };
async function openEar() { if (E.open) return; if (on) sound(false); if (!E.data) { try { E.data = window.LAB_DATA && window.LAB_DATA['ear-training'] || await (await fetch('ear-training.json')).json(); } catch (e) { return; } }
  E.open = true; E.n = E.right = 0; E.last = null; E.cur = null; $('earScore').textContent = ''; document.body.classList.add('ear'); $('ear').hidden = false; $('earSnd').append($('snd')); $('ear').scrollTop = 0; scrollTo(0, 0); earRound(); }
function closeEar() { if (!E.open) return; earQuiet(); E.open = false; E.cur = null; document.body.classList.remove('ear'); $('ear').hidden = true; $('tr').before($('snd')); hear(); head(); panes = ''; layout(); }

let last = 0; function tick(t) { const dt = Math.min(.06, (t - last) / 1000 || 0); last = t; if (!document.hidden && !E.open) { const pos = (((now() - t0) % snd.beat) + snd.beat) % snd.beat / snd.beat, i = Math.min(sim.n - 1, Math.floor(pos * sim.n)); if (vis) heart(i, dt); draw(); if (run) { run.left -= dt; $('cueBar').style.width = (1 - Math.max(0, run.left) / run.all) * 100 + '%'; if (run.left <= 0) { const f = run.then; run = null; cue(); f(); } } } requestAnimationFrame(tick); }
for (let i = 0; i < k; i++) done[i] = 1; sim = simulate(); snd = render(sim); $('play').textContent = U.play; tune(false); show(); requestAnimationFrame(tick); send('lab.ready', { id: D.id, version: D.version });
// For the page tests (test/lab/lab_sounds_page_test.mjs): state, and warp() to skip a wait.
window.__lab = { S, E, go: i => { k = i; show(); }, warp: s => { if (run) run.left -= s; }, sound, silence, tune, openEar, closeEar, get on() { return on; }, get real() { return real; }, get ctx() { return ctx; }, get src() { return src; }, get sim() { return sim; }, get snd() { return snd; }, get run() { return run; }, get stage() { return stage; }, get step() { return k; } };
