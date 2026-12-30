// اختبارات mobile/web/patient_station/lib/report-view.mjs (عرض التقرير النهائي) والتوصيل في index.html.
//
// التشغيل (من جذر المستودع):
//   node --test tools/station_tests/report_view.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import {
  SECTION_LABELS, OUTCOME_AR, LEGEND, resultText, fmtPoints, sectionLabel, itemLabel,
  itemOutcome, evidenceParts, safeUrl, lessonIdOk, domainTotals, criticalMissed,
  examinerItems, autoScoreNote, pointsAr,
} from '../../mobile/web/patient_station/lib/report-view.mjs';

const read = (rel) => readFileSync(fileURLToPath(
  new URL('../../mobile/web/patient_station/' + rel, import.meta.url)), 'utf8');
const STATION_HTML = read('index.html');
const STATION_CSS = read('ui-web.css');

test('result text is gender-neutral (no راسب/ناجحة)', () => {
  assert.equal(resultText(true), 'النتيجة: تم تحقيق حد النجاح');
  assert.equal(resultText(false), 'النتيجة: لم يتحقق حد النجاح');
});

test('final outcomes only: no pending / deferred wording', () => {
  const all = Object.values(OUTCOME_AR).join(' ');
  assert.ok(!all.includes('قيد الانتظار') && !all.includes('بتتقيّم'));
  assert.deepEqual(Object.keys(OUTCOME_AR).sort(), ['done', 'examiner', 'not_done']); // لا جزئي
});

test('outcome: server value wins, else derived from points', () => {
  assert.equal(itemOutcome({ outcome: 'examiner', points: 0, max_score: 2 }), 'examiner');
  assert.equal(itemOutcome({ points: 2, max_score: 2, status: 'earned' }), 'done');
  assert.equal(itemOutcome({ points: 1, max_score: 2 }), 'not_done');   // لا درجات جزئية
  assert.equal(itemOutcome({ points: 0, max_score: 2, status: 'pending' }), 'not_done');
  assert.equal(itemOutcome({ points: 0, max_score: 2, status: 'deferred', evidence_type: 'llm' }),
               'examiner');
  assert.equal(itemOutcome({ points: 0, max_score: 2, status: 'deferred' }), 'examiner');
  assert.equal(itemOutcome({ outcome: 'bogus', points: 0, max_score: 1, status: 'lost' }), 'not_done');
});

test('legend: complete / not done, ★ critical, examiner; no ◐ (no partial credit)', () => {
  const t = LEGEND.map(x => x.mark + ' ' + x.text).join('\n');
  assert.match(t, /2\/2/); assert.match(t, /0 نقاط/);
  assert.match(t, /★ بند حرج/); assert.match(t, /يمنع تحقيق حد النجاح/);
  assert.match(t, /◇ يقيّمه الممتحن/);
  assert.ok(!t.includes('◐') && !t.includes('1/2') && !t.includes('جزئي'));
});

test('auto score note: automatic total, examiner items outside it', () => {
  const t = autoScoreNote({ total: 51, examiner: { count: 5, points: 5 } });
  assert.match(t, /البنود التي تُقيَّم آليًا فقط \(51 نقطة\)/);
  assert.match(t, /بنود يقيّمها الممتحن: 5 \(5 نقاط\)/);
  assert.deepEqual([1, 2, 4, 10, 11, 51].map(pointsAr),
                   ['نقطة واحدة', 'نقطتان', '4 نقاط', '10 نقاط', '11 نقطة', '51 نقطة']);
  assert.match(t, /يقيّمها الممتحن/);
  assert.ok(!autoScoreNote({ total: 10, examiner: { count: 0 } }).includes('الممتحن'));
});

test('labels: human label, never the internal id', () => {
  assert.equal(itemLabel({ key: 'comm_intro_consent', label: 'Introduces self and gains consent' }),
               'Introduces self and gains consent');
  assert.equal(itemLabel({ key: 'comm_intro_consent', label: null }), 'comm intro consent');
  for (const k of ['history', 'communication', 'physical_exam', 'investigations',
                   'clinical_reasoning', 'safety', 'other']) {
    assert.ok(SECTION_LABELS[k] && SECTION_LABELS[k] !== k && /[\u0600-\u06FF]/.test(SECTION_LABELS[k])
              && !SECTION_LABELS[k].includes('_'), k);
  }
  assert.equal(sectionLabel('physical_exam'), 'الفحص السريري (Physical examination)');
});

test('points print without .0', () => {
  assert.equal(fmtPoints(2), '2'); assert.equal(fmtPoints(2.0), '2');
  assert.equal(fmtPoints(1.5), '1.5'); assert.equal(fmtPoints(null), '0');
});

test('evidence: quote or action name + m:ss, never msg#/act#', () => {
  assert.deepEqual(evidenceParts({ kind: 'message', text: 'when did the pain start?', t_seconds: 65 }),
                   { time: '1:05', prefix: 'ما قيل: ', label: '«when did the pain start?»', quote: true });
  assert.deepEqual(evidenceParts({ kind: 'intervention', key: 'aspirin_300', text: 'Aspirin 300 mg',
                                   t_seconds: 200 }),
                   { time: '3:20', prefix: 'علاج: ', label: 'Aspirin 300 mg', quote: false });
  assert.equal(evidenceParts({ kind: 'finding', key: 'ecg', text: '12-lead ECG', t_seconds: 5 }).label,
               '12-lead ECG');
  assert.equal(evidenceParts({ kind: 'viewed', key: 'ecg', text: '12-lead ECG', t_seconds: 9 }).prefix,
               'فتح نتيجة: ');
  assert.equal(evidenceParts({ kind: 'protocol', key: 'hand_hygiene', text: 'hand_hygiene' }).label,
               'تعقيم اليدين');
  assert.equal(evidenceParts({ kind: 'auscultation', key: 'aortic', text: 'aortic' },
                             { aortic: 'البؤرة الأبهرية' }).label, 'البؤرة الأبهرية');
  // موقع/إجراء غير معروف: نص مقروء بدل المعرّف الخام.
  assert.equal(evidenceParts({ kind: 'protocol', key: 'gown_on', text: 'gown_on' }).label, 'gown on');
  assert.equal(evidenceParts(null), null);
  assert.equal(evidenceParts({ kind: 'message', text: '   ' }), null);
});

test('source link: http(s) only', () => {
  assert.equal(safeUrl('https://www.nice.org.uk/guidance/ng185'), 'https://www.nice.org.uk/guidance/ng185');
  assert.equal(safeUrl('javascript:alert(1)'), null);
  assert.equal(safeUrl(''), null);
});

test('lesson id: only a plain lesson id goes to the app', () => {
  assert.ok(lessonIdOk('im.cvs.chest-pain'));
  for (const bad of ['', null, '../x', 'im.cvs.chest pain', 'IM.CVS', 'a'.repeat(101)]) {
    assert.ok(!lessonIdOk(bad), String(bad));
  }
});

test('domains, critical missed and examiner items: from the server, else from the items', () => {
  const rep = {
    critical_failed: ['sf_aspirin', 'sf_ecg'],
    sections: [
      { section: 'safety', items: [
        { key: 'sf_aspirin', label: 'Gives aspirin 300 mg', is_critical: true, points: 0, max_score: 2,
          status: 'lost' },
        { key: 'sf_ecg', label: 'Requests ECG', is_critical: true, points: 0, max_score: 1,
          status: 'pending' },
        { key: 'sf_o2', label: 'Oxygen if hypoxic', is_critical: false, points: 1, max_score: 1,
          status: 'earned' }] },
      { section: 'clinical_reasoning', items: [
        { key: 'cr_x', label: 'Explains', is_critical: false, points: 0, max_score: 2,
          status: 'deferred', evidence_type: 'llm' }] },
    ],
  };
  // قسم كله للممتحن لا يظهر في مجاميع الأقسام الآلية.
  assert.deepEqual(domainTotals(rep), [{ section: 'safety', points: 1, max_score: 4 }]);
  // lost وpending (لم يحدث) كلاهما «لم يتحقق».
  assert.deepEqual(criticalMissed(rep), [
    { key: 'sf_aspirin', label: 'Gives aspirin 300 mg' },
    { key: 'sf_ecg', label: 'Requests ECG' },
  ]);
  assert.deepEqual(examinerItems(rep).map(i => i.key), ['cr_x']);
  const fromServer = { domains: [{ section: 'x', points: 1, max_score: 1 }],
                       critical_missed: [], examiner_items: [{ key: 'e' }] };
  assert.equal(domainTotals(fromServer), fromServer.domains);
  assert.deepEqual(criticalMissed(fromServer), []);
  assert.deepEqual(examinerItems(fromServer), [{ key: 'e' }]);
});

// ---------------------------------------------------------------- التوصيل في الصفحة
const REPORT_SRC = (() => {
  const a = STATION_HTML.indexOf('function showReport(');
  const b = STATION_HTML.indexOf('// ----------------------------- عناصر المحادثة', a);
  return STATION_HTML.slice(a, b);
})();

test('page: the report no longer prints ids, msg#/act#, pending wording or راسبة', () => {
  assert.ok(REPORT_SRC.length > 500);
  for (const bad of ["'msg#'", "'act#'", 'قيد الانتظار', 'بتتقيّم بالنهاية', 'راسبة', 'ناجحة',
                     'it.key +', "el('h3', '', sec.section)", "' *'"]) {
    assert.ok(!REPORT_SRC.includes(bad), bad);
  }
  assert.ok(!/STATUS_AR/.test(STATION_HTML));
});

test('page: legend, domains, critical list, timeline kept, lesson via the app channel', () => {
  assert.match(REPORT_SRC, /LEGEND\.forEach/);
  assert.match(REPORT_SRC, /domainTotals\(rep\)/);
  assert.match(REPORT_SRC, /criticalMissed\(rep\)/);
  assert.match(REPORT_SRC, /examinerItems\(rep\)/);
  assert.match(REPORT_SRC, /يقيّمها الممتحن \(غير محسوبة في الدرجة الآلية\)/);
  assert.match(REPORT_SRC, /autoScoreNote\(rep\)/);
  assert.ok(!REPORT_SRC.includes("'partial'") && !REPORT_SRC.includes('blocks_pass'));
  assert.match(REPORT_SRC, /للمعلومة فقط — لا يدخل في الدرجة/);
  assert.match(STATION_HTML, /notifyApp\('open_lesson:' \+ id\)/);
  assert.match(STATION_HTML, /if \(!lessonIdOk\(id\)\) return null;/);
  assert.match(STATION_HTML, /resultText\(rep\.passed\)/);
});

test('css: report classes exist', () => {
  for (const c of ['.repLegend', '.repCrit', '.repItem.ritem', '.ritem .rwhy', '.st.o-done',
                   '.st.o-not_done', '.st.o-examiner', '.repAutoNote']) {
    assert.ok(STATION_CSS.includes(c), c);
  }
  assert.ok(!STATION_CSS.includes('o-partial'));
});

// ----------------------------------------------------------------------------
// اقتراح الذكاء الاصطناعي (rep.ai_review): قسم مستقل خارج الدرجة.
// ----------------------------------------------------------------------------
import { AI_TEXT, aiRubric, aiProbe, aiPending, aiStatusText,
} from '../../mobile/web/patient_station/lib/report-view.mjs';

const AI_REP = {
  ai_review: {
    rubric: { status: 'ready', skipped_messages: 2, items: [
      { key: 'comm_intro_consent', label: 'Introduces self', max_score: 1, is_critical: false,
        suggestion: 'met', reason: 'ok',
        quotes: [{ text: 'أنا طالبة طب، ممكن أتأكد من اسمك؟', by: 7, t_seconds: 12 }], examiner: null },
      { key: 'comm_ice', label: '', max_score: 1, is_critical: true,
        suggestion: 'needs_examiner', reason: 'critical_item', quotes: [],
        examiner: { decision: 'not_met', note: ' asked nothing about worries ' } },
      { key: 'comm_summary', label: 'Summarises', max_score: 1, suggestion: null, reason: null,
        quotes: [], examiner: null },
    ] },
    probe: { status: 'ready', items: [
      { question_key: 'pep_mx', key_point: 'kp_aspirin', label: 'Aspirin', keyword_hit: true,
        suggestion: 'not_met', reason: 'contradiction_quote',
        quotes: [{ text: 'ما بعطي aspirin' }], examiner: null },
    ] },
  },
};

test('ai: no section when the server sends none (flag off, exam mode, old report)', () => {
  assert.equal(aiRubric({}), null);
  assert.equal(aiRubric({ ai_review: null }), null);
  assert.equal(aiRubric({ ai_review: { rubric: { status: 'ready', items: [] } } }), null);
  assert.equal(aiProbe({ ai_review: { rubric: null, probe: null } }), null);
  assert.equal(aiPending({}), false);
});

test('ai: rubric rows carry a suggestion, the quote and the examiner decision, never points', () => {
  const ai = aiRubric(AI_REP);
  assert.equal(ai.status, 'ready');
  assert.equal(ai.statusText, '');
  assert.match(ai.skippedText, /: 2 · .*: 2$/);
  const [met, crit, none] = ai.rows;
  assert.equal(met.chip, '✓ يبدو متحققًا · Looks met');
  assert.equal(met.reason, '');                                   // 'ok' explains nothing
  assert.deepEqual(met.quotes, [{ text: '«أنا طالبة طب، ممكن أتأكد من اسمك؟»', by: 7, time: '0:12' }]);
  assert.equal(crit.label, 'comm ice');                           // id never shown raw
  assert.equal(crit.chip, '◇ يحتاج ممتحنًا · Needs an examiner');
  assert.match(crit.reason, /بند حرج/);
  assert.equal(crit.examiner.text, 'قرار الممتحن · Examiner: غير متحقق · not met');
  assert.equal(crit.examiner.note, 'asked nothing about worries');
  assert.equal(none.chip, '');
  assert.equal(none.suggestion, null);
  for (const r of ai.rows) assert.ok(!('points' in r) && !('score' in r));
});

test('ai: key point suggestion sits beside the keyword result', () => {
  const ai = aiProbe(AI_REP);
  const row = ai.get('pep_mx', 'kp_aspirin');
  assert.equal(row.chip, '✗ يبدو غير متحقق · Looks not met');
  assert.match(row.reason, /قيل عكس النقطة · the opposite was said/);
  assert.deepEqual(row.quotes, [{ text: '«ما بعطي aspirin»', by: null, time: '' }]);
  assert.equal(ai.get('pep_mx', 'kp_none'), null);
});

test('ai: pending, unavailable and incomplete say so in Arabic and English', () => {
  for (const s of ['pending', 'unavailable', 'incomplete']) {
    const t = aiStatusText(s);
    assert.ok(t.includes(AI_TEXT.status[s].ar) && t.includes(AI_TEXT.status[s].en), s);
  }
  assert.equal(aiStatusText('ready'), '');
  const rub = (status) => ({ ai_review: { rubric: { status, items: [{ key: 'a' }] }, probe: null } });
  assert.equal(aiPending(rub('pending')), true);
  assert.equal(aiPending(rub('unavailable')), false);
  assert.equal(aiPending({ ai_review: { rubric: null, probe: { status: 'pending', items: [] } } }), true);
  assert.equal(aiRubric(rub('unavailable')).rows[0].chip, '');    // no suggestion is invented
});

test('ai: wording is gender-neutral, bilingual, and says it is outside the score', () => {
  const all = JSON.stringify(AI_TEXT);
  for (const bad of ['الطالب ', 'الطالبة', 'ناجح', 'راسب', 'قال ', 'قالت']) assert.ok(!all.includes(bad), bad);
  assert.match(AI_TEXT.title, /غير محسوب في الدرجة/);
  assert.match(AI_TEXT.title, /AI suggestion/);
  assert.match(AI_TEXT.note.ar, /ليس جزءًا من الدرجة ولا من حد النجاح/);
  assert.match(AI_TEXT.note.en, /not part of the score or the pass mark/);
  for (const group of [AI_TEXT.suggestion, AI_TEXT.status, AI_TEXT.reason]) {
    for (const k in group) assert.ok(group[k].ar && group[k].en, k);
  }
});

test('page: AI section is separate, after the examiner items, and only when sent', () => {
  assert.match(STATION_HTML, /const aiSec = aiSectionNode\(rep\);\s*if \(aiSec\) m\.appendChild\(aiSec\);/);
  assert.ok(STATION_HTML.indexOf('examinerItems(rep)') < STATION_HTML.indexOf('const aiSec = aiSectionNode(rep)'));
  assert.match(STATION_HTML, /el\('div', 'repSection repAi'\)/);
  assert.match(STATION_HTML, /if \(!ai\) return null;/);
  // الاقتراح لا يدخل الدرجة المعروضة ولا مجموع الأقسام.
  const aiFn = STATION_HTML.slice(STATION_HTML.indexOf('function aiSectionNode'),
                                  STATION_HTML.indexOf('function probeSectionNode'));
  assert.ok(!/current_score|pass_mark|fmtPoints|domainTotals/.test(aiFn));
});

test('page: probe counter stays keyword-based; the suggestion is beside each key point', () => {
  assert.match(STATION_HTML, /probeItemBlock\(it, true, ai\)/);
  assert.match(STATION_HTML, /probeItemBlock\(out, false\)/);      // أثناء الأسئلة: بلا اقتراح
  assert.match(STATION_HTML, /sc\.appendChild\(el\('div', 'repMeta', probeSummary\(rep\.probe\)\)\)/);
  assert.match(STATION_HTML, /ai\.get\(it\.question_key,/);
});

test('page: a pending suggestion refreshes its own section only, a few times', () => {
  const fn = STATION_HTML.slice(STATION_HTML.indexOf('function watchAiSuggestion'),
                                STATION_HTML.indexOf('function showReport'));
  assert.match(fn, /if \(!aiPending\(rep\) \|\| !sid \|\| tries >= AI_POLL_MAX\) return;/);
  assert.match(fn, /replaceWith\(node\)/);
  assert.ok(!/showReport\(|notifyApp\(|setStatus\(/.test(fn));     // لا إعادة رسم ولا إشعار ثانٍ
  assert.match(STATION_HTML, /notifyApp\('session_ended'\);\s*watchAiSuggestion\(rep\);/);
});

test('css: AI suggestion classes exist', () => {
  for (const c of ['.aiChip.s-met', '.aiChip.s-not_met', '.aiChip.s-needs_examiner', '.aiQuote',
                   '.aiExaminer', '.probeItem .pAi']) {
    assert.ok(STATION_CSS.includes(c), c);
  }
});

// ----- «ماذا فاتني أن أسأل؟» (rep.history_review): للمراجعة فقط، خارج الدرجة -----
import { HISTORY_TEXT, historyReview } from '../../mobile/web/patient_station/lib/report-view.mjs';

const HISTORY_IDS = ['presenting_complaint', 'associated_symptoms', 'past_history', 'medications',
                     'allergies', 'family_history', 'lifestyle', 'home_life', 'ideas_concerns'];

test('history review: no block (exam, old report, empty) gives no section', () => {
  assert.equal(historyReview({}), null);
  assert.equal(historyReview({ history_review: null }), null);
  assert.equal(historyReview({ history_review: { headings: [] } }), null);
  assert.equal(historyReview({ history_review: { headings: [{ id: 'unknown_heading', asked: false }] } }), null);
});

test('history review: asked and not asked rows; a question only for a missed heading', () => {
  const h = historyReview({ history_review: { headings: [
    { id: 'presenting_complaint', asked: true }, { id: 'home_life', asked: false },
    { id: 'made_up', asked: false }, { id: 'allergies', asked: 'yes' }] } });
  assert.deepEqual(h.rows.map(r => r.id), ['presenting_complaint', 'home_life', 'allergies']);
  assert.equal(h.missed, 2);                       // asked must be exactly true
  assert.equal(h.allAskedText, '');
  assert.equal(h.rows[0].question, null);
  assert.match(h.rows[0].chip, /^✓ /);
  assert.match(h.rows[1].chip, /^✗ /);
  assert.equal(h.rows[1].question.en, HISTORY_TEXT.headings.home_life.q.en);
  assert.equal(h.rows[1].label, 'البيت والحياة اليومية · Home and daily life');
  const all = historyReview({ history_review: { headings: [{ id: 'allergies', asked: true }] } });
  assert.equal(all.missed, 0);
  assert.ok(all.allAskedText.includes('Every heading'));
});

test('history review: every server heading has a name and one question, Arabic and English', () => {
  assert.deepEqual(Object.keys(HISTORY_TEXT.headings), HISTORY_IDS);
  const server = read('../../../backend/app/osce/history_review.py');
  for (const id of HISTORY_IDS) {
    assert.ok(server.includes('("' + id + '"'), id);
    const t = HISTORY_TEXT.headings[id];
    assert.ok(t.ar && t.en && t.q.ar && t.q.en, id);
    assert.ok(t.q.ar.trim().endsWith('؟') && t.q.en.trim().endsWith('?'), id);   // one question
  }
  assert.match(HISTORY_TEXT.title, /لا يدخل في الدرجة/);
  assert.match(HISTORY_TEXT.note.en, /does not change the score or the pass mark/);
});

test('history review: texts are gender-neutral and name no disease', () => {
  const all = JSON.stringify(HISTORY_TEXT);
  for (const w of ['عزيزي', 'عزيزتي', 'الطالب ', 'الطالبة', 'سألتَ', 'سألتِ', 'نسيتَ', 'نسيتِ', 'STEMI', 'infarction']) {
    assert.ok(!all.includes(w), w);
  }
});

test('page: the section is built only from the server block and never touches the score', () => {
  assert.match(STATION_HTML, /const histSec = historySectionNode\(rep\);\s*if \(histSec\) m\.appendChild\(histSec\);/);
  const fn = STATION_HTML.slice(STATION_HTML.indexOf('function historySectionNode'),
                                STATION_HTML.indexOf('function probeSectionNode'));
  assert.match(fn, /if \(!h\) return null;/);
  assert.ok(!/current_score|pass_mark|fmtPoints|domainTotals|apiFetch|sessionId/.test(fn));
  assert.match(fn, /q\.hidden = true/);                    // the question is hidden until a tap
  assert.match(fn, /aria-expanded/);
  // only inside the final report: not in the live panel or the end form
  assert.equal(STATION_HTML.split('historySectionNode(').length - 1, 2);
  assert.ok(STATION_HTML.indexOf('function showReport') < STATION_HTML.indexOf('const histSec'));
});

test('css: history review classes exist', () => {
  for (const c of ['.repHistory .hrItem', '.hr-missed .hrChip', '.hrQuestion[hidden]']) {
    assert.ok(STATION_CSS.includes(c), c);
  }
});
