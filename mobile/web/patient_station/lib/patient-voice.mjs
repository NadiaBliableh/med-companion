// صوت المريض المسجَّل + السطر الإرشادي لطلب الفحص أو النتيجة.
//
// الخادم يقول كيف يُنطَق كل ردّ (GET .../messages/{id}/voice):
//   recorded  = ملفات مسجَّلة، جزء لكل نصّ مخزَّن، تُشغَّل واحدًا بعد الآخر بوقفة قصيرة؛
//   generated = الصوت المولَّد للردّ كله (.../audio) كما كان.
// القاعدة: لا صوتان في ردّ واحد. لذلك تُحمَّل كل الأجزاء قبل تشغيل أي جزء، وأي فشل
// في التحميل يعيد الردّ كله للصوت المولَّد (لم يُسمَع شيء بعد).
// مع كل جزء مسجَّل يرسل الخادم توقيت الفم المقاس لملفه (timing: أسماء الأشكال وأزمنتها
// بالميلي ثانية). الصفحة تشغّل الأجزاء على ساعة الصوت (lib/voice-player.mjs) وتحرّك الفم
// من هذا التوقيت (lib/lip-driver.mjs). جزء بلا توقيت: يُخمَّن فمه من نصّه وصوته.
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
 * @returns {Promise<null | {gapMs: number, parts: Array<{text: string, blob: any, timing: object|null}>}>}
 *   timing = توقيت الفم المقاس للملف ({duration, speech_start, visemes, vtimes, vdurations, ...}) أو null.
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
      parts: parts.map((p, i) => ({
        text: String((p && p.text) || ''), blob: blobs[i], timing: usableTiming(p && p.timing),
      })),
    };
  } catch (e) {
    return null;
  }
}

/** توقيت فم صالح للاستعمال (ثلاث قوائم بنفس الطول ومدة موجبة)، وإلا null. */
export function usableTiming(t) {
  if (!t || typeof t !== 'object') return null;
  const { visemes, vtimes, vdurations } = t;
  if (!Array.isArray(visemes) || !Array.isArray(vtimes) || !Array.isArray(vdurations)) return null;
  if (!visemes.length || visemes.length !== vtimes.length || visemes.length !== vdurations.length) return null;
  if (!(Number(t.duration) > 0)) return null;
  for (let i = 0; i < vtimes.length; i++) {
    if (!Number.isFinite(vtimes[i]) || !Number.isFinite(vdurations[i])) return null;
  }
  return t;
}

/**
 * قياس حركة الشفاه مقابل الصوت لكل ردّ شُغِّل (للفحص من الكونسول: window.__voiceDebug()).
 * الحلقة التي تحرّك الشفاه تنادي frame() كل إطار؛ start/end عند بدء الصوت ونهايته.
 * info.detail (اختياري) يُنسخ كما هو إلى السطر: تفاصيل كل ملف في الردّ (مدته في ملف
 * التوقيت، مدته بعد فكّ الترميز، أين يبدأ، وتصحيح الحشو إن طُبِّق).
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
      if (c.detail !== undefined) row.detail = c.detail;
      log.push(row);
      while (log.length > keep) log.shift();
      return row;
    },
    get active() { return !!cur; },
    rows() { return log.slice(); },
  };
}
