// اختبارات إيقاف كل الأصوات عند الخروج من المحطة:
//   - lib/audio-stop.mjs: كل الخطوات محمية، آمنة للتكرار، بلا إعادة دخول، وخطوات final.
//   - Auscultation.hardStop(): السماعة تقف فورًا (حتى المصادر التي تخفت)، ولا تحميل جارٍ
//     يعيد الصوت، والاستماع في جلسة جديدة يشتغل من جديد (ويوقظ سياق الصوت الموقوف).
//   - index.html: كل طرق الخروج تستدعي stopAllAudio، والتطبيق يجد window.mcStopAllAudio.
// بلا مكتبات: مشغّل Node المدمج، وسياق صوت وهمي (لا Web Audio في Node).
//
// التشغيل (من جذر المستودع):
//   node --test tools/station_tests/audio_stop.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { createAudioStopper } from '../../mobile/web/patient_station/lib/audio-stop.mjs';
import { Auscultation } from '../../mobile/web/patient_station/lib/auscultation.mjs';

const read = (p) => readFileSync(fileURLToPath(new URL(p, import.meta.url)), 'utf8');
const STATION_HTML = read('../../mobile/web/patient_station/index.html');

// ------------------------------ سياق صوت وهمي ------------------------------
function param(v = 0) {
  return {
    value: v,
    setTargetAtTime(x) { this.value = x; }, setValueAtTime(x) { this.value = x; },
    linearRampToValueAtTime(x) { this.value = x; }, cancelScheduledValues() {},
  };
}
function fakeCtx() {
  const node = () => ({ connect() {}, disconnect() {} });
  const ctx = {
    state: 'running', currentTime: 10, destination: {}, sources: [], gains: [],
    suspend() { ctx.state = 'suspended'; return Promise.resolve(); },
    resume() { ctx.state = 'running'; return Promise.resolve(); },
    createBiquadFilter() { return { ...node(), type: '', frequency: param(), Q: param() }; },
    createGain() { const g = { ...node(), gain: param(1) }; ctx.gains.push(g); return g; },
    createBufferSource() {
      const s = {
        ...node(), buffer: null, loop: false, playbackRate: param(1), started: false,
        stops: [], ended: false, onended: null,
        start() { s.started = true; },
        // وقف فوري (بلا وقت) ينهي المصدر الآن؛ وقف مجدول يبقيه "يخفت".
        stop(t) {
          s.stops.push(t);
          if (t === undefined && !s.ended) { s.ended = true; if (s.onended) s.onended(); }
        },
      };
      ctx.sources.push(s);
      return s;
    },
  };
  return ctx;
}
const tick = () => new Promise(r => setTimeout(r, 0));
const playing = (ctx) => ctx.sources.filter(s => s.started && !s.ended);

/** سماعة على موقع القلب (mitral = normal) بلا three.js ولا شبكة. */
function makeAusc(getCtx) {
  let wakes = 0;
  const a = new Auscultation({
    THREE: {}, soundsBase: 'x/',
    getAudioContext: () => { wakes++; const c = getCtx(); if (c.state === 'suspended') c.resume(); return c; },
  });
  a._buffers.set('normal', Promise.resolve({ duration: 1 }));
  a._buffers.set('vesicular', Promise.resolve({ duration: 1 }));
  a.nearest = () => ({ site: 'mitral', dist: 0 });
  return { a, wakes: () => wakes };
}

// ------------------------------ createAudioStopper ------------------------------
test('stopper: every step runs in order; a failing step does not block the next', () => {
  const log = [], errors = [];
  const s = createAudioStopper([
    { name: 'a', run: () => log.push('a') },
    { name: 'bad', run: () => { throw new Error('boom'); } },
    { name: 'c', run: (reason) => log.push('c:' + reason) },
  ], { onError: (n) => errors.push(n) });
  const r = s.run('submit');
  assert.deepEqual(log, ['a', 'c:submit']);
  assert.deepEqual(r.ran, ['a', 'c']);
  assert.deepEqual(r.failed, ['bad']);
  assert.deepEqual(errors, ['bad']);
  assert.equal(r.skipped, false);
});

test('stopper: final steps run only when the page is going away', () => {
  const log = [];
  const s = createAudioStopper([
    { name: 'steth', run: () => log.push('steth') },
    { name: 'mic-release', final: true, run: () => log.push('mic-release') },
  ]);
  s.run('hidden');
  assert.deepEqual(log, ['steth']);
  s.run('pagehide', { final: true });
  assert.deepEqual(log, ['steth', 'steth', 'mic-release']);
  assert.deepEqual(s.last, { reason: 'pagehide', final: true });
});

test('stopper: idempotent: calling it again and again is safe and the epoch moves on', () => {
  let stopped = 0;
  const s = createAudioStopper([{ name: 'x', run: () => { stopped = 1; } }]);
  const e0 = s.epoch;
  for (let i = 0; i < 5; i++) assert.doesNotThrow(() => s.run('again'));
  assert.equal(stopped, 1);
  assert.equal(s.epoch, e0 + 5);
  assert.equal(s.isCurrent(e0), false);
  assert.equal(s.isCurrent(s.epoch), true);
});

test('stopper: a step that asks to stop again (event during the stop) is not re-entered', () => {
  let inner = null, runs = 0;
  const s = createAudioStopper([{ name: 'x', run: () => { runs++; inner = s.run('nested'); } }]);
  s.run('outer');
  assert.equal(runs, 1);
  assert.equal(inner.skipped, true);
  assert.equal(s.run('later').skipped, false);    // بعد انتهاء الأول: يعمل عاديًا
});

// ------------------------------ Auscultation.hardStop ------------------------------
test('hardStop: the stethoscope sound stops at once, also voices that were still fading', async () => {
  const ctx = fakeCtx();
  const { a } = makeAusc(() => ctx);
  a.listenAt({});
  await tick();
  assert.equal(playing(ctx).length, 1);
  // موقع آخر (صوت آخر): الأول يخفت بوقف مجدول، الثاني يبدأ
  a.settings.mitral = { sound: 'vesicular', gain: 1 };
  a.listenAt({});
  await tick();
  assert.equal(playing(ctx).length, 2);            // واحد يخفت + واحد يعمل
  a.hardStop();
  assert.equal(playing(ctx).length, 0);
  for (const s of ctx.sources) assert.ok(s.stops.includes(undefined), 'immediate stop');
  const st = a.debugState();
  assert.equal(st.playing, null);
  assert.equal(st.voices, 0);
  assert.equal(st.dying, 0);
  assert.equal(st.gain, 0);
});

test('hardStop: idempotent, also before any sound was ever played', () => {
  const ctx = fakeCtx();
  const { a } = makeAusc(() => ctx);
  assert.doesNotThrow(() => { a.hardStop(); a.hardStop(); });
  a.listenAt({});
  assert.doesNotThrow(() => { a.hardStop(); a.hardStop(); a.hardStop(); });
});

test('hardStop: a sound still loading when the station closes never starts', async () => {
  const ctx = fakeCtx();
  const { a } = makeAusc(() => ctx);
  let resolve;
  a._buffers.set('normal', new Promise(r => { resolve = r; }));
  a.listenAt({});                                  // التحميل جارٍ
  a.hardStop();                                    // الخروج قبل انتهائه
  resolve({ duration: 1 });
  await tick(); await tick();
  assert.equal(ctx.sources.length, 0);
});

test('hardStop: the reported listening time is flushed before the stop', () => {
  const ctx = fakeCtx();
  const uses = [];
  const a = new Auscultation({ THREE: {}, getAudioContext: () => ctx, onUse: (site, s) => uses.push([site, s]) });
  a._buffers.set('normal', Promise.resolve({}));
  a.nearest = () => ({ site: 'mitral', dist: 0 });
  const real = performance.now; let t = 1000; performance.now = () => t;
  try {
    a.listenAt({}); t = 4000;
    a.hardStop();
  } finally { performance.now = real; }
  assert.deepEqual(uses, [['mitral', 3]]);
});

test('restart: after stopAllAudio (hardStop + suspended context) a new session plays again', async () => {
  const ctx = fakeCtx();
  const { a, wakes } = makeAusc(() => ctx);
  a.listenAt({});
  await tick();
  assert.equal(playing(ctx).length, 1);
  // ما يفعله stopAllAudio: سماعة فورًا + تعليق السياق
  a.hardStop(); await ctx.suspend();
  assert.equal(ctx.state, 'suspended');
  // جلسة جديدة: حالة جديدة ثم استماع
  a.setCase({ heart: 'normal', lungs: 'vesicular' });
  a._buffers.set('normal', Promise.resolve({}));
  const before = wakes();
  a.listenAt({});
  await tick();
  assert.ok(wakes() > before, 'the page is asked for the context again (it resumes it)');
  assert.equal(ctx.state, 'running');
  assert.equal(playing(ctx).length, 1);
  assert.equal(a.debugState().playing, 'normal');
});

test('restart: a brand new AudioContext rebuilds the graph (no node of the old one is used)', async () => {
  let ctx = fakeCtx();
  const first = ctx;
  const { a } = makeAusc(() => ctx);
  a.listenAt({});
  await tick();
  a.hardStop();
  ctx = fakeCtx();                                  // السياق القديم أُغلق وأُنشئ غيره
  a.listenAt({});
  await tick();
  assert.equal(playing(first).length, 0);
  assert.equal(playing(ctx).length, 1);
  assert.equal(a._ctx, ctx);
});

// ------------------------------ index.html: كل طرق الخروج ------------------------------
const fnBody = (name) => {
  const i = STATION_HTML.indexOf('function ' + name + '(');
  assert.ok(i >= 0, name + ' exists');
  return STATION_HTML.slice(i, i + 1600);
};

test('page: one stopAllAudio covering stethoscope, patient, examiner, mic and the context', () => {
  assert.match(STATION_HTML, /import \{ createAudioStopper \} from "\.\/lib\/audio-stop\.mjs";/);
  for (const step of ['stethoscope', 'examiner', 'patient', 'mic', 'context', 'mic-release']) {
    assert.match(STATION_HTML, new RegExp(`name: '${step}'`), step);
  }
  assert.match(fnBody('stethSilence'), /setStethMode\(false\)[\s\S]*stethVrRelease\(\)[\s\S]*ausc\.hardStop\(\)/);
  // صوت المريض والفاحص مصادر Web Audio مجدولة: الإيقاف يُسكتها كلها (ما بدأ وما لم يبدأ)
  assert.match(fnBody('stopPlayer'), /isSpeaking = false;[\s\S]*voice\.stop\(\)/);
  assert.match(STATION_HTML, /window\.mcStopAllAudio = \(reason, final\) =>/);
});

test('page: every way of leaving calls stopAllAudio', () => {
  assert.match(fnBody('endSessionLocally'), /stopAllAudio\('session-end'\)/);   // تسليم، تقرير، زميل سلّم، رجوع للمكتبة، خروج
  assert.match(fnBody('backToCases'), /endSessionLocally\(\);[\s\S]{0,200}notifyApp\('close'\)/);
  assert.match(fnBody('logoutStation'), /endSessionLocally\(\)/);
  assert.match(fnBody('onExamTimeUp'), /stopAllAudio\('time-up'\)/);
  assert.match(fnBody('endStationFlow'), /stopAllAudio\('end-station'\)/);
  assert.match(fnBody('sessionExpired'), /stopAllAudio\('session-expired', \{ final: true \}\)[\s\S]*location\.reload\(\)/);
  assert.match(STATION_HTML, /addEventListener\('sessionend', \(\) => \{[\s\S]{0,1400}stopAllAudio\('xr-end'\)/);
  assert.match(STATION_HTML, /visibilityState === 'hidden' && !_presenting\(\)\) stopAllAudio\('hidden'\)/);
  assert.match(STATION_HTML, /addEventListener\('pagehide', \(\) => stopAllAudio\('pagehide', \{ final: true \}\)\)/);
  assert.match(STATION_HTML, /addEventListener\('beforeunload', \(\) => stopAllAudio\('beforeunload', \{ final: true \}\)\)/);
});

test('page: audio fetched before a stop is not played after it', () => {
  const slice = (name) => STATION_HTML.slice(STATION_HTML.indexOf('function ' + name + '('),
    STATION_HTML.indexOf('function ' + name + '(') + 3500);
  {
    const body = slice('probeSpeak');
    assert.match(body, /const ep = audioEpoch\(\);/, 'probeSpeak');
    assert.match(body, /speakSounds\([\s\S]*?\(\) => !cancelled && ep === audioEpoch\(\)/, 'probeSpeak');
  }
  // صوت المريض: playPatientAudio يأخذ الـepoch قبل التحميل ويمرّر alive إلى playClips (الردّ
  // المولَّد كله، أو كل الأجزاء المسجَّلة معًا)، وspeakSounds يفحصه بعد التجهيز وقبل أول صوت.
  // الأجزاء المسجَّلة تُجدوَل كلها على ساعة الصوت، والإيقاف يُسكت ما لم يبدأ منها (voice.stop).
  const patient = slice('playPatientAudio');
  assert.match(patient, /const ep = audioEpoch\(\);/, 'playPatientAudio');
  assert.match(patient, /const alive = \(\) => ep === audioEpoch\(\)/, 'playPatientAudio');
  assert.match(patient, /if \(!alive\(\)\) return;/, 'playPatientAudio');
  assert.equal((patient.match(/playClips\([^)]*, alive, '(recorded|generated)'\)/g) || []).length, 2,
    'the recorded and the generated voice both pass the guard to playClips');
  assert.match(slice('playClips'), /speakSounds\(items, gapMs, alive,/, 'playClips');
  const speak = slice('speakSounds');
  assert.match(speak, /if \(!ok\(\)\) return false;[\s\S]*voice\.play\(/, 'speakSounds');
  assert.equal(speak.indexOf('voice.play('), speak.lastIndexOf('voice.play('), 'one place starts the sound');
  assert.ok(speak.lastIndexOf('if (!ok()) return false;') < speak.indexOf('voice.play(')
    && speak.indexOf('audioCtx.resume()') < speak.lastIndexOf('if (!ok()) return false;'),
    'the guard is asked again after waiting for the audio context');
});
