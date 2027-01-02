// صوت المريض المسجَّل في المحطة (lib/patient-voice.mjs) + السطر الإرشادي لطلب الفحص/النتيجة:
//   - الأجزاء المسجَّلة تُحمَّل كلها قبل تشغيل أي جزء، وتُشغَّل بالترتيب بوقفة بينها؛
//   - أي جزء ناقص ⇒ لا صوت مسجَّل للردّ كله (لا صوتان في ردّ واحد)؛
//   - مقياس حركة الشفاه: مدة الحركة = مدة الصوت؛
//   - index.html موصول بهذه الدوال، وسطر الافتتاح يُنطَق بالتسجيل فقط.
// بلا مكتبات: مشغّل Node المدمج، وشبكة وهمية.
//
// التشغيل (من جذر المستودع):
//   node --test tools/station_tests/patient_voice.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { REPLY_HINTS, replyHint, loadRecordedVoice, usableTiming, createVoiceMeter,
         MAX_VOICE_PARTS } from '../../mobile/web/patient_station/lib/patient-voice.mjs';

const read = (p) => readFileSync(fileURLToPath(new URL(p, import.meta.url)), 'utf8');
const STATION_HTML = read('../../mobile/web/patient_station/index.html');
const BASE = 'https://x/osce/sessions/7/messages/42';

/** شبكة وهمية: routes = { '<url suffix>': {status, json} | {status, size} | Error }. */
function net(routes) {
  const calls = [];
  const get = async (url) => {
    calls.push(url.slice(BASE.length));
    const r = routes[url.slice(BASE.length)];
    if (r instanceof Error) throw r;
    if (!r) return { ok: false, status: 404 };
    return {
      ok: r.status === 200, status: r.status,
      json: async () => r.json,
      blob: async () => ({ size: r.size ?? 0, name: url.slice(BASE.length) }),
    };
  };
  return { get, calls };
}
const plan = (texts, gap = 300) => ({ status: 200, json: {
  source: 'recorded', gap_ms: gap, parts: texts.map(text => ({ text })) } });
const part = (size = 1000) => ({ status: 200, size });

// ------------------------------ السطر الإرشادي ------------------------------
test('hint line: only for exam and result requests, both languages, interface language first', () => {
  for (const label of ['exam_request', 'result_request']) {
    const ar = replyHint(label, 'ar'), en = replyHint(label, 'en');
    const h = REPLY_HINTS[label];
    assert.equal(ar, h.ar + ' · ' + h.en);
    assert.equal(en, h.en + ' · ' + h.ar);
    assert.match(h.ar, /لوحة الفحوصات/);
    assert.match(h.en, /panel/);
  }
  for (const label of ['fact', 'greeting', 'medical_no_answer', 'telling', 'unclear', 'wrong_name',
    '', null, undefined, 'toString', '__proto__']) {
    assert.equal(replyHint(label, 'ar'), null, String(label));
  }
});

test('hint line: neutral wording (no masculine or feminine command to the student)', () => {
  for (const h of Object.values(REPLY_HINTS)) {
    assert.doesNotMatch(h.ar, /اطلب |اطلبي|افحص |افحصي|اضغط |اضغطي|افتح |افتحي/);
  }
});

// ------------------------------ تحميل الصوت المسجَّل ------------------------------
test('recorded reply: every part is loaded before anything is returned, in order', async () => {
  const n = net({ '/voice': plan(['أ.', 'ب.', 'ج.']), '/voice/0': part(10), '/voice/1': part(20),
    '/voice/2': part(30) });
  const v = await loadRecordedVoice(BASE, n.get);
  assert.equal(v.gapMs, 300);
  assert.deepEqual(v.parts.map(p => p.text), ['أ.', 'ب.', 'ج.']);
  assert.deepEqual(v.parts.map(p => p.blob.size), [10, 20, 30]);
  assert.deepEqual(n.calls.slice().sort(), ['/voice', '/voice/0', '/voice/1', '/voice/2']);
  assert.equal(n.calls[0], '/voice');
});

test('generated reply, old server or error: null, and no part is requested', async () => {
  const cases = [
    { '/voice': { status: 200, json: { source: 'generated', gap_ms: 0, parts: [] } } },
    { '/voice': { status: 404 } },                       // خادم أقدم بلا هذا المسار
    { '/voice': { status: 503 } },
    { '/voice': new Error('offline') },
    { '/voice': { status: 200, json: { source: 'recorded', parts: [] } } },
    { '/voice': { status: 200, json: null } },
    { '/voice': plan(Array(MAX_VOICE_PARTS + 1).fill('x')) },
  ];
  for (const routes of cases) {
    const n = net(routes);
    assert.equal(await loadRecordedVoice(BASE, n.get), null);
    assert.deepEqual(n.calls, ['/voice']);
  }
});

test('one part missing, empty or failing: null for the whole reply (never two voices)', async () => {
  for (const bad of [{ status: 404 }, { status: 200, size: 0 }, new Error('cut')]) {
    const n = net({ '/voice': plan(['أ.', 'ب.']), '/voice/0': part(), '/voice/1': bad });
    assert.equal(await loadRecordedVoice(BASE, n.get), null);
  }
});

test('gap is kept within sane limits', async () => {
  const routes = (gap) => ({ '/voice': plan(['أ.'], gap), '/voice/0': part() });
  assert.equal((await loadRecordedVoice(BASE, net(routes(300)).get)).gapMs, 300);
  assert.equal((await loadRecordedVoice(BASE, net(routes(-5)).get)).gapMs, 0);
  assert.equal((await loadRecordedVoice(BASE, net(routes(999999)).get)).gapMs, 2000);
  assert.equal((await loadRecordedVoice(BASE, net(routes('x')).get)).gapMs, 0);
});

// ------------------------------ توقيت الفم مع كل جزء ------------------------------
const TIMING = { duration: 1000, speech_start: 100, speech_end: 900, pauses: [],
  visemes: ['PP', 'aa'], vtimes: [100, 200], vdurations: [100, 300] };

test('each recorded part keeps the mouth timing the server sent with it', async () => {
  const routes = { '/voice': { status: 200, json: { source: 'recorded', gap_ms: 300,
    parts: [{ text: 'أ.', timing: TIMING }, { text: 'ب.' }, { text: 'ج.', timing: null }] } },
    '/voice/0': part(), '/voice/1': part(), '/voice/2': part() };
  const v = await loadRecordedVoice(BASE, net(routes).get);
  assert.deepEqual(v.parts.map(p => p.text), ['أ.', 'ب.', 'ج.']);
  assert.equal(v.parts[0].timing, TIMING);
  assert.equal(v.parts[1].timing, null);            // بلا توقيت ⇒ الصفحة تخمّن فم هذا الجزء
  assert.equal(v.parts[2].timing, null);
});

test('a timing that does not hold together is not used', () => {
  assert.equal(usableTiming(TIMING), TIMING);
  for (const bad of [null, undefined, 'x', {}, { ...TIMING, vtimes: [100] }, { ...TIMING, visemes: [] },
    { ...TIMING, duration: 0 }, { ...TIMING, vdurations: [100, 'x'] }, { ...TIMING, vtimes: 'ab' },
    { ...TIMING, vtimes: [100, NaN] }]) {
    assert.equal(usableTiming(bad), null, JSON.stringify(bad));
  }
});

// ------------------------------ مقياس الشفاه ------------------------------
test('meter: lip movement lasts as long as the sound of each file', () => {
  let t = 1000;
  const m = createVoiceMeter(() => t, 2);
  m.frame(true);                                   // إطار بلا ملف جارٍ: يُتجاهل
  m.start({ source: 'recorded', part: 0, of: 2, text: 'أ.', audioMs: 1200 });
  assert.equal(m.active, true);
  for (let i = 0; i <= 75; i++) { t = 1000 + i * 16; m.frame(i > 3 && i < 70); }
  t = 1000 + 1200;
  const row = m.end('ended');
  assert.equal(m.active, false);
  assert.equal(row.audioMs, 1200);
  assert.deepEqual([row.startedAt, row.endedAt], [1000, 2200]);
  assert.equal(row.playMs, 1200);
  assert.equal(row.lipMs, 1200);
  assert.equal(row.lipLagMs, 0);
  assert.equal(row.lipTailMs, 0);
  assert.equal(row.frames, 76);
  assert.equal(row.openFrames, 66);
  assert.equal(row.end, 'ended');
  assert.equal(m.end('ended'), null);              // لا ملف جارٍ
  assert.equal('detail' in row, false);
  m.start({ source: 'recorded', part: 1, of: 2, text: 'ب.', audioMs: 500, detail: [{ shiftMs: 0 }] });
  t += 500;
  assert.deepEqual(m.end('stopped').detail, [{ shiftMs: 0 }]);   // تفاصيل الملفات تُنسخ كما هي
  m.start({ source: 'generated', part: 0, of: 1, text: 'ج.', audioMs: 500 }); t += 500; m.end('ended');
  assert.deepEqual(m.rows().map(r => r.text), ['ب.', 'ج.']);          // يحتفظ بآخر اثنين
  assert.equal(m.rows()[0].lipMs, 0);              // ملف بلا أي إطار شفاه
});

// ------------------------------ الربط في index.html ------------------------------
test('index.html: the recorded voice is asked first; the generated voice only when there is none', () => {
  const fn = STATION_HTML.slice(STATION_HTML.indexOf('async function playPatientAudio('),
    STATION_HTML.indexOf('الجلسة المشتركة: مشاركون + كود الانضمام'));
  const iRec = fn.indexOf('loadRecordedVoice('), iParts = fn.indexOf("playClips(recorded.parts, recorded.gapMs, alive, 'recorded')"),
    iGen = fn.indexOf('fetchPatientAudio(');
  assert.ok(iRec > 0 && iParts > iRec && iGen > iParts, 'order: recorded, parts, then generated');
  // بين تشغيل الأجزاء وطلب الصوت المولَّد: خروج من الدالة (لا خلط)، وسطر الافتتاح لا يولَّد له صوت.
  const between = fn.slice(iParts, iGen);
  assert.match(between, /return;\s*\}\s*if \(recordedOnly\) return;/);
  assert.match(fn, /timing: null \}\], 0, alive, 'generated'\)/);
});

test('index.html: the files of one reply are scheduled together and the lips follow the sound', () => {
  const fn = STATION_HTML.slice(STATION_HTML.indexOf('async function speakSounds('),
    STATION_HTML.indexOf('العلامات السريرية على الأفاتار'));
  // كل ملف يبدأ بعد مدة ما قبله (بعد فكّ الترميز) زائد الوقفة، وأشكاله تُزاح بنفس المقدار
  assert.match(fn, /planReply\(items\.map\(\(it, i\) => \(\{\s*decodedMs: bufs\[i\]\.duration \* 1000, timing: it\.timing, speechStart: looks\[i\]\.speechStart/);
  assert.match(fn, /parts\.push\(\{ timing, offsetMs: plan\.shapesMs\[i\] \}\)/);
  assert.match(fn, /voice\.play\(bufs, \{ startsMs: plan\.audioMs \}\);\s*lipStart\(reply, track, loudness, guessed\);\s*isSpeaking = true;\s*_voiceMeter\.start\(/);
  // جزء بلا توقيت مقاس ⇒ تخمين من نصّه وصوته
  assert.match(fn, /if \(!timing\) \{\s*guessed = true;\s*timing = guessTiming\(items\[i\]\.text \|\| '', looks\[i\], lipAr\);/);
  assert.match(fn, /_voiceMeter\.end\(ended \? 'ended' : 'stopped'\)/);
  assert.match(STATION_HTML, /window\.__voiceDebug = \(\) => _voiceMeter\.rows\(\)/);
});

test('index.html: hint line after a typed, spoken and colleague reply', () => {
  assert.match(STATION_HTML, /addLine\('patient', data\.reply\);\s*showReplyHint\(data\.label\);\s*_asking = false/);
  assert.match(STATION_HTML, /addLine\('user', data\.transcript\);\s*addLine\('patient', data\.reply\);\s*showReplyHint\(data\.label\);/);
  assert.match(STATION_HTML, /addLine\('patient', m\.reply\);\s*showReplyHint\(m\.label\);/);
  assert.match(STATION_HTML, /const hint = replyHint\(label, TALK_LANG\);\s*if \(hint\) addNote\(hint\);/);
});

test('index.html: the opening line is spoken from the recording only, when the station starts', () => {
  assert.match(STATION_HTML, /if \(out\.started\) speakOpening\(\);/);
  assert.match(STATION_HTML, /enqueuePatientAudio\(m\.id, m\.text, \{ again: true, recordedOnly: true \}\)/);
  // الرسائل القديمة (إعادة اتصال) لا تُشغَّل من جديد.
  assert.match(STATION_HTML, /if \(_playedMsgs\.has\(messageId\) && !\(opts && opts\.again\)\) return Promise\.resolve\(\);/);
});
