/**
 * Lip driver: turns a list of mouth shapes with times into the weight of every
 * shape at any moment of the sound. Pure (no page, no audio, no three.js), so
 * the station, the test page and the node tests use the same code.
 *
 * Input is the format TalkingHead uses for ready visemes: `visemes` (Oculus
 * names), `vtimes` and `vdurations` in MILLISECONDS from the start of the
 * sound. The caller asks `at(positionMs)` on every frame with the position of
 * the AUDIO clock, so the mouth cannot drift away from the sound.
 *
 * How it moves:
 *   - every shape starts to form TUNE.leadMs before its sound and fades into
 *     the next one; the mouth does not close between two sounds;
 *   - ب م (PP) and ف (FF) always reach full strength and stay for at least
 *     TUNE.closeHoldMs, with every other shape at zero, however short they are;
 *   - any other consonant shorter than TUNE.weakUnderMs is weak;
 *   - in a silent gap longer than TUNE.gapRestMs the mouth rests closed;
 *   - vowels open less when the voice is quiet (optional loudness curve);
 *   - for guessed timing the jaw also follows the loudness a little.
 *
 * `at()` writes into one Float32Array made once: nothing is created per frame.
 */

// ---------------------------------------------------------------------------
// TUNE BY EYE. One row per mouth shape: [strength of the shape, extra jawOpen].
// Measured on the avatars: aa at 0.5 opens the lips about 9 mm, at 1.0 about
// 14 mm; PP closes fully only near 1.0. The vowel rows were tuned by eye on
// 2027-01-01 (0.62 to 0.75); the consonants stay around 0.3. With this table
// the widest opening in a line is about 13 mm (the old code: 26 mm).
// Try other numbers live on the test page (C:\dev\tasks\lipsync), then write
// the ones you keep here.
// ---------------------------------------------------------------------------
export const STRENGTH = {
  //     shape  jaw
  aa:  [0.75, 0.12],
  E:   [0.62, 0.08],
  I:   [0.65, 0.08],
  O:   [0.62, 0.06],
  U:   [0.70, 0.02],
  PP:  [1.00, 0.00],     // ب م: lips shut
  FF:  [0.90, 0.00],     // ف: lower lip on the teeth
  TH:  [0.30, 0.00],
  DD:  [0.30, 0.00],
  kk:  [0.25, 0.00],
  CH:  [0.30, 0.00],
  SS:  [0.35, 0.00],
  nn:  [0.30, 0.00],
  RR:  [0.30, 0.00],
  sil: [0.00, 0.00],
};

export const TUNE = {
  leadMs: 70,         // a shape starts to form this long before its sound (60 to 80)
  settleMs: 20,       // and is fully formed this long after its sound starts
  closeHoldMs: 70,    // ب م ف stay shut at least this long
  closeRiseMs: 35,    // the least time the lips get to shut
  weakUnderMs: 60,    // other consonants shorter than this are weak...
  weakFactor: 0.5,    // ...by this much
  gapRestMs: 140,     // a silent gap longer than this: the mouth rests closed
  restAfterMs: 90,    // time to close after the last sound before a gap
  releaseMs: 120,     // stop, or the student starts talking: closed within this (under 150)
  loudFloor: 0.7,     // opening at the quietest speech, as a share of the table
  silenceLevel: 0.06, // guessed timing only: below this loudness the mouth rests
  guessJaw: 0.08,     // guessed timing only: extra jaw opening at the loudest speech
};

export const SHAPES = ['sil', 'PP', 'FF', 'TH', 'DD', 'kk', 'CH', 'SS', 'nn', 'RR',
                       'aa', 'E', 'I', 'O', 'U'];
/** Morph target names in the order of the output array (15 shapes, then the jaw). */
export const MORPHS = SHAPES.map((s) => 'viseme_' + s).concat('jawOpen');
export const JAW = SHAPES.length;
export const OUT_SIZE = SHAPES.length + 1;

const INDEX = Object.fromEntries(SHAPES.map((s, i) => [s, i]));
const REST = INDEX.sil, PP = INDEX.PP, FF = INDEX.FF;
const isClosure = (k) => k === PP || k === FF;
const isVowel = (k) => k >= INDEX.aa;
const MIN_FADE_MS = 15;

/**
 * Prepares a list of shapes for playing. Done once for each reply.
 *
 * @param {string[]} visemes    Oculus names; unknown names are skipped
 * @param {number[]} vtimes     start of each shape, ms
 * @param {number[]} vdurations length of each shape, ms
 * @param {number[]} [levels]   optional strength of each shape, 0 to 1 (guessed text)
 * @return the track for LipDriver.load()
 */
export function compileTrack(visemes, vtimes, vdurations, levels) {
  // 1) The sounds, with two same lip closures in a row as one.
  const S = [], E = [], K = [], P = [];
  for (let i = 0; i < visemes.length; i++) {
    const k = INDEX[visemes[i]];
    const s = +vtimes[i], d = +vdurations[i];
    if (k === undefined || k === REST || !(d > 0) || !isFinite(s)) continue;
    const last = K.length - 1;
    if (last >= 0 && isClosure(k) && K[last] === k && s - E[last] <= TUNE.gapRestMs) {
      E[last] = Math.max(E[last], s + d);
      continue;
    }
    let peak = levels ? Math.max(0, Math.min(1, +levels[i])) : 1;
    if (!isClosure(k) && !isVowel(k) && d < TUNE.weakUnderMs) peak *= TUNE.weakFactor;
    S.push(s); E.push(s + d); K.push(k); P.push(peak);
  }

  // 2) Key times. Entry i is fully formed from a[i] to b[i]; between b[i] and
  //    a[i+1] it fades into the next entry. Rest entries stand for silence.
  const a = [], b = [], shape = [], peak = [], closure = [];
  const add = (from, to, k, p) => { a.push(from); b.push(to); shape.push(k); peak.push(p); closure.push(isClosure(k) ? 1 : 0); };
  add(-Infinity, S.length ? S[0] - TUNE.leadMs : Infinity, REST, 0);
  for (let i = 0; i < S.length; i++) {
    const d = E[i] - S[i];
    const more = i + 1 < S.length;
    const joined = more && S[i + 1] - E[i] <= TUNE.gapRestMs;
    if (isClosure(K[i])) {
      const half = Math.max(TUNE.closeHoldMs, d) / 2, mid = S[i] + d / 2;
      add(mid - half, mid + half, K[i], P[i]);
    } else {
      const from = S[i] + Math.min(TUNE.settleMs, d / 4);
      add(from, Math.max(from, joined ? S[i + 1] - TUNE.leadMs : E[i]), K[i], P[i]);
    }
    if (!joined) {
      const close = E[i] + TUNE.restAfterMs;
      const open = more ? S[i + 1] - TUNE.leadMs : Infinity;
      add(more ? Math.min(close, (E[i] + open) / 2) : close, open, REST, 0);
    }
  }
  // 3) The lips get time to shut: what comes before a closure gives way.
  for (let i = 1; i < a.length; i++) {
    if (!closure[i]) continue;
    let limit = a[i] - TUNE.closeRiseMs;
    for (let j = i - 1; j > 0 && b[j] > limit; j--) {
      b[j] = limit;
      if (a[j] > b[j]) a[j] = b[j];
      limit = a[j] - MIN_FADE_MS;
    }
  }
  // 4) Times only go forward.
  for (let i = 1; i < a.length; i++) {
    const fade = closure[i - 1] ? TUNE.closeRiseMs : MIN_FADE_MS;   // lips open again
    if (a[i] < b[i - 1] + fade && !closure[i]) a[i] = b[i - 1] + fade;
    if (a[i] < b[i - 1]) a[i] = b[i - 1];
    if (b[i] < a[i]) b[i] = a[i];
  }
  return {
    n: a.length,
    a: Float64Array.from(a), b: Float64Array.from(b),
    shape: Uint8Array.from(shape), peak: Float32Array.from(peak),
    endMs: S.length ? E[E.length - 1] : 0,
  };
}

/**
 * One list of shapes from several sounds played one after another.
 * @param {{timing: {visemes, vtimes, vdurations, levels?}, offsetMs: number}[]} parts
 *        offsetMs = where that sound starts in the whole reply (the sounds
 *        before it plus the pauses, plus any correction of that file)
 */
export function joinTimings(parts) {
  const out = { visemes: [], vtimes: [], vdurations: [], levels: [] };
  for (const { timing, offsetMs } of parts) {
    if (!timing || !timing.visemes) continue;
    for (let i = 0; i < timing.visemes.length; i++) {
      out.visemes.push(timing.visemes[i]);
      out.vtimes.push(timing.vtimes[i] + offsetMs);
      out.vdurations.push(timing.vdurations[i]);
      out.levels.push(timing.levels ? timing.levels[i] : 1);
    }
  }
  return out;
}

const smooth = (x) => (x <= 0 ? 0 : x >= 1 ? 1 : x * x * (3 - 2 * x));

export class LipDriver {
  constructor() {
    this.out = new Float32Array(OUT_SIZE);       // the only output array, reused
    this._from = new Float32Array(OUT_SIZE);     // values when a release began
    this._track = null;
    this._env = null; this._envStep = 10; this._gate = false;
    this._j = 0;
    this._releaseAt = -1;
    // The table as flat arrays, read once.
    this._w = new Float32Array(SHAPES.length);
    this._jaw = new Float32Array(SHAPES.length);
    this.readTable();
  }

  /** Reads STRENGTH again (after changing it by hand, as the test page does). */
  readTable() {
    for (let k = 0; k < SHAPES.length; k++) {
      const row = STRENGTH[SHAPES[k]];
      this._w[k] = row[0]; this._jaw[k] = row[1];
    }
  }

  /**
   * @param track    from compileTrack()
   * @param loudness optional { env: Float32Array of 0..1, stepMs } over the same time line
   * @param gate     true for guessed timing: in silence the mouth rests closed
   */
  load(track, loudness, gate) {
    this._track = track;
    this._env = loudness ? loudness.env : null;
    this._envStep = loudness ? loudness.stepMs : 10;
    this._gate = !!gate;
    this._j = 0;
    this._releaseAt = -1;
    this.out.fill(0);
  }

  get loaded() { return !!this._track; }

  _loud(t) {
    const env = this._env;
    if (!env) return 1;
    const x = t / this._envStep;
    if (x <= 0) return env[0];
    const i = x | 0;
    if (i >= env.length - 1) return env[env.length - 1];
    return env[i] + (env[i + 1] - env[i]) * (x - i);
  }

  _add(j, share, gain) {
    const k = this._track.shape[j];
    if (k === REST) return;
    // ب م ف keep their full strength whatever the loudness.
    const v = share * this._track.peak[j] * (k === PP || k === FF ? 1 : gain);
    this.out[k] += this._w[k] * v;
    this.out[JAW] += this._jaw[k] * v;
  }

  /**
   * Weights at a position of the sound, in ms. The answer depends only on the
   * position, so it can be asked in any order (slow motion, picture strips).
   * @return {Float32Array} this.out: 15 shapes in the order of SHAPES, then the jaw
   */
  at(posMs) {
    const out = this.out, tr = this._track;
    for (let i = 0; i < OUT_SIZE; i++) out[i] = 0;
    if (!tr) return out;
    let j = this._j;
    if (j >= tr.n) j = tr.n - 1;
    while (j + 1 < tr.n && posMs >= tr.a[j + 1]) j++;
    while (j > 0 && posMs < tr.a[j]) j--;
    this._j = j;

    let gain = 1, loud = 1, speaking = 1;
    if (this._env) {
      loud = this._loud(posMs);
      gain = TUNE.loudFloor + (1 - TUNE.loudFloor) * loud;
      if (this._gate) { speaking = smooth(loud / TUNE.silenceLevel); gain *= speaking; }
    }
    if (j + 1 >= tr.n || posMs <= tr.b[j]) {
      this._add(j, 1, gain);
    } else {
      const span = tr.a[j + 1] - tr.b[j];
      const x = span > 0 ? smooth((posMs - tr.b[j]) / span) : 1;
      this._add(j, 1 - x, gain);
      this._add(j + 1, x, gain);
    }
    if (this._gate && this._env) {
      // Guessed timing: the jaw also follows the loudness of the voice (the
      // loud part of a syllable is its vowel), so the mouth opens with the
      // sound even where the guess is a little early or late. Never against
      // ب م ف: the more the lips are shutting, the less of it.
      let shut = (this._w[PP] > 0 ? out[PP] / this._w[PP] : 0) + (this._w[FF] > 0 ? out[FF] / this._w[FF] : 0);
      if (shut > 1) shut = 1;
      out[JAW] += TUNE.guessJaw * loud * speaking * (1 - shut);
    }
    return out;
  }

  /** Starts closing the mouth softly from where it is now (stop, interruption). */
  beginRelease(nowMs) {
    this._from.set(this.out);
    this._releaseAt = nowMs;
    this._track = null;
  }

  get releasing() { return this._releaseAt >= 0; }

  /**
   * One frame of the soft close. `nowMs` is the page clock here, because the
   * sound has stopped. Returns true when the mouth is closed.
   */
  releaseStep(nowMs) {
    if (this._releaseAt < 0) return true;
    const left = 1 - smooth((nowMs - this._releaseAt) / TUNE.releaseMs);
    for (let i = 0; i < OUT_SIZE; i++) this.out[i] = this._from[i] * left;
    if (left > 0) return false;
    this._releaseAt = -1;
    return true;
  }
}
