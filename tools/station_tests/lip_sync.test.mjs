// Lip sync of the station: the driver (lip-driver.mjs), the timing
// (lip-timing.mjs), the guess from Arabic letters (lipsync-ar.mjs) and the voice
// player on the audio clock (voice-player.mjs).
//   node --test tools/station_tests/lip_sync.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { STRENGTH, TUNE, SHAPES, MORPHS, JAW, OUT_SIZE, compileTrack, joinTimings,
         LipDriver } from '../../mobile/web/patient_station/lib/lip-driver.mjs';
import { analyseSpeech, splitPhrases, guessTiming, planReply, joinLoudness,
         PADDING_LIMIT_MS } from '../../mobile/web/patient_station/lib/lip-timing.mjs';
import { LipsyncAr } from '../../mobile/web/patient_station/lib/lipsync-ar.mjs';
import { createVoicePlayer, outputDelay, decodeSound } from '../../mobile/web/patient_station/lib/voice-player.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const VOICE = root + 'backend/app/osce/recorded_voice/abu_ahmad/';
const TIMING = JSON.parse(readFileSync(VOICE + 'lipsync.json', 'utf8'));
const STATION = readFileSync(root + 'mobile/web/patient_station/index.html', 'utf8');
const ix = (s) => SHAPES.indexOf(s);
const near = (a, b, eps = 1e-3) => Math.abs(a - b) <= eps;
const driverFor = (visemes, vtimes, vdurations, levels) => {
  const d = new LipDriver();
  d.load(compileTrack(visemes, vtimes, vdurations, levels));
  return d;
};

// ------------------------------ the driver ------------------------------
test('driver: the strength table names every shape, and stays natural', () => {
  assert.equal(SHAPES.length, 15);
  assert.equal(MORPHS.length, OUT_SIZE);
  assert.equal(MORPHS[JAW], 'jawOpen');
  for (const s of SHAPES) assert.ok(Array.isArray(STRENGTH[s]) && STRENGTH[s].length === 2, s);
  for (const v of ['aa', 'E', 'I', 'O', 'U']) {
    assert.ok(STRENGTH[v][0] <= 0.8, v + ': no wide open mouth');
    assert.ok(STRENGTH[v][1] <= 0.15, v + ': jaw');
  }
  assert.ok(STRENGTH.PP[0] >= 0.95 && STRENGTH.FF[0] >= 0.85);
  assert.ok(TUNE.leadMs >= 60 && TUNE.leadMs <= 80);
  assert.ok(TUNE.releaseMs <= 150);
});

test('driver: a shape starts to form before its sound and fades into the next', () => {
  const d = driverFor(['aa', 'I'], [1000, 1200], [200, 200]);
  assert.equal(d.at(1000 - TUNE.leadMs - 5)[ix('aa')], 0, 'nothing earlier than the lead');
  const early = d.at(1000 - TUNE.leadMs / 2)[ix('aa')];
  assert.ok(early > 0.05 && early < STRENGTH.aa[0], 'forming before the sound: ' + early);
  assert.ok(near(d.at(1000 + TUNE.settleMs)[ix('aa')], STRENGTH.aa[0]), 'formed just after the sound starts');
  // Between the two sounds the mouth does not close: one shape fades into the other.
  let least = 1;
  for (let t = 1000 + TUNE.settleMs; t <= 1200 + TUNE.settleMs; t += 2) {
    const o = d.at(t);
    least = Math.min(least, o[ix('aa')] / STRENGTH.aa[0] + o[ix('I')] / STRENGTH.I[0]);
  }
  assert.ok(near(least, 1, 0.01), 'the two shares always add up to one: ' + least);
  assert.ok(d.at(1200 - TUNE.leadMs + 10)[ix('I')] > 0, 'the next shape is forming before its sound');
  assert.ok(near(d.at(1200 + TUNE.settleMs)[ix('I')], STRENGTH.I[0]));
  assert.equal(d.at(1200 + TUNE.settleMs)[ix('aa')], 0);
});

test('driver: lips shut on PP and FF however short, every other shape at zero', () => {
  for (const shape of ['PP', 'FF']) {
    for (const len of [18, 40, 70, 160]) {
      const d = driverFor(['aa', shape, 'aa'], [1000, 1150, 1150 + len], [150, len, 200]);
      const mid = 1150 + len / 2, hold = Math.max(TUNE.closeHoldMs, len);
      for (const t of [mid - hold / 2 + 1, mid, mid + hold / 2 - 1]) {
        const o = d.at(t);
        assert.ok(near(o[ix(shape)], STRENGTH[shape][0]), `${shape} ${len} ms at ${t}: ${o[ix(shape)]}`);
        for (let k = 0; k < OUT_SIZE; k++) if (k !== ix(shape)) assert.equal(o[k], 0, `${shape} ${len} ms: ${MORPHS[k]}`);
      }
    }
  }
});

test('driver: another consonant under 60 ms is weak, a longer one is not', () => {
  const short = driverFor(['aa', 'DD', 'aa'], [0, 200, 240], [200, 40, 200]);
  const long = driverFor(['aa', 'DD', 'aa'], [0, 200, 320], [200, 120, 200]);
  let a = 0, b = 0;
  for (let t = 150; t < 400; t++) { a = Math.max(a, short.at(t)[ix('DD')]); b = Math.max(b, long.at(t)[ix('DD')]); }
  assert.ok(near(a, STRENGTH.DD[0] * TUNE.weakFactor), 'short: ' + a);
  assert.ok(near(b, STRENGTH.DD[0]), 'long: ' + b);
});

test('driver: the mouth rests closed in a pause and after the last sound', () => {
  const d = driverFor(['aa', 'aa'], [0, 1000], [300, 300]);
  for (const t of [300 + TUNE.restAfterMs + 1, 600, 1000 - TUNE.leadMs - 1, 1300 + TUNE.restAfterMs + 1, 5000]) {
    assert.ok(d.at(t).every((v) => v === 0), 'closed at ' + t);
  }
  assert.ok(d.at(1000 - TUNE.leadMs / 2)[ix('aa')] > 0, 'opens again before the next sound');
  assert.ok(new LipDriver().at(100).every((v) => v === 0), 'nothing loaded: closed');
});

test('driver: the answer depends only on the position, and no array is made per frame', () => {
  const f = TIMING.files['01_presenting_complaint.mp3'];
  const d = driverFor(f.visemes, f.vtimes, f.vdurations);
  const out = d.at(0);
  const forward = [];
  for (let t = 0; t <= f.duration; t += 7) { assert.equal(d.at(t), out); forward.push(Array.from(out)); }
  let i = forward.length;
  for (let t = Math.floor(f.duration / 7) * 7; t >= 0; t -= 7) assert.deepEqual(Array.from(d.at(t)), forward[--i], 'backwards at ' + t);
  assert.deepEqual(Array.from(d.at(2345.5)), Array.from(d.at(2345.5)));
});

test('driver: every recorded line, every ب م ف closes; weights stay in range', () => {
  let closures = 0;
  for (const [name, f] of Object.entries(TIMING.files)) {
    const d = driverFor(f.visemes, f.vtimes, f.vdurations);
    for (let t = -100; t <= f.duration + 300; t += 5) {
      const o = d.at(t);
      for (let k = 0; k < OUT_SIZE; k++) assert.ok(o[k] >= 0 && o[k] <= 1 && Number.isFinite(o[k]), `${name} ${MORPHS[k]} at ${t}`);
    }
    f.visemes.forEach((v, i) => {
      if (v !== 'PP' && v !== 'FF') return;
      closures++;
      const o = d.at(f.vtimes[i] + f.vdurations[i] / 2);
      assert.ok(near(o[ix(v)], STRENGTH[v][0]), `${name} ${v} at ${f.vtimes[i]}: ${o[ix(v)]}`);
      assert.equal(o[JAW], 0, name);
      for (const s of ['aa', 'E', 'I', 'O', 'U']) assert.equal(o[ix(s)], 0, `${name} ${s} during ${v} at ${f.vtimes[i]}`);
    });
    assert.ok(d.at(f.duration + 400).every((x) => x === 0), name + ': closed after the line');
  }
  assert.ok(closures > 200, 'closures checked: ' + closures);
});

test('driver: quiet speech opens less, lips still shut fully; guessed timing rests in silence', () => {
  const track = compileTrack(['aa', 'PP', 'aa'], [0, 300, 400], [300, 100, 300]);
  const env = new Float32Array(100).fill(1);
  for (let i = 0; i < 20; i++) env[i] = 0.2;                 // the first 200 ms are quiet
  for (let i = 50; i < 70; i++) env[i] = 0;                  // 500 to 700 ms: silence
  const d = new LipDriver();
  d.load(track, { env, stepMs: 10 }, false);
  assert.ok(near(d.at(100)[ix('aa')], STRENGTH.aa[0] * (TUNE.loudFloor + (1 - TUNE.loudFloor) * 0.2)));
  assert.ok(near(d.at(350)[ix('PP')], STRENGTH.PP[0]), 'PP does not depend on loudness');
  assert.ok(near(d.at(600)[ix('aa')], STRENGTH.aa[0] * TUNE.loudFloor), 'measured timing: not gated');
  d.load(track, { env, stepMs: 10 }, true);
  assert.equal(d.at(600)[ix('aa')], 0, 'guessed timing: silence closes the mouth');
  assert.ok(d.at(450)[ix('aa')] > 0);
});

test('driver: a stop closes the mouth softly, and fully within 150 ms', () => {
  const d = driverFor(['aa'], [0], [1000]);
  const open = d.at(500)[ix('aa')];
  assert.ok(open > 0);
  d.beginRelease(10000);
  assert.ok(d.releasing);
  assert.equal(d.releaseStep(10000), false);
  assert.ok(near(d.out[ix('aa')], open));
  assert.equal(d.releaseStep(10000 + TUNE.releaseMs / 2), false);
  assert.ok(d.out[ix('aa')] > 0 && d.out[ix('aa')] < open, 'half way: ' + d.out[ix('aa')]);
  assert.equal(d.releaseStep(10150), true);
  assert.ok(d.out.every((v) => v === 0));
  assert.equal(d.releasing, false);
});

test('driver: joined files, each one shifted by the sound before it plus the pause', () => {
  const a = { visemes: ['aa'], vtimes: [100], vdurations: [200] };
  const b = { visemes: ['PP', 'I'], vtimes: [50, 150], vdurations: [100, 200], levels: [1, 0.5] };
  const j = joinTimings([{ timing: a, offsetMs: 0 }, { timing: b, offsetMs: 1300 }, { timing: null, offsetMs: 2000 }]);
  assert.deepEqual(j.visemes, ['aa', 'PP', 'I']);
  assert.deepEqual(j.vtimes, [100, 1350, 1450]);
  assert.deepEqual(j.vdurations, [200, 100, 200]);
  assert.deepEqual(j.levels, [1, 1, 0.5]);
  const d = driverFor(j.visemes, j.vtimes, j.vdurations, j.levels);
  assert.ok(d.at(700).every((v) => v === 0), 'closed in the pause between the files');
  assert.ok(near(d.at(1400)[ix('PP')], STRENGTH.PP[0]));
});

// ------------------------------ the timing ------------------------------
function tone(ms, rate = 16000, amp = 0.5) {
  const n = Math.round(ms * rate / 1000), out = new Float32Array(n);
  for (let i = 0; i < n; i++) out[i] = amp * Math.sin(2 * Math.PI * 180 * i / rate);
  return out;
}
function sound(parts, rate = 16000) {            // [[ms, amplitude], ...]
  const pieces = parts.map(([ms, amp]) => (amp ? tone(ms, rate, amp) : new Float32Array(Math.round(ms * rate / 1000))));
  const out = new Float32Array(pieces.reduce((a, p) => a + p.length, 0));
  let at = 0;
  for (const p of pieces) { out.set(p, at); at += p.length; }
  return out;
}

test('timing: start and end of speech and the pauses come from the sound', () => {
  const a = analyseSpeech(sound([[100, 0], [500, 0.5], [400, 0], [600, 0.4], [200, 0]]), 16000);
  assert.ok(near(a.durationMs, 1800, 1));
  assert.ok(Math.abs(a.speechStart - 100) <= 20, 'start ' + a.speechStart);
  assert.ok(Math.abs(a.speechEnd - 1600) <= 20, 'end ' + a.speechEnd);
  assert.equal(a.pauses.length, 1);
  assert.ok(Math.abs(a.pauses[0][0] - 600) <= 20 && Math.abs(a.pauses[0][1] - 1000) <= 20, String(a.pauses[0]));
  assert.equal(a.stretches.length, 2);
  assert.ok(a.env[30] > 0.8 && a.env[80] === 0, 'loud in speech, zero in silence');
  assert.ok(a.env[120] < a.env[30], 'the quieter part is lower');
});

test('timing: a short silence inside a word is not a pause; a click is not speech', () => {
  const a = analyseSpeech(sound([[300, 0.5], [90, 0], [300, 0.5], [300, 0], [20, 0.5], [300, 0]]), 16000);
  assert.equal(a.pauses.length, 0);
  assert.equal(a.stretches.length, 1);
  assert.ok(Math.abs(a.speechEnd - 690) <= 20, 'end ' + a.speechEnd);
  const silent = analyseSpeech(new Float32Array(16000), 16000);
  assert.equal(silent.stretches.length, 0);
  assert.ok(silent.env.every((v) => v === 0));
});

test('timing: each phrase goes between the matching pauses', () => {
  const lipAr = new LipsyncAr();
  assert.deepEqual(splitPhrases('آه، شوي. من يومين؟'), ['آه', 'شوي', 'من يومين']);
  const a = analyseSpeech(sound([[100, 0], [500, 0.5], [400, 0], [600, 0.5], [200, 0]]), 16000);
  const g = guessTiming('بلّش فجأة، قبل ساعة.', a, lipAr);
  assert.equal(g.placed, 'phrases');
  const firstOfSecond = g.vtimes.findIndex((t) => t >= a.stretches[1][0]);
  assert.ok(firstOfSecond > 0);
  g.vtimes.forEach((t, i) => {
    const s = a.stretches[i < firstOfSecond ? 0 : 1];
    assert.ok(t >= s[0] - 0.001 && t + g.vdurations[i] <= s[1] + 0.001, `shape ${i} inside its phrase`);
  });
  assert.ok(near(g.vtimes[0], a.stretches[0][0]), 'starts where speech starts, not at 0');
  assert.equal(g.visemes.length, g.levels.length);
});

test('timing: when the pauses do not match, spread over speech only, never over silence', () => {
  const lipAr = new LipsyncAr();
  const a = analyseSpeech(sound([[100, 0], [500, 0.5], [400, 0], [600, 0.5], [200, 0]]), 16000);
  const g = guessTiming('آه، بلّش فجأة، قبل ساعة.', a, lipAr);          // three phrases, two pieces of speech
  assert.equal(g.placed, 'speech');
  const [p0, p1] = a.pauses[0];
  g.vtimes.forEach((t, i) => {
    assert.ok(!(t > p0 + 0.001 && t < p1 - 0.001), `shape ${i} starts in the pause`);
    assert.ok(!(t <= p0 && t + g.vdurations[i] > p0 + 0.001), `shape ${i} runs into the pause`);
    assert.ok(t >= a.speechStart - 0.001 && t + g.vdurations[i] <= a.speechEnd + 0.001);
  });
  assert.ok(g.vtimes.some((t) => t >= p1 - 0.001), 'the second piece of speech is used');
  assert.equal(guessTiming('', a, lipAr).visemes.length, 0);
});

test('timing: real word times are used when the caller has them', () => {
  const lipAr = new LipsyncAr();
  const g = guessTiming('في بيت', null, lipAr, [{ startMs: 100, endMs: 300 }, { startMs: 700, endMs: 1000 }]);
  assert.equal(g.placed, 'words');
  assert.equal(g.vtimes[0], 100);
  assert.ok(g.vtimes.some((t) => t === 700));
  assert.ok(g.vtimes.every((t, i) => t + g.vdurations[i] <= 1000.001));
});

test('timing: files joined with a pause, and the MP3 padding correction', () => {
  const t = (duration, speech_start) => ({ duration, speech_start });
  const same = planReply([{ decodedMs: 5330, timing: t(5330, 80) }, { decodedMs: 2680, timing: t(2680, 60) },
    { decodedMs: 2510, timing: t(2510, 50) }], 300);
  assert.deepEqual(same.audioMs, [0, 5630, 8610]);
  assert.deepEqual(same.shapesMs, [0, 5630, 8610]);
  assert.deepEqual(same.shiftMs, [0, 0, 0]);
  assert.equal(same.totalMs, 11120);
  // Within the limit: nothing is moved.
  assert.equal(planReply([{ decodedMs: 1000 + PADDING_LIMIT_MS, timing: t(1000, 80), speechStart: 110 }], 300).shiftMs[0], 0);
  // The browser kept 52 ms of padding, 26 of them before the speech: shapes move by 26 ms,
  // and the next file starts after the DECODED length.
  const padded = planReply([{ decodedMs: 1052, timing: t(1000, 80), speechStart: 106 },
    { decodedMs: 2000, timing: t(2000, 60), speechStart: 60 }], 300);
  assert.deepEqual(padded.shiftMs, [26, 0]);
  assert.deepEqual(padded.diffMs, [52, 0]);
  assert.deepEqual(padded.audioMs, [0, 1352]);
  assert.deepEqual(padded.shapesMs, [26, 1352]);
  // The shift never exceeds the difference and never goes the wrong way.
  assert.equal(planReply([{ decodedMs: 1052, timing: t(1000, 80), speechStart: 400 }], 0).shiftMs[0], 52);
  assert.equal(planReply([{ decodedMs: 1052, timing: t(1000, 80), speechStart: 20 }], 0).shiftMs[0], 0);
  assert.equal(planReply([{ decodedMs: 1052, timing: t(1000, 80) }], 0).shiftMs[0], 26, 'no measure: half');
  // A sound with no timing (generated voice) has nothing to correct.
  assert.deepEqual(planReply([{ decodedMs: 900 }], 300).shapesMs, [0]);
});

test('timing: one loudness curve for a joined reply', () => {
  const j = joinLoudness([{ env: Float32Array.of(1, 0.5) }, null, { env: Float32Array.of(0.25, 0.75) }], [0, 20, 100], 130);
  assert.equal(j.stepMs, 10);
  assert.deepEqual(Array.from(j.env).slice(0, 12), [1, 0.5, 0, 0, 0, 0, 0, 0, 0, 0, 0.25, 0.75]);
});

// ------------------------------ the guess from letters ------------------------------
const AR = new LipsyncAr();
const shapes = (w) => AR.wordsToVisemes(AR.preProcessText(w));
const guessed = (v) => v.visemes.map((s, i) => (v.levels[i] === 0.55 ? s.toLowerCase() + '~' : s)).join(' ');

test('letters: only a small opening between two consonants, none in a final pair', () => {
  const v = shapes('كتب');
  assert.equal(guessed(v), 'kk aa~ DD PP');
  assert.ok(v.levels[1] < 0.6 && v.durations[1] < 0.6, 'about half a real vowel, and short');
  assert.equal(guessed(shapes('بنت')), 'PP aa~ nn DD');
  assert.equal(guessed(shapes('قلب')), 'kk aa~ nn PP');
  assert.equal(guessed(shapes('من')), 'PP aa~ nn', 'two letters: the opening stays');
  assert.equal(guessed(shapes('منتظر')), 'PP aa~ nn DD aa~ TH RR', 'نت is a common pair; ظر ends the word');
});

test('letters: no opening is guessed after a shadda; the doubled letter is longer', () => {
  const v = shapes('بلّش');
  assert.equal(guessed(v), 'PP aa~ nn CH');
  assert.ok(v.durations[2] > AR.visemeDurations.nn * 1.5);
});

test('letters: throat letters have no shape, the vowel beside them continues', () => {
  const v = shapes('قاعد');
  assert.equal(guessed(v), 'kk aa DD');
  assert.ok(v.durations[1] > AR.visemeDurations.aa, 'aa continues through ع');
  const h = shapes('حاسس');
  assert.equal(h.visemes[0], 'aa', 'ح gives no shape');
  assert.ok(h.durations[0] > AR.visemeDurations.aa);
  assert.equal(guessed(shapes('عندي')), 'aa~ nn aa~ DD I');
  for (const w of ['حاسس', 'عندي', 'هون', 'سؤال', 'قاعد', 'وجع']) {
    assert.ok(!shapes(w).visemes.includes('kk') || /[كقغخ]/.test(w), w + ': no shape for a throat letter');
  }
  assert.equal(shapes('ك').visemes[0], 'kk', 'ك ق غ خ keep their shape');
});

test('letters: و and ي beside a vowel are short glides, alone they are long vowels', () => {
  const ya = shapes('يا');
  assert.deepEqual(ya.visemes, ['I', 'aa']);
  assert.ok(ya.levels[0] < 1 && ya.durations[0] < AR.visemeDurations.I, 'ي before ا is a glide');
  const wen = shapes('وين');
  assert.deepEqual(wen.visemes, ['U', 'I', 'nn']);
  assert.ok(wen.levels[0] < 1 && wen.levels[1] === 1, 'و starts the word: glide; ي is the long vowel');
  const fi = shapes('في');
  assert.deepEqual(fi.visemes, ['FF', 'I']);
  assert.equal(fi.levels[1], 1);
  assert.deepEqual(shapes('دوا').visemes, ['DD', 'aa~'.slice(0, 2), 'U', 'aa']);
});

test('letters: ة at the end is an open vowel; ى is aa', () => {
  const v = shapes('حساسية');
  assert.equal(v.visemes[v.visemes.length - 1], 'aa');
  assert.ok(v.levels[v.levels.length - 1] >= 0.7);
  assert.ok(!v.visemes.includes('kk'), 'not a throat/velar shape');
  assert.deepEqual(shapes('على').visemes.slice(-2), ['nn', 'aa']);
});

test('letters: ال before a sun letter has no l; before a moon letter it has', () => {
  const sun = shapes('الشمس');
  assert.equal(guessed(sun), 'E CH aa~ PP SS');
  assert.ok(sun.durations[1] > AR.visemeDurations.CH * 1.5, 'the sun letter is held longer');
  assert.equal(guessed(shapes('القلب')), 'E nn kk aa~ nn PP');
  assert.equal(guessed(shapes('بالصدر')), 'PP E SS aa~ DD RR', 'after a one-letter prefix too');
  assert.equal(shapes('الم').visemes[0], 'aa', 'a short word is not treated as the article');
});

test('letters: written diacritics are used instead of the guess', () => {
  const v = shapes('كَتَبَ');
  assert.deepEqual(v.visemes, ['kk', 'aa', 'DD', 'aa', 'PP', 'aa']);
  assert.ok(v.levels[1] > 0.5, 'a written vowel is not the small guess');
  assert.deepEqual(shapes('بْن').visemes, ['PP', 'nn'], 'sukun: no vowel');
  assert.deepEqual(shapes('كتابٌ').visemes.slice(-2), ['U', 'nn'], 'tanwin');
  assert.deepEqual(Object.keys(v).sort(), ['durations', 'levels', 'times', 'visemes', 'words']);
  v.times.forEach((t, i) => { if (i) assert.ok(near(t, v.times[i - 1] + v.durations[i - 1], 1e-9)); });
});

test('letters: every stored patient line and examiner text gives shapes, none unknown', () => {
  const manifest = JSON.parse(readFileSync(VOICE + 'manifest.json', 'utf8'));
  for (const line of manifest.lines) {
    for (const phrase of splitPhrases(line.text)) {
      for (const w of phrase.split(/\s+/)) {
        const v = shapes(w);
        v.visemes.forEach((s, i) => {
          assert.ok(SHAPES.includes(s), `${w}: ${s}`);
          assert.ok(v.durations[i] > 0 && v.levels[i] > 0 && v.levels[i] <= 1, w);
        });
      }
    }
  }
});

// ------------------------------ the voice player ------------------------------
function fakeContext() {
  const ctx = {
    currentTime: 10, baseLatency: 0.01, outputLatency: 0.04, made: [],
    createBufferSource() {
      const s = { buffer: null, playbackRate: { value: 1 }, startedAt: null, stopped: false, connectedTo: null,
        connect(n) { this.connectedTo = n; }, disconnect() { this.connectedTo = null; },
        start(t) { this.startedAt = t; }, stop() { this.stopped = true; }, onended: null };
      ctx.made.push(s);
      return s;
    },
  };
  return ctx;
}
const buf = (ms) => ({ duration: ms / 1000 });

test('player: sounds are scheduled on the audio clock, one after another with the pause', async () => {
  const ctx = fakeContext(), out = { name: 'analyser' };
  const player = createVoicePlayer(ctx, out);
  const reply = player.play([buf(5330), buf(2680), buf(2510)], { startsMs: [0, 5630, 8610] });
  assert.equal(ctx.made.length, 3);
  const t0 = ctx.made[0].startedAt;
  assert.ok(t0 > ctx.currentTime && t0 - ctx.currentTime < 0.2, 'a short lead-in');
  assert.ok(near(ctx.made[1].startedAt - t0, 5.63, 1e-9) && near(ctx.made[2].startedAt - t0, 8.61, 1e-9));
  assert.ok(ctx.made.every((s) => s.connectedTo === out));
  assert.equal(reply.totalMs, 11120);
  // The position is what is HEARD: the audio clock minus the way to the loudspeaker.
  assert.ok(near(outputDelay(ctx), 0.05, 1e-9));
  ctx.currentTime = t0 + 1;
  assert.ok(near(reply.position(), 950, 1e-6));
  ctx.currentTime = t0 + 6;
  assert.ok(near(reply.position(), 5950, 1e-6));
  assert.equal(player.current, reply);
  ctx.made[2].onended();
  assert.equal(await reply.done, true);
  assert.ok(reply.over && reply.ended);
  assert.equal(player.current, null);
  assert.ok(ctx.made.every((s) => !s.stopped), 'a sound that ended by itself is not stopped again');
});

test('player: stop silences every sound, the ones not started too', async () => {
  const ctx = fakeContext();
  const player = createVoicePlayer(ctx, {});
  const reply = player.play([buf(1000), buf(1000)], { startsMs: [0, 1300] });
  player.stop();
  assert.equal(await reply.done, false);
  assert.ok(ctx.made.every((s) => s.stopped && s.connectedTo === null && s.onended === null));
  player.stop();                                            // twice is safe
  // A new reply stops the one before it.
  const a = player.play([buf(500)]);
  const b = player.play([buf(500)]);
  assert.equal(await a.done, false);
  assert.equal(player.current, b);
  assert.deepEqual(b.startsMs, [0]);
});

test('player: default is back to back; slow motion scales the clock; latency is capped', async () => {
  const ctx = fakeContext();
  const player = createVoicePlayer(ctx, {});
  const r = player.play([buf(400), buf(600)]);
  assert.deepEqual(r.startsMs, [0, 400]);
  assert.equal(r.totalMs, 1000);
  const slow = player.play([buf(1000)], { rate: 0.5 });
  const s = ctx.made[ctx.made.length - 1];
  assert.equal(s.playbackRate.value, 0.5);
  ctx.currentTime = s.startedAt + outputDelay(ctx) + 1;
  assert.ok(near(slow.position(), 500, 1e-6), 'one real second = half a second of the sound');
  assert.equal(outputDelay({ baseLatency: 0.2, outputLatency: 3 }), 0.25);
  assert.equal(outputDelay({}), 0);
  assert.equal(await player.play([]).done, true, 'nothing to play ends at once');
});

test('player: decoding works with the promise form and the callback form', async () => {
  assert.equal(await decodeSound({ decodeAudioData: () => Promise.resolve('B') }, null), 'B');
  assert.equal(await decodeSound({ decodeAudioData: (_a, ok) => { ok('C'); } }, null), 'C');
  await assert.rejects(decodeSound({ decodeAudioData: (_a, _ok, no) => { no(new Error('bad')); } }, null), /bad/);
  await assert.rejects(decodeSound({ decodeAudioData: () => { throw new Error('boom'); } }, null), /boom/);
});

// ------------------------------ the timing file ------------------------------
test('timing file: every recorded file has timing that fits inside the file', () => {
  const manifest = JSON.parse(readFileSync(VOICE + 'manifest.json', 'utf8'));
  assert.equal(TIMING.unit, 'ms');
  assert.equal(manifest.lines.length, 78);
  for (const line of manifest.lines) {
    const f = TIMING.files[line.file];
    assert.ok(f, line.file + ' has timing');
    assert.equal(f.key, line.key);
    const n = f.visemes.length;
    assert.ok(n > 0 && f.vtimes.length === n && f.vdurations.length === n, line.file + ': three lists of one length');
    for (let i = 0; i < n; i++) {
      assert.ok(SHAPES.includes(f.visemes[i]) && f.visemes[i] !== 'sil', `${line.file}: ${f.visemes[i]}`);
      assert.ok(f.vdurations[i] > 0, line.file);
      if (i) assert.ok(f.vtimes[i] >= f.vtimes[i - 1] + f.vdurations[i - 1], `${line.file}: times go up at ${i}`);
    }
    assert.ok(f.vtimes[0] >= 0 && f.vtimes[n - 1] + f.vdurations[n - 1] <= f.duration, line.file + ': nothing after the end');
    assert.ok(f.speech_start <= f.vtimes[0] && f.speech_end <= f.duration);
  }
  assert.equal(Object.keys(TIMING.files).length, 78);
});

// ------------------------------ the page ------------------------------
test('page: the mouth follows the audio clock and no word times are asked from the server', () => {
  // The Whisper word-timing option (off since it was written) and its /align request are removed:
  // recorded voices carry measured timing, generated ones are guessed in the page.
  assert.doesNotMatch(STATION, /USE_WHISPER_TIMINGS|alignViaWhisper|wordWindows/);
  assert.doesNotMatch(STATION, /\/align\b/, 'no /align request in the page');
  assert.match(STATION, /guessTiming\(items\[i\]\.text \|\| '', looks\[i\], lipAr\);/);
  assert.match(STATION, /from "\.\/lib\/lip-driver\.mjs"/);
  assert.match(STATION, /from "\.\/lib\/voice-player\.mjs"/);
  assert.match(STATION, /from "\.\/lib\/lip-timing\.mjs"/);
  assert.doesNotMatch(STATION, /player\.currentTime|createMediaElementSource|player = new Audio/,
    'no media element, so no media element clock');
  const frame = STATION.slice(STATION.indexOf('function _lipFrame('), STATION.indexOf('function lipStart('));
  assert.match(frame, /lipDriver\.at\(r\.position\(\)\)/, 'every frame asks where the sound is');
  // nothing is created in a frame: no array or object literal, no closure, no new
  assert.doesNotMatch(frame, /=>|\bnew\b|\[\s*\]|\{\s*\w+\s*:|forEach|\.map\(|Array\.from/, 'no objects per frame');
  assert.match(frame, /lipDriver\.beginRelease\(now\)[\s\S]*lipDriver\.releaseStep\(now\)/, 'soft close');
  assert.match(STATION, /function _winTick\(t\) \{[\s\S]{0,200}_frameCbs\.size \|\| _steadyFrame/);
  assert.match(STATION, /function _runFrame\(t\) \{\s*if \(_steadyFrame\)/, 'the same function runs inside XR');
});
