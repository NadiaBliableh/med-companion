// صوت المريض المسجَّل + السطر الإرشادي لطلب الفحص أو النتيجة.
//
// الخادم يقول كيف يُنطَق كل ردّ (GET .../messages/{id}/voice):
//   recorded  = ملفات مسجَّلة، جزء لكل نصّ مخزَّن، تُشغَّل واحدًا بعد الآخر بوقفة قصيرة؛
//   generated = الصوت المولَّد للردّ كله (.../audio) كما كان.
// القاعدة: لا صوتان في ردّ واحد. لذلك تُحمَّل كل الأجزاء قبل تشغيل أي جزء، وأي فشل
// في التحميل يعيد الردّ كله للصوت المولَّد (لم يُسمَع شيء بعد).
// حركة الشفاه تبدأ مع كل ملف وتقف عند نهايته، فمدتها مدة الصوت المسجَّل نفسه.
// بلا DOM: تُختبر في Node (tools/station_tests/patient_voice.test.mjs).

/** نصّان محايدان (طالب أو طالبة): أين يُنفَّذ الطلب في المحطة. */
export const REPLY_HINTS = {
  exam_request: {
    ar: 'الفحص من لوحة الفحوصات (Vitals و Exam) أو بالسماعة.',
    en: 'To examine: use the panel (Vitals, Exam) or the stethoscope.',
  },
  result_request: {
    ar: 'طلب الفحوصات ونتائجها من لوحة الفحوصات (Bedside و Bloods و Imaging).',
    en: 'Tests and their results are in the panel (Bedside, Bloods, Imaging).',
  },
};

/** السطر الإرشادي لتسمية الردّ باللغتين (لغة الواجهة أولًا)، أو null إن لم يكن لها سطر. */
export function replyHint(label, lang) {
  const h = Object.prototype.hasOwnProperty.call(REPLY_HINTS, label) ? REPLY_HINTS[label] : null;
  if (!h) return null;
  return lang === 'en' ? h.en + ' · ' + h.ar : h.ar + ' · ' + h.en;
}

export const MAX_VOICE_PARTS = 6;      // حدّ أمان؛ الخادم يرسل 3 على الأكثر
export const MAX_GAP_MS = 2000;

/**
 * يحمّل الصوت المسجَّل لرسالة مريض كاملًا. لا يرمي.
 * @param {string} base  .../osce/sessions/{sid}/messages/{mid}
 * @param {function(string): Promise<{ok: boolean, json: function, blob: function}>} get
 * @returns {Promise<null | {gapMs: number, parts: Array<{text: string, blob: any}>}>}
 *   null = لا صوت مسجَّل لهذا الردّ (أو تعذّر تحميل جزء منه) ⇒ الصوت المولَّد للردّ كله.
 */
export async function loadRecordedVoice(base, get) {
  try {
    const r = await get(base + '/voice');
    if (!r || !r.ok) return null;
    const plan = await r.json();
    const parts = plan && plan.source === 'recorded' && Array.isArray(plan.parts) ? plan.parts : [];
    if (!parts.length || parts.length > MAX_VOICE_PARTS) return null;
    const blobs = await Promise.all(parts.map(async (_, i) => {
      const pr = await get(base + '/voice/' + i);
      if (!pr || !pr.ok) throw new Error('part ' + i);
      const blob = await pr.blob();
      if (!blob || !blob.size) throw new Error('empty part ' + i);
      return blob;
    }));
    const gap = Number(plan.gap_ms);
    return {
      gapMs: Number.isFinite(gap) ? Math.max(0, Math.min(MAX_GAP_MS, gap)) : 0,
      parts: parts.map((p, i) => ({ text: String((p && p.text) || ''), blob: blobs[i] })),
    };
  } catch (e) {
    return null;
  }
}

/**
 * يشغّل الأجزاء بالترتيب مع وقفة بينها. يقف عند أول جزء لم يكتمل (إيقاف، مقاطعة، خطأ)
 * أو حين تقول alive() إن التشغيل لم يعد مطلوبًا.
 * @param {Array} parts
 * @param {number} gapMs
 * @param {{ playOne: function(object, number, boolean): Promise<boolean>,
 *           wait: function(number): Promise<void>, alive?: function(): boolean }} o
 *   playOne(part, index, isLast) ⇒ true إن انتهى الجزء إلى آخره.
 * @returns {Promise<number>} عدد الأجزاء التي اكتملت
 */
export async function playParts(parts, gapMs, { playOne, wait, alive = () => true }) {
  let played = 0;
  for (let i = 0; i < parts.length; i++) {
    if (!alive()) break;
    if (i > 0 && gapMs > 0) {
      await wait(gapMs);
      if (!alive()) break;
    }
    const ended = await playOne(parts[i], i, i === parts.length - 1);
    if (!ended) break;
    played++;
  }
  return played;
}

/**
 * قياس حركة الشفاه مقابل الصوت لكل ملف شُغِّل (للفحص من الكونسول: window.__voiceDebug()).
 * الحلقة التي تحرّك الشفاه تنادي frame() كل إطار؛ start/end عند بدء الصوت ونهايته.
 */
export function createVoiceMeter(now, keep = 12) {
  const log = [];
  let cur = null;
  return {
    start(info) {
      cur = { ...info, t0: now(), firstFrame: null, lastFrame: null, frames: 0, open: 0 };
    },
    /** open = الفم مفتوح في هذا الإطار (ليس صمتًا). */
    frame(open) {
      if (!cur) return;
      const t = now();
      if (cur.firstFrame == null) cur.firstFrame = t;
      cur.lastFrame = t; cur.frames++;
      if (open) cur.open++;
    },
    end(how) {
      if (!cur) return null;
      const t1 = now(), c = cur; cur = null;
      const row = {
        source: c.source, part: c.part, of: c.of, text: c.text, end: how,
        startedAt: Math.round(c.t0), endedAt: Math.round(t1),  // لحساب الوقفة بين جزأين
        audioMs: Math.round(c.audioMs),                       // مدة الملف
        playMs: Math.round(t1 - c.t0),                        // من بدء الصوت لنهايته
        lipMs: c.firstFrame == null ? 0 : Math.round(c.lastFrame - c.firstFrame),
        lipLagMs: c.firstFrame == null ? null : Math.round(c.firstFrame - c.t0),
        lipTailMs: c.lastFrame == null ? null : Math.round(t1 - c.lastFrame),
        frames: c.frames, openFrames: c.open,
      };
      log.push(row);
      while (log.length > keep) log.shift();
      return row;
    },
    get active() { return !!cur; },
    rows() { return log.slice(); },
  };
}
