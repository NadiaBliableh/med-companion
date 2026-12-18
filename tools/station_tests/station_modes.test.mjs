// اختبارات وضع المحطة (تدريب/اختبار) في mobile/web/patient_station/lib/station-modes.mjs
// والتوصيل في index.html. بلا مكتبات: مشغّل Node المدمج.
//
// التشغيل (من جذر المستودع):
//   node --test tools/station_tests/station_modes.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import {
  parseMode, guidesAllowed, fmtClock, clockState, createModeClock,
  timelineText, timelineParts, DEFAULT_EXAM_MINUTES, TIME_UP_MSG,
} from '../../mobile/web/patient_station/lib/station-modes.mjs';

const STATION_HTML = readFileSync(fileURLToPath(
  new URL('../../mobile/web/patient_station/index.html', import.meta.url)), 'utf8');

test('?mode= accepts only practice / exam', () => {
  assert.equal(parseMode('practice'), 'practice');
  assert.equal(parseMode('exam'), 'exam');
  assert.equal(parseMode(' EXAM '), 'exam');
  for (const bad of [null, undefined, '', 'test', 'exam1', '1']) assert.equal(parseMode(bad), null);
});

test('guides: shown in practice, hidden in exam whatever the case or URL says', () => {
  assert.equal(guidesAllowed({ mode: 'practice', presentation: {} }), true);
  assert.equal(guidesAllowed({ mode: 'exam', presentation: {} }), false);
  assert.equal(guidesAllowed({ mode: 'exam', presentation: { show_auscultation_guides: true }, guidesParam: '1' }), false);
  // إعدادات قائمة تبقى تعمل في التدريب
  assert.equal(guidesAllowed({ mode: 'practice', presentation: { show_auscultation_guides: false } }), false);
  assert.equal(guidesAllowed({ mode: 'practice', presentation: {}, guidesParam: '0' }), false);
});

test('clock text', () => {
  assert.equal(fmtClock(0), '0:00');
  assert.equal(fmtClock(130), '2:10');
  assert.equal(fmtClock(3725), '62:05');
  assert.equal(fmtClock(-5), '0:00');
});

test('practice: count-up only, never times up', () => {
  const st = clockState('practice', 3 * 3600, 8);
  assert.equal(st.mode, 'practice');
  assert.equal(st.text, '180:00');
  assert.equal(st.remaining, null);
  assert.equal(st.timeUp, false);
  assert.equal(st.warn, false);
});

test('exam: countdown from exam_minutes (default 8), warns in the last minute', () => {
  assert.equal(DEFAULT_EXAM_MINUTES, 8);
  assert.equal(clockState('exam', 0, null).text, '8:00');
  assert.equal(clockState('exam', 0, 6).text, '6:00');
  const late = clockState('exam', 8 * 60 - 59.2, 8);
  assert.equal(late.text, '1:00');
  assert.equal(late.warn, true);
  assert.equal(late.timeUp, false);
  const end = clockState('exam', 8 * 60 + 30, 8);
  assert.equal(end.text, '0:00');
  assert.equal(end.timeUp, true);
});

function fakeClock() {
  let t = 1000;
  return { now: () => t, advance: (sec) => { t += sec * 1000; } };
}

test('exam timer: fires time-up exactly once, at the right second', () => {
  const fc = fakeClock();
  const c = createModeClock(fc.now);
  assert.equal(c.tick(), null);                        // لا جلسة
  c.start(7, 'exam', 0, 8);
  assert.equal(c.tick().text, '8:00');
  fc.advance(8 * 60 - 1);
  let st = c.tick();
  assert.equal(st.text, '0:01');
  assert.equal(st.justTimedUp, false);
  fc.advance(1);
  st = c.tick();
  assert.equal(st.timeUp, true);
  assert.equal(st.justTimedUp, true);
  fc.advance(5);
  assert.equal(c.tick().justTimedUp, false);           // مرة واحدة فقط
});

test('exam timer: resync of the same session keeps the time-up state; a joiner starts from server time', () => {
  const fc = fakeClock();
  const c = createModeClock(fc.now);
  c.start(9, 'exam', 0, 8);
  fc.advance(8 * 60);
  assert.equal(c.tick().justTimedUp, true);
  c.start(9, 'exam', 8 * 60 + 3, 8);                   // إعادة اتصال: نفس الجلسة
  assert.equal(c.tick().justTimedUp, false);
  // منضمّ بعد 5 دقائق: يرى 3:00 متبقية
  const j = createModeClock(fc.now);
  j.start(9, 'exam', 300, 8);
  assert.equal(j.tick().text, '3:00');
  // جلسة جديدة: يمكن أن ينتهي وقتها من جديد
  c.start(10, 'exam', 8 * 60, 8);
  assert.equal(c.tick().justTimedUp, true);
});

test('practice timer counts up from server elapsed time; stop() ends ticking', () => {
  const fc = fakeClock();
  const c = createModeClock(fc.now);
  c.start(3, 'practice', 65, 8);
  assert.equal(c.tick().text, '1:05');
  fc.advance(60 * 60);
  const st = c.tick();
  assert.equal(st.text, '61:05');
  assert.equal(st.timeUp, false);
  c.stop();
  assert.equal(c.tick(), null);
  c.start(4, 'bogus', 0, 8);                           // وضع غير معروف = تدريب
  assert.equal(c.mode, 'practice');
});

test('report timeline lines (information only)', () => {
  const names = { mitral: 'المنطقة التاجية (القمة)' };
  assert.equal(timelineText({ t_seconds: 130, kind: 'finding', key: 'ecg_12_lead', label: 'ECG' }),
               '2:10 — طلب فحص: ECG');
  assert.equal(timelineText({ t_seconds: 15, kind: 'protocol', key: 'hand_hygiene', label: 'hand_hygiene' }),
               '0:15 — تعقيم اليدين');
  assert.equal(timelineText({ t_seconds: 70, kind: 'auscultation', key: 'mitral', label: 'mitral' }, names),
               '1:10 — تسمّع: المنطقة التاجية (القمة)');
  assert.equal(timelineText({ t_seconds: 200, kind: 'intervention', key: 'a', label: 'Aspirin' }),
               '3:20 — علاج: Aspirin');
  assert.equal(timelineText({ t_seconds: 260, kind: 'escalation', key: 'c', label: 'Call cardiology' }),
               '4:20 — تصعيد: Call cardiology');
});

test('timeline parts keep the (often English) label separate for RTL isolation', () => {
  assert.deepEqual(timelineParts({ t_seconds: 6, kind: 'finding', key: 'ecg_12_lead', label: '12-lead ECG' }),
                   { time: '0:06', prefix: 'طلب فحص: ', label: '12-lead ECG' });
  assert.deepEqual(timelineParts({ t_seconds: 4, kind: 'protocol', key: 'hand_hygiene', label: 'hand_hygiene' }),
                   { time: '0:04', prefix: '', label: 'تعقيم اليدين' });
});

test('time-up message is neutral (no blame, no gendered verb)', () => {
  assert.match(TIME_UP_MSG, /انتهى وقت المحطة/);
  assert.doesNotMatch(TIME_UP_MSG, /[!]|رسب|فشل|أنتَ|أنتِ/);
});

// ---------------- التوصيل داخل index.html (فحص نصّي للأماكن المهمة) ----------------
test('station page: guides go through guidesAllowed with the session mode', () => {
  assert.match(STATION_HTML, /const guidesEnabled = \(\) => guidesAllowed\(\{ mode: sessionMode,/);
});

test('station page: session creation sends the chosen mode; ?mode= skips the chooser', () => {
  assert.match(STATION_HTML, /JSON\.stringify\(\{ case_id: caseId, mode: parseMode\(mode\) \|\| 'practice' \}\)/);
  assert.match(STATION_HTML, /if \(MODE_PARAM\) return enterCase\(caseId, MODE_PARAM\);/);
  assert.match(STATION_HTML, /card\.onclick = \(\) => chooseModeThenEnter\(c\.id\);/);
});

test('station page: mode comes from the server state (creator\'s mode for every participant)', () => {
  assert.match(STATION_HTML, /sessionMode = parseMode\(st\.mode\) \|\| 'practice';/);
  assert.match(STATION_HTML, /modeClock\.start\(st\.session_id, sessionMode, st\.elapsed_seconds, st\.exam_minutes\);/);
});

test('station page: time-up keeps typed answers and opens the end form', () => {
  assert.match(STATION_HTML, /t\.value = _endDraft\[k\] \|\| '';/);
  assert.match(STATION_HTML, /if \(st\.justTimedUp\) onExamTimeUp\(\);/);
  assert.match(STATION_HTML, /function onExamTimeUp\(\) \{[\s\S]{0,200}endStationFlow\(\);/);
});

test('station page: dynamic signs stay off (not enabled by mode)', () => {
  assert.doesNotMatch(STATION_HTML, /dynamic_signs/);
});
