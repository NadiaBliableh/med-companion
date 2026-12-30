// Student-controlled microphone (lib/talk-control.mjs): one tap starts, a second tap ends and sends.
// Fake microphone, fake recorder, fake clock and fake speech reply: no browser, no network, no real service.
//
// Run (from the repo root):
//   node --test tools/station_tests/talk_control.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { TALK_TEXT, TALK_LIMITS, talkLang, talkClock, talkBars, talkFileExt, pickTalkMime, isTalkKey,
         talkView, createTalkControl, createPressEdge } from '../../mobile/web/patient_station/lib/talk-control.mjs';

const read = (p) => readFileSync(fileURLToPath(new URL(p, import.meta.url)), 'utf8');
const STATION_HTML = read('../../mobile/web/patient_station/index.html');
const LAYOUT_JSON = read('../../mobile/web/patient_station/vr-layout.json');
const PROBE_FLOW = read('../../mobile/web/patient_station/lib/probe-flow.mjs');
const MODULE_SRC = read('../../mobile/web/patient_station/lib/talk-control.mjs');

const flush = async (n = 12) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };

/** A whole fake world: clock, microphone, recorder and server. */
function world(over = {}) {
  const w = {
    t: 1000, timers: new Map(), nextTimer: 1, log: [], msgs: [], snaps: [],
    recorders: [], streams: [], uploads: [], released: 0, floor: 0,
    uploadResults: [], levelNow: 0, denyMic: null, bytesPerSecond: 4000, mime: 'audio/webm;codecs=opus',
  };
  /** Moves the clock; each whole second the live recorder hands over one chunk, like timeslice=1000. */
  w.advance = (ms) => {
    const end = w.t + ms;
    while (w.t < end) {
      const step = Math.min(200, end - w.t);
      w.t += step;
      for (const r of w.recorders) r._feed(step);
      for (const f of [...w.timers.values()]) f();
    }
  };
  w.makeStream = () => {
    const listeners = [];
    const track = { readyState: 'live', stopped: false,
      addEventListener: (n, f) => listeners.push(f),
      removeEventListener: (n, f) => { const i = listeners.indexOf(f); if (i >= 0) listeners.splice(i, 1); },
      stop() { track.stopped = true; track.readyState = 'ended'; },
      _end() { track.readyState = 'ended'; [...listeners].forEach(f => f()); } };
    const s = { track, getAudioTracks: () => [track], getTracks: () => [track] };
    w.streams.push(s);
    return s;
  };
  w.makeRecorder = (stream) => {
    const r = { state: 'inactive', mimeType: w.mime, stream, ms: 0, pending: 0, startedWith: null,
      ondataavailable: null, onstop: null, onerror: null,
      start(slice) { r.state = 'recording'; r.startedWith = slice; },
      _feed(ms) {
        if (r.state !== 'recording') return;
        r.ms += ms; r.pending += ms;
        while (r.pending >= 1000) { r.pending -= 1000; r._emit(1000); }
      },
      _emit(ms) { const size = Math.round(w.bytesPerSecond * ms / 1000); if (size && r.ondataavailable) r.ondataavailable({ data: { size, ms } }); },
      stop() {
        if (r.state === 'inactive') return;
        r.state = 'inactive';
        setImmediate(() => { r._emit(r.pending); r.pending = 0; if (r.onstop) r.onstop(); });
      } };
    w.recorders.push(r);
    return r;
  };
  const deps = {
    now: () => w.t,
    setInterval: (f) => { const id = w.nextTimer++; w.timers.set(id, f); return id; },
    clearInterval: (id) => { w.timers.delete(id); },
    getStream: async () => {
      w.log.push('getStream');
      if (w.denyMic) { const e = new Error('x'); e.name = w.denyMic; throw e; }
      return w.makeStream();
    },
    releaseStream: (s) => { w.released++; w.log.push('release'); s.getTracks().forEach(t => t.stop()); },
    makeRecorder: w.makeRecorder,
    makeBlob: (chunks, type) => ({ size: chunks.reduce((a, c) => a + c.size, 0), ms: chunks.reduce((a, c) => a + c.ms, 0), type, chunks: chunks.length }),
    upload: async (blob, type, info) => {
      w.log.push('upload');
      w.uploads.push({ blob, type, info });
      const r = w.uploadResults.length ? w.uploadResults.shift() : { ok: true };
      if (r === 'throw') throw new Error('network');
      return r;
    },
    beforeStart: async (o) => { w.log.push(o && o.resend ? 'beforeResend' : 'beforeStart'); w.floor++; return true; },
    afterEnd: () => { w.floor--; w.log.push('afterEnd'); },
    level: () => w.levelNow,
    onChange: (s) => w.snaps.push(s.state),
    onMessage: (key, err) => w.msgs.push(key),
    ...over,
  };
  w.c = createTalkControl(deps);
  return w;
}

// ------------------------------------------------------------------ the main promise
test('10 s of silence in the middle stays one recording and is sent whole', async () => {
  const w = world();
  assert.equal(w.c.tap(), 'start');
  await flush();
  assert.equal(w.c.state, 'recording');
  w.levelNow = 0.2; w.advance(3000);            // speaking
  w.levelNow = 0; w.advance(10000);             // ten seconds of complete silence
  assert.equal(w.c.state, 'recording', 'silence must not end the recording');
  assert.equal(w.uploads.length, 0, 'nothing is sent during silence');
  assert.equal(w.recorders.length, 1, 'no second recorder is opened');
  w.levelNow = 0.2; w.advance(2000);            // speaking again
  assert.equal(w.c.tap(), 'finish');
  await flush();
  assert.equal(w.uploads.length, 1, 'exactly one upload');
  assert.equal(w.uploads[0].blob.ms, 15000, 'the whole 15 s is in the one recording');
  assert.equal(w.c.state, 'ready');
  assert.equal(w.recorders.length, 1, 'the microphone does not reopen by itself after sending');
  w.advance(30000); await flush();
  assert.equal(w.recorders.length, 1, 'still no automatic reopening later');
  assert.equal(w.floor, 0, 'the floor is given back once');
});

test('only silence for a long time: still recording until the student ends it', async () => {
  const w = world();
  w.c.tap(); await flush();
  w.levelNow = 0; w.advance(60000);
  assert.equal(w.c.state, 'recording');
  assert.deepEqual(w.msgs, []);
});

test('the module has no sound-level logic that could end a recording', () => {
  assert.doesNotMatch(MODULE_SRC, /silenceMs|leadSilence|minSpeech|threshold|SpeechRecognition/);
});

// ------------------------------------------------------------------ taps
test('two quick taps: one recording starts, the second tap is ignored', async () => {
  const w = world();
  assert.equal(w.c.tap(), 'start');
  w.t += 120;
  assert.equal(w.c.tap(), 'ignored');
  await flush();
  assert.equal(w.c.state, 'recording');
  assert.equal(w.recorders.length, 1);
  assert.equal(w.uploads.length, 0);
});

test('a tap while the microphone is still opening is ignored, not queued', async () => {
  let open;
  const w = world({ getStream: () => new Promise(res => { open = res; }) });
  w.c.tap(); await flush();
  assert.equal(w.c.state, 'starting');
  w.t += 2000;
  assert.equal(w.c.tap(), 'ignored');
  open(w.makeStream()); await flush();
  assert.equal(w.c.state, 'recording');
});

test('two quick taps at the end send once', async () => {
  const w = world();
  w.c.tap(); await flush(); w.advance(4000);
  assert.equal(w.c.tap(), 'finish');
  w.t += 100;
  assert.equal(w.c.tap(), 'ignored');
  await flush();
  assert.equal(w.uploads.length, 1);
  assert.equal(w.recorders.length, 1);
});

test('a tap while sending is ignored', async () => {
  let done;
  const w = world({ upload: () => new Promise(res => { done = res; }) });
  w.c.tap(); await flush(); w.advance(3000);
  w.c.tap(); await flush();
  assert.equal(w.c.state, 'sending');
  w.t += 5000;
  assert.equal(w.c.tap(), 'ignored');
  done({ ok: true }); await flush();
  assert.equal(w.c.state, 'ready');
});

// ------------------------------------------------------------------ cancel, short, empty
test('cancel drops the recording: nothing is sent, the microphone is released', async () => {
  const w = world();
  w.c.tap(); await flush(); w.advance(5000);
  await w.c.cancel(); await flush();
  assert.equal(w.c.state, 'ready');
  assert.equal(w.uploads.length, 0);
  assert.equal(w.released, 1);
  assert.equal(w.streams[0].track.stopped, true);
  assert.deepEqual(w.msgs, ['cancelled']);
  assert.equal(w.floor, 0);
});

test('cancel while the permission prompt is open: no recorder appears afterwards', async () => {
  let open;
  const w = world({ getStream: () => new Promise(res => { open = res; }) });
  w.c.tap(); await flush();
  await w.c.cancel();
  const s = w.makeStream(); open(s); await flush();
  assert.equal(w.c.state, 'ready');
  assert.equal(w.recorders.length, 0);
  assert.equal(s.track.stopped, true, 'the late stream is released');
  assert.equal(w.floor, 0);
});

test('a very short recording is not sent and shows a short message', async () => {
  const w = world();
  w.c.tap(); await flush(); w.advance(400);
  w.t += 400; w.c.tap(); await flush();
  assert.equal(w.uploads.length, 0);
  assert.deepEqual(w.msgs, ['tooShort']);
  assert.equal(w.c.state, 'ready');
  assert.equal(w.floor, 0);
});

test('an empty recording (no audio data) is not sent', async () => {
  const w = world(); w.bytesPerSecond = 0;
  w.c.tap(); await flush(); w.advance(5000);
  w.c.tap(); await flush();
  assert.equal(w.uploads.length, 0);
  assert.deepEqual(w.msgs, ['tooShort']);
});

// ------------------------------------------------------------------ patient speaking
test('start while the patient speaks: the patient voice is stopped before the microphone opens', async () => {
  const order = [];
  let patientSpeaking = true;
  const w = world({ beforeStart: async () => { order.push('stopPatient'); patientSpeaking = false; return true; } });
  w.log = order;
  const before = talkView(w.c.snapshot(), TALK_TEXT.en, { patientSpeaking });
  assert.equal(before.view, 'patient');
  assert.equal(before.canTap, true, 'the student can start while the patient speaks');
  assert.equal(before.button, 'Start talking');
  w.c.tap(); await flush();
  assert.equal(order[0], 'stopPatient');
  assert.equal(order[1], 'getStream');
  assert.equal(patientSpeaking, false);
  assert.equal(w.c.state, 'recording');
});

test('a colleague holds the floor: nothing starts and the microphone is not opened', async () => {
  const w = world({ beforeStart: async () => false });
  w.c.tap(); await flush();
  assert.equal(w.c.state, 'ready');
  assert.equal(w.streams.length, 0);
});

// ------------------------------------------------------------------ limits
test('limit: a warning first, then what was recorded is sent, not lost', async () => {
  const w = world({ limits: { maxMs: 30000, warnMs: 10000 } });
  w.c.tap(); await flush();
  w.advance(19000);
  assert.equal(w.c.snapshot().warning, false);
  w.advance(1600);
  const snap = w.c.snapshot();
  assert.equal(snap.warning, true);
  const v = talkView(snap, TALK_TEXT.en, {});
  assert.match(v.warn, /seconds left/);
  assert.equal(w.uploads.length, 0);
  w.advance(10000); await flush();
  assert.equal(w.uploads.length, 1, 'sent by itself at the limit');
  assert.ok(w.uploads[0].blob.ms >= 29000, 'the whole recording is sent');
  assert.equal(w.uploads[0].info.limit, true);
  assert.deepEqual(w.msgs, ['limit']);
  assert.equal(w.c.state, 'ready');
});

test('size limit: the recording is sent before the server limit of 25 MB', async () => {
  const w = world({ limits: { maxBytes: 100000, warnBytes: 80000 } }); w.bytesPerSecond = 10000;
  w.c.tap(); await flush();
  w.advance(8400);
  assert.equal(w.c.snapshot().warning, true);
  w.advance(3000); await flush();
  assert.equal(w.uploads.length, 1);
  assert.ok(w.uploads[0].blob.size <= 25 * 1024 * 1024);
  assert.ok(TALK_LIMITS.maxBytes < 25 * 1024 * 1024, 'default stays under the server limit');
});

test('limits can be a function read at each start (layout file loads late)', async () => {
  let max = 300000;
  const w = world({ limits: () => ({ maxMs: max }) });
  max = 5000;
  w.c.tap(); await flush(); w.advance(5400); await flush();
  assert.equal(w.uploads.length, 1);
});

// ------------------------------------------------------------------ failed upload
test('failed upload keeps the same recording; retry sends the same one', async () => {
  const w = world();
  w.uploadResults = [{ ok: false, retry: true }, 'throw', { ok: true }];
  w.c.tap(); await flush(); w.advance(6000);
  w.c.tap(); await flush();
  assert.equal(w.c.state, 'held');
  assert.deepEqual(w.msgs, ['sendFailed']);
  assert.equal(w.floor, 0, 'the floor is not kept while waiting');
  const v = talkView(w.c.snapshot(), TALK_TEXT.ar, {});
  assert.equal(v.button, TALK_TEXT.ar.retry);
  assert.equal(v.showCancel, true);
  w.t += 2000; assert.equal(w.c.tap(), 'retry'); await flush();
  assert.equal(w.c.state, 'held', 'second failure (network error) keeps it again');
  w.t += 2000; w.c.tap(); await flush();
  assert.equal(w.c.state, 'ready');
  assert.equal(w.uploads.length, 3);
  assert.equal(w.uploads[0].blob, w.uploads[1].blob);
  assert.equal(w.uploads[1].blob, w.uploads[2].blob, 'the same recording every time');
  assert.equal(w.recorders.length, 1, 'no new recording was made');
  assert.equal(w.floor, 0);
});

test('a kept recording can be dropped with cancel', async () => {
  const w = world(); w.uploadResults = [{ ok: false, retry: true }];
  w.c.tap(); await flush(); w.advance(3000); w.c.tap(); await flush();
  await w.c.cancel();
  assert.equal(w.c.state, 'ready');
  assert.equal(w.c.snapshot().hasKept, false);
});

test('a refusal that cannot be retried (empty transcript) goes back to ready with its message', async () => {
  const w = world(); w.uploadResults = [{ ok: false, retry: false, msg: 'notHeard' }];
  w.c.tap(); await flush(); w.advance(3000); w.c.tap(); await flush();
  assert.equal(w.c.state, 'ready');
  assert.deepEqual(w.msgs, ['notHeard']);
});

// ------------------------------------------------------------------ microphone problems
test('denied permission: message, ready, floor released', async () => {
  const w = world(); w.denyMic = 'NotAllowedError';
  w.c.tap(); await flush();
  assert.equal(w.c.state, 'ready');
  assert.deepEqual(w.msgs, ['denied']);
  assert.equal(w.floor, 0);
});

test('no microphone API (not HTTPS): its own message', async () => {
  const w = world(); w.denyMic = 'NoMediaDevices';
  w.c.tap(); await flush();
  assert.deepEqual(w.msgs, ['noMic']);
});

test('lost microphone while recording: what was recorded is kept, then sent on tap', async () => {
  const w = world();
  w.c.tap(); await flush(); w.advance(5000);
  w.streams[0].track._end();                    // unplugged
  await flush();
  assert.equal(w.c.state, 'held');
  assert.deepEqual(w.msgs, ['lost']);
  assert.equal(w.uploads.length, 0);
  w.t += 1000; w.c.tap(); await flush();
  assert.equal(w.uploads.length, 1);
  assert.equal(w.uploads[0].blob.ms, 5000);
});

test('recorder stopped by the browser: treated like a lost microphone', async () => {
  const w = world();
  w.c.tap(); await flush(); w.advance(4000);
  w.recorders[0].stop();                        // not by the control
  await flush();
  assert.equal(w.c.state, 'held');
});

test('page hidden / leaving VR: recording stops and is kept; ending the station drops it', async () => {
  const w = world();
  w.c.tap(); await flush(); w.advance(4000);
  await w.c.hold('hidden'); await flush();
  assert.equal(w.c.state, 'held');
  assert.deepEqual(w.msgs, ['hidden']);
  assert.equal(w.released, 1, 'the microphone is released while hidden');
  await w.c.cancel('ended');
  assert.equal(w.c.state, 'ready');
  assert.deepEqual(w.msgs, ['hidden', 'ended']);
  w.t += 1000; w.c.tap(); await flush(); w.advance(4000);
  await w.c.hold('leftVr'); await flush();
  assert.deepEqual(w.msgs.slice(-1), ['leftVr']);
});

test('the microphone is released after every way a recording ends', async () => {
  const w = world();
  w.c.tap(); await flush(); w.advance(3000); w.c.tap(); await flush();       // sent
  w.t += 1000; w.c.tap(); await flush(); w.advance(3000); await w.c.cancel(); // cancelled
  w.t += 1000; w.c.tap(); await flush(); w.advance(300); w.t += 400; w.c.tap(); await flush();   // too short
  assert.equal(w.streams.length, 3);
  assert.ok(w.streams.every(s => s.track.stopped));
  assert.equal(w.released, 3);
});

test('Safari records audio/mp4: the upload keeps that type and gets an mp4 file name', async () => {
  const w = world(); w.mime = 'audio/mp4;codecs=mp4a.40.2';
  w.c.tap(); await flush(); w.advance(3000); w.c.tap(); await flush();
  assert.equal(w.uploads[0].type, 'audio/mp4');
  assert.equal(talkFileExt(w.uploads[0].type), 'mp4');
  assert.equal(talkFileExt('audio/webm'), 'webm');
  assert.equal(talkFileExt('audio/ogg'), 'ogg');
  assert.equal(pickTalkMime(m => m === 'audio/mp4'), 'audio/mp4');
  assert.equal(pickTalkMime(m => m.startsWith('audio/webm')), 'audio/webm;codecs=opus');
  assert.equal(pickTalkMime(() => false), '');
});

// ------------------------------------------------------------------ Space key
test('Space key: a tap, but not while typing, not on key repeat, not on a focused button', () => {
  const key = (o) => ({ code: 'Space', key: ' ', repeat: false, target: { tagName: 'BODY' }, ...o });
  assert.equal(isTalkKey(key()), true);
  assert.equal(isTalkKey(key({ repeat: true })), false);
  assert.equal(isTalkKey(key({ target: { tagName: 'INPUT' } })), false);
  assert.equal(isTalkKey(key({ target: { tagName: 'TEXTAREA' } })), false);
  assert.equal(isTalkKey(key({ target: { tagName: 'DIV', isContentEditable: true } })), false);
  assert.equal(isTalkKey(key({ target: { tagName: 'BUTTON' } })), false);
  assert.equal(isTalkKey(key({ ctrlKey: true })), false);
  assert.equal(isTalkKey({ code: 'Enter', key: 'Enter', target: { tagName: 'BODY' } }), false);
});

test('Space key drives the same control: press starts, a held key does nothing, next press sends', async () => {
  const w = world();
  const press = (ev) => { if (isTalkKey(ev)) w.c.tap(); };
  const ev = { code: 'Space', key: ' ', repeat: false, target: { tagName: 'BODY' } };
  press(ev); await flush();
  for (let i = 0; i < 20; i++) { w.advance(200); press({ ...ev, repeat: true }); }
  assert.equal(w.c.state, 'recording');
  press(ev); await flush();
  assert.equal(w.uploads.length, 1);
});

// ------------------------------------------------------------------ examiner questions
test('examiner: the same control with the examiner upload; timer end sends what was recorded', async () => {
  const sent = [];
  const w = world({ upload: async (blob, type) => { sent.push({ to: 'probe/transcribe', blob, type }); return { ok: true }; } });
  w.c.tap(); await flush();
  w.levelNow = 0; w.advance(12000);             // a long thinking pause in an oral answer
  assert.equal(w.c.state, 'recording');
  await w.c.finish('timeup'); await flush();    // the question's own clock ran out
  assert.equal(sent.length, 1);
  assert.equal(sent[0].blob.ms, 12000);
});

test('examiner page wiring: one factory, two controls, the old recorder code is gone', () => {
  assert.match(STATION_HTML, /const _talk = createTalkControl\(/);
  assert.match(STATION_HTML, /const _probeTalk = createTalkControl\(/);
  assert.match(STATION_HTML, /upload: probeUpload/);
  assert.match(STATION_HTML, /probe\/transcribe/);
  assert.doesNotMatch(STATION_HTML, /probeStartRec|probeStopRec/);
  assert.doesNotMatch(PROBE_FLOW, /stopRec:/);
  assert.equal((STATION_HTML.match(/new MediaRecorder\(/g) || []).length, 2, 'one place builds recorders (with and without a mime type)');
});

// ------------------------------------------------------------------ VR
test('VR grip: one press is one tap; holding and releasing do nothing', async () => {
  const w = world(); const edge = createPressEdge();
  const frame = (pressed) => { if (edge(pressed)) w.c.tap(); };
  frame(false); frame(true); await flush();
  for (let i = 0; i < 50; i++) { w.advance(200); frame(true); }   // held for 10 s
  assert.equal(w.c.state, 'recording');
  frame(false); await flush();                                     // released
  w.advance(10000);
  assert.equal(w.c.state, 'recording', 'releasing the grip does not end the recording');
  frame(true); await flush();
  assert.equal(w.uploads.length, 1);
  assert.equal(w.c.state, 'ready');
});

test('VR panel shows the same states as text, with a timer and a level', async () => {
  const w = world();
  const T = TALK_TEXT.ar;
  let v = talkView(w.c.snapshot(), T, {});
  assert.equal(v.view, 'ready'); assert.equal(v.button, 'ابدأ الكلام');
  w.c.tap(); await flush(); w.levelNow = 0.25; w.advance(65000);
  v = talkView(w.c.snapshot(), T, {});
  assert.equal(v.view, 'recording'); assert.equal(v.button, 'إنهاء وإرسال');
  assert.equal(v.clock, '1:05'); assert.equal(v.bars, '█'); assert.equal(v.showCancel, true);
  w.levelNow = 0; w.advance(200);
  assert.equal(talkView(w.c.snapshot(), T, {}).bars, '▁', 'the level moves');
  let done; const w2 = world({ upload: () => new Promise(r => { done = r; }) });
  w2.c.tap(); await flush(); w2.advance(3000); w2.c.tap(); await flush();
  v = talkView(w2.c.snapshot(), T, {});
  assert.equal(v.view, 'sending'); assert.equal(v.canTap, false);
  done({ ok: true }); await flush();
  v = talkView(w2.c.snapshot(), T, { patientSpeaking: true });
  assert.equal(v.view, 'patient'); assert.equal(v.label, T.patient);
  // every state has its own label and icon: colour is never the only signal
  const labels = new Set(), icons = new Set();
  for (const s of ['ready', 'starting', 'recording', 'sending', 'held']) {
    const x = talkView({ state: s, elapsedMs: 0, leftMs: 0, level: 0 }, T, {}); labels.add(x.label); icons.add(x.icon);
  }
  const p = talkView({ state: 'ready' }, T, { patientSpeaking: true }); labels.add(p.label); icons.add(p.icon);
  assert.equal(labels.size, 6); assert.equal(icons.size, 6);
});

test('VR page wiring: talk and cancel buttons on the chat panel, grip is a tap, leaving VR keeps the recording', () => {
  assert.match(STATION_HTML, /data-talk="tap"/);
  assert.match(STATION_HTML, /data-talk="cancel"/);
  assert.match(STATION_HTML, /button\[data-cscroll\], button\[data-talk\]/);
  assert.match(STATION_HTML, /if \(_gripEdge\(anyGrip\)\) talkTap\(\);/);
  assert.match(STATION_HTML, /reason === 'xr-end' \? 'leftVr' : 'hidden'/);
  assert.match(STATION_HTML, /id="chatInput"/, 'typing stays');
});

// ------------------------------------------------------------------ texts and language
test('texts: the asked button labels in Arabic and English, same keys in both', () => {
  assert.equal(TALK_TEXT.ar.start, 'ابدأ الكلام');
  assert.equal(TALK_TEXT.ar.finish, 'إنهاء وإرسال');
  assert.equal(TALK_TEXT.en.start, 'Start talking');
  assert.equal(TALK_TEXT.en.finish, 'Finish and send');
  assert.deepEqual(Object.keys(TALK_TEXT.ar).sort(), Object.keys(TALK_TEXT.en).sort());
  for (const v of Object.values(TALK_TEXT.ar)) assert.ok(v && typeof v === 'string');
  assert.equal(talkLang('?lang=en', 'ar'), 'en');
  assert.equal(talkLang('', 'ar'), 'ar');
  assert.equal(talkLang('?vr=1', 'en-GB'), 'en');
  assert.equal(talkClock(0), '0:00'); assert.equal(talkClock(125000), '2:05');
  assert.equal(talkBars(0), '▁');
});

// ------------------------------------------------------------------ the old automatic mode is gone
test('the old automatic mode, its settings and its texts are removed from the page and the layout', () => {
  const gone = /silenceMs|leadSilenceMs|minSpeechMs|modeWeb|modeXR|micIsAuto|startVad|stopVad|_vadTimer|SpeechRecognition|webkitSpeech/;
  assert.doesNotMatch(STATION_HTML, gone);
  assert.doesNotMatch(LAYOUT_JSON, gone);
  assert.doesNotMatch(LAYOUT_JSON, /"threshold"/);
  assert.doesNotMatch(STATION_HTML, /بيرسل لحاله|بعد لحظة سكوت|ما سمعت صوت|إبقاء زرّ القبضة مضغوطًا|ضغط مع الاستمرار/);
  assert.doesNotMatch(STATION_HTML, /function (startRec|stopRec|cancelRec)\b/);
  const mic = JSON.parse(LAYOUT_JSON).mic;
  assert.deepEqual(Object.keys(mic).filter(k => k !== '_note').sort(), ['maxSeconds', 'warnSeconds']);
});

test('the longest recording is 3 minutes in the module, the layout file and the page default; the warning stays', async () => {
  assert.equal(TALK_LIMITS.maxMs, 180000);
  assert.equal(TALK_LIMITS.warnMs, 20000);
  const mic = JSON.parse(LAYOUT_JSON).mic;
  assert.equal(mic.maxSeconds, 180); assert.equal(mic.warnSeconds, 20);
  assert.match(STATION_HTML, /mic: \{ maxSeconds: 180, warnSeconds: 20 \}/);
  // default limits: no warning at 2:39, the warning from 2:40, sent by itself at 3:00
  const w = world();
  w.c.tap(); await flush(); w.advance(159000);
  assert.equal(w.c.snapshot().warning, false);
  w.advance(1400);
  assert.equal(w.c.snapshot().warning, true);
  assert.equal(w.c.state, 'recording');
  assert.match(talkView(w.c.snapshot(), TALK_TEXT.ar, {}).warn, /ثانية/);
  w.advance(20000); await flush();
  assert.equal(w.uploads.length, 1, 'sent by itself at the limit');
  assert.deepEqual(w.msgs, ['limit']);
});

test('page: the web button, the cancel button and the state line exist; taps use click, not press-and-hold', () => {
  assert.match(STATION_HTML, /id="micBtn"/);
  assert.match(STATION_HTML, /id="micCancel"/);
  assert.match(STATION_HTML, /id="talkClock"/);
  assert.match(STATION_HTML, /id="talkMeter"/);
  assert.match(STATION_HTML, /getElementById\('micBtn'\)\.addEventListener\('click'/);
  assert.doesNotMatch(STATION_HTML, /mic\.addEventListener\('pointerup'/);
  assert.match(STATION_HTML, /if \(!isTalkKey\(e\)\) return;/);
});
