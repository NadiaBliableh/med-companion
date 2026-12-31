// Turns the solved cycle into sound. S1 and S2 start when the solved valves close; S3 and S4 sit on early filling and the atrial
// kick; a murmur is band-passed noise whose loudness follows the jet speed v = sqrt(dP / 4) (m/s) from the same solution.
export const SR = 22050;
export const SITES = { // how well each sound reaches each listening place (teaching values, 0..1)
  aortic:    { s1: .45, a2: 1,   p2: .35, s3: .1, s4: .1, as: 1,   mr: .15, ar: .55, ms: .05 },
  pulmonary: { s1: .45, a2: .8,  p2: .9,  s3: .1, s4: .1, as: .55, mr: .15, ar: .6,  ms: .05 },
  erb:       { s1: .6,  a2: .85, p2: .55, s3: .3, s4: .3, as: .5,  mr: .3,  ar: 1,   ms: .15 },
  tricuspid: { s1: .8,  a2: .55, p2: .25, s3: .5, s4: .5, as: .3,  mr: .4,  ar: .6,  ms: .3 },
  mitral:    { s1: 1,   a2: .5,  p2: .05, s3: 1,  s4: 1,  as: .3,  mr: 1,   ar: .3,  ms: 1 } };
// Two tunings. "real" is fitted to patient recordings (BMD-HS, Littmann 3200, echo-confirmed): pitch and loudness of S1, S2 and the
// systolic murmurs match the measured medians. "clear" is the louder, higher teaching version for first contact and small speakers.
// Each murmur is a sum of noise bands [low Hz, high Hz, weight]. AR and MS were too faint to measure there: their "real" values follow the textbook description, kept just above the background.
export const TUNE = {
  clear: { s1: [[48, .8, .045], [78, .75, .035], [124, .55, .025], [170, .3, .016]], a2: [[70, .5, .028], [118, .7, .022], [185, .6, .016], [250, .35, .011]], p2: [[62, .5, .026], [105, .7, .021], [165, .55, .015], [225, .3, .011]],
    s3: [[42, .9, .04], [66, .8, .032], [98, .45, .022]], s4: [[44, .9, .036], [70, .8, .028], [102, .45, .02]], g: { s1: .62, a2: .6, p2: .48, s3: .42, s4: .44 },
    band: { as: [[110, 420, 1]], mr: [[200, 650, 1]], ar: [[320, 850, 1]], ms: [[42, 125, 1]] }, mg: { as: .17, mr: .17, ar: .17, ms: .17 }, floor: 0 },
  real: { s1: [[25, .9, .05], [36, 1, .045], [50, .6, .035], [70, .28, .025], [100, .1, .016]], a2: [[30, .85, .035], [43, .9, .03], [60, .42, .022], [85, .15, .016], [120, .04, .012]], p2: [[28, .85, .034], [40, .9, .029], [56, .42, .021], [80, .15, .016], [112, .04, .012]],
    s3: [[24, .9, .045], [36, .8, .035], [52, .4, .025]], s4: [[25, .9, .04], [38, .8, .03], [55, .4, .022]], g: { s1: .62, a2: .62, p2: .5, s3: .3, s4: .3 },
    band: { as: [[42, 115, 1], [110, 330, .16]], mr: [[40, 110, 1], [110, 240, .14]], ar: [[110, 380, 1]], ms: [[28, 80, 1]] }, mg: { as: .1, mr: .08, ar: .02, ms: .02 }, floor: .01, floorBand: [[25, 70, 1], [70, 260, .5]] } };
let SOFT = 0; // 1 = slow, rounded start (real tuning); every thump also fades out, so it never ends in a click
const CB = [[24, 44], [46, 68], [72, 106], [112, 155], [165, 232], [245, 340]]; // the six noise bands (Hz) of the fitted tuning
const FIT = { // loudness of each band, fitted so that the measured level in every band matches the recordings (AS, MR, background); AR and MS sit about 5 dB above the background
  floor: [0.0113, 0.0027, 0.0022, 0.0001, 0.0009, 0.0001],
  as: [0.0197, 0.0217, 0.0048, 0.0004, 0.0005, 0.0],
  mr: [0.0454, 0.0647, 0.0024, 0.0038, 0.0019, 0.0],
  ar: [0.0089, 0.007, 0.0026, 0.0005, 0.001, 0.0],
  ms: [0.0601, 0.0117, 0.0015, 0.0, 0.0, 0.0] };
for (const k in FIT) { const n = Math.hypot(...FIT[k]), b = CB.map((c, j) => [c[0], c[1], FIT[k][j] / n]).filter(c => c[2] > 0); if (k === 'floor') { TUNE.real.floor = n; TUNE.real.floorBand = b; } else { TUNE.real.mg[k] = n; TUNE.real.band[k] = b; } }
const thump = (buf, t0, parts, dur, gain, seed) => { const a = Math.round(t0 * SR); for (let i = 0; i < dur * SR; i++) { const k = a + i; if (k < 0 || k >= buf.length) continue; const t = i / SR; let v = 0;
  parts.forEach(([f, g, d], j) => { v += g * Math.exp(-t / d) * Math.sin(2 * Math.PI * f * t + j * 1.7 + seed); }); const up = SOFT ? .5 - .5 * Math.cos(Math.PI * Math.min(1, t / .014)) : Math.min(1, t / .006); buf[k] += gain * up * Math.min(1, (dur - t) / .03) * v; } };
function noise(n, seed = 7) { let s = seed; const o = new Float32Array(n); for (let i = 0; i < n; i++) { s = (s * 1664525 + 1013904223) >>> 0; o[i] = s / 2147483648 - 1; } return o; }
function band(x, lo, hi) { // two-pole high-pass then low-pass, twice (more passes for the real tuning)
  const pass = (y, f, hp) => { const w = 2 * Math.PI * f / SR, c = Math.cos(w), al = Math.sin(w) / 1.414, a0 = 1 + al, b1 = hp ? -(1 + c) : 1 - c, b0 = Math.abs(b1) / 2, a1 = -2 * c, a2 = 1 - al; let x1 = 0, x2 = 0, y1 = 0, y2 = 0; const o = new Float32Array(y.length);
    for (let i = 0; i < y.length; i++) { const v = (b0 * y[i] + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2) / a0; x2 = x1; x1 = y[i]; y2 = y1; y1 = v; o[i] = v; } return o; };
  const y = pass(pass(pass(pass(x, lo, 1), lo, 1), hi, 0), hi, 0); return SOFT ? pass(pass(pass(y, hi, 0), hi, 0), lo, 1) : y; } // real tuning: steeper edges, as measured
/** Sum of noise bands, each [low, high, weight], every band at equal loudness before its weight. */
function mix(n, seed, parts) { const o = new Float32Array(n); parts.forEach(([lo, hi, w], j) => { const x = band(noise(n, seed + 31 * j), lo, hi); let r = 0; for (const v of x) r += v * v; r = Math.sqrt(r / n); for (let i = 0; i < n; i++) o[i] += x[i] / r * w; }); return o; }
/** Murmur loudness over one beat, per kind, 0..1. */
export function envelopes(s) { const e = { as: null, mr: null, ar: null, ms: null }, N = s.n, q = s.params, mk = f => { const a = new Float32Array(N); let any = 0; for (let i = 0; i < N; i++) { a[i] = f(i); if (a[i] > .01) any = 1; } return any ? a : null; };
  const sp = d => Math.sqrt(Math.max(0, d) / 4), cl = (v, a, b) => Math.max(0, Math.min(1, (v - a) / (b - a)));
  if (q.avArea < 2) e.as = mk(i => s.qa[i] > 0 ? cl(sp(s.lv[i] - s.ao[i]), 1.2, 4.6) ** 1.5 : 0);
  if (q.mvLeak > 0) e.mr = mk(i => s.qm[i] < 0 ? cl(sp(s.lv[i] - s.la[i]), 1.5, 4.8) * .8 * Math.min(1, q.mvLeak / .3) : 0);
  if (q.avLeak > 0) e.ar = mk(i => s.qa[i] < 0 ? cl(sp(s.ao[i] - s.lv[i]), 1.4, 4.4) ** 1.8 * .85 * Math.min(1, q.avLeak / .25) : 0);
  if (q.mvArea < 2) e.ms = mk(i => s.qm[i] > 0 ? cl(sp(s.la[i] - s.lv[i]), .7, 2.6) ** 1.2 * .95 : 0);
  return e; }
/** Four beats. o: {site, split:'none'|'breath'|'in', s3, s4, slow}. Returns {pcm, beats:[start], dur, events}. */
export function render(s, o = {}) { const G = SITES[o.site || 'mitral'], P = TUNE[o.real ? 'real' : 'clear'], k = o.slow || 1, B = (SOFT = o.real ? 1 : 0, 4), dur = s.T * k * B, n = Math.round(dur * SR), pcm = new Float32Array(n), ev = [];
  const E = envelopes(s), stiff = s.params.avArea < 1.2 ? .55 : 1; // a stiff aortic valve closes more softly
  const add = (kind, t, f) => { ev.push({ kind, t }); f(); };
  for (let b = 0; b < B; b++) { const t0 = b * s.T * k, wide = o.split === 'in' ? 1 : o.split === 'breath' ? (b < 2 ? 1 : 0) : 0;
    const loud1 = s.params.mvArea < 2 ? 1.35 : 1;
    add('s1', t0 + s.mc * k, () => thump(pcm, t0 + s.mc * k, P.s1, .16, P.g.s1 * G.s1 * loud1, 0));
    add('a2', t0 + s.ac * k, () => thump(pcm, t0 + s.ac * k, P.a2, .11, P.g.a2 * G.a2 * stiff, .4));
    const p = t0 + (s.ac + (wide ? .055 : .012)) * k; add('p2', p, () => thump(pcm, p, P.p2, .1, P.g.p2 * G.p2, .9));
    if (o.s3) { const t = t0 + (s.fill + .03) * k; add('s3', t, () => thump(pcm, t, P.s3, .14, P.g.s3 * G.s3, .2)); }
    if (o.s4) { const t = t0 + s.kick * k; add('s4', t, () => thump(pcm, t, P.s4, .12, P.g.s4 * G.s4, .6)); } }
  for (const m in E) if (E[m] && G[m] > 0) { const x = mix(n, 11 + m.charCodeAt(0), P.band[m]); let r = 0; for (const v of x) r += v * v; r = Math.sqrt(r / n);
    for (let i = 0; i < n; i++) { const f = (i / SR / k % s.T) / s.dt, j = Math.floor(f), a = E[m][j % s.n], c = E[m][(j + 1) % s.n]; pcm[i] += x[i] / r * P.mg[m] * G[m] * (a + (c - a) * (f - j)); } }
  if (P.floor) { const x = mix(n, 5, P.floorBand); let r = 0; for (const v of x) r += v * v; r = Math.sqrt(r / n); for (let i = 0; i < n; i++) pcm[i] += x[i] / r * P.floor; } // room and chest noise, as in a real recording
  for (let i = 0; i < n; i++) pcm[i] = Math.tanh(1.25 * pcm[i]) * .9; return { pcm, dur, beat: s.T * k, events: ev.sort((a, b) => a.t - b.t), env: E }; }
