/**
 * Where the mouth shapes go on the sound. Pure: no page and no audio objects
 * (it is given the decoded samples as a Float32Array).
 *
 *   analyseSpeech   from the decoded sound: loudness curve, real start and end
 *                   of speech, and the pauses;
 *   guessTiming     for a voice with no measured timing (generated voice): the
 *                   shapes guessed from the letters (lipsync-ar.mjs) placed on
 *                   the speech, phrase by phrase between the pauses, never over
 *                   silence;
 *   planReply       for measured timing (recorded voice): where each file and
 *                   its shapes start when several files are played one after
 *                   another, and the correction when the browser decodes a
 *                   different length than the timing file says (MP3 padding).
 *
 * All times are milliseconds.
 */

export const STEP_MS = 10;            // one loudness value every 10 ms
const WINDOW_MS = 20;
const SPEECH_LEVEL = 0.07;            // of the loud level of this sound: above it is speech
const MIN_PAUSE_MS = 180;             // a silence shorter than this is inside a word (ب ت ك...)
const MIN_SPEECH_MS = 70;             // a sound shorter than this between silences is a click
export const PADDING_LIMIT_MS = 30;   // decoded length may differ this much from the timing file
const WORD_GAP = 0.25;                // relative length between two words of a phrase
const PHRASE_MARKS = /[،,.؟?!؛;:…\n]+/;

/**
 * @param {Float32Array} samples one channel of the decoded sound
 * @param {number} sampleRate
 * @return {{stepMs, env: Float32Array, durationMs, speechStart, speechEnd,
 *           pauses: number[][], stretches: number[][]}}
 *   env = loudness 0..1 for every STEP_MS (1 = the loud parts of this sound);
 *   stretches = the pieces of speech between the pauses.
 */
export function analyseSpeech(samples, sampleRate) {
  const durationMs = samples.length / sampleRate * 1000;
  const hop = Math.max(1, Math.round(sampleRate * STEP_MS / 1000));
  const win = Math.max(hop, Math.round(sampleRate * WINDOW_MS / 1000));
  const n = Math.max(1, Math.ceil(samples.length / hop));
  const rms = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const from = Math.max(0, i * hop - ((win - hop) >> 1));
    const to = Math.min(samples.length, from + win);
    let sum = 0;
    for (let k = from; k < to; k++) sum += samples[k] * samples[k];
    rms[i] = to > from ? Math.sqrt(sum / (to - from)) : 0;
  }
  // The loud level: the 95th percentile, so one click does not set the scale.
  const sorted = Float32Array.from(rms).sort();
  const loud = sorted[Math.min(n - 1, Math.floor(n * 0.95))];
  const env = new Float32Array(n);
  if (loud > 1e-5) {
    for (let i = 0; i < n; i++) {
      const a = rms[Math.max(0, i - 1)], b = rms[i], c = rms[Math.min(n - 1, i + 1)];
      env[i] = Math.min(1, (a + 2 * b + c) / (4 * loud));
    }
  }
  // Speech or silence for every step, then runs of each.
  const runs = [];                                 // [fromStep, toStep, isSpeech]
  for (let i = 0; i < n; i++) {
    const speech = env[i] > SPEECH_LEVEL;
    const last = runs[runs.length - 1];
    if (last && last[2] === speech) last[1] = i + 1; else runs.push([i, i + 1, speech]);
  }
  const ms = (steps) => steps * STEP_MS;
  // A very short sound between silences is not speech; a short silence is not a pause.
  const merged = [];
  const push = (r) => {
    const last = merged[merged.length - 1];
    if (last && last[2] === r[2]) last[1] = r[1]; else merged.push(r.slice());
  };
  for (const r of runs) push(r[2] && ms(r[1] - r[0]) < MIN_SPEECH_MS ? [r[0], r[1], false] : r);
  const kept = merged.splice(0);
  kept.forEach((r, i) => {
    const inside = i > 0 && i < kept.length - 1;
    push(!r[2] && inside && ms(r[1] - r[0]) < MIN_PAUSE_MS ? [r[0], r[1], true] : r);
  });
  const stretches = merged.filter((r) => r[2])
    .map((r) => [ms(r[0]), Math.min(durationMs, ms(r[1]))]);
  const pauses = [];
  for (let i = 1; i < stretches.length; i++) pauses.push([stretches[i - 1][1], stretches[i][0]]);
  return {
    stepMs: STEP_MS, env, durationMs,
    speechStart: stretches.length ? stretches[0][0] : 0,
    speechEnd: stretches.length ? stretches[stretches.length - 1][1] : 0,
    pauses, stretches,
  };
}

/** The phrases of a text: the pieces between punctuation marks. */
export function splitPhrases(text) {
  return String(text || '').split(PHRASE_MARKS).map((p) => p.trim()).filter(Boolean);
}

/** The shapes of one phrase with relative times (length 1 = an average sound). */
function phraseShapes(phrase, lipAr) {
  const out = { visemes: [], starts: [], lengths: [], levels: [], words: [], total: 0 };
  let t = 0;
  for (const raw of phrase.split(/\s+/)) {
    const val = lipAr.wordsToVisemes(lipAr.preProcessText(raw));
    const n = val.visemes.length;
    if (!n) continue;
    if (out.visemes.length) t += WORD_GAP;
    const from = out.visemes.length;
    for (let j = 0; j < n; j++) {
      out.visemes.push(val.visemes[j]);
      out.starts.push(t + val.times[j]);
      out.lengths.push(val.durations[j]);
      out.levels.push(val.levels ? val.levels[j] : 1);
    }
    t += val.times[n - 1] + val.durations[n - 1];
    out.words.push([from, out.visemes.length]);
  }
  out.total = t;
  return out;
}

/**
 * Timing guessed from the text and the sound.
 *
 * @param {string} text            what is spoken
 * @param analysis                 from analyseSpeech()
 * @param lipAr                    a LipsyncAr
 * @param {{startMs, endMs}[]} [wordWindows] real word times, when the caller has them
 * @return {{visemes, vtimes, vdurations, levels, placed}} placed = 'words' |
 *         'phrases' (one phrase between every two pauses) | 'speech' (spread
 *         over the speech only, because the pauses did not match the phrases)
 */
export function guessTiming(text, analysis, lipAr, wordWindows) {
  const out = { visemes: [], vtimes: [], vdurations: [], levels: [], placed: 'speech' };
  const phrases = splitPhrases(text).map((p) => phraseShapes(p, lipAr)).filter((p) => p.total > 0);
  if (!phrases.length) return out;
  const put = (p, j, start, length) => {
    out.visemes.push(p.visemes[j]); out.vtimes.push(start);
    out.vdurations.push(Math.max(1, length)); out.levels.push(p.levels[j]);
  };
  const words = phrases.reduce((a, p) => a + p.words.length, 0);

  if (wordWindows && wordWindows.length === words) {            // real word times
    out.placed = 'words';
    let w = 0;
    for (const p of phrases) {
      for (const [from, to] of p.words) {
        const win = wordWindows[w++];
        const t0 = p.starts[from], span = p.starts[to - 1] + p.lengths[to - 1] - t0 || 1;
        const scale = Math.max(60, win.endMs - win.startMs) / span;
        for (let j = from; j < to; j++) put(p, j, win.startMs + (p.starts[j] - t0) * scale, p.lengths[j] * scale);
      }
    }
    return out;
  }

  let stretches = analysis && analysis.stretches && analysis.stretches.length
    ? analysis.stretches : [[0, analysis ? analysis.durationMs : 0]];
  if (stretches.length === phrases.length) {                    // one phrase between two pauses
    out.placed = 'phrases';
    phrases.forEach((p, i) => {
      const [from, to] = stretches[i], scale = (to - from) / p.total;
      for (let j = 0; j < p.visemes.length; j++) put(p, j, from + p.starts[j] * scale, p.lengths[j] * scale);
    });
    return out;
  }
  // The pauses do not match the phrases: spread over the speech time only.
  const speech = stretches.reduce((a, s) => a + s[1] - s[0], 0);
  const total = phrases.reduce((a, p) => a + p.total, 0) + WORD_GAP * (phrases.length - 1);
  const scale = speech / total;
  const toTime = (x) => {                 // position in speech time -> position in the sound
    for (const [from, to] of stretches) {
      if (x <= to - from) return [from + x, to];
      x -= to - from;
    }
    const last = stretches[stretches.length - 1];
    return [last[1], last[1]];
  };
  let base = 0;
  for (const p of phrases) {
    for (let j = 0; j < p.visemes.length; j++) {
      const [start, stretchEnd] = toTime((base + p.starts[j]) * scale);
      put(p, j, start, Math.min(p.lengths[j] * scale, stretchEnd - start));   // never over a pause
    }
    base += p.total + WORD_GAP;
  }
  return out;
}

/**
 * Where each sound of a reply starts, and where its shapes start.
 *
 * Several files are played one after another with `gapMs` of silence between
 * them: a file starts after the decoded length of the files before it plus the
 * pauses. Its shapes start at the same place, unless the browser decoded a
 * length that differs from the timing file by more than PADDING_LIMIT_MS (some
 * browsers keep the MP3 padding): then the shapes are moved by the difference
 * between where speech really starts in the decoded sound and where the timing
 * file says it starts.
 *
 * @param {{decodedMs:number, timing?:{duration:number, speech_start:number},
 *          speechStart?:number}[]} parts   speechStart = analyseSpeech().speechStart
 * @param {number} gapMs
 * @return {{audioMs:number[], shapesMs:number[], shiftMs:number[], diffMs:number[], totalMs:number}}
 */
export function planReply(parts, gapMs) {
  const plan = { audioMs: [], shapesMs: [], shiftMs: [], diffMs: [], totalMs: 0 };
  let t = 0;
  parts.forEach((p, i) => {
    if (i) t += gapMs;
    let shift = 0, diff = 0;
    if (p.timing && isFinite(p.timing.duration)) {
      diff = p.decodedMs - p.timing.duration;
      if (Math.abs(diff) > PADDING_LIMIT_MS) {
        const measured = isFinite(p.speechStart) ? p.speechStart - p.timing.speech_start : diff / 2;
        shift = diff > 0 ? Math.max(0, Math.min(diff, measured)) : Math.min(0, Math.max(diff, measured));
      }
    }
    plan.audioMs.push(t); plan.shapesMs.push(t + shift);
    plan.shiftMs.push(shift); plan.diffMs.push(diff);
    t += p.decodedMs;
  });
  plan.totalMs = t;
  return plan;
}

/**
 * One loudness curve for a whole reply from the curves of its sounds.
 * @param {{env: Float32Array}[]} analyses  one per sound (or null)
 * @param {number[]} startsMs               where each sound starts
 * @param {number} totalMs
 */
export function joinLoudness(analyses, startsMs, totalMs) {
  const env = new Float32Array(Math.max(1, Math.ceil(totalMs / STEP_MS) + 1));
  analyses.forEach((a, i) => {
    if (!a) return;
    const at = Math.round(startsMs[i] / STEP_MS);
    for (let k = 0; k < a.env.length && at + k < env.length; k++) env[at + k] = a.env[k];
  });
  return { env, stepMs: STEP_MS };
}
