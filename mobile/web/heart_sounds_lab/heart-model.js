// Left heart as a small set of equations (lumped model). Units: mmHg, mL, s, cm2.
// Ventricle and atrium: time-varying elastance. Aorta: two-element Windkessel. Valves: orifice equation with inertia,
// dP = (Q / (44.3 * area))^2. A narrow valve is a small forward area, a leaking valve is an area that never closes.
// Nothing here is drawn by hand: pressures, flows, closing times and murmur shapes all come out of the solution.
export const NORMAL = { hr: 72, avArea: 3.2, mvArea: 4.8, avLeak: 0, mvLeak: 0, emax: 2.4, stiff: 1, ppv: 9.5, r: 1.05, c: 1.5 };
const hill = (t, T) => { // normalised activation of the ventricle, 0..1
  const a = 0.235 * Math.sqrt(T / 0.833), b = 0.42 * Math.sqrt(T / 0.833);
  const x = Math.pow(t / a, 1.9), y = Math.pow(t / b, 21.9); return 1.555 * (x / (1 + x)) * (1 / (1 + y)); };
export function simulate(p = {}, beats = 14, dt = 0.0005) {
  const o = { ...NORMAL, ...p }, T = 60 / o.hr, n = Math.round(T / dt), PQ = 0.14;
  let Vv = 125, Va = 55, Pa = 85, Qm = 0, Qa = 0;
  const L = 0.0006, out = {}; for (const k of ['lv', 'la', 'ao', 'qm', 'qa', 'v']) out[k] = new Float32Array(n);
  for (let b = 0; b < beats; b++) for (let i = 0; i < n; i++) {
    const t = i * dt, e = hill(t, T), ta = ((t + PQ) % T); // atrium contracts PQ before the ventricle
    const ea = ta < 0.17 ? Math.sin(Math.PI * ta / 0.17) ** 2 : 0;
    const passive = 0.9 * o.stiff * (Math.exp(0.021 * (Vv - 12)) - 1) * 1.05;
    const Pv = Math.max(-2, (1 - e) * passive + e * o.emax * (Vv - 8)), Pl = (0.13 + 0.17 * ea) * (Va - 6) + 0.6;
    const flow = (Q, dP, fwd, leak) => { const A = (Q > 0 || (Q === 0 && dP > 0)) ? fwd : leak; if (A <= 0) return 0;
      const B = 1 / (44.3 * A) ** 2; let q = Q; // implicit step for the quadratic loss
      q = (Q + dt / L * dP) / (1 + dt / L * (B * Math.abs(Q) + 0.002)); if (Q > 0 && q < 0 && leak <= 0) q = 0; if (Q <= 0 && q < 0 && leak <= 0) q = 0; return q; };
    Qm = flow(Qm, Pl - Pv, o.mvArea, o.mvLeak); Qa = flow(Qa, Pv - Pa, o.avArea, o.avLeak);
    Vv += dt * (Qm - Qa); Va += dt * ((o.ppv - Pl) / 0.028 - Qm); Pa += dt * (Qa - (Pa - 4) / o.r) / o.c;
    if (b === beats - 1) { out.lv[i] = Pv; out.la[i] = Pl; out.ao[i] = Pa; out.qm[i] = Qm; out.qa[i] = Qa; out.v[i] = Vv; }
  }
  // Events: a valve closes when forward flow through it ends.
  const last = (q, from, to) => { for (let i = to; i > from; i--) if (q[i] <= 0 && q[i - 1] > 0) return i * dt; return null; };
  const max = a => a.reduce((m, x) => Math.max(m, x), -1e9), min = a => a.reduce((m, x) => Math.min(m, x), 1e9);
  let mc = last(out.qm, 0, Math.round(0.16 / dt)); if (mc === null) mc = 0.02;
  const ac = last(out.qa, Math.round(0.12 / dt), n - 1), mo = (() => { for (let i = Math.round((ac || .3) / dt); i < n; i++) if (out.qm[i] > 5) return i * dt; return null; })();
  const aoOpen = (() => { for (let i = Math.round(mc / dt); i < n; i++) if (out.qa[i] > 5) return i * dt; return null; })();
  let ef = 0, pk = 0; for (let i = Math.round((mo || .4) / dt); i < Math.round(((mo || .4) + .25) / dt) && i < n; i++) if (out.qm[i] > pk) { pk = out.qm[i]; ef = i * dt; }
  const sv = max(out.v) - min(out.v); let grad = 0, gn = 0; for (let i = 0; i < n; i++) if (out.qa[i] > 5) { grad += out.lv[i] - out.ao[i]; gn++; }
  let mg = 0, mn = 0; for (let i = 0; i < n; i++) if (out.qm[i] > 2) { mg += out.la[i] - out.lv[i]; mn++; }
  let rm = 0, ra = 0; for (let i = 0; i < n; i++) { if (out.qm[i] < 0) rm -= out.qm[i] * dt; if (out.qa[i] < 0) ra -= out.qa[i] * dt; }
  return { T, dt, n, ...out, mc, ac, mo, ao1: aoOpen, fill: ef, kick: T - PQ + 0.09, sys: max(out.ao), dia: min(out.ao), lvMax: max(out.lv), laMean: out.la.reduce((s, x) => s + x, 0) / n, edv: max(out.v), esv: min(out.v), sv, avGrad: grad / (gn || 1), mvGrad: mg / (mn || 1), regM: rm, regA: ra, params: o };
}
export const CASES = {
  normal: {}, as: { avArea: 0.75, emax: 4.2, stiff: 1.15 }, mr: { mvLeak: 0.38, ppv: 15 }, ar: { avLeak: 0.32, ppv: 12, r: 0.85 }, ms: { mvArea: 1.0, ppv: 20 },
};
