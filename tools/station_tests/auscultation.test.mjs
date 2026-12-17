// اختبارات السماعة في mobile/web/patient_station/lib/auscultation.mjs:
//   - إعداد كل موقع: صوت، absent (صمت)، gain (شدّة أقل).
//   - سرعة صوت القلب حسب نبض الحالة (محصورة).
//   - ملاحظة وضع التدريب (غائبة/منخفضة)، ولا شيء في الاختبار.
//   - الاستماع الجاري يُسجَّل قبل التسليم (flush) — اختبار انحدار لضياع آخر استماع.
// بلا مكتبات: مشغّل Node المدمج. الحالات هنا ملفات وهمية (fixtures)، لا ملفات الحالات الحقيقية.
//
// التشغيل (من جذر المستودع):
//   node --test tools/station_tests/auscultation.test.mjs tools/station_tests/request_guards.test.mjs tools/station_tests/station_modes.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import {
  Auscultation, siteSettings, siteSounds, siteNote, playbackRate,
  HEART_BASE_BPM, RATE_MIN, RATE_MAX, SOUNDS, HEART_SITES, LUNG_SITES,
} from '../../mobile/web/patient_station/lib/auscultation.mjs';
import { createPending } from '../../mobile/web/patient_station/lib/request-guards.mjs';

const read = (p) => readFileSync(fileURLToPath(new URL(p, import.meta.url)), 'utf8');
const STATION_HTML = read('../../mobile/web/patient_station/index.html');
const AUSC_SRC = read('../../mobile/web/patient_station/lib/auscultation.mjs');

const LEFT = ['lung_front_upper_left', 'lung_front_lower_left', 'lung_back_upper_left', 'lung_back_lower_left'];
// حالات وهمية بنفس شكل الحقل في ملفات الحالات
const PNEUMOTHORAX = { heart: 'normal', lungs: 'vesicular',
  sites: Object.fromEntries(LEFT.map(s => [s, { absent: true }])) };
const CAP = { heart: 'normal', lungs: 'vesicular', sites: {
  lung_front_lower_right: { sound: 'crackles', gain: 0.4 },
  lung_back_lower_right: { sound: 'crackles', gain: 0.4 } } };

// ساعة وهمية لـ performance.now (عدّ مدة الاستماع)
function fakeClock() {
  const real = performance.now;
  let t = 1000;
  performance.now = () => t;
  return { at(sec) { t = 1000 + sec * 1000; }, restore() { performance.now = real; } };
}
// سماعة بلا three.js: nearest() يرجّع الموقع المطلوب مباشرة على مركزه.
function probeOn(a, site) { a.nearest = () => (site ? { site, dist: 0 } : null); return a.listenAt(site ? {} : null); }

// ------------------------------ الإعداد لكل موقع ------------------------------
test('old format still works: string overrides, defaults normal / vesicular', () => {
  const s = siteSettings({ heart: 'normal', lungs: 'vesicular', sites: { mitral: 's41' } });
  assert.deepEqual(s.mitral, { sound: 's41', gain: 1 });
  assert.deepEqual(s.aortic, { sound: 'normal', gain: 1 });
  assert.deepEqual(siteSettings(null).lung_back_lower_left, { sound: 'vesicular', gain: 1 });
  assert.equal(siteSounds({ sites: { mitral: 's41' } }).mitral, 's41');
});

test('absent: silence at those sites only', () => {
  const s = siteSettings(PNEUMOTHORAX);
  for (const site of LEFT) assert.deepEqual(s[site], { sound: null, gain: 0 }, site);
  for (const site of LUNG_SITES.filter(x => !LEFT.includes(x))) assert.deepEqual(s[site], { sound: 'vesicular', gain: 1 }, site);
  for (const site of HEART_SITES) assert.deepEqual(s[site], { sound: 'normal', gain: 1 }, site);
  assert.equal(siteSounds(PNEUMOTHORAX).lung_back_lower_left, null);
});

test('gain: same or given sound, quieter; clamped to 0..1; 0 = absent', () => {
  const s = siteSettings(CAP);
  assert.deepEqual(s.lung_front_lower_right, { sound: 'crackles', gain: 0.4 });
  assert.deepEqual(s.lung_front_lower_left, { sound: 'vesicular', gain: 1 });
  const g = siteSettings({ lungs: 'wheeze', sites: {
    lung_front_upper_right: { gain: 0.5 }, lung_front_upper_left: { gain: 7 },
    lung_back_upper_right: { gain: 0 }, lung_back_upper_left: { gain: 'loud' }, nowhere: { absent: true } } });
  assert.deepEqual(g.lung_front_upper_right, { sound: 'wheeze', gain: 0.5 });   // يبقى صوت الرئتين
  assert.deepEqual(g.lung_front_upper_left, { sound: 'wheeze', gain: 1 });
  assert.deepEqual(g.lung_back_upper_right, { sound: null, gain: 0 });
  assert.deepEqual(g.lung_back_upper_left, { sound: 'wheeze', gain: 1 });       // قيمة غير رقمية: تُهمَل
  assert.equal('nowhere' in g, false);
});

test('practice note: absent / reduced / nothing for a normal site', () => {
  assert.equal(siteNote('lung_back_lower_left', { sound: null, gain: 0 }), 'أصوات التنفس غائبة');
  assert.equal(siteNote('lung_back_lower_right', { sound: 'crackles', gain: 0.4 }), 'أصوات التنفس منخفضة');
  assert.equal(siteNote('mitral', { sound: null, gain: 0 }), 'أصوات القلب غائبة');
  assert.equal(siteNote('mitral', { sound: 's41', gain: 1 }), '');
  const a = new Auscultation({ THREE: null, getAudioContext: () => null });
  a.setCase(PNEUMOTHORAX);
  assert.equal(a.noteFor('lung_front_upper_left'), 'أصوات التنفس غائبة');
  assert.equal(a.noteFor('lung_front_upper_right'), '');
});

// ------------------------------ نبض الحالة ------------------------------
test('every heart recording has a base heart rate; lung sounds do not', () => {
  const heart = ['normal', 's31', 's41', 'as-early', 'ms', 'mr', 'ar', 'ps', 'asd', 'vsd', 'rub2', 'splits21'];
  assert.deepEqual(Object.keys(HEART_BASE_BPM).sort(), [...heart].sort());
  for (const n of SOUNDS.filter(x => !heart.includes(x))) assert.equal(playbackRate(n, 130), 1, n);
});

test('heart sound speed = case HR / recording HR, clamped', () => {
  assert.equal(playbackRate('normal', 59), 1);
  assert.equal(playbackRate('normal', 105), 1.78);               // tachycardia is audible
  assert.equal(playbackRate('normal', 128), RATE_MAX);           // fast cases stop at the safe maximum
  assert.equal(playbackRate('as-early', 111), 1.5);
  assert.equal(playbackRate('normal', 30), RATE_MIN);
  for (const hr of [null, undefined, 0, -5, 'abc']) assert.equal(playbackRate('normal', hr), 1, String(hr));
});

test('setCase takes heart_rate from the case field (the server adds it)', () => {
  const a = new Auscultation({ THREE: null, getAudioContext: () => null });
  a.setCase({ heart: 'normal', heart_rate: 112 });
  assert.equal(a.heartRate, 112);
  a.setCase({ heart: 'normal' });
  assert.equal(a.heartRate, null);
  assert.match(AUSC_SRC, /src\.playbackRate\.value = playbackRate\(name, this\.heartRate\);/);
});

// ------------------------------ الاستماع ------------------------------
test('absent site: no sound, but listening still counts for the site', () => {
  const clock = fakeClock();
  try {
    const used = [];
    const a = new Auscultation({ THREE: null, getAudioContext: () => null, onUse: (s, sec) => used.push([s, sec]) });
    a.setCase(PNEUMOTHORAX);
    const played = []; a._play = (name, lv) => played.push([name, lv.gain]);
    clock.at(0); const r = probeOn(a, 'lung_back_lower_left');
    assert.equal(r.sound, null); assert.equal(r.gain, 0);
    clock.at(3); probeOn(a, null);                                 // شيل السماعة
    assert.deepEqual(played, []);
    assert.deepEqual(used, [['lung_back_lower_left', 3]]);
  } finally { clock.restore(); }
});

test('reduced site plays its sound at the lower level', () => {
  const a = new Auscultation({ THREE: null, getAudioContext: () => null });
  a.setCase(CAP);
  const played = []; a._play = (name, lv) => played.push([name, lv.gain]);
  probeOn(a, 'lung_back_lower_right');
  probeOn(a, 'lung_back_lower_left');
  assert.deepEqual(played, [['crackles', 0.4], ['vesicular', 1]]);
});

// انحدار (Part 2): التسليم والسماعة على موقع كان يضيّع آخر استماع: الاستماع الجاري
// يُبلَّغ فقط عند شيل السماعة أو كل 5 ث، وكان يُبلَّغ بعد مسح رقم الجلسة فيُهمَل.
test('regression: listening in progress is logged before submit', async () => {
  const clock = fakeClock();
  try {
    let sessionId = 7, closed = false;
    const saved = [], pending = createPending();
    const onUse = (site, secs) => {                                // نفس منطق logAuscultation في الصفحة
      const sid = sessionId; if (!sid) return;
      pending.track((async () => { await null; saved.push(closed ? ['409', site] : [sid, site, secs]); })());
    };
    const a = new Auscultation({ THREE: null, getAudioContext: () => null, onUse });
    a._play = () => {};
    clock.at(0); probeOn(a, 'mitral');
    clock.at(3); probeOn(a, 'mitral');                             // 3 ث وما زالت على الموقع
    // التسليم: flush ثم انتظار التسجيلات، ثم يُغلق الخادم الجلسة
    a.flush(); await pending.settle(); closed = true;
    assert.deepEqual(saved, [[7, 'mitral', 3]]);
    // بعدها endSessionLocally: إيقاف السماعة لا يكرّر ما سُجِّل
    clock.at(3.2); a.stop(); sessionId = null; await pending.settle();
    assert.deepEqual(saved, [[7, 'mitral', 3]]);
  } finally { clock.restore(); }
});

test('the old order lost it: session id cleared before the stethoscope stopped', () => {
  const clock = fakeClock();
  try {
    let sessionId = 7; const saved = [];
    const a = new Auscultation({ THREE: null, getAudioContext: () => null,
      onUse: (site, secs) => { if (sessionId) saved.push([site, secs]); } });
    a._play = () => {};
    clock.at(0); probeOn(a, 'mitral'); clock.at(3);
    sessionId = null; a.stop();                                     // الترتيب القديم في endSessionLocally
    assert.deepEqual(saved, []);
  } finally { clock.restore(); }
});

test('flush: under 0.5 s nothing is sent and the count goes on', () => {
  const clock = fakeClock();
  try {
    const used = [];
    const a = new Auscultation({ THREE: null, getAudioContext: () => null, onUse: (s, sec) => used.push([s, sec]) });
    a._play = () => {};
    clock.at(0); probeOn(a, 'aortic');
    clock.at(0.3); a.flush(); assert.deepEqual(used, []);
    clock.at(2.5); a.flush(); assert.deepEqual(used, [['aortic', 2.5]]);
    clock.at(4); a.stop(); assert.deepEqual(used, [['aortic', 2.5], ['aortic', 1.5]]);
  } finally { clock.restore(); }
});

// ------------------------------ توصيل الصفحة ------------------------------
test('station page: submit waits for stethoscope logs; stethoscope stops before the session id is cleared', () => {
  assert.match(STATION_HTML, /await auscFlushBeforeSubmit\(\);[\s\S]{0,120}\/osce\/sessions\/\$\{sessionId\}\/submit/);
  assert.match(STATION_HTML, /function endSessionLocally\(\) \{[\s\S]{0,160}auscStop\(\);[\s\S]{0,40}\n\s*sessionId = null;/);
  assert.match(STATION_HTML, /_auscPending\.track\(/);
});

test('station page: practice note only when guides are on (exam shows nothing)', () => {
  assert.match(STATION_HTML, /if \(!guidesEnabled\(\)\) \{ setStatus\("السماعة على جسم المريض\."\); return; \}[\s\S]{0,80}ausc\.noteFor\(site\)/);
});
