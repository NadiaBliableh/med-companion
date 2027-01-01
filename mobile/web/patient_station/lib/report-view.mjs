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

/** مفتاح الرموز داخل قسم «يدخل في الدرجة» (بنود الممتحن ◇ في القسم الثاني، فلا رمز لها هنا).
 *  لا بنود حرجة: النجاح بالعلامة وحدها، فلا نجمة في المفتاح. */
export const LEGEND = [
  { mark: '✓', text: 'مكتمل = كامل النقاط (مثلًا 2/2 أو 1/1)' },
  { mark: '✗', text: 'لم يتم = 0 نقاط' },
];

/** سطر النجمة: يُضاف للمفتاح فقط حين يقول الخادم إن المحطة صُحّحت والبنود الحرجة
 *  مفعّلة (rep.critical_items، الإعداد OSCE_CRITICAL_ITEMS). */
export const LEGEND_CRITICAL = { mark: '★', text: 'بند حرج: أي بند حرج لم يتحقق يمنع تحقيق حد النجاح' };

/** هل صُحّحت هذه المحطة والبنود الحرجة مفعّلة؟ القرار للخادم وحده. */
export function criticalOn(rep) {
  return !!(rep && rep.critical_items === true);
}

export function legend(rep) {
  return criticalOn(rep) ? [...LEGEND, LEGEND_CRITICAL] : LEGEND;
}

/** التقرير قسمان: الأول مفتوح وفيه كل ما يدخل في الدرجة؛ الثاني مغلق وفيه ما هو للتعلّم
 *  فقط. جملة «لا يدخل في الدرجة» تُقال مرة واحدة في أعلى القسم الثاني (learnNote)،
 *  لا في عنوان كل جزء. تخطيط فقط: لا علامة ولا قاعدة نجاح تتغيّر هنا. */
export const REPORT_BLOCKS = {
  counts: { ar: 'يدخل في الدرجة', en: 'Counts in the score' },
  learn:  { ar: 'للتعلّم، لا يدخل في الدرجة', en: 'For learning, not in the score' },
  learnNote: {
    ar: 'كل ما في هذا القسم للمراجعة والتعلّم فقط: لا يغيّر الدرجة ولا حدّ النجاح.',
    en: 'Everything in this block is for review and learning only: it changes neither the score nor the pass mark.',
  },
  parts: {
    history:  { ar: 'ماذا فاتني أن أسأل؟', en: 'What did I forget to ask?' },
    examiner: { ar: 'بنود يقيّمها ممتحن', en: 'Items for a human examiner' },
    timing:   { ar: 'توقيت الإجراءات', en: 'Timing' },
    probe:    { ar: 'أسئلة الفاحص', en: 'Examiner questions' },
  },
  examinerNote: 'هذه البنود تحتاج ممتحنًا يصحّحها؛ النظام لا يعطيها درجة. ◇ = العلامة القصوى للبند.',
  items: 'بنود الدرجة',
};

/** عنوان بلغتين، لغة الواجهة أولًا: «يدخل في الدرجة · Counts in the score». */
export function bi(t, lang = 'ar') {
  if (!t) return '';
  return lang === 'en' ? t.en + ' · ' + t.ar : t.ar + ' · ' + t.en;
}

/** أجزاء القسم الثاني الموجودة في هذا التقرير، بترتيب عرضها (للسطر تحت عنوان القسم). */
export function learnParts(rep) {
  const out = [];
  if (historyReview(rep)) out.push('history');
  if (examinerItems(rep).length) out.push('examiner');
  if (((rep && rep.timeline) || []).length) out.push('timing');
  if (probeItems(rep).length) out.push('probe');
  return out;
}

/** قاعدة النجاح كما يحسبها الخادم، بكلمات بسيطة (نص فقط؛ لا يحسب شيئًا).
 *  الأصل: النجاح بالعلامة وحدها. جملة البند الحرج تظهر فقط حين يفعّلها الخادم. */
export function passRuleText(rep) {
  const mark = rep && rep.pass_mark != null
    ? ' (' + fmtPoints(rep.pass_mark) + ' من ' + fmtPoints(rep.total) + ')' : '';
  if (criticalOn(rep)) {
    return 'شرطا النجاح معًا: الوصول إلى حدّ النجاح' + mark + '، وتحقيق كل بند حرج ★.';
  }
  return 'النجاح بالعلامة وحدها: الوصول إلى حدّ النجاح' + mark + '.';
}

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
    + pointsAr(rep && rep.total) + ')، وهي كل البنود في هذا القسم.';
  if (Number(ex.count) > 0) {
    t += ' بنود يقيّمها الممتحن: ' + ex.count + ' (' + pointsAr(ex.points)
      + ') — غير محسوبة في هذه الدرجة، وتظهر في القسم الثاني.';
  }
  return t;
}

/** نص النتيجة (محايد للجنسين). */
export function resultText(passed) {
  return passed ? 'النتيجة: تم تحقيق حد النجاح' : 'النتيجة: لم يتحقق حد النجاح';
}

/** سطر النتيجة كاملًا. لا يناقض الدرجة: إن كانت الدرجة عند حدّ النجاح أو فوقه والنتيجة
 *  «لم ينجح» (محطة قديمة بالقاعدة السابقة، أو البنود الحرجة مفعّلة) يقول السطر السبب.
 *  نص فقط: النتيجة نفسها من الخادم (rep.passed). */
export function resultLine(rep) {
  const r = rep || {};
  const mark = r.pass_mark != null
    ? 'حدّ النجاح ' + fmtPoints(r.pass_mark) + ' من ' + fmtPoints(r.total) : '';
  const overMark = r.pass_mark != null && Number(r.current_score) >= Number(r.pass_mark);
  if (r.passed || !overMark) return resultText(!!r.passed) + (mark ? ' — ' + mark : '');
  const why = earlierRuleMissed(r).length
    ? 'صُحّحت هذه المحطة بالقاعدة السابقة: بند مطلوب لم يتحقق'
    : (criticalOn(r) ? 'بند حرج ★ لم يتحقق' : '');
  return 'النتيجة: لم يتحقق النجاح' + (why ? ' — ' + why : '') + ' (' + mark + ')';
}

/** محطة قديمة رسبت بالقاعدة السابقة: أسماء البنود التي كانت مطلوبة ولم تتحقق. */
export function earlierRuleMissed(rep) {
  return rep && Array.isArray(rep.earlier_rule_missed) ? rep.earlier_rule_missed : [];
}

export const EARLIER_RULE_TEXT = {
  ar: 'صُحّحت هذه المحطة بالقاعدة السابقة: بند مطلوب لم يتحقق.',
  en: 'This station was marked with the earlier rule: a required item was not done.',
};

/** «للتذكّر من أجل سلامة المريض»: بنود فاتت، بلا أثر على النتيجة (من الخادم فقط). */
export const SAFETY_TEXT = {
  title: { ar: 'للتذكّر من أجل سلامة المريض', en: 'Worth remembering for patient safety' },
  note: { ar: 'لا أثر لها على النتيجة.', en: 'No effect on the result.' },
};

export function safetyReminders(rep) {
  return rep && Array.isArray(rep.safety_reminders) ? rep.safety_reminders : [];
}

// ----------------------------------------------------------------------------
// خصم العلاج غير المناسب (rep.deductions): كل خصم في سطر: العلاج، العلامات، وسبب قصير
// من ملف الحالة. يظهر بعد التسليم فقط؛ الخادم يحسبه ويحفظه، وهنا نصوص العرض.
// ----------------------------------------------------------------------------
export const DEDUCTION_TEXT = {
  title: { ar: 'علامات خُصمت بسبب العلاج', en: 'Marks taken off for treatment' },
  note: {
    ar: 'كل علاج يُحسب مرة واحدة، والخصم من المجموع.',
    en: 'Each treatment counts once. The marks come off the total.',
  },
  cls: {
    wrong:   { ar: 'غير مناسب لهذه الحالة', en: 'not indicated here' },
    harmful: { ar: 'قد يؤذي المريض في هذه الحالة', en: 'can harm this patient' },
  },
  reasonPrefix: 'السبب: ',
  sourcePrefix: 'المصدر: ',
};

/** صفوف الخصم الجاهزة للعرض: [{key, label, marks, cls, split, reason, source}].
 *  marks = الخسارة الكلية لهذا العلاج («−2»). split يشرح حين يكون جزء منها محسوبًا
 *  في بند من بنود الدرجة (حتى لا يُعَدّ مرتين). */
export function deductionRows(rep) {
  const list = rep && Array.isArray(rep.deductions) ? rep.deductions : [];
  return list.filter(d => d && Number(d.marks) > 0).map(d => {
    const c = DEDUCTION_TEXT.cls[d.treatment_class] || null;
    const inItems = Number(d.item_marks) || 0, off = Number(d.deducted) || 0;
    return {
      key: d.key,
      label: (typeof d.label === 'string' && d.label.trim()) || humanize(d.key),
      marks: '−' + fmtPoints(d.marks),
      cls: c ? c.ar + ' · ' + c.en : '',
      split: inItems > 0
        ? 'منها ' + fmtPoints(inItems) + ' في بنود الدرجة أدناه و' + fmtPoints(off) + ' من المجموع'
        : '',
      reason: typeof d.reason === 'string' ? d.reason.trim() : '',
      source: typeof d.source === 'string' ? d.source.trim() : '',
    };
  });
}

/** بنود تحققت وأُعطي أيضًا علاج يعاكسها (deductions[].opposes من ملف الحالة):
 *  {مفتاح البند: {prefix, labels}}. تنبيه فقط؛ العلامة في قسم الخصم. */
export function opposedNotes(rep) {
  const out = {};
  const list = rep && Array.isArray(rep.deductions) ? rep.deductions : [];
  list.forEach(d => (Array.isArray(d && d.opposes) ? d.opposes : []).forEach(k => {
    const label = (typeof d.label === 'string' && d.label.trim()) || humanize(d.key);
    if (!out[k]) out[k] = { prefix: 'تنبيه: أُعطي أيضًا ما يعاكس هذا البند: ', labels: label };
    else out[k].labels += ' · ' + label;
  }));
  return out;
}

/** «مجموع البنود 40 − خصم العلاج 2 = 38»، أو '' حين لا خصم. */
export function deductionSumText(rep) {
  const off = Number(rep && rep.deduction_total) || 0;
  if (off <= 0 || rep.items_score == null) return '';
  return 'مجموع البنود ' + fmtPoints(rep.items_score) + ' − خصم العلاج ' + fmtPoints(off)
    + ' = ' + fmtPoints(rep.current_score);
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

/** البنود الحرجة التي لم تتحقق، بأسمائها كاملة (كلٌّ منها يمنع النجاح). قائمة فارغة
 *  دائمًا ما لم يقل الخادم إن البنود الحرجة مفعّلة لهذه المحطة (rep.critical_items). */
export function criticalMissed(rep) {
  if (!criticalOn(rep)) return [];
  if (Array.isArray(rep.critical_missed)) return rep.critical_missed;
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

/** عنوان الجزء داخل قسم «للتعلّم، لا يدخل في الدرجة» (الجملة تُقال هناك مرة واحدة). */
export const PROBE_TITLE = 'أسئلة الفاحص · Examiner questions';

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

// ----------------------------------------------------------------------------
// اقتراح الذكاء الاصطناعي (rep.ai_review): قسم مستقل، تدريبي وخارج الدرجة وحد النجاح.
// الخادم يرسل الاقتراح جاهزًا (met / not_met / needs_examiner) مع اقتباس من كلام
// الجلسة وقرار الممتحن إن وُجد؛ هنا نصوص العرض فقط (عربي وإنجليزي، محايدة للجنسين).
// ----------------------------------------------------------------------------

export const AI_TEXT = {
  title: 'اقتراح الذكاء الاصطناعي · AI suggestion',
  titleParts: { ar: 'اقتراح الذكاء الاصطناعي', en: 'AI suggestion' },
  note: {
    ar: 'اقتراح فقط، مبني على اقتباس مما قيل في الجلسة؛ القرار للممتحن.',
    en: 'A suggestion only, based on a quote from what was said in the session; the examiner decides.',
  },
  suggestion: {
    met:            { mark: '✓', ar: 'يبدو متحققًا', en: 'Looks met' },
    not_met:        { mark: '✗', ar: 'يبدو غير متحقق', en: 'Looks not met' },
    needs_examiner: { mark: '◇', ar: 'يحتاج ممتحنًا', en: 'Needs an examiner' },
  },
  status: {
    pending:     { ar: 'جارٍ تحضير الاقتراح…', en: 'Preparing the suggestion…' },
    unavailable: { ar: 'الاقتراح غير متاح الآن. التقرير كامل بدونه.',
                   en: 'The suggestion is not available now. The report is complete without it.' },
    incomplete:  { ar: 'يظهر اقتراح الإجابات بعد الإجابة عن كل الأسئلة.',
                   en: 'Suggestions for the answers appear after every question is answered.' },
  },
  skipped: { ar: 'رسائل لم تُرسل للذكاء الاصطناعي لأنها تبدو موجّهة للمصحّح: ',
             en: 'Messages not sent to the AI because they seem written for the grader: ' },
  reason: {
    quote_not_found:     { ar: 'الاقتباس غير موجود في ما قيل', en: 'the quote was not found in what was said' },
    quote_too_short:     { ar: 'الاقتباس أقصر من أن يكون دليلًا', en: 'the quote is too short to be evidence' },
    no_quote:            { ar: 'لا اقتباس يدعم الحكم', en: 'no quote supports the verdict' },
    model_unclear:       { ar: 'غير واضح مما قيل', en: 'not clear from what was said' },
    missing:             { ar: 'لم يصل حكم لهذا البند', en: 'no verdict came back for this item' },
    bad_verdict:         { ar: 'لم يصل حكم لهذا البند', en: 'no verdict came back for this item' },
    critical_item:       { ar: 'هذا البند يقرّره الممتحن دائمًا', en: 'this item is always decided by the examiner' },
    truncated_input:     { ar: 'الجلسة طويلة ولم تُقرأ كاملة', en: 'the session was too long to read in full' },
    keyword_conflict:    { ar: 'الكلمات موجودة لكن المعنى غير مؤكد', en: 'the words are there but the meaning is not certain' },
    flagged_message:     { ar: 'النص يبدو موجّهًا للمصحّح', en: 'the text seems written for the grader' },
    contradiction_quote: { ar: 'قيل عكس النقطة', en: 'the opposite was said' },
    other_words:         { ar: 'قيلت بصياغة أخرى', en: 'said in other words' },
    no_student_text:     { ar: 'لا يوجد كلام مسجَّل', en: 'nothing was said' },
    dont_know:           { ar: 'الإجابة كانت «لا أعلم»', en: 'the answer was "I don\'t know"' },
  },
  quotePrefix: 'ما قيل: ',
  examiner: { label: { ar: 'قرار الممتحن', en: 'Examiner' },
              met: { ar: 'متحقق', en: 'met' }, not_met: { ar: 'غير متحقق', en: 'not met' } },
  ai: 'AI',
};

const both = (t) => (t ? t.ar + ' · ' + t.en : '');

/** صف عرض واحد لاقتراح (بند ممتحن أو نقطة أساسية): نصوص جاهزة بلا DOM.
 *  suggestion = null حين لا اقتراح (قيد التحضير / غير متاح)؛ قرار الممتحن يظهر وحده. */
function aiRow(x) {
  const s = AI_TEXT.suggestion[x && x.suggestion] || null;
  const reason = AI_TEXT.reason[x && x.reason] || null;
  const ex = x && x.examiner && AI_TEXT.examiner[x.examiner.decision]
    ? { decision: x.examiner.decision,
        text: both(AI_TEXT.examiner.label) + ': ' + both(AI_TEXT.examiner[x.examiner.decision]),
        note: typeof x.examiner.note === 'string' ? x.examiner.note.trim() : '' }
    : null;
  return {
    suggestion: s ? x.suggestion : null,
    chip: s ? s.mark + ' ' + both(s) : '',
    // السبب يظهر حين يشرح شيئًا: يحتاج ممتحنًا، نفي، أو صياغة أخرى.
    reason: s && reason && x.reason !== 'ok' ? both(reason) : '',
    quotes: ((x && x.quotes) || []).filter(q => q && typeof q.text === 'string' && q.text.trim())
      .map(q => ({ text: '«' + q.text.trim() + '»', by: q.by == null ? null : q.by,
                   time: q.t_seconds == null ? '' : fmtClock(q.t_seconds) })),
    examiner: ex,
  };
}

/** نص حالة القسم (قيد التحضير / غير متاح / لم تكتمل الإجابات) أو '' حين الاقتراح جاهز. */
export function aiStatusText(status) {
  return both(AI_TEXT.status[status]);
}

/** قسم بنود الممتحن: {status, statusText, skippedText, rows} أو null (لا قسم). */
export function aiRubric(rep) {
  const r = rep && rep.ai_review && rep.ai_review.rubric;
  if (!r || !Array.isArray(r.items) || !r.items.length) return null;
  const skipped = Number(r.skipped_messages) || 0;
  return {
    status: r.status,
    statusText: aiStatusText(r.status),
    skippedText: skipped > 0 ? AI_TEXT.skipped.ar + skipped + ' · ' + AI_TEXT.skipped.en + skipped : '',
    rows: r.items.map(it => ({ key: it.key, label: itemLabel(it),
                               isCritical: criticalOn(rep) && !!it.is_critical,
                               maxScore: Number(it.max_score) || 0, ...aiRow(it) })),
  };
}

/** اقتراحات النقاط الأساسية: {status, statusText, get(questionKey, keyPoint)} أو null. */
export function aiProbe(rep) {
  const p = rep && rep.ai_review && rep.ai_review.probe;
  if (!p || !Array.isArray(p.items)) return null;
  const rows = new Map();
  p.items.forEach(it => rows.set(it.question_key + '|' + it.key_point, aiRow(it)));
  return { status: p.status, statusText: aiStatusText(p.status),
           get: (questionKey, keyPoint) => rows.get(questionKey + '|' + keyPoint) || null };
}

/** هل ما زال اقتراح قيد التحضير؟ (الصفحة تعيد جلب التقرير بضع مرات ثم تتوقف). */
export function aiPending(rep) {
  const a = rep && rep.ai_review;
  return !!(a && ((a.rubric && a.rubric.status === 'pending')
               || (a.probe && a.probe.status === 'pending')));
}

// ----------------------------------------------------------------------------
// «ماذا فاتني أن أسأل؟» (rep.history_review): عناوين التاريخ المرضي، سُئل عنها أم لا.
// للمراجعة فقط: خارج الدرجة وحد النجاح. الخادم يرسل معرّف العنوان و asked فقط، بعد
// التسليم وفي وضع التدريب؛ الأسماء والسؤال المقترح نصوص ثابتة هنا (عربي وإنجليزي،
// محايدة للجنسين). needs_review: صياغة الأسئلة يراجعها طبيب.
// ----------------------------------------------------------------------------

export const HISTORY_TEXT = {
  title: { ar: 'ماذا فاتني أن أسأل؟', en: 'What did I forget to ask?' },
  note: {
    ar: 'عناوين التاريخ المرضي التي كان لدى المريض جواب عنها. الضغط على عنوان لم يُسأل عنه يعرض سؤالًا واحدًا مناسبًا.',
    en: 'The history headings this patient had an answer for. Tap a heading that was not asked to see one good question.',
  },
  asked:    { mark: '✓', ar: 'سُئل عنه', en: 'Asked' },
  notAsked: { mark: '✗', ar: 'لم يُسأل عنه', en: 'Not asked' },
  questionPrefix: { ar: 'سؤال مناسب: ', en: 'A good question: ' },
  allAsked: { ar: 'كل العناوين سُئل عنها.', en: 'Every heading was asked about.' },
  headings: {
    presenting_complaint: {
      ar: 'الشكوى الحالية', en: 'Presenting complaint',
      q: { ar: 'متى بدأت المشكلة، وكيف تغيّرت منذ ذلك الوقت؟',
           en: 'When did this start, and how has it changed since then?' } },
    associated_symptoms: {
      ar: 'الأعراض المرافقة ومراجعة الأجهزة', en: 'Associated symptoms and systems review',
      q: { ar: 'هل ظهرت أعراض أخرى معها، مثل حرارة أو غثيان أو ضيق نفس؟',
           en: 'Have you noticed anything else with it, such as fever, nausea or breathlessness?' } },
    past_history: {
      ar: 'التاريخ المرضي والجراحي السابق', en: 'Past medical and surgical history',
      q: { ar: 'هل عندك أمراض مزمنة، أو أُجريت لك عمليات من قبل؟',
           en: 'Do you have any long-term conditions, or have you had any operations?' } },
    medications: {
      ar: 'الأدوية', en: 'Medication',
      q: { ar: 'ما الأدوية التي تؤخذ بانتظام، ومنها ما يُشترى بلا وصفة؟',
           en: 'Which medicines do you take regularly, including ones bought without a prescription?' } },
    allergies: {
      ar: 'الحساسية', en: 'Allergies',
      q: { ar: 'هل عندك حساسية من أي دواء، وماذا حدث وقتها؟',
           en: 'Are you allergic to any medicine, and what happened when you took it?' } },
    family_history: {
      ar: 'التاريخ العائلي', en: 'Family history',
      q: { ar: 'هل في العائلة مشكلة مشابهة، أو أمراض مزمنة معروفة؟',
           en: 'Does anything similar, or any long-term illness, run in the family?' } },
    lifestyle: {
      ar: 'التدخين والكحول والعمل', en: 'Smoking, alcohol and work',
      q: { ar: 'هل هناك تدخين أو كحول؟ وما طبيعة العمل؟',
           en: 'Do you smoke or drink alcohol? And what work do you do?' } },
    home_life: {
      ar: 'البيت والحياة اليومية', en: 'Home and daily life',
      q: { ar: 'من يسكن معك في البيت، وكيف تسير أمورك اليومية؟',
           en: 'Who is at home with you, and how are you managing day to day?' } },
    ideas_concerns: {
      ar: 'أفكار المريض ومخاوفه وتوقعاته', en: 'Ideas, concerns and expectations',
      q: { ar: 'ما أكثر ما يقلقك في هذه المشكلة؟',
           en: 'What worries you most about this?' } },
  },
};

/** قسم «ماذا فاتني أن أسأل؟»: {groups, rows, missed, allAskedText} أو null (لا قسم:
 *  اختبار، تقرير قديم، أو لا عناوين). عنوان لا نعرفه يُهمل.
 *  groups = مجموعتان بهذا الترتيب: «سُئل عنه» ثم «لم يُسأل عنه» (المجموعة الفارغة تُحذف)،
 *  ولكل مجموعة عنوان فيه عددها. كل صف سطر واحد: first = الاسم بلغة الواجهة، second =
 *  باللغة الأخرى. السؤال المقترح للعنوان الذي لم يُسأل عنه فقط، بلغة الواجهة أولًا. */
export function historyReview(rep, lang = 'ar') {
  const h = rep && rep.history_review;
  if (!h || !Array.isArray(h.headings)) return null;
  const a = lang === 'en' ? 'en' : 'ar', b = a === 'en' ? 'ar' : 'en';
  const rows = [];
  h.headings.forEach(x => {
    const t = x && HISTORY_TEXT.headings[x.id];
    if (!t) return;
    const asked = x.asked === true;
    const s = asked ? HISTORY_TEXT.asked : HISTORY_TEXT.notAsked;
    rows.push({ id: x.id, asked, first: t[a], second: t[b], firstLang: a,
                label: t[a] + ' · ' + t[b], mark: s.mark,
                question: asked ? null : {
                  ar: t.q.ar, en: t.q.en,
                  first: HISTORY_TEXT.questionPrefix[a] + t.q[a],
                  second: HISTORY_TEXT.questionPrefix[b] + t.q[b] } });
  });
  if (!rows.length) return null;
  const group = (id, text, list) => ({
    id, mark: text.mark, rows: list,
    title: text.mark + ' ' + text[a] + ' · ' + text[b] + ' (' + list.length + ')' });
  const groups = [
    group('asked', HISTORY_TEXT.asked, rows.filter(r => r.asked)),
    group('notAsked', HISTORY_TEXT.notAsked, rows.filter(r => !r.asked)),
  ].filter(g => g.rows.length);
  const missed = rows.filter(r => !r.asked).length;
  return { groups, rows, missed,
           allAskedText: missed ? '' : HISTORY_TEXT.allAsked[a] + ' · ' + HISTORY_TEXT.allAsked[b] };
}
