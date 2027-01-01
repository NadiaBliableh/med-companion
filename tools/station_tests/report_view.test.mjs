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
  examinerItems, autoScoreNote, pointsAr, REPORT_BLOCKS, bi, learnParts, passRuleText, PROBE_TITLE,
  legend, LEGEND_CRITICAL, criticalOn, resultLine, earlierRuleMissed, EARLIER_RULE_TEXT,
  SAFETY_TEXT, safetyReminders, DEDUCTION_TEXT, deductionRows, opposedNotes, deductionSumText,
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

test('legend: complete / not done, no ★ (no critical items); no ◐ (no partial credit); ◇ lives in the learning block', () => {
  const t = LEGEND.map(x => x.mark + ' ' + x.text).join('\n');
  assert.match(t, /2\/2/); assert.match(t, /0 نقاط/);
  // لا بنود حرجة: لا نجمة ولا كلمة «حرج» في المفتاح، إلا حين يقول الخادم إنها مفعّلة.
  assert.ok(!t.includes('★') && !t.includes('حرج') && !t.includes('يمنع'));
  assert.equal(legend({}), LEGEND);
  assert.equal(legend({ critical_items: false }), LEGEND);
  const on = legend({ critical_items: true }).map(x => x.mark + ' ' + x.text).join('\n');
  assert.match(on, /★ بند حرج/); assert.match(on, /يمنع تحقيق حد النجاح/);
  assert.equal(LEGEND_CRITICAL.mark, '★');
  assert.equal(criticalOn({ critical_items: 'true' }), false);   // الخادم وحده يقرّر، بقيمة true
  assert.ok(!t.includes('◇'), 'examiner items are not in the score block, so no symbol for them there');
  assert.match(REPORT_BLOCKS.examinerNote, /◇/);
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
  // لا بنود حرجة (الأصل): القائمة فارغة مهما كانت علامات البنود.
  assert.deepEqual(criticalMissed(rep), []);
  // البنود الحرجة مفعّلة من الخادم: lost وpending (لم يحدث) كلاهما «لم يتحقق».
  assert.deepEqual(criticalMissed({ ...rep, critical_items: true }), [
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

test('result line never contradicts the mark (I-657)', () => {
  // ناجح، أو تحت حدّ النجاح: الجملة العادية مع الحدّ.
  assert.equal(resultLine({ passed: true, current_score: 45, pass_mark: 31, total: 51 }),
               'النتيجة: تم تحقيق حد النجاح — حدّ النجاح 31 من 51');
  assert.equal(resultLine({ passed: false, current_score: 20, pass_mark: 31, total: 51 }),
               'النتيجة: لم يتحقق حد النجاح — حدّ النجاح 31 من 51');
  // محطة قديمة: العلامة فوق الحدّ والنتيجة «لم ينجح». السطر لا يقول «لم يتحقق حد النجاح»،
  // ويقول السبب بلا نجمة وبلا كلمة «حرج».
  const old = resultLine({ passed: false, current_score: 45, pass_mark: 31, total: 51,
                           earlier_rule_missed: [{ key: 'sf_x', label: 'X' }] });
  assert.ok(!old.includes('لم يتحقق حد النجاح'), old);
  assert.match(old, /صُحّحت هذه المحطة بالقاعدة السابقة: بند مطلوب لم يتحقق/);
  assert.match(old, /حدّ النجاح 31 من 51/);
  assert.ok(!old.includes('★') && !old.includes('حرج'), old);
  // البنود الحرجة مفعّلة: السبب هو البند الحرج.
  const on = resultLine({ passed: false, current_score: 45, pass_mark: 31, total: 51,
                          critical_items: true });
  assert.ok(!on.includes('لم يتحقق حد النجاح')); assert.match(on, /بند حرج ★ لم يتحقق/);
  for (const t of [old, on]) for (const w of ['راسب', 'ناجح']) assert.ok(!t.includes(w), w);
  assert.deepEqual(earlierRuleMissed({}), []);
  assert.ok(EARLIER_RULE_TEXT.ar && EARLIER_RULE_TEXT.en);
  assert.ok(!EARLIER_RULE_TEXT.ar.includes('حرج') && !/critical/i.test(EARLIER_RULE_TEXT.en));
});

test('safety reminders: a short heading, names from the server, no effect on the result', () => {
  assert.equal(SAFETY_TEXT.title.en, 'Worth remembering for patient safety');
  assert.equal(SAFETY_TEXT.title.ar, 'للتذكّر من أجل سلامة المريض');
  for (const t of [SAFETY_TEXT.title, SAFETY_TEXT.note]) {
    assert.ok(!/critical|must pass/i.test(t.en) && !t.ar.includes('حرج') && !t.ar.includes('★'));
  }
  const list = [{ key: 'sf_aspirin', label: 'Gives aspirin 300 mg' }];
  assert.equal(safetyReminders({ safety_reminders: list }), list);
  assert.deepEqual(safetyReminders({}), []);
  // لا تُشتقّ من البنود: تقرير قديم أو بنود حرجة مفعّلة => لا قائمة.
  assert.deepEqual(safetyReminders({ sections: [{ items: [{ key: 'a', is_critical: true, points: 0,
                                                            max_score: 1 }] }] }), []);
});

test('deductions: one line per treatment with its marks and the reason from the case file', () => {
  const rep = {
    items_score: 45, deduction_total: 4, current_score: 41,
    deductions: [
      { key: 'oxygen', label: 'Oxygen', treatment_class: 'wrong', marks: 2, item_marks: 1,
        deducted: 1, item_keys: ['sf_oxygen_only_if_low'], reason: ' SpO2 is 96% on air. ',
        source: 'NICE NG185', opposes: [] },
      { key: 'discharge_analgesia', label: '', treatment_class: 'harmful', marks: 3, item_marks: 0,
        deducted: 3, item_keys: [], reason: 'Needs surgery.', source: null,
        opposes: ['sf_surgical_referral'] },
      { key: 'zero', treatment_class: 'wrong', marks: 0, deducted: 0 },
    ],
  };
  const rows = deductionRows(rep);
  assert.deepEqual(rows.map(r => [r.key, r.label, r.marks]),
                   [['oxygen', 'Oxygen', '−2'], ['discharge_analgesia', 'discharge analgesia', '−3']]);
  assert.equal(rows[0].reason, 'SpO2 is 96% on air.');
  assert.equal(rows[0].source, 'NICE NG185');
  assert.match(rows[0].cls, /not indicated here/);
  assert.match(rows[1].cls, /can harm this patient/);
  // لا عقاب مرتين: السطر يقول كم من الخسارة محسوب في بنود الدرجة.
  assert.match(rows[0].split, /منها 1 في بنود الدرجة أدناه و1 من المجموع/);
  assert.equal(rows[1].split, '');
  assert.equal(deductionSumText(rep), 'مجموع البنود 45 − خصم العلاج 4 = 41');
  assert.equal(deductionSumText({ items_score: 45, deduction_total: 0, current_score: 45 }), '');
  assert.equal(deductionSumText({}), '');
  assert.deepEqual(deductionRows({}), []);
  assert.ok(DEDUCTION_TEXT.title.ar && DEDUCTION_TEXT.title.en);
  // I-659: بند تحقق وأُعطي أيضًا ما يعاكسه: تنبيه على البند، بأسماء العلاجات.
  const op = opposedNotes(rep);
  assert.deepEqual(Object.keys(op), ['sf_surgical_referral']);
  assert.match(op.sf_surgical_referral.prefix, /يعاكس/);
  assert.equal(op.sf_surgical_referral.labels, 'discharge analgesia');
  assert.deepEqual(opposedNotes({}), {});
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
  assert.match(REPORT_SRC, /legend\(rep\)\.forEach/);
  assert.match(REPORT_SRC, /domainTotals\(rep\)/);
  assert.match(REPORT_SRC, /criticalMissed\(rep\)/);
  assert.match(REPORT_SRC, /examinerItems\(rep\)/);
  assert.match(REPORT_SRC, /biNode\('h3', '', REPORT_BLOCKS\.parts\.examiner\)/);
  assert.match(REPORT_SRC, /autoScoreNote\(rep\)/);
  assert.ok(!REPORT_SRC.includes("'partial'") && !REPORT_SRC.includes('blocks_pass'));
  assert.match(REPORT_SRC, /biNode\('h3', '', REPORT_BLOCKS\.parts\.timing\)/);
  assert.match(STATION_HTML, /notifyApp\('open_lesson:' \+ id\)/);
  assert.match(STATION_HTML, /if \(!lessonIdOk\(id\)\) return null;/);
  assert.match(REPORT_SRC, /resultLine\(rep\)/);
});

test('page: no star and no "critical" sentence unless the server says critical items are on', () => {
  const row = STATION_HTML.slice(STATION_HTML.indexOf('function reportItemRow('),
                                 STATION_HTML.indexOf('function showReport('));
  // النجمة على البند فقط بسياق critical (= criticalOn(rep))
  assert.match(row, /ctx && ctx\.critical && it\.is_critical/);
  assert.match(REPORT_SRC, /critical: criticalOn\(rep\)/);
  // الكتل الثلاث من الخادم: حرج (مفعّل فقط)، القاعدة السابقة، للتذكّر.
  assert.match(REPORT_SRC, /earlierRuleMissed\(rep\)/);
  assert.match(REPORT_SRC, /safetyReminders\(rep\)/);
  assert.match(REPORT_SRC, /SAFETY_TEXT\.title/);
  assert.match(REPORT_SRC, /deductionRows\(rep\)/);
  assert.match(REPORT_SRC, /deductionSumText\(rep\)/);
  // لا جملة «حرج» ثابتة في التقرير أو في صف البند خارج ما يأتي من report-view.
  // الاستثناء الوحيد: كتلة criticalMissed(rep)، وهي فارغة ما لم تكن البنود الحرجة مفعّلة.
  const a = REPORT_SRC.indexOf('const crit = criticalMissed(rep)');
  const b = REPORT_SRC.indexOf('const earlier = earlierRuleMissed(rep)');
  assert.ok(a > 0 && b > a);
  assert.match(REPORT_SRC.slice(a, b), /if \(crit\.length\)/);
  for (const src of [row, REPORT_SRC.slice(0, a) + REPORT_SRC.slice(b)]) {
    // أسطر النجمة مشروطة بما يقوله الخادم (ctx.critical، rowCtx.critical، r.isCritical).
    const fixed = src.split('\n').filter(l => /حرج|★|must pass/i.test(l) && !/^\s*\/\//.test(l)
      && !/if \((ctx && ctx\.critical && it\.is_critical|rowCtx\.critical && it\.is_critical|r\.isCritical)\)/.test(l));
    assert.deepEqual(fixed, []);
  }
});

test('page: one lesson button at the top and one at the end, not one per item (I-031)', () => {
  const row = STATION_HTML.slice(STATION_HTML.indexOf('function reportItemRow('),
                                 STATION_HTML.indexOf('function showReport('));
  assert.ok(!/lessonNode|repLesson|open_lesson/.test(row), 'no lesson button inside an item row');
  assert.equal((REPORT_SRC.match(/repLessonTop/g) || []).length, 1);
  assert.equal((REPORT_SRC.match(/repLessonEnd/g) || []).length, 1);
});

test('page: programmer text is shown only with ?dev=1 (I-023)', () => {
  assert.match(STATION_CSS, /\.devOnly:not\(\.devOn\)\s*\{\s*display:\s*none\s*!important/);
  assert.match(STATION_HTML, /querySelectorAll\('\.devOnly'\)\.forEach\(n => n\.classList\.add\('devOn'\)\)/);
  assert.match(STATION_HTML, /<div class="row devOnly"/);
  assert.match(STATION_HTML, /<div class="hint devOnly">/);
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
  // لا بنود حرجة: السبب يقول فقط إن البند للممتحن، بلا كلمة «حرج» وبلا نجمة.
  assert.match(crit.reason, /يقرّره الممتحن دائمًا/);
  assert.ok(!crit.reason.includes('حرج') && !/critical/i.test(crit.reason));
  assert.equal(crit.isCritical, false);
  assert.equal(aiRubric({ ...AI_REP, critical_items: true }).rows[1].isCritical, true);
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

test('ai: wording is gender-neutral and bilingual; "not in the score" is said by the block, not here', () => {
  const all = JSON.stringify(AI_TEXT);
  for (const bad of ['الطالب ', 'الطالبة', 'ناجح', 'راسب', 'قال ', 'قالت']) assert.ok(!all.includes(bad), bad);
  assert.match(AI_TEXT.title, /AI suggestion/);
  assert.match(AI_TEXT.note.ar, /اقتراح فقط/);
  assert.match(AI_TEXT.note.ar, /القرار للممتحن/);
  assert.match(AI_TEXT.note.en, /A suggestion only/);
  assert.doesNotMatch(AI_TEXT.title + AI_TEXT.note.ar + AI_TEXT.note.en, /الدرجة|score/);
  for (const group of [AI_TEXT.suggestion, AI_TEXT.status, AI_TEXT.reason]) {
    for (const k in group) assert.ok(group[k].ar && group[k].en, k);
  }
});

test('page: AI section is separate, after the examiner items, and only when sent', () => {
  assert.match(STATION_HTML, /const aiSec = aiSectionNode\(rep\);/);
  assert.match(STATION_HTML, /if \(aiSec\) L\.appendChild\(aiSec\);/, 'inside the learning block');
  assert.ok(STATION_HTML.indexOf('const exItems = examinerItems(rep)') < STATION_HTML.indexOf('if (aiSec) L.appendChild(aiSec)'));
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
  assert.equal(h.rows[0].mark, '✓');
  assert.equal(h.rows[1].mark, '✗');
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
  assert.equal(HISTORY_TEXT.title.en, 'What did I forget to ask?');
  assert.doesNotMatch(JSON.stringify([HISTORY_TEXT.title, HISTORY_TEXT.note]), /الدرجة|score/,
    '"not in the score" is said once, at the top of the learning block');
});

test('history review: texts are gender-neutral and name no disease', () => {
  const all = JSON.stringify(HISTORY_TEXT);
  for (const w of ['عزيزي', 'عزيزتي', 'الطالب ', 'الطالبة', 'سألتَ', 'سألتِ', 'نسيتَ', 'نسيتِ', 'STEMI', 'infarction']) {
    assert.ok(!all.includes(w), w);
  }
});

test('page: the section is built only from the server block and never touches the score', () => {
  assert.match(STATION_HTML, /const histSec = historySectionNode\(rep\);\s*if \(histSec\) L\.appendChild\(histSec\);/);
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
  for (const c of ['.repHistory .hrItem', '.hr-missed .hrGroupTitle', '.hrQuestion[hidden]', '.repHistory .hrLine']) {
    assert.ok(STATION_CSS.includes(c), c);
  }
});

// ----------------------------------------------------------------------------
// fix4: التقرير قسمان. تخطيط فقط: لا علامة ولا قاعدة نجاح تتغيّر.
// ----------------------------------------------------------------------------

test('two blocks: titles in both languages, interface language first', () => {
  assert.equal(bi(REPORT_BLOCKS.counts), 'يدخل في الدرجة · Counts in the score');
  assert.equal(bi(REPORT_BLOCKS.counts, 'en'), 'Counts in the score · يدخل في الدرجة');
  assert.equal(bi(REPORT_BLOCKS.learn), 'للتعلّم، لا يدخل في الدرجة · For learning, not in the score');
  assert.match(REPORT_BLOCKS.learnNote.ar, /لا يغيّر الدرجة ولا حدّ النجاح/);
  assert.match(REPORT_BLOCKS.learnNote.en, /neither the score nor the pass mark/);
});

test('"not in the score" is said once: no part title or part note repeats it', () => {
  const partTexts = JSON.stringify([REPORT_BLOCKS.parts, REPORT_BLOCKS.examinerNote, HISTORY_TEXT.title,
    HISTORY_TEXT.note, AI_TEXT.title, AI_TEXT.note, PROBE_TITLE]);
  assert.doesNotMatch(partTexts, /لا (ي|ت)دخل في الدرجة|غير محسوب|not in the score|outside the score|للمعلومة فقط/);
  const show = STATION_HTML.slice(STATION_HTML.indexOf('function showReport(rep)'),
                                  STATION_HTML.indexOf('function offerProbeOrReport'));
  assert.equal(show.split('REPORT_BLOCKS.learnNote').length - 1, 1);
  assert.doesNotMatch(show, /لا يدخل في الدرجة|غير محسوبة في الدرجة|للمعلومة فقط/);
});

test('learning block lists only the parts this report has, in display order', () => {
  assert.deepEqual(learnParts({}), []);
  assert.deepEqual(learnParts({ mode: 'exam', timeline: [{ kind: 'x' }] }), ['timing']);
  const full = { history_review: { headings: [{ id: 'allergies', asked: false }] },
                 examiner_items: [{ key: 'a', max_score: 1 }], timeline: [{}],
                 probe: { items: [{ question_key: 'q' }] } };
  assert.deepEqual(learnParts(full), ['history', 'examiner', 'timing', 'probe']);
  for (const k of learnParts(full)) assert.ok(REPORT_BLOCKS.parts[k].ar && REPORT_BLOCKS.parts[k].en, k);
});

test('pass rule sentence: the mark alone; two conditions only when critical items are on; computes nothing', () => {
  const t = passRuleText({ pass_mark: 28, total: 46 });
  assert.equal(t, 'النجاح بالعلامة وحدها: الوصول إلى حدّ النجاح (28 من 46).');
  assert.ok(!t.includes('حرج') && !t.includes('★') && !t.includes('معًا'));
  assert.doesNotMatch(passRuleText({ total: 46 }), /من 46/);
  const on = passRuleText({ pass_mark: 28, total: 46, critical_items: true });
  assert.match(on, /28 من 46/); assert.match(on, /كل بند حرج ★/); assert.match(on, /معًا/);
  for (const w of ['راسب', 'ناجح', 'نجحتَ', 'نجحتِ']) assert.ok(!(t + on).includes(w), w);
});

test('history review: two groups, asked then not asked, each with its count; one line per row', () => {
  const rep = { history_review: { headings: [
    { id: 'presenting_complaint', asked: true }, { id: 'home_life', asked: false },
    { id: 'allergies', asked: false }, { id: 'medications', asked: true }] } };
  const h = historyReview(rep);
  assert.deepEqual(h.groups.map(g => g.id), ['asked', 'notAsked']);
  assert.deepEqual(h.groups.map(g => g.title), ['✓ سُئل عنه · Asked (2)', '✗ لم يُسأل عنه · Not asked (2)']);
  assert.deepEqual(h.groups[0].rows.map(r => r.id), ['presenting_complaint', 'medications']);
  assert.deepEqual(h.groups[1].rows.map(r => r.id), ['home_life', 'allergies']);
  const r = h.groups[1].rows[1];
  assert.deepEqual([r.first, r.second, r.firstLang], ['الحساسية', 'Allergies', 'ar']);
  assert.ok(r.question.first.startsWith('سؤال مناسب: ') && r.question.second.startsWith('A good question: '));
  // English interface: English first, in the names, the group titles and the question
  const e = historyReview(rep, 'en');
  assert.deepEqual(e.groups.map(g => g.title), ['✓ Asked · سُئل عنه (2)', '✗ Not asked · لم يُسأل عنه (2)']);
  const er = e.groups[1].rows[1];
  assert.deepEqual([er.first, er.second, er.firstLang], ['Allergies', 'الحساسية', 'en']);
  assert.ok(er.question.first.startsWith('A good question: '));
  // an empty group is left out
  const all = historyReview({ history_review: { headings: [{ id: 'allergies', asked: true }] } });
  assert.deepEqual(all.groups.map(g => g.id), ['asked']);
});

test('page: block 1 open with the score and its items; block 2 closed with the learning parts', () => {
  const show = STATION_HTML.slice(STATION_HTML.indexOf('function showReport(rep)'),
                                  STATION_HTML.indexOf('function offerProbeOrReport'));
  assert.match(show, /reportBlock\('repCounts', REPORT_BLOCKS\.counts, '', true\)/);
  assert.match(show, /reportBlock\('repLearn', REPORT_BLOCKS\.learn,[\s\S]*?, false\)/);
  const i = (x) => { const n = show.indexOf(x); assert.ok(n > 0, x); return n; };
  const b1 = i("reportBlock('repCounts'"), b2 = i("reportBlock('repLearn'");
  for (const x of ["el('div', 'scoreBig')", 'resultLine(rep)', 'autoScoreNote(rep)', 'passRuleText(rep)',
                   'criticalMissed(rep)', 'safetyReminders(rep)', 'deductionRows(rep)', 'domainTotals(rep)',
                   'legend(rep).forEach', 'reportItemRow(']) {
    assert.ok(i(x) > b1 && i(x) < b2, 'in the score block: ' + x);
  }
  for (const x of ['historySectionNode(rep)', 'const exItems = examinerItems(rep)', 'L.appendChild(aiSec)',
                   "'repSection repTimeline'", 'probeSectionNode(rep)']) {
    assert.ok(i(x) > b2, 'in the learning block: ' + x);
  }
  assert.ok(i('historySectionNode(rep)') < i('const exItems') && i('const exItems') < i("'repSection repTimeline'")
    && i("'repSection repTimeline'") < i('probeSectionNode(rep)'), 'order: forgot to ask, examiner items, timing, examiner questions');
  // examiner items never reach the score block
  assert.match(show, /filter\(it => itemOutcome\(it\) !== 'examiner'\)/);
  // the inside-the-patient button sits above both blocks
  assert.match(show, /m\.insertBefore\(row, counts\.node\)/);
});

test('page: the layout change computes no mark and no pass decision', () => {
  const show = STATION_HTML.slice(STATION_HTML.indexOf('function reportBlock('),
                                  STATION_HTML.indexOf('function offerProbeOrReport'));
  assert.doesNotMatch(show, /rep\.passed\s*=[^=]|rep\.current_score\s*=[^=]|rep\.pass_mark\s*=[^=]|rep\.total\s*=[^=]/);
  assert.doesNotMatch(show, /Math\.(ceil|floor|round)|reduce\(/);
  const view = read('lib/report-view.mjs');
  const rule = view.slice(view.indexOf('export function passRuleText'), view.indexOf('/** عدد النقاط بالعربي'));
  assert.doesNotMatch(rule, /passed|>=|<=|critical_failed/);
});

test('css: the two blocks and the one-line history rows', () => {
  for (const c of ['.repBlock', '.repBlockHead', '.repBlockBody', '.repLearnNote', '.repHistory .hrGroupTitle',
                   '.repHistory .hrLine', 'white-space: nowrap', 'text-overflow: ellipsis']) {
    assert.ok(STATION_CSS.includes(c), c);
  }
});
