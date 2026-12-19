// عرض التقرير النهائي للطالب (دوال نقية بلا DOM، تُختبر بـnode --test).
// لا تحسب الدرجة ولا تغيّرها: تقرأ ما أرسله الخادم وتحوّله لنص مقروء:
// اسم البند بدل معرّفه، حالة نهائية، دليل مقروء بدل msg#/act#، وأسماء الأقسام.

import { fmtClock, timelineParts } from './station-modes.mjs';

/** أسماء الأقسام كما تظهر للطالب (المفتاح الداخلي لا يظهر أبدًا). */
export const SECTION_LABELS = {
  history:            'التاريخ المرضي (History)',
  communication:      'التواصل (Communication)',
  physical_exam:      'الفحص السريري (Physical examination)',
  investigations:     'الفحوصات (Investigations)',
  clinical_reasoning: 'الاستدلال السريري (Clinical reasoning)',
  safety:             'السلامة والعلاج (Safety & management)',
  other:              'الخطة وأمور أخرى (Plan & other)',
};

/** نص الحالة النهائية لكل بند بعد التسليم (لا "قيد الانتظار" ولا "بتتقيّم بالنهاية"). */
export const OUTCOME_AR = {
  done:     'مكتمل',
  partial:  'جزئي',
  not_done: 'لم يتم',
  examiner: 'يقيّمه الممتحن — غير محسوب آليًا',
};

export const OUTCOME_MARK = { done: '✓', partial: '◐', not_done: '✗', examiner: '◇' };

/** مفتاح الرموز في أعلى التقرير. */
export const LEGEND = [
  { mark: '✓', text: 'مكتمل = كامل النقاط (مثلًا 2/2 أو 1/1)' },
  { mark: '◐', text: 'جزئي = جزء من النقاط (مثلًا 1/2)' },
  { mark: '✗', text: 'لم يتم = 0 نقاط' },
  { mark: '★', text: 'بند حرج' },
  { mark: '◇', text: 'يقيّمه الممتحن — غير محسوب آليًا' },
];

/** نص النتيجة (محايد للجنسين). */
export function resultText(passed) {
  return passed ? 'النتيجة: تم تحقيق حد النجاح' : 'النتيجة: لم يتحقق حد النجاح';
}

/** 2 بدل 2.0، و1.5 تبقى 1.5. */
export function fmtPoints(n) {
  const v = Number(n) || 0;
  return Number.isInteger(v) ? String(v) : String(Math.round(v * 10) / 10);
}

const ID_RE = /^[a-z0-9]+(?:[_.\-][a-z0-9]+)*$/;

/** معرّف داخلي (sf_aspirin_300) ⇒ نص مقروء احتياطي ("sf aspirin 300") إن غاب الاسم. */
function humanize(key) {
  return String(key || '').replace(/[_.]+/g, ' ').trim();
}

export function sectionLabel(section) {
  return SECTION_LABELS[section] || humanize(section);
}

/** اسم البند = criterion_text من ملف الحالة؛ المعرّف لا يظهر. */
export function itemLabel(item) {
  const l = item && typeof item.label === 'string' ? item.label.trim() : '';
  return l || humanize(item && item.key);
}

/** الحالة النهائية: من الخادم (outcome)، وإلا تُستنتج من النقاط (تقرير قديم). */
export function itemOutcome(item) {
  if (item && OUTCOME_AR[item.outcome]) return item.outcome;
  const p = Number(item && item.points) || 0, mx = Number(item && item.max_score) || 0;
  if (mx > 0 && p >= mx) return 'done';
  if (p > 0) return 'partial';
  if (item && item.status === 'deferred' && item.evidence_type === 'llm') return 'examiner';
  return 'not_done';
}

/** دليل البند بصيغة مقروءة: {time, prefix, label, quote} أو null.
 *  رسالة ⇒ اقتباس قصير؛ فعل ⇒ اسمه (فحص، علاج، تسمّع...). مع الوقت m:ss. */
export function evidenceParts(ev, siteNames = {}) {
  if (!ev || typeof ev !== 'object') return null;
  if (ev.kind === 'message') {
    const q = String(ev.text || '').trim();
    if (!q) return null;
    return { time: fmtClock(ev.t_seconds), prefix: 'ما قيل: ', label: '«' + q + '»', quote: true };
  }
  if (ev.kind === 'viewed') {
    return { time: fmtClock(ev.t_seconds), prefix: 'فتح نتيجة: ',
             label: ev.text || humanize(ev.key), quote: false };
  }
  const p = timelineParts({ kind: ev.kind, key: ev.key, t_seconds: ev.t_seconds,
                            label: ev.kind === 'protocol' || ev.kind === 'auscultation'
                              ? null : ev.text }, siteNames);
  let label = p.label;
  if (!label || (ID_RE.test(label) && label === ev.key)) label = humanize(ev.key) || '';
  if (!label) return null;
  return { time: p.time, prefix: p.prefix, label, quote: false };
}

/** رابط المصدر: http(s) فقط، وإلا null (لا javascript: ولا غيره). */
export function safeUrl(u) {
  try {
    const url = new URL(String(u || ''));
    return url.protocol === 'https:' || url.protocol === 'http:' ? url.href : null;
  } catch (e) { return null; }
}

/** معرّف درس OSCE Prep مسموح (im.cvs.chest-pain). */
export function lessonIdOk(id) {
  return typeof id === 'string' && id.length <= 100 && ID_RE.test(id);
}

/** ملخّص الأقسام: من الخادم (domains)، وإلا يُجمع من البنود. */
export function domainTotals(rep) {
  if (rep && Array.isArray(rep.domains) && rep.domains.length) return rep.domains;
  return ((rep && rep.sections) || []).map(sec => {
    const d = { section: sec.section, points: 0, max_score: 0, examiner_points: 0 };
    (sec.items || []).forEach(it => {
      d.points += Number(it.points) || 0;
      d.max_score += Number(it.max_score) || 0;
      if (itemOutcome(it) === 'examiner') d.examiner_points += Number(it.max_score) || 0;
    });
    return d;
  });
}

/** البنود الحرجة التي لم تتحقق، بأسمائها كاملة (من الخادم، وإلا من البنود). */
export function criticalMissed(rep) {
  if (rep && Array.isArray(rep.critical_missed)) return rep.critical_missed;
  const lost = new Set((rep && rep.critical_failed) || []);
  const out = [];
  ((rep && rep.sections) || []).forEach(sec => (sec.items || []).forEach(it => {
    const o = itemOutcome(it);
    if (it.is_critical && (o === 'not_done' || o === 'partial')) {
      out.push({ key: it.key, label: itemLabel(it), blocks_pass: lost.has(it.key) });
    }
  }));
  return out;
}
