// أسئلة الفاحص بعد التسليم (Post-Encounter Probe): دوال نقية بلا DOM ولا شبكة،
// تُختبر بـnode --test (tools/station_tests/probe_flow.test.mjs).
// تدريبية فقط: لا تدخل في الدرجة ولا في حد النجاح. وضع التدريب فقط.

export const PROBE_QUESTIONS = 3;
export const PROBE_DEFAULT_SECONDS = 45;
export const PROBE_MAX_CHARS = 1500;

/** موضع الفاحص الافتراضي (أمتار، إحداثيات الغرفة): واقفًا على الأرض بجانب طرف
 *  السرير. السرير في نموذج الغرفة يشغل x من 1.29 إلى 1.91 وz من -2.14 إلى -0.54،
 *  فالفاحص عند x=0.9 (كتفه قبل حافة السرير بنحو 14 سم) وأمام مستوى الشاشتين
 *  (z=-0.45) حتى لا تحجبه لوحة المحادثة عن الطالب. */
export const EXAMINER_DEFAULT = { position: [0.9, 0, -0.15], faceStudent: true };

/** نصوص الواجهة (محايدة للجنسين: بلا صيغة مخاطَب). */
export const PROBE_TEXT = {
  title: 'أسئلة الفاحص',
  offerLead: 'ثلاثة أسئلة شفوية قصيرة عن هذه الحالة يطرحها الفاحص، بوقت محدد لكل سؤال. '
    + 'الإجابة بالصوت أو بالكتابة.',
  formative: 'تدريبية فقط: لا تدخل في الدرجة ولا في حد النجاح.',
  start: 'بدء أسئلة الفاحص',
  skip: 'تخطّي إلى التقرير',
  fromReport: 'أسئلة الفاحص (تدريبية — لا تدخل في الدرجة)',
  loading: 'جارٍ تجهيز الفاحص…',
  asking: 'الفاحص يطرح السؤال…',
  answerNow: 'وقت الإجابة: بالصوت أو بالكتابة.',
  recording: 'يسجّل… الضغط على «إنهاء التسجيل» عند الانتهاء.',
  transcribing: 'يفرّغ الكلام…',
  review: 'يمكن تصحيح أخطاء التفريغ قبل التقييم.',
  timeUp: 'انتهى الوقت. يمكن تصحيح أخطاء التفريغ فقط، ثم التقييم.',
  typeInstead: 'تعذّر التفريغ الصوتي. يمكن كتابة الإجابة.',
  micDenied: 'تعذّر الوصول للميكروفون. يمكن كتابة الإجابة.',
  rateLimited: 'تم الوصول إلى الحدّ الأقصى للتسجيلات في هذه الساعة. يمكن كتابة الإجابة.',
  voiceDown: 'تعذّر صوت الفاحص — السؤال مكتوب أعلاه.',
  scoring: 'يجري التقييم…',
  scoreFailed: 'تعذّر تقييم الإجابة. يمكن المحاولة مرة أخرى.',
  placeholder: 'الإجابة هنا (بالعربية أو الإنجليزية)…',
  mic: '🎤 إجابة صوتية',
  stopRec: '⏹ إنهاء التسجيل',
  score: 'تقييم الإجابة',
  next: 'السؤال التالي',
  finish: 'عرض التقرير',
  quit: 'إنهاء الأسئلة والانتقال للتقرير',
  modelAnswer: 'الإجابة النموذجية',
  source: 'المصدر: ',
  // تحت كل سؤال: لغة الإجابة (التفريغ الصوتي يفهم الخلط بين اللغتين).
  answerHint: 'الإجابة بالعربي، والمصطلحات الطبية بالإنجليزي.',
  // بجانب كل نقطة ✗: إرسالها لمراجعة المرادفات لاحقًا (لا تغيّر الدرجة).
  flag: 'قلتها بصياغة ثانية',
  flagSent: 'تم الإرسال للمراجعة',
  flagFailed: 'تعذّر الإرسال. يمكن المحاولة مرة أخرى.',
};

/** هل تُعرض أسئلة الفاحص لهذا التقرير؟ تدريب فقط، والحالة فيها أسئلة، وبقي سؤال
 *  لم يُجَب (rep.probe = إجابات صاحب التقرير، إن وُجدت). */
export function probeOfferable(rep) {
  if (!rep || rep.mode !== 'practice' || rep.probe_available !== true) return false;
  const done = rep.probe && Array.isArray(rep.probe.items) ? rep.probe.items.length : 0;
  return done < PROBE_QUESTIONS;
}

/** أول سؤال لم يُجَب (بترتيب الخادم)، أو null إذا انتهت كلها. */
export function nextQuestion(questions) {
  return (Array.isArray(questions) ? questions : []).find(q => q && !q.answered) || null;
}

/** صفوف زر «قلتها بصياغة ثانية» لنتيجة سؤال، بترتيب hits نفسه:
 *  canFlag = نقطة لم تُحتسب (✗) لها مفتاح، والإجابة لها مفتاح سؤال؛
 *  sent = أُرسلت سابقًا (item.flagged_keys من الخادم). لا تغيّر أي درجة. */
export function probeFlagRows(item) {
  const sent = new Set(Array.isArray(item && item.flagged_keys) ? item.flagged_keys : []);
  const qk = item && typeof item.question_key === 'string' && item.question_key;
  return ((item && item.hits) || []).map(h => {
    const key = h && typeof h.key === 'string' && h.key ? h.key : null;
    const can = !!(qk && key && !(h && h.hit));
    return { key, canFlag: can, sent: can && sent.has(key) };
  });
}

/** طلب الإرسال: المسار (بعد API_BASE) والجسم. */
export function probeFlagRequest(sid, questionKey, keyPoint) {
  return {
    path: `/osce/sessions/${encodeURIComponent(sid)}/probe/answers/`
      + `${encodeURIComponent(questionKey)}/flags`,
    body: { key_point: keyPoint },
  };
}

/** «السؤال 2 من 3». */
export function questionCounter(q, questions) {
  const total = Array.isArray(questions) ? questions.length : 0;
  const n = Number(q && q.order) || ((questions || []).indexOf(q) + 1);
  return 'السؤال ' + n + ' من ' + total;
}

/** مدة السؤال بالثواني: من الخادم إن كانت معقولة، وإلا 45. */
export function probeSeconds(value) {
  const v = Number(value);
  return Number.isInteger(v) && v >= 15 && v <= 180 ? v : PROBE_DEFAULT_SECONDS;
}

/** الثواني المتبقية (عدد صحيح ≥ 0) من الميلي ثانية المتبقية. */
export function secondsLeft(msLeft) {
  return Math.max(0, Math.ceil((Number(msLeft) || 0) / 1000));
}

/** أفاتار الفاحص من سجلّ الأفاتارات: الاسم الذي أرسله الخادم (اسم الملف بلا
 *  امتداد)، وإلا أي أفاتار غير أفاتار المريض. لا يُرجع أفاتار المريض أبدًا. */
export function examinerAvatarEntry(avatars, stem, patientId) {
  const list = Array.isArray(avatars) ? avatars : [];
  const key = (a) => String(a && a.file || '').split('/').pop().replace(/\.glb$/i, '');
  const want = list.find(a => key(a) === stem && a.id !== patientId);
  if (want) return want;
  const patient = list.find(a => a.id === patientId);
  return list.find(a => a.id !== patientId && (!patient || a.sex !== patient.sex))
    || list.find(a => a.id !== patientId) || null;
}

/** موضع الفاحص ودورانه حول المحور الرأسي من ملف التخطيط (vr-layout.json):
 *  layout.examiner.position بالأمتار؛ faceStudent يديره ليواجه موضع الطالب
 *  (الأفاتار يواجه +Z افتراضيًا، فالزاوية atan2(dx, dz)). */
export function examinerPlacement(layout) {
  const L = layout || {};
  const e = L.examiner || {};
  const ok = (p) => Array.isArray(p) && p.length >= 3 && p.every(v => Number.isFinite(Number(v)));
  const pos = (ok(e.position) ? e.position : EXAMINER_DEFAULT.position).map(Number);
  const sp = L.student && ok(L.student.position) ? L.student.position.map(Number) : [0, 0, 1.5];
  let rotationY = Number.isFinite(Number(e.rotationY)) ? Number(e.rotationY) * Math.PI / 180 : 0;
  if (e.faceStudent !== false) {
    const dx = sp[0] - pos[0], dz = sp[2] - pos[2];
    if (Math.hypot(dx, dz) > 1e-4) rotationY = Math.atan2(dx, dz);
  }
  return { x: pos[0], y: pos[1], z: pos[2], rotationY };
}
