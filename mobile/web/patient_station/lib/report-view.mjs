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

/** نص الحالة النهائية لكل بند بعد التسليم (لا "قيد الانتظار" ولا "بتتقيّم بالنهاية").
 *  لا درجات جزئية: البند إما كامل النقاط أو صفر. */
export const OUTCOME_AR = {
  done:     'مكتمل',
  not_done: 'لم يتم',
  examiner: 'يقيّمه الممتحن — غير محسوب آليًا',
};

export const OUTCOME_MARK = { done: '✓', not_done: '✗', examiner: '◇' };

/** مفتاح الرموز في أعلى التقرير. */
export const LEGEND = [
  { mark: '✓', text: 'مكتمل = كامل النقاط (مثلًا 2/2 أو 1/1)' },
  { mark: '✗', text: 'لم يتم = 0 نقاط' },
  { mark: '★', text: 'بند حرج: أي بند حرج لم يتحقق يمنع تحقيق حد النجاح' },
  { mark: '◇', text: 'يقيّمه الممتحن — غير محسوب في الدرجة الآلية' },
];

/** عدد النقاط بالعربي: نقطة واحدة، نقطتان، 3–10 نقاط، 11+ نقطة. */
export function pointsAr(n) {
  const v = Number(n) || 0;
  if (v === 1) return 'نقطة واحدة';
  if (v === 2) return 'نقطتان';
  if (Number.isInteger(v) && v >= 3 && v <= 10) return v + ' نقاط';
  return fmtPoints(v) + ' نقطة';
}

/** شرح الدرجة الآلية تحت النتيجة: ما يدخل فيها وما لا يدخل. */
export function autoScoreNote(rep) {
  const ex = (rep && rep.examiner) || {};
  let t = 'الدرجة وحدّ النجاح محسوبان على البنود التي تُقيَّم آليًا فقط ('
    + pointsAr(rep && rep.total) + ').';
  if (Number(ex.count) > 0) {
    t += ' بنود يقيّمها الممتحن: ' + ex.count + ' (' + pointsAr(ex.points)
      + ') — غير محسوبة في هذه الدرجة، وتظهر في قسم «يقيّمها الممتحن» أدناه.';
  }
  return t;
}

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

/** الحالة النهائية: من الخادم (outcome)، وإلا تُستنتج (تقرير قديم). */
export function itemOutcome(item) {
  if (item && OUTCOME_AR[item.outcome]) return item.outcome;
  if (item && item.status === 'deferred') return 'examiner';
  const p = Number(item && item.points) || 0, mx = Number(item && item.max_score) || 0;
  return mx > 0 && p >= mx ? 'done' : 'not_done';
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

/** ملخّص الأقسام الآلية: من الخادم (domains)، وإلا يُجمع من البنود الآلية. */
export function domainTotals(rep) {
  if (rep && Array.isArray(rep.domains) && rep.domains.length) return rep.domains;
  return ((rep && rep.sections) || []).map(sec => {
    const d = { section: sec.section, points: 0, max_score: 0 };
    (sec.items || []).forEach(it => {
      if (itemOutcome(it) === 'examiner') return;
      d.points += Number(it.points) || 0;
      d.max_score += Number(it.max_score) || 0;
    });
    return d;
  }).filter(d => d.max_score > 0);
}

/** البنود الحرجة التي لم تتحقق، بأسمائها كاملة (كلٌّ منها يمنع النجاح). */
export function criticalMissed(rep) {
  if (rep && Array.isArray(rep.critical_missed)) return rep.critical_missed;
  const out = [];
  ((rep && rep.sections) || []).forEach(sec => (sec.items || []).forEach(it => {
    if (it.is_critical && itemOutcome(it) === 'not_done') {
      out.push({ key: it.key, label: itemLabel(it) });
    }
  }));
  return out;
}

/** بنود الممتحن: من الخادم (examiner_items)، وإلا البنود deferred من الأقسام (تقرير قديم). */
export function examinerItems(rep) {
  if (rep && Array.isArray(rep.examiner_items)) return rep.examiner_items;
  const out = [];
  ((rep && rep.sections) || []).forEach(sec => (sec.items || []).forEach(it => {
    if (itemOutcome(it) === 'examiner') out.push(it);
  }));
  return out;
}

// ----------------------------------------------------------------------------
// أسئلة الفاحص بعد التسليم (rep.probe): قسم مستقل في التقرير، تدريبي وخارج الدرجة.
// ----------------------------------------------------------------------------

/** عنوان القسم: يقول صراحةً إنه لا يدخل في الدرجة. */
export const PROBE_TITLE = 'أسئلة الفاحص (تدريبي — لا يدخل في الدرجة)';

export const PROBE_INPUT_AR = { speech: 'إجابة صوتية', text: 'إجابة مكتوبة' };

/** إجابات الطالب على أسئلة الفاحص؛ قائمة فارغة لتقرير بلا قسم (قديم أو لم يُجَب). */
export function probeItems(rep) {
  const p = rep && rep.probe;
  return p && Array.isArray(p.items) ? p.items : [];
}

/** «النقاط الأساسية المذكورة: 7 من 12» لمجموعة أو لسؤال واحد. */
export function probeSummary(x) {
  const hit = Number(x && x.points_hit) || 0, total = Number(x && x.points_total) || 0;
  return 'النقاط الأساسية المذكورة: ' + hit + ' من ' + total;
}

/** صفوف النقاط الأساسية لسؤال: ✓ ذُكرت / ✗ لم تُذكر، باسمها. */
export function probeHitRows(item) {
  return ((item && item.hits) || []).map(h => ({
    mark: h && h.hit ? '✓' : '✗',
    hit: !!(h && h.hit),
    label: (h && typeof h.label === 'string' && h.label.trim()) || humanize(h && h.key),
  }));
}

/** وصف طريقة الإجابة (وانتهاء الوقت إن حصل). */
export function probeInputLabel(item) {
  const base = PROBE_INPUT_AR[item && item.input_method] || PROBE_INPUT_AR.text;
  return item && item.timed_out ? base + ' · انتهى الوقت' : base;
}

/** مصادر السؤال الصالحة للعرض: [{quote, title, href}] (الرابط http(s) فقط). */
export function probeSources(item) {
  return ((item && item.sources) || [])
    .filter(s => s && (s.quote || s.title))
    .map(s => ({ quote: s.quote || '', title: s.title || '', href: safeUrl(s.url) }));
}

