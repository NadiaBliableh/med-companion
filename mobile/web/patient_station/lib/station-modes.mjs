// وضع المحطة: تدريب (practice) أو اختبار (exam). منطق صافٍ بلا DOM ولا three.js،
// تستعمله index.html وتختبره tools/station_tests/station_modes.test.mjs (node --test).
//
//   practice: نقاط الإرشاد وأسماء المواقع ظاهرة؛ بلا حدّ زمني (عدّاد تصاعدي للمعلومة).
//   exam:     بلا إرشاد ولا أسماء مواقع؛ عدّاد تنازلي (exam_minutes)، وعند انتهائه
//             تنبيه محايد ثم نموذج التسليم.
// الوضع يختاره صاحب الجلسة ويحفظه الخادم على الجلسة؛ المنضمّون يأخذونه من /state.

export const MODES = ['practice', 'exam'];
export const DEFAULT_EXAM_MINUTES = 8;
export const MODE_LABELS = { practice: 'تدريب', exam: 'اختبار' };
export const TIME_UP_MSG = 'انتهى وقت المحطة. يرجى إكمال الإجابة وتسليمها.';

/** سطر معلومة في التقرير: الإجابة سُلّمت بعد انقضاء وقت الاختبار (late_seconds من الخادم).
 *  الإجابة محفوظة ومصحَّحة كأي تسليم؛ السطر للعلم فقط. '' = في الوقت أو وضع التدريب. */
export function lateSubmitText(report) {
  const s = report ? report.late_seconds : null;
  if (s == null || !Number.isFinite(Number(s)) || Number(s) < 0) return '';
  return 'التسليم جاء بعد انتهاء وقت المحطة بـ ' + fmtClock(s)
    + '. معلومة فقط: الإجابة محفوظة ومصحَّحة، والعلامة لا تتغيّر بذلك.';
}

/** 'practice' | 'exam' | null (قيمة غير معروفة أو فارغة). */
export function parseMode(v) {
  const m = String(v == null ? '' : v).trim().toLowerCase();
  return MODES.includes(m) ? m : null;
}

/** هل تظهر نقاط الإرشاد واسم الموقع؟ الاختبار يطفئها دائمًا. */
export function guidesAllowed({ mode, presentation, guidesParam } = {}) {
  if (mode === 'exam') return false;
  if (presentation && presentation.show_auscultation_guides === false) return false;
  return guidesParam !== '0';
}

/** ثوانٍ ⇒ "m:ss" (الدقائق قد تتجاوز 59). السالب = 0:00. */
export function fmtClock(seconds) {
  const s = Math.max(0, Math.floor(Number(seconds) || 0));
  return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
}

/** حالة العدّاد لوضع ووقت منقضٍ (ثوانٍ). */
export function clockState(mode, elapsedSeconds, examMinutes) {
  const elapsed = Math.max(0, Number(elapsedSeconds) || 0);
  if (mode !== 'exam') {
    return { mode: 'practice', label: 'الوقت', text: fmtClock(elapsed),
             elapsed, remaining: null, warn: false, timeUp: false };
  }
  const total = (Number(examMinutes) > 0 ? Number(examMinutes) : DEFAULT_EXAM_MINUTES) * 60;
  const remaining = Math.max(0, Math.ceil(total - elapsed));
  return { mode: 'exam', label: 'الوقت المتبقي', text: fmtClock(remaining),
           elapsed, remaining, warn: remaining <= 60, timeUp: remaining <= 0 };
}

/**
 * عدّاد الجلسة. now() بالميلي ثانية (performance.now في الصفحة، ساعة وهمية في الاختبار).
 * start: عند دخول جلسة (أو إعادة مزامنة الوقت من الخادم لنفس الجلسة).
 * tick:  يُستدعى كل ثانية؛ يُرجع الحالة، و justTimedUp = true مرة واحدة فقط لكل جلسة.
 */
export function createModeClock(now) {
  let sid = null, mode = 'practice', examMinutes = DEFAULT_EXAM_MINUTES;
  let base = 0, running = false, fired = false;
  return {
    start(sessionId, m, elapsedSeconds, minutes) {
      if (sessionId !== sid) { sid = sessionId; fired = false; }
      mode = parseMode(m) || 'practice';
      examMinutes = Number(minutes) > 0 ? Number(minutes) : DEFAULT_EXAM_MINUTES;
      base = now() - Math.max(0, Number(elapsedSeconds) || 0) * 1000;
      running = true;
    },
    stop() { running = false; sid = null; fired = false; },
    get running() { return running; },
    get mode() { return mode; },
    tick() {
      if (!running) return null;
      const st = clockState(mode, (now() - base) / 1000, examMinutes);
      st.justTimedUp = false;
      if (st.timeUp && !fired) { fired = true; st.justTimedUp = true; }
      return st;
    },
  };
}

// ---------------------------------------------------------------------------
// بطاقة تعليمات المرشّح (I-019): تُعرض قبل المريض وفيها زر واحد. ساعة المحطة تبدأ
// عند هذا الزر فقط (POST .../begin). نص التعليمات نفسه من ملف الحالة عبر الخادم
// (student_instructions) ولا يسمّي التشخيص؛ هنا عناوين البطاقة وأزرارها فقط.
// ---------------------------------------------------------------------------
export const TASK_CARD = {
  title: { ar: 'تعليمات المرشّح', en: 'Candidate instructions' },
  start: { ar: 'بدء المحطة', en: 'Start' },
  close: { ar: 'إغلاق', en: 'Close' },
  button: { ar: 'المهمة', en: 'Task' },
  failed: 'تعذّر بدء المحطة. يرجى المحاولة مرة ثانية.',
};

/** «8 دقائق»، «12 دقيقة». */
export function minutesAr(n) {
  const v = Math.round(Number(n) || 0);
  if (v === 1) return 'دقيقة واحدة';
  if (v === 2) return 'دقيقتان';
  return v + (v >= 3 && v <= 10 ? ' دقائق' : ' دقيقة');
}

/** سطر الوقت على البطاقة. begun = المحطة بدأت (البطاقة فُتحت من زر «المهمة»). */
export function taskCardTimeLine(mode, examMinutes, begun) {
  if (parseMode(mode) === 'exam') {
    const n = Number(examMinutes) > 0 ? Number(examMinutes) : DEFAULT_EXAM_MINUTES;
    return 'وضع الاختبار: مدة المحطة ' + minutesAr(n)
      + (begun ? '.' : '. يبدأ العدّاد عند الضغط على «' + TASK_CARD.start.ar + '».');
  }
  return 'وضع التدريب: بلا حدّ زمني'
    + (begun ? '.' : '. يبدأ عدّاد الوقت عند الضغط على «' + TASK_CARD.start.ar + '».');
}

/** هل تُعرض البطاقة بزر البدء؟ فقط حين يقول الخادم صراحةً إن المحطة لم تبدأ بعد. */
export function needsStartCard(state) {
  return !!state && state.begun === false
    && typeof state.student_instructions === 'string' && state.student_instructions.trim() !== '';
}

const PROTOCOL_AR = { hand_hygiene: 'تعقيم اليدين' };

/** أجزاء سطر من توقيت الأفعال: الوقت، البادئة العربية، والاسم (قد يكون إنجليزيًا،
 *  فتعرضه الصفحة معزولًا بـ<bdi> حتى لا ينقلب ترتيبه داخل النص العربي).
 *  siteNames: {site: الاسم العربي} لمواقع السماعة. */
export function timelineParts(item, siteNames = {}) {
  const time = fmtClock(item.t_seconds);
  const label = item.label || item.key;
  switch (item.kind) {
    case 'finding':      return { time, prefix: 'طلب فحص: ', label };
    case 'intervention': return { time, prefix: 'علاج: ', label };
    case 'escalation':   return { time, prefix: 'تصعيد: ', label };
    case 'protocol':     return { time, prefix: '', label: PROTOCOL_AR[item.key] || label };
    case 'auscultation': return { time, prefix: 'تسمّع: ', label: siteNames[item.key] || label };
    default:             return { time, prefix: '', label };
  }
}

/** نفس السطر كنصّ واحد، مثل "2:10 — طلب فحص: ECG". */
export function timelineText(item, siteNames = {}) {
  const p = timelineParts(item, siteNames);
  return p.time + ' — ' + p.prefix + p.label;
}
