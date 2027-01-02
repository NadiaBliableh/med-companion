// اختبارات أسئلة الفاحص بعد التسليم (Post-Encounter Probe) في المحطة:
// mobile/web/patient_station/lib/probe-flow.mjs، دوال القسم في report-view.mjs،
// والتوصيل في index.html و vr-layout.json.
//
// التشغيل (من جذر المستودع):
//   node --test tools/station_tests/probe_flow.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import {
  PROBE_TEXT, PROBE_QUESTIONS, EXAMINER_DEFAULT, probeOfferable, nextQuestion, questionCounter,
  probeSeconds, secondsLeft, examinerAvatarEntry, examinerPlacement, probeFlagRows, probeFlagRequest,
  probeScoreFailure, isDontKnow, itemDontKnow,
} from '../../mobile/web/patient_station/lib/probe-flow.mjs';
import {
  PROBE_TITLE, probeItems, probeSummary, probeHitRows, probeInputLabel, probeSources,
} from '../../mobile/web/patient_station/lib/report-view.mjs';

// Line endings are normalised: a Windows checkout may have CRLF, and several checks below
// search for source text that spans a line break ('...\n...').
const lf = (text) => text.replace(/\r\n/g, '\n');
const read = (rel) => lf(readFileSync(fileURLToPath(
  new URL('../../mobile/web/patient_station/' + rel, import.meta.url)), 'utf8'));
const HTML = read('index.html');
const CSS = read('ui-web.css');
const LAYOUT = JSON.parse(read('vr-layout.json'));
const AVATARS = JSON.parse(read('avatars.json')).avatars;

const REP = { mode: 'practice', probe_available: true, probe: null };
const ITEM = {
  question_key: 'pep_dx_evidence', prompt_ar: 'ما التشخيص الأرجح؟', prompt_en: 'Most likely diagnosis?',
  answer_text: 'STEMI', input_method: 'speech', timed_out: false, points_hit: 1, points_total: 2,
  hits: [{ key: 'kp_mi', label: 'Names STEMI', hit: true }, { key: 'kp_lad', label: '', hit: false }],
  model_answer: 'Anterior STEMI.',
  sources: [{ title: 'LITFL', quote: 'q', url: 'https://litfl.com/x' },
            { title: 'Bad link', quote: 'q2', url: 'javascript:alert(1)' }, { url: 'https://x.y' }],
};

test('offered in practice mode only, when the case has questions', () => {
  assert.equal(probeOfferable(REP), true);
  assert.equal(probeOfferable({ ...REP, mode: 'exam' }), false);
  assert.equal(probeOfferable({ ...REP, probe_available: false }), false);
  assert.equal(probeOfferable({ mode: 'practice' }), false);          // تقرير قديم بلا الحقل
  assert.equal(probeOfferable(null), false);
});

test('still offered until all questions are answered', () => {
  const some = { ...REP, probe: { items: [ITEM] } };
  const all = { ...REP, probe: { items: Array(PROBE_QUESTIONS).fill(ITEM) } };
  assert.equal(probeOfferable(some), true);
  assert.equal(probeOfferable(all), false);
});

test('next question = first unanswered, in server order', () => {
  const qs = [{ key: 'a', order: 1, answered: true }, { key: 'b', order: 2, answered: false },
              { key: 'c', order: 3, answered: false }];
  assert.equal(nextQuestion(qs).key, 'b');
  assert.equal(nextQuestion(qs.map(q => ({ ...q, answered: true }))), null);
  assert.equal(nextQuestion(null), null);
  assert.equal(questionCounter(qs[1], qs), 'السؤال 2 من 3');
});

test('seconds per question: server value when sane, else 45; clock never negative', () => {
  assert.equal(probeSeconds(45), 45);
  assert.equal(probeSeconds(60), 60);
  assert.equal(probeSeconds(5), 45);
  assert.equal(probeSeconds(undefined), 45);
  assert.equal(secondsLeft(45000), 45);
  assert.equal(secondsLeft(200), 1);
  assert.equal(secondsLeft(0), 0);
  assert.equal(secondsLeft(-900), 0);
});

test('examiner avatar is never the patient avatar', () => {
  const patient = AVATARS.find(a => a.file.endsWith('male_mid.glb') && a.sex === 'male');
  const ex = examinerAvatarEntry(AVATARS, 'female_mid', patient.id);
  assert.equal(ex.id, 'woman-45');
  // الخادم أرسل أفاتار المريض نفسه (خطأ بيانات) ⇒ أفاتار آخر من الجنس الآخر.
  const other = examinerAvatarEntry(AVATARS, 'male_mid', patient.id);
  assert.notEqual(other.id, patient.id);
  assert.equal(other.sex, 'female');
  // اسم غير موجود في السجلّ ⇒ أفاتار آخر، لا null.
  assert.notEqual(examinerAvatarEntry(AVATARS, 'no_such', patient.id).id, patient.id);
  assert.equal(examinerAvatarEntry([], 'female_mid', 'x'), null);
});

test('examiner stands on the floor beside the bed, not on it, facing the student', () => {
  const pl = examinerPlacement(LAYOUT);
  assert.deepEqual([pl.x, pl.y, pl.z], LAYOUT.examiner.position);
  assert.equal(pl.y, 0);                                    // على الأرض
  // السرير في نموذج الغرفة (doctors_office.glb، scale 2، position [0.4,0,-0.2]):
  // الشبكة Bed محليًا x[0.4457,0.7543] z[-0.9696,-0.17] ⇒ بالعالم:
  const R = LAYOUT.room, s = R.scale;
  const bed = { minX: 0.4457 * s + R.position[0], maxX: 0.7543 * s + R.position[0],
                minZ: -0.9696 * s + R.position[2], maxZ: -0.17 * s + R.position[2] };
  const half = 0.25;                                        // نصف عرض الكتفين تقريبًا
  const overlapsX = pl.x + half > bed.minX && pl.x - half < bed.maxX;
  const overlapsZ = pl.z + half > bed.minZ && pl.z - half < bed.maxZ;
  assert.ok(!(overlapsX && overlapsZ), 'examiner must not stand inside the bed footprint');
  assert.ok(bed.minX - (pl.x + half) < 0.5, 'examiner stays next to the bed');
  // أمام مستوى الشاشتين حتى لا تحجبه لوحة المحادثة، وليس في موضع المريض ولا الطالب.
  assert.ok(pl.z > LAYOUT.chat.position[2] && pl.z > LAYOUT.monitor.position[2]);
  const pp = LAYOUT.patient.position, sp = LAYOUT.student.position;
  assert.ok(Math.hypot(pl.x - pp[0], pl.z - pp[2]) > 0.5);
  assert.ok(Math.hypot(pl.x - sp[0], pl.z - sp[2]) > 1.0);
  // يواجه الطالب: اتجاه +Z بعد الدوران يشير إلى موضع الطالب.
  const dx = sp[0] - pl.x, dz = sp[2] - pl.z, l = Math.hypot(dx, dz);
  assert.ok(Math.abs(Math.sin(pl.rotationY) - dx / l) < 1e-9);
  assert.ok(Math.abs(Math.cos(pl.rotationY) - dz / l) < 1e-9);
});

test('placement falls back to the default when the layout has no examiner block', () => {
  const pl = examinerPlacement({ student: { position: [0, 0, 1.5] } });
  assert.deepEqual([pl.x, pl.y, pl.z], EXAMINER_DEFAULT.position);
  const fixed = examinerPlacement({ examiner: { position: [1, 0, 0], faceStudent: false, rotationY: 90 } });
  assert.ok(Math.abs(fixed.rotationY - Math.PI / 2) < 1e-9);
  assert.deepEqual(examinerPlacement(null).x, EXAMINER_DEFAULT.position[0]);
});

test('user-facing text is gender-neutral and says it is not in the score', () => {
  const all = Object.values(PROBE_TEXT).join(' ') + ' ' + PROBE_TITLE;
  for (const w of ['أجب', 'أجيبي', 'اكتب ', 'اكتبي', 'سجّل ', 'سجّلي', 'اضغط ', 'اضغطي', 'عزيزي', 'الطالب ']) {
    assert.ok(!all.includes(w), 'gendered wording: ' + w);
  }
  assert.ok(PROBE_TEXT.formative.includes('لا تدخل في الدرجة'));
  // في التقرير: الجملة تُقال مرة واحدة في أعلى قسم «للتعلّم»، لا في عنوان الجزء ولا على الزر.
  assert.equal(PROBE_TEXT.fromReport, 'أسئلة الفاحص (للتعلّم)');
  assert.equal(PROBE_TITLE, 'أسئلة الفاحص · Examiner questions');
});

test('report section helpers: old reports have no section', () => {
  assert.deepEqual(probeItems({}), []);
  assert.deepEqual(probeItems({ probe: null }), []);
  assert.deepEqual(probeItems(null), []);
  assert.equal(probeItems({ probe: { items: [ITEM] } }).length, 1);
});

test('report section helpers: summary, hit rows, input label, sources', () => {
  assert.equal(probeSummary({ points_hit: 7, points_total: 12 }), 'النقاط الأساسية المذكورة: 7 من 12');
  assert.equal(probeSummary(null), 'النقاط الأساسية المذكورة: 0 من 0');
  assert.deepEqual(probeHitRows(ITEM), [
    { mark: '✓', hit: true, label: 'Names STEMI' },
    { mark: '✗', hit: false, label: 'kp lad' },             // بلا اسم ⇒ المعرّف مقروءًا
  ]);
  assert.deepEqual(probeHitRows({}), []);
  assert.equal(probeInputLabel(ITEM), 'إجابة صوتية');
  assert.equal(probeInputLabel({ input_method: 'text', timed_out: true }), 'إجابة مكتوبة · انتهى الوقت');
  const src = probeSources(ITEM);
  assert.equal(src.length, 2);                               // مصدر بلا عنوان ولا اقتباس لا يُعرض
  assert.equal(src[0].href, 'https://litfl.com/x');
  assert.equal(src[1].href, null);                           // javascript: لا يصير رابطًا
});

test('index.html: probe is offered before the report at all three end points', () => {
  assert.equal((HTML.match(/offerProbeOrReport\(await r\.json\(\)\)/g) || []).length, 2);
  assert.ok(HTML.includes('offerProbeOrReport(m.report)'));
  assert.ok(HTML.includes('if (!probeOfferable(rep) || !_lastSessionId) { showReport(rep); return; }'));
  assert.ok(HTML.includes('skip.addEventListener(\'click\', () => showReport(rep))'));
  assert.ok(HTML.includes('<div id="probePanel" hidden dir="rtl"></div>'));
  assert.ok(CSS.includes('#probePanel') && CSS.includes('body.xr-on #probePanel'));
});

test('index.html: uses the probe endpoints and never the patient ones', () => {
  const start = HTML.indexOf('let _probe = null;');
  const end = HTML.indexOf('عناصر المحادثة', start);
  assert.ok(start > 0 && end > start);
  const block = HTML.slice(start, end);
  for (const path of ['/probe`', '/probe/questions/', '/probe/transcribe`', '/probe/answers`', '/report`']) {
    assert.ok(block.includes(path), 'missing endpoint ' + path);
  }
  // لا رسائل للمريض ولا تسليم: صوت الطالب يذهب إلى /probe/transcribe فقط.
  assert.ok(!block.includes('/messages') && !block.includes('/submit')
    && !block.includes("sessionId + '/audio'"));
  assert.ok(!block.includes('takeFloor') && !block.includes('sendAudio('));   // لا دور كلام مع المريض
  assert.ok(block.includes('transcript_raw') && block.includes('timed_out'));
});

test('index.html: patient is released before the examiner loads; signs off; state restored', () => {
  const a = HTML.indexOf('releaseAvatarGpu();\n        p.swapped = true;');
  const b = HTML.indexOf('await loadAvatarById(entry.id);');
  assert.ok(a > 0 && b > a, 'GPU release must come before the examiner load');
  assert.ok(HTML.includes('presentation = {};                                 // لا شحوب'));
  assert.ok(HTML.includes('examinerPlacement(LAYOUT)'));
  assert.ok(HTML.includes('examiner: { position: [0.9, 0, -0.15], faceStudent: true }'));
  // بعد الأسئلة: الحالة التالية تحمّل مريضها من جديد، والكاميرا ترجع.
  assert.ok(HTML.includes('currentAvatarId = null;'));
  assert.ok(HTML.includes('probeTeardown();                    // أسئلة الفاحص'));
});

test('index.html: report renders the probe section and the button for skipped questions', () => {
  assert.ok(HTML.includes("el('div', 'repSection repProbe')"));
  assert.ok(HTML.includes("sc.appendChild(biNode('h3', '', REPORT_BLOCKS.parts.probe))"));
  // الوسيط الثالث: اقتراح الذكاء الاصطناعي لكل نقطة إن وُجد (العدّاد يبقى على مطابقة الكلمات).
  assert.ok(HTML.includes('pItems.forEach(it => sc.appendChild(probeItemBlock(it, true, ai)))'));
  assert.ok(HTML.includes('if (probeOfferable(rep) && _lastSessionId && !_probe)'));
});

test('answer-language hint under each question: gender-neutral wording, shown in the panel', () => {
  assert.equal(PROBE_TEXT.answerHint, 'الإجابة بالعربي، والمصطلحات الطبية بالإنجليزي.');
  for (const w of ['جاوب', 'جاوبي', 'اكتب', 'اكتبي']) assert.ok(!PROBE_TEXT.answerHint.includes(w));
  assert.ok(HTML.includes("const hint = el('div', 'ppHint', PROBE_TEXT.answerHint);"));
  assert.ok(HTML.includes('[headRow, formative, q, qEn, hint, note,'));   // تحت السؤال مباشرة
  assert.ok(CSS.includes('#probePanel .ppHint'));
});

test('transcription sends the question key so Whisper gets the question terms', () => {
  const i = HTML.indexOf("fd.append('file', blob, 'answer.' + ext);");
  assert.ok(i > 0);
  assert.ok(HTML.slice(i, i + 200).includes("fd.append('question_key', q.key);"));
});

test('flag button rows: only for missed key points with a key; sent state from the server', () => {
  const it = { ...ITEM, hits: [...ITEM.hits, { key: 'kp_x', label: 'X', hit: false }],
               flagged_keys: ['kp_x'] };
  assert.deepEqual(probeFlagRows(it), [
    { key: 'kp_mi', canFlag: false, sent: false },            // ✓ ⇒ لا زر
    { key: 'kp_lad', canFlag: true, sent: false },            // ✗ ⇒ زر
    { key: 'kp_x', canFlag: true, sent: true },               // أُرسلت ⇒ «تم الإرسال»
  ]);
  assert.deepEqual(probeFlagRows({ hits: [{ key: 'kp_a', hit: false }] }),
    [{ key: 'kp_a', canFlag: false, sent: false }]);          // بلا مفتاح سؤال ⇒ لا زر
  assert.deepEqual(probeFlagRows({ question_key: 'q', hits: [{ hit: false }] }),
    [{ key: null, canFlag: false, sent: false }]);            // بلا مفتاح نقطة ⇒ لا زر
  assert.deepEqual(probeFlagRows({}), []);
  // صف لكل صف ✓/✗ وبنفس الترتيب.
  assert.equal(probeFlagRows(ITEM).length, probeHitRows(ITEM).length);
});

test('flag request: endpoint path and body', () => {
  assert.deepEqual(probeFlagRequest(42, 'pep_dx_evidence', 'kp_lad'), {
    path: '/osce/sessions/42/probe/answers/pep_dx_evidence/flags',
    body: { key_point: 'kp_lad' },
  });
});

test('flag button texts: gender-neutral, and no score wording changed', () => {
  assert.equal(PROBE_TEXT.flag, 'قلتها بصياغة ثانية');
  assert.equal(PROBE_TEXT.flagSent, 'تم الإرسال للمراجعة');
  assert.ok(PROBE_TEXT.flagFailed.includes('يمكن'));
});

test('index.html: flag button next to every ✗ row, posts the flag, then shows the sent text', () => {
  const blk = HTML.slice(HTML.indexOf('function probeItemBlock('), HTML.indexOf('function probeTeardown('));
  assert.ok(blk.includes('const flags = probeFlagRows(it);'));
  assert.ok(blk.includes('if (flags[i] && flags[i].canFlag) r.appendChild(probeFlagControl(it, flags[i]));'));
  assert.ok(blk.includes("el('button', 'ghost pFlag', PROBE_TEXT.flag)"));
  assert.ok(blk.includes("if (row.sent) return el('span', 'pFlagSent', PROBE_TEXT.flagSent);"));
  assert.ok(blk.includes("btn.replaceWith(el('span', 'pFlagSent', PROBE_TEXT.flagSent));"));
  assert.ok(blk.includes('probeFlagRequest(sid, it.question_key, row.key)'));
  assert.ok(blk.includes("method: 'POST'") && blk.includes('JSON.stringify(req.body)'));
  assert.ok(blk.includes('const sid = (_probe && _probe.sid) || _lastSessionId;'));
  // الزر لا يلمس الدرجة ولا النقاط المعروضة.
  assert.ok(!/points_hit\s*=|current_score|\.hit\s*=/.test(blk));
  assert.ok(CSS.includes('.probeItem .pFlag') && CSS.includes('.probeItem .pFlagSent'));
});

test('no secrets or keys in the probe code', () => {
  const block = HTML.slice(HTML.indexOf('let _probe = null;'), HTML.indexOf('عناصر المحادثة', HTML.indexOf('let _probe = null;')));
  assert.ok(!/api[_-]?key|gsk_|Bearer [A-Za-z0-9]{10,}/i.test(block));
});

// ---------------------------------------------------------------------------
// fix4: فشل التقييم يُسمّى، النص يبقى، والتخطّي ممكن؛ «لا أعلم» بلا ذكاء اصطناعي.
// ---------------------------------------------------------------------------

test('a skipped question is passed over locally; an answered one too', () => {
  const qs = [{ key: 'a', answered: false, skipped: true }, { key: 'b', answered: false },
              { key: 'c', answered: false }];
  assert.equal(nextQuestion(qs).key, 'b');
  assert.equal(nextQuestion([{ key: 'a', skipped: true }, { key: 'b', answered: true }]), null);
});

test('score failure: the reason is named, the text never changes with the answer', () => {
  const cases = [
    [{ network: true }, 'network'],
    [{ status: 503, code: 'probe_unavailable' }, 'server'],
    [{ status: 500 }, 'server'],
    [{ status: 401 }, 'session'],
    [{ status: 409, code: 'probe_practice_only' }, 'closed'],
    [{ status: 404 }, 'closed'],
    [{ status: 422 }, 'invalid'],
    [null, 'server'],
  ];
  for (const [f, reason] of cases) {
    const w = probeScoreFailure(f);
    assert.equal(w.reason, reason, JSON.stringify(f));
    assert.ok(w.text.startsWith(PROBE_TEXT.scoreFailed));
    assert.ok(w.text.includes(PROBE_TEXT.failWhy[reason]));
    assert.ok(w.text.endsWith(PROBE_TEXT.failKept), 'says the text is kept and skipping is possible');
  }
  assert.equal(probeScoreFailure({ status: 503, code: 'probe_unavailable' }).code, 'probe_unavailable');
  assert.match(PROBE_TEXT.failKept, /باقٍ/);
  assert.match(PROBE_TEXT.failKept, /تخطّي/);
});

test('"I do not know" is recognised in Arabic and English, only as the whole answer', () => {
  for (const t of ['لا أعلم', 'لا أعلم.', 'لا اعرف', 'ما بعرف', 'ما بعرف والله', 'مش عارف', 'مش عارفة',
                   'لا أدري', "I don't know", 'I don’t know', 'i dont know!', 'IDK', 'No idea', '  ', '',
                   "Sorry, I don't know", 'بصراحة لا أعلم']) {
    assert.equal(isDontKnow(t), true, t);
  }
  for (const t of ['لا أعلم لكن أظن STEMI', "I don't know, maybe aspirin", 'STEMI', 'ECG',
                   'لا يوجد ST elevation', 'not sure but PCI', 'aspirin 300 mg']) {
    assert.equal(isDontKnow(t), false, t);
  }
});

test('the phrase list is the same as the server list', () => {
  const py = lf(readFileSync(fileURLToPath(
    new URL('../../backend/app/osce/probe.py', import.meta.url)), 'utf8'));
  const js = lf(readFileSync(fileURLToPath(
    new URL('../../mobile/web/patient_station/lib/probe-flow.mjs', import.meta.url)), 'utf8'));
  const list = (src, open, close) => {
    const body = src.slice(src.indexOf(open) + open.length);
    return [...body.slice(0, body.indexOf(close)).matchAll(/["']([^"']+)["']/g)].map(m => m[1]);
  };
  assert.deepEqual(list(js, 'const DK_PHRASES = [', '];'), list(py, 'DONT_KNOW = (', ')\n'));
  assert.deepEqual(list(js, 'const DK_FILLERS = [', '];'), list(py, '_DK_FILLERS = (', ')\n'));
});

test('"I do not know" result: server flag first, no flag buttons on its key points', () => {
  const dk = { ...ITEM, answer_text: 'لا أعلم', points_hit: 0, dont_know: true,
               hits: [{ key: 'kp_mi', label: 'Names STEMI', hit: false }] };
  assert.equal(itemDontKnow(dk), true);
  assert.equal(itemDontKnow({ ...dk, dont_know: false }), false);
  assert.equal(itemDontKnow({ ...dk, dont_know: undefined }), true, 'old report: read from the text');
  assert.equal(itemDontKnow(ITEM), false);
  assert.deepEqual(probeFlagRows(dk).map(r => r.canFlag), [false]);
});

test('index.html: failed scoring keeps the text, stops the clock and offers to skip', () => {
  const fn = HTML.slice(HTML.indexOf('async function probeScore()'), HTML.indexOf('function probeItemBlock'));
  assert.match(fn, /probeScoreFailure\(fail\)/);
  assert.match(fn, /X-Error-Code/);
  assert.match(fn, /p\.scoreFailed = true; p\.phase = 'review'/);
  assert.doesNotMatch(fn, /input\.value = ''/, 'the typed answer is never cleared on failure');
  assert.doesNotMatch(fn, /console\.\w+\([^)]*answer_text/, 'the answer is not logged');
  assert.match(fn, /function probeSkipQuestion\(\)[\s\S]*q\.skipped = true;\s*probeAsk\(\)/);
  assert.match(HTML, /skipQ\.addEventListener\('click', probeSkipQuestion\)/);
  assert.match(HTML, /u\.skipQ\.hidden = !\(p\.scoreFailed &&/);
  assert.match(HTML, /scoreFailed: false \}\);/, 'a new question starts without the skip button');
});

test('index.html: an "I do not know" result lists key points without marks, then the model answer', () => {
  const fn = HTML.slice(HTML.indexOf('function probeItemBlock'), HTML.indexOf('function probeFlagControl'));
  assert.match(fn, /const dk = itemDontKnow\(it\)/);
  assert.match(fn, /dk \? PROBE_TEXT\.dontKnow : probeSummary\(it\)/);
  assert.match(fn, /PROBE_TEXT\.modelAnswer/);
  assert.doesNotMatch(PROBE_TEXT.dontKnow, /أنت|تفضل|عزيزي/);
});
