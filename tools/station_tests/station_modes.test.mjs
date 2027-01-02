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

// ---------------------------------------------------------------------------
// بطاقة تعليمات المرشّح (I-019) ووضع الجوال بالطول (I-018)
// ---------------------------------------------------------------------------
import { TASK_CARD, minutesAr, taskCardTimeLine, needsStartCard,
} from '../../mobile/web/patient_station/lib/station-modes.mjs';

test('task card: shown with Start only when the server says the station has not begun', () => {
  assert.equal(needsStartCard({ begun: false, student_instructions: 'نص' }), true);
  assert.equal(needsStartCard({ begun: true, student_instructions: 'نص' }), false);
  assert.equal(needsStartCard({ student_instructions: 'نص' }), false);       // خادم أقدم: كما كان
  assert.equal(needsStartCard({ begun: false, student_instructions: '  ' }), false);
  assert.equal(needsStartCard(null), false);
});

test('task card: texts are neutral, in Arabic and English, and the time line fits the mode', () => {
  for (const k of ['title', 'start', 'close', 'button']) assert.ok(TASK_CARD[k].ar && TASK_CARD[k].en, k);
  assert.equal(TASK_CARD.start.ar, 'بدء المحطة');                           // مصدر، لا فعل أمر
  assert.equal(minutesAr(8), '8 دقائق'); assert.equal(minutesAr(12), '12 دقيقة');
  assert.equal(minutesAr(1), 'دقيقة واحدة'); assert.equal(minutesAr(2), 'دقيقتان');
  const before = taskCardTimeLine('exam', 8, false);
  assert.match(before, /مدة المحطة 8 دقائق/); assert.match(before, /يبدأ العدّاد عند الضغط على «بدء المحطة»/);
  assert.equal(taskCardTimeLine('exam', 8, true), 'وضع الاختبار: مدة المحطة 8 دقائق.');
  assert.match(taskCardTimeLine('practice', null, false), /بلا حدّ زمني\. يبدأ عدّاد الوقت/);
  assert.equal(taskCardTimeLine('practice', null, true), 'وضع التدريب: بلا حدّ زمني.');
});

{
  const read = (rel) => readFileSync(fileURLToPath(
    new URL('../../mobile/web/patient_station/' + rel, import.meta.url)), 'utf8');
  const HTML = read('index.html'), CSS = read('ui-web.css');

  test('page: the card comes before the patient can be used, and the clock starts at its button', () => {
    const apply = HTML.slice(HTML.indexOf('function applyState(st)'), HTML.indexOf('function showTaskCard()'));
    // لم تبدأ بعد: لا عدّاد. بدأت: الوقت من الخادم.
    assert.match(apply, /_begun = !needsStartCard\(st\);/);
    assert.match(apply, /if \(_begun\) \{[\s\S]*?modeClock\.start\(st\.session_id[\s\S]*?\} else \{\s*stopModeTicker\(\);/);
    const begin = HTML.slice(HTML.indexOf('async function beginStation()'), HTML.indexOf('async function enterSession'));
    assert.match(begin, /\/osce\/sessions\/\$\{sid\}\/begin/);
    assert.match(begin, /modeClock\.start\(sid, sessionMode, out\.elapsed_seconds, _examMinutes\)/);
    assert.ok(begin.indexOf('/begin') < begin.indexOf('modeClock.start('), 'the clock starts after the server answer');
    const enter = HTML.slice(HTML.indexOf('async function enterSession'), HTML.indexOf('async function joinByCode'));
    assert.match(enter, /if \(!_begun\) showTaskCard\(\);/);
    // لا سؤال للمريض قبل زر البدء
    assert.match(HTML, /if \(!_begun\) \{ showTaskCard\(\); return; \}/);
    // زر واحد على البطاقة
    const card = HTML.slice(HTML.indexOf('function showTaskCard()'), HTML.indexOf('async function beginStation()'));
    assert.equal((card.match(/el\('button'/g) || []).length, 1);
    // البطاقة تعرض نص التعليمات كما هو من الخادم، ولا تعرض اسم الحالة ولا التشخيص
    assert.match(card, /el\('p', 'taskText', _taskText\)/);
    assert.doesNotMatch(card, /display_title|caseTitle|case_key|diagnosis/i);
  });

  test('page: the Task button reopens the card during the station (browser and headset launch screen)', () => {
    assert.match(HTML, /<button id="taskBtn" class="ghost taskBtn" type="button" hidden>/);
    assert.match(HTML, /<button id="vrTaskBtn" class="ghost taskBtn" type="button" hidden>/);
    assert.match(HTML, /querySelectorAll\('\.taskBtn'\)\.forEach\(b => \{[\s\S]*?addEventListener\('click', showTaskCard\)/);
    assert.ok(CSS.includes('.taskText') && CSS.includes('.taskTime'));
  });

  test('css: phone held upright: the tests window takes the screen width and 60% of its height (I-018)', () => {
    const at = CSS.indexOf('@media (orientation: portrait) and (max-width: 600px)');
    assert.ok(at > 0);
    const rule = CSS.slice(at, CSS.indexOf('body.xr-on #screen2d', at));
    assert.match(rule, /#screen2d \{ position:fixed;/);
    assert.match(rule, /height:max\(60vh, 340px\)/);
    assert.match(rule, /left:calc\(6px/); assert.match(rule, /right:calc\(6px/);
    assert.match(rule, /min-height:44px/);
  });
}

// ---------------------------------------------------------------------------
// تسليم بعد انقضاء وقت الاختبار: الإجابة محفوظة ومصحَّحة، والتقرير يذكر التأخّر كمعلومة فقط
// ---------------------------------------------------------------------------
import { lateSubmitText } from '../../mobile/web/patient_station/lib/station-modes.mjs';

test('report: a late submission is one information line; on time or practice shows nothing', () => {
  assert.equal(lateSubmitText({ late_seconds: null }), '');
  assert.equal(lateSubmitText({}), '');
  assert.equal(lateSubmitText(null), '');
  assert.equal(lateSubmitText({ late_seconds: 'x' }), '');
  const line = lateSubmitText({ late_seconds: 30 });
  assert.ok(line.includes('0:30'), line);
  assert.ok(line.includes('معلومة فقط'), line);
  assert.ok(lateSubmitText({ late_seconds: 1800 }).includes('30:00'));
  assert.ok(lateSubmitText({ late_seconds: 0 }).includes('0:00'));
  // الصفحة تعرضه في رأس التقرير، خارج قسم الدرجة
  assert.match(STATION_HTML, /const lateLine = lateSubmitText\(rep\);/);
  assert.ok(STATION_HTML.indexOf('lateSubmitText(rep)') < STATION_HTML.indexOf("reportBlock('repCounts'"));
});
