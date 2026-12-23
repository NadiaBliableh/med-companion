// السماعة (Auscultation): مواقع الفحص على جسم الأفاتار، صوت كل موقع، وتسجيل الاستخدام.
//
// - المواقع تُعرَّف مرّة واحدة بنسب من هيكل الأفاتار (الهيكل موحّد في كل الأفاتارات):
//     u = البعد عن خط المنتصف بنسبة من نصف عرض الكتفين (موجب = يسار المريض)
//     v = الارتفاع بنسبة من المسافة بين عظمة Hips وعظمة Neck
//   ثم تُسقَط على سطح الجسم (أمام أو خلف) بشعاع، وتُحفظ منسوبة لعظمة الصدر فتتبع الحركة.
// - الصوت بـWeb Audio API: مصدر مكرَّر ← low-pass ← gain. قريب من مركز الموقع = أعلى
//   وأوضح، بعيد = أخفض ومكتوم، وخارج المدى = صمت. مصدر واحد فعّال في كل لحظة.
// - أصوات الحالة تُحمَّل مسبقًا عند فتح المحطة.
// - ملف صوت ناقص = صمت + ملاحظة واحدة في الكونسول، بلا أخطاء.
// - كل استماع يُبلَّغ عبر onUse(site, seconds) ليُرسَل مع أحداث الجلسة.

export const HEART_SITES = ['aortic', 'pulmonary', 'tricuspid', 'mitral'];
export const LUNG_SITES = [
  'lung_front_upper_right', 'lung_front_upper_left',
  'lung_front_lower_right', 'lung_front_lower_left',
  'lung_back_upper_right', 'lung_back_upper_left',
  'lung_back_lower_right', 'lung_back_lower_left',
];

// أسماء الملفات المتوقعة في sounds/auscultation/<name>.mp3
export const SOUNDS = ['normal', 's31', 's41', 'as-early', 'ms', 'mr', 'ar', 'ps', 'asd', 'vsd',
  'rub2', 'splits21', 'vesicular', 'b_breath', 'wheeze', 'crackles', 'pleuralr'];
export const DEFAULT_HEART = 'normal';
export const DEFAULT_LUNGS = 'vesicular';

// جدول المواقع الوحيد. يمين/يسار = يمين ويسار المريض.
export const SITES = {
  // القلب (أمام)
  aortic:    { u: -0.14, v: 0.86, side: 'front', ar: 'المنطقة الأبهرية', label: 'الأبهري', en: 'aortic area' },            // يمين القص، الوربية الثانية
  pulmonary: { u: +0.14, v: 0.86, side: 'front', ar: 'المنطقة الرئوية', label: 'الرئوي', en: 'pulmonary area' },             // يسار القص، الوربية الثانية
  tricuspid: { u: +0.12, v: 0.73, side: 'front', ar: 'منطقة ثلاثي الشرفات', label: 'ثلاثي الشرفات', en: 'tricuspid area' },         // يسار القص السفلي
  mitral:    { u: +0.44, v: 0.67, side: 'front', ar: 'المنطقة التاجية (القمة)', label: 'التاجي (القمة)', en: 'mitral area (apex)' },     // القمة، الوربية الخامسة
  // الرئتان: 4 أمام
  lung_front_upper_right: { u: -0.78, v: 0.90, side: 'front', ar: 'الرئة اليمنى، أعلى الصدر', label: 'رئة يمنى · أعلى', en: 'right upper zone (front)' },
  lung_front_upper_left:  { u: +0.78, v: 0.90, side: 'front', ar: 'الرئة اليسرى، أعلى الصدر', label: 'رئة يسرى · أعلى', en: 'left upper zone (front)' },
  lung_front_lower_right: { u: -0.78, v: 0.55, side: 'front', ar: 'الرئة اليمنى، أسفل الصدر', label: 'رئة يمنى · أسفل', en: 'right lower zone (front)' },
  lung_front_lower_left:  { u: +0.88, v: 0.52, side: 'front', ar: 'الرئة اليسرى، أسفل الصدر', label: 'رئة يسرى · أسفل', en: 'left lower zone (front)' },
  // الرئتان: 4 خلف
  lung_back_upper_right: { u: -0.36, v: 0.85, side: 'back', ar: 'الرئة اليمنى، أعلى الظهر', label: 'رئة يمنى · أعلى', en: 'right upper zone (back)' },
  lung_back_upper_left:  { u: +0.36, v: 0.85, side: 'back', ar: 'الرئة اليسرى، أعلى الظهر', label: 'رئة يسرى · أعلى', en: 'left upper zone (back)' },
  lung_back_lower_right: { u: -0.45, v: 0.62, side: 'back', ar: 'الرئة اليمنى، أسفل الظهر', label: 'رئة يمنى · أسفل', en: 'right lower zone (back)' },
  lung_back_lower_left:  { u: +0.45, v: 0.62, side: 'back', ar: 'الرئة اليسرى، أسفل الظهر', label: 'رئة يسرى · أسفل', en: 'left lower zone (back)' },
};

// المسافة عن مركز الموقع (متر): ضمن FULL الصوت كامل وواضح، وبعد MAX صمت.
export const R_FULL = 0.03;
export const R_MAX = 0.10;
const CUTOFF_NEAR = 4000;     // Hz: واضح
const CUTOFF_FAR = 180;       // Hz: مكتوم
const FLUSH_EVERY = 5;        // ثوانٍ: استماع طويل يُبلَّغ على دفعات
const MIN_REPORT = 0.5;       // ثوانٍ: أقصر من هذا لا يُبلَّغ (مرور عابر)
const BASE_GAIN = 0.6;        // المستوى الأساسي عند مركز الموقع
const FADE_IN = 0.5;          // ثوانٍ: دخول الصوت عند وضع السماعة
const XFADE = 0.15;           // ثوانٍ: الانتقال بين موقعين
const FADE_OUT = 0.05;        // ثوانٍ: عند شيل السماعة
// نقاط الإرشاد
const GUIDE_R = 0.010;        // نصف قطر النقطة (متر)
const GUIDE_HIT_R = 0.028;    // نصف قطر منطقة الكبس (أكبر من النقطة لتسهيل التصويب)
const GUIDE_NEAR = 0.09;      // السماعة أقرب من هذا ⇒ النقطة تبدأ تضوي
const LABEL_H = 0.032;        // ارتفاع بطاقة الاسم (متر)
const LABEL_GAP = 0.040;      // أقل مسافة عمودية بين بطاقتين
const COL_HEART = 0xff5a4f, COL_LUNG = 0x3aa0ff, COL_LIT = 0xfff3a0;

/**
 * صوت كل موقع وشدّته من حقل الحالة {heart, lungs, sites} (كلها اختيارية).
 * قيمة الموقع في sites: اسم صوت، أو {absent: true} (صمت)، أو {sound?, gain: 0..1}.
 * يرجّع {site: {sound: name|null, gain}}؛ null = صمت. نفس المنطق في الخادم
 * (site_settings في backend/app/osce/auscultation.py).
 */
export function siteSettings(cfg) {
  cfg = cfg || {};
  const out = {};
  HEART_SITES.forEach(s => { out[s] = { sound: cfg.heart || DEFAULT_HEART, gain: 1 }; });
  LUNG_SITES.forEach(s => { out[s] = { sound: cfg.lungs || DEFAULT_LUNGS, gain: 1 }; });
  for (const [s, v] of Object.entries(cfg.sites || {})) {
    if (!(s in out) || !v) continue;
    if (typeof v === 'string') { out[s] = { sound: v, gain: 1 }; continue; }
    if (typeof v !== 'object') continue;
    let gain = (typeof v.gain === 'number' && Number.isFinite(v.gain)) ? v.gain : 1;
    gain = Math.min(1, Math.max(0, gain));
    out[s] = (v.absent === true || gain <= 0) ? { sound: null, gain: 0 }
                                               : { sound: v.sound || out[s].sound, gain };
  }
  return out;
}

/** صوت كل موقع فقط: {site: name|null}. */
export function siteSounds(cfg) {
  const out = {};
  for (const [s, v] of Object.entries(siteSettings(cfg))) out[s] = v.sound;
  return out;
}

/** ملاحظة وضع التدريب لموقع: "أصوات التنفس غائبة" / "... منخفضة"، أو '' للطبيعي. */
export function siteNote(site, setting) {
  if (!setting) return '';
  const what = HEART_SITES.includes(site) ? 'أصوات القلب' : 'أصوات التنفس';
  if (setting.sound === null) return what + ' غائبة';
  if (setting.gain < 1) return what + ' منخفضة';
  return '';
}

// نبض كل تسجيل قلب (نبضة/دقيقة)، قيس 2026-12-16: كل ملف مقطوع على عدد صحيح من
// النبضات، فالنبض = عدد النبضات ÷ طول الملف (والارتباط الذاتي لغلاف الصوت يوافقه).
export const HEART_BASE_BPM = {
  normal: 59, s31: 68, s41: 75, 'as-early': 74, ms: 61, mr: 50,
  ar: 54, ps: 64, asd: 77, vsd: 76, rub2: 68, splits21: 75,
};
// سرعة التشغيل تغيّر طبقة الصوت أيضًا، فتُحصر بمدى يبقى فيه الصوت طبيعيًا.
export const RATE_MIN = 0.75;
export const RATE_MAX = 1.8;

/** سرعة تشغيل صوت القلب لنبض الحالة: HR ÷ نبض التسجيل، محصورة. 1 لغير القلب أو بلا نبض. */
export function playbackRate(sound, heartRate) {
  const base = HEART_BASE_BPM[sound], hr = Number(heartRate);
  if (!base || !(hr > 0)) return 1;
  return Math.round(Math.min(RATE_MAX, Math.max(RATE_MIN, hr / base)) * 1000) / 1000;
}

/** شدة الصوت ووضوحه حسب المسافة عن مركز الموقع. */
export function levelAt(dist) {
  if (!(dist < R_MAX)) return { gain: 0, cutoff: CUTOFF_FAR };
  const t = Math.max(0, (dist - R_FULL) / (R_MAX - R_FULL));       // 0 قريب .. 1 بعيد
  const k = 1 - t;
  return { gain: Math.pow(k, 1.5), cutoff: CUTOFF_FAR + (CUTOFF_NEAR - CUTOFF_FAR) * k * k };
}

export class Auscultation {
  /**
   * @param {object} o
   * @param {object} o.THREE
   * @param {function():AudioContext} o.getAudioContext يرجّع سياق الصوت (بعد أول تفاعل من المستخدم)
   * @param {string} [o.soundsBase]
   * @param {function(string, number):void} [o.onUse] (site, seconds)
   * @param {boolean} [o.debug] وضع التطوير: سطر كونسول باسم الملف عند كل وضعة سماعة
   */
  constructor({ THREE, getAudioContext, soundsBase = 'sounds/auscultation/', onUse = null, debug = false }) {
    this.debug = debug;
    this._dbgSite = null;
    this.THREE = THREE;
    this.getAudioContext = getAudioContext;
    this.soundsBase = soundsBase;
    this.onUse = onUse;
    this.settings = siteSettings(null);
    this.sounds = siteSounds(null);
    this.heartRate = null;           // نبض الحالة (presentation.auscultation.heart_rate)
    this.anchor = null;              // عظمة الصدر التي تُنسب لها المواقع
    this.local = {};                 // site -> Vector3 في فضاء العظمة
    this.meshes = [];
    this._buffers = new Map();       // name -> Promise<AudioBuffer|null>
    this._missing = new Set();
    this._voices = new Set();        // المصادر الحيّة (واحد في الوضع الطبيعي)
    this._dying = new Set();         // مصادر تخفت الآن (وقفها مجدول): hardStop يوقفها فورًا
    this._voice = null; this._want = null; this._token = 0; this._alive = 0;
    this._gain = null; this._filter = null;
    this._cur = null;                // { site, t0 } الاستماع الجاري
    this.normals = {};               // site -> اتجاه الخارج من الجسم، في فضاء العظمة
    this._labelLocal = {};           // site -> موضع بطاقة الاسم، في فضاء العظمة
    this._guides = null; this._guideOn = false; this._guideItems = {};
  }

  // ------------------------------ المواقع ------------------------------
  /** يُستدعى بعد تحميل كل أفاتار: يحسب المواقع على سطح جسمه. */
  setAvatar(armature) {
    const T = this.THREE;
    this.stop();
    this._disposeGuides();
    this.anchor = null; this.local = {}; this.normals = {}; this._labelLocal = {}; this.meshes = [];
    if (!armature) return false;
    const bone = (n) => armature.getObjectByName(n);
    const hips = bone('Hips'), neck = bone('Neck'), la = bone('LeftArm'), ra = bone('RightArm');
    const anchor = bone('Spine2') || bone('Spine1') || bone('Spine') || hips;
    if (!hips || !neck || !la || !ra || !anchor) { console.warn('[auscultation] skeleton bones missing'); return false; }
    armature.updateMatrixWorld(true);
    armature.traverse(o => { if (o.isMesh && o.visible) this.meshes.push(o); });

    const wp = (o) => o.getWorldPosition(new T.Vector3());
    const H = wp(hips), N = wp(neck), L = wp(la), R = wp(ra);
    const up = N.clone().sub(H); const torso = up.length(); up.normalize();
    const left = L.clone().sub(R); const halfW = left.length() / 2;
    left.addScaledVector(up, -left.dot(up)).normalize();           // عمودي على محور الجذع
    const fwd = new T.Vector3().crossVectors(left, up).normalize();  // أمام المريض
    const mid = L.clone().add(R).multiplyScalar(0.5);
    const axis0 = H.clone().addScaledVector(left, mid.clone().sub(H).dot(left));   // المحور عند خط المنتصف

    const ray = new T.Raycaster(), world = {}, outs = {};
    for (const [key, s] of Object.entries(SITES)) {
      const core = axis0.clone().addScaledVector(up, s.v * torso).addScaledVector(left, s.u * halfW);
      const dir = fwd.clone().multiplyScalar(s.side === 'front' ? -1 : 1);       // من الخارج نحو الجسم
      const from = core.clone().addScaledVector(dir, -0.6);
      ray.set(from, dir); ray.far = 0.75;
      let hit = null;
      try { hit = ray.intersectObjects(this.meshes, false)[0] || null; } catch (e) { hit = null; }
      const p = hit ? hit.point.clone() : core.clone().addScaledVector(dir, -0.11);   // احتياط: عمق صدر تقريبي
      world[key] = p; outs[key] = dir.clone().negate();
      this.local[key] = anchor.worldToLocal(p.clone());
      this.normals[key] = anchor.worldToLocal(p.clone().sub(dir)).sub(this.local[key]).normalize();
    }

    // بطاقات الأسماء: عمودان خارج الجذع (يمين المريض ويساره) لكل وجه، مرتّبة من فوق
    // لتحت بلا تراكب، وخط يوصل كل بطاقة بنقطتها.
    for (const side of ['front', 'back']) {
      const out = fwd.clone().multiplyScalar(side === 'front' ? 1 : -1);
      const keys = Object.keys(SITES).filter(k => SITES[k].side === side);
      const depth = Math.max(...keys.map(k => world[k].clone().sub(axis0).dot(out))) + 0.03;
      for (const sign of [-1, 1]) {
        const col = keys.filter(k => (SITES[k].u >= 0 ? 1 : -1) === sign).sort((a, b) => SITES[b].v - SITES[a].v);
        let prev = Infinity;
        for (const k of col) {
          const y = Math.min(SITES[k].v * torso, prev - LABEL_GAP); prev = y;
          const lp = axis0.clone().addScaledVector(up, y).addScaledVector(left, sign * (halfW + 0.10)).addScaledVector(out, depth);
          this._labelLocal[k] = anchor.worldToLocal(lp);
        }
      }
    }
    this.anchor = anchor;
    if (this._guideOn) this.showGuides(true);
    return true;
  }

  siteWorld(key) {
    if (!this.anchor || !this.local[key]) return null;
    return this.anchor.localToWorld(this.local[key].clone());
  }

  /** نقطة بالعالم ⇄ نقطة منسوبة لعظمة الصدر (حتى تتبع السماعة حركة الجسم). */
  toBody(point) { return this.anchor ? this.anchor.worldToLocal(point.clone()) : null; }
  fromBody(local) { return (this.anchor && local) ? this.anchor.localToWorld(local.clone()) : null; }

  /** أقرب موقع لنقطة بالعالم: { site, dist } أو null. */
  nearest(point) {
    if (!this.anchor || !point) return null;
    let best = null;
    for (const key of Object.keys(SITES)) {
      const w = this.siteWorld(key);
      if (!w) continue;
      const d = w.distanceTo(point);
      if (!best || d < best.dist) best = { site: key, dist: d };
    }
    return best;
  }

  /** نقطة تقاطع شعاع مع جسم الأفاتار (لنقرة الويب): { point, normal } أو null. */
  hitBody(raycaster) {
    if (!this.meshes.length) return null;
    let hits = [];
    try { hits = raycaster.intersectObjects(this.meshes, false); } catch (e) { return null; }
    const dir = raycaster.ray.direction;
    for (const hit of hits) {
      const normal = hit.face
        ? hit.face.normal.clone().transformDirection(hit.object.matrixWorld)
        : dir.clone().negate();
      // سطح يواجه الناظر فقط: شعاع يمرّ من فتحة بالملابس لا يضع السماعة على باطن الظهر.
      if (normal.dot(dir) < 0) return { point: hit.point.clone(), normal };
    }
    return null;
  }

  // ------------------------------ الحالة ------------------------------
  /** حقل auscultation من ملف الحالة (والخادم يضيف له heart_rate). */
  setCase(cfg) {
    this.stop();
    this.settings = siteSettings(cfg);
    this.sounds = siteSounds(cfg);
    const hr = Number(cfg && cfg.heart_rate);
    this.heartRate = hr > 0 ? hr : null;
    if (this._guides) {                                // ملاحظات البطاقات تتبع الحالة الجديدة
      this._disposeGuides();
      if (this._guideOn) this.showGuides(true);
    }
    this.preload();
  }

  /** ملاحظة وضع التدريب لهذا الموقع ('' للطبيعي). */
  noteFor(site) { return siteNote(site, this.settings[site]); }

  // ------------------------------ الاستماع ------------------------------
  /**
   * رأس السماعة عند هذه النقطة (بالعالم). null = شيلت السماعة.
   * يرجّع { site, dist, gain, sound } للموقع المسموع، أو null إذا خارج كل المواقع.
   */
  listenAt(point) {
    const n = point ? this.nearest(point) : null;
    const lv = n ? levelAt(n.dist) : { gain: 0, cutoff: CUTOFF_FAR };
    const site = (n && lv.gain > 0) ? n.site : null;
    this._track(site);
    if (!site) { this._dbgSite = null; this._silence(); return null; }
    const st = this.settings[site] || { sound: this.sounds[site], gain: 1 };
    const sound = st.sound;
    if (this.debug && site !== this._dbgSite) {
      this._dbgSite = site;
      console.log('[auscultation] ' + (sound === null ? 'absent (silent)'
        : 'playing ' + sound + '.mp3' + (st.gain < 1 ? ' x' + st.gain : '')
          + (HEART_BASE_BPM[sound] && this.heartRate ? ' rate ' + playbackRate(sound, this.heartRate) : ''))
        + ' @ ' + (SITES[site].en || site)
        + (this._missing.has(sound) ? ' (file missing: silent)' : ''));
    }
    // موقع غائب: صمت، لكن الاستماع يُحسب (الطالب فحص الموقع فعلًا).
    if (sound === null) this._silence();
    else this._play(sound, { gain: lv.gain * st.gain, cutoff: lv.cutoff });
    return { site, dist: n.dist, gain: lv.gain * st.gain, sound };
  }

  stop() { this._track(null); this._silence(); }

  /**
   * إيقاف فوري لكل صوت السماعة (الخروج من المحطة، إخفاء الصفحة، إغلاق التطبيق):
   * بلا خفوت، يشمل المصادر التي كانت تخفت، ولا تحميل جارٍ يعيد الصوت بعده.
   * آمن للتكرار. الاستماع بعده (جلسة جديدة) يبني الصوت من جديد كالعادة.
   */
  hardStop() {
    this._track(null);
    this._want = null; this._token++; this._voice = null;
    const t = this._ctx ? this._ctx.currentTime : 0;
    for (const v of [...this._voices, ...this._dying]) {
      try { v.g.gain.cancelScheduledValues(t); v.g.gain.value = 0; } catch (e) {}
      try { v.src.stop(); } catch (e) {}
      try { v.src.disconnect(); v.g.disconnect(); } catch (e) {}
    }
    this._voices.clear(); this._dying.clear();
    if (this._gain) { try { this._gain.gain.cancelScheduledValues(t); this._gain.gain.value = 0; } catch (e) {} }
  }

  /**
   * يبلّغ مدة الاستماع الجاري الآن (قبل التسليم مثلًا) ويكمل العدّ من جديد،
   * بلا إيقاف الصوت. أقصر من MIN_REPORT: لا تبليغ، ويستمر العدّ.
   */
  flush() {
    const c = this._cur;
    if (!c) return;
    const now = performance.now(), secs = (now - c.t0) / 1000;
    if (secs < MIN_REPORT) return;
    if (this.onUse) { try { this.onUse(c.site, Math.round(secs * 10) / 10); } catch (e) {} }
    c.t0 = now;
  }

  // حساب مدة الاستماع لكل موقع وتبليغها.
  _track(site) {
    const now = performance.now();
    const c = this._cur;
    if (c && (c.site !== site || (now - c.t0) / 1000 >= FLUSH_EVERY)) {
      const secs = (now - c.t0) / 1000;
      if (secs >= MIN_REPORT && this.onUse) { try { this.onUse(c.site, Math.round(secs * 10) / 10); } catch (e) {} }
      this._cur = null;
    }
    if (site && !this._cur) this._cur = { site, t0: now };
    if (!site) this._cur = null;
  }

  // ------------------------------ الصوت ------------------------------
  // مصدر واحد فعّال للسماعة في كل لحظة:
  //   - كل طلب تشغيل يأخذ رقمًا (token)؛ تحميل انتهى برقم قديم لا يشغّل شيئًا.
  //   - قبل تشغيل أي صوت تُطفأ كل المصادر الحيّة (خفوت قصير)، فلا يجتمع صوتان.
  //   - كل المصادر الحيّة مسجّلة في _voices حتى لا يبقى مصدر شغّالًا بلا مرجع.
  _graph() {
    // كل مرة: الصفحة توقظ سياقًا موقوفًا (بعد stopAllAudio)، وسياق جديد يعني بناء جديد.
    let ctx = null;
    try { ctx = this.getAudioContext(); } catch (e) { ctx = null; }
    if (!ctx) return false;
    if (this._gain && ctx === this._ctx) return true;
    if (this._gain) { this.hardStop(); this._gain = null; this._filter = null; }
    this._ctx = ctx;
    this._filter = ctx.createBiquadFilter();
    this._filter.type = 'lowpass'; this._filter.frequency.value = CUTOFF_FAR; this._filter.Q.value = 0.7;
    this._gain = ctx.createGain(); this._gain.gain.value = 0;
    this._filter.connect(this._gain); this._gain.connect(ctx.destination);
    return true;
  }

  /** تحميل كل أصوات الحالة مسبقًا (عند فتح المحطة)، فلا يتأخر أول استماع. */
  preload() {
    const names = [...new Set(Object.values(this.sounds))].filter(n => n);   // null = موقع صامت
    return Promise.all(names.map(n => this._load(n)));
  }

  // فكّ الملف لا يحتاج سياق الصوت الحيّ (الذي ينتظر أول تفاعل من المستخدم).
  _decoder() {
    if (!this._dec) {
      const C = globalThis.OfflineAudioContext || globalThis.webkitOfflineAudioContext;
      this._dec = C ? new C(1, 1, 44100) : null;
    }
    return this._dec || this._ctx;
  }

  _load(name) {
    if (this._buffers.has(name)) return this._buffers.get(name);
    const p = (async () => {
      const url = this.soundsBase + encodeURIComponent(name) + '.mp3';
      try {
        const r = await fetch(url);
        if (!r.ok) throw new Error('HTTP ' + r.status);
        const bytes = await r.arrayBuffer();
        const dec = this._decoder();
        if (!dec) throw new Error('no audio decoder');
        return await dec.decodeAudioData(bytes);
      } catch (e) {
        if (!this._missing.has(name)) {
          this._missing.add(name);
          console.info('[auscultation] ملف الصوت غير موجود أو لا يُقرأ: ' + url + ' — صمت في هذا الموقع.');
        }
        return null;
      }
    })();
    this._buffers.set(name, p);
    return p;
  }

  _play(name, lv) {
    if (!this._graph()) return;
    const t = this._ctx.currentTime;
    this._gain.gain.setTargetAtTime(lv.gain * BASE_GAIN, t, 0.06);
    this._filter.frequency.setTargetAtTime(lv.cutoff, t, 0.06);
    if (this._want === name) return;                 // نفس الصوت: عدّلنا الشدة فقط
    const fromSilence = this._want === null;         // السماعة انحطّت الآن: دخول تدريجي
    this._want = name;
    const token = ++this._token;
    this._killVoices(XFADE);                         // الصوت القديم يخفت ويقف الآن
    this._load(name).then(buf => {
      if (token !== this._token || !buf) return;     // طلب أحدث سبق هذا، أو ملف ناقص
      this._startVoice(name, buf, fromSilence ? FADE_IN : XFADE);
    });
  }

  _startVoice(name, buf, fade) {
    this._killVoices(XFADE);                         // احتياط: لا مصدر ثانٍ أبدًا
    const ctx = this._ctx, t = ctx.currentTime;
    const src = ctx.createBufferSource(); src.buffer = buf; src.loop = true;
    src.playbackRate.value = playbackRate(name, this.heartRate);   // صوت القلب بنبض الحالة
    const g = ctx.createGain();
    g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(1, t + fade);
    src.connect(g); g.connect(this._filter);
    const v = { src, g, name };
    src.onended = () => {
      this._alive--; this._voices.delete(v); this._dying.delete(v);
      try { src.disconnect(); g.disconnect(); } catch (e) {}
    };
    this._alive++;
    src.start(t);
    this._voices.add(v); this._voice = v;
  }

  /** يطفئ كل المصادر الحيّة بخفوت مدته fade ثانية. */
  _killVoices(fade) {
    this._voice = null;
    if (!this._voices.size) return;
    const t = this._ctx.currentTime;
    for (const v of this._voices) {
      try {
        v.g.gain.cancelScheduledValues(t);
        v.g.gain.setTargetAtTime(0, t, fade / 4);
        v.src.stop(t + fade + 0.02);
      } catch (e) {}
      this._dying.add(v);
    }
    this._voices.clear();
  }

  _silence() {
    this._want = null;
    this._token++;                                   // أي تحميل جارٍ لن يشغّل شيئًا
    if (!this._gain || !this._ctx) return;
    this._gain.gain.setTargetAtTime(0, this._ctx.currentTime, 0.012);
    this._killVoices(FADE_OUT);
  }

  /** للتطوير والفحص: حالة الصوت الحالية. */
  debugState() {
    return {
      playing: this._voice ? this._voice.name : null, wanted: this._want,
      alive: this._alive, voices: this._voices.size, dying: this._dying.size,
      gain: this._gain ? this._gain.gain.value : 0,
      cutoff: this._filter ? this._filter.frequency.value : 0,
      current: this._cur ? this._cur.site : null,
      missing: [...this._missing],
    };
  }

  // ------------------------------ نقاط الإرشاد ------------------------------
  // نقطة على كل موقع + بطاقة باسمه. النقطة تضوي لما السماعة (أو المؤشّر) تقرب،
  // والكبس عليها يضع السماعة على الموقع (الصفحة تنفّذ ذلك عبر guideHit و sitePose).
  /** موضع الموقع واتجاه الخارج من الجسم، بإحداثيات العالم. */
  sitePose(key) {
    const point = this.siteWorld(key);
    if (!point) return null;
    const normal = this.anchor.localToWorld(this.local[key].clone().add(this.normals[key])).sub(point).normalize();
    return { point, normal };
  }

  showGuides(on) {
    this._guideOn = !!on;
    if (!on) { if (this._guides) this._guides.visible = false; return; }
    if (!this.anchor) return;
    if (!this._guides) this._buildGuides();
    this._guides.visible = true;
  }

  _buildGuides() {
    const T = this.THREE;
    const g = new T.Group(); g.name = 'auscultationGuides';
    const sc = this.anchor.getWorldScale(new T.Vector3());
    const inv = new T.Vector3(1 / sc.x, 1 / sc.y, 1 / sc.z);      // أحجام ثابتة بالمتر مهما كان مقياس العظمة
    const zAxis = new T.Vector3(0, 0, 1);
    this._guideItems = {};
    for (const key of Object.keys(SITES)) {
      const heart = HEART_SITES.includes(key), base = heart ? COL_HEART : COL_LUNG;
      const n = this.normals[key], p = this.local[key].clone().addScaledVector(n, 0.006 * inv.x);
      const node = new T.Group(); node.position.copy(p); node.scale.copy(inv);
      node.quaternion.setFromUnitVectors(zAxis, n);               // +Z = خارج الجسم
      const dot = new T.Mesh(new T.SphereGeometry(GUIDE_R, 16, 12),
        new T.MeshBasicMaterial({ color: base, toneMapped: false }));
      dot.scale.z = 0.45;                                          // قرص محدّب قليلًا على السطح
      const ring = new T.Mesh(new T.RingGeometry(GUIDE_R * 1.45, GUIDE_R * 1.9, 28),
        new T.MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.55, side: T.DoubleSide, toneMapped: false, depthWrite: false }));
      ring.position.z = 0.002;
      const hit = new T.Mesh(new T.SphereGeometry(GUIDE_HIT_R, 10, 8), new T.MeshBasicMaterial({ visible: false }));
      hit.userData.site = key;
      node.add(dot, ring, hit);

      // طرف البطاقة القريب من الجسم هو نقطة تثبيتها (البطاقة تمتد للخارج).
      const outer = (SITES[key].u >= 0 ? 1 : -1) * (SITES[key].side === 'front' ? 1 : -1);   // +1 = يمين الناظر
      const label = this._labelSprite(SITES[key].label || SITES[key].ar, this.noteFor(key), outer > 0);
      const lp = this._labelLocal[key] || p;
      label.position.copy(lp); label.scale.multiply(inv);
      label.center.set(outer > 0 ? 0 : 1, 0.5);
      const line = new T.Line(new T.BufferGeometry().setFromPoints([p, lp]),
        new T.LineBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.5, toneMapped: false }));
      g.add(node, line, label);
      this._guideItems[key] = { node, dot, ring, hit, label, line, base: new T.Color(base), lit: -1, card: 0, shown: true };
    }
    this.anchor.add(g);
    this._guides = g;
  }

  /**
   * بطاقة اسم الموقع. note (وضع التدريب، مثل "أصوات التنفس غائبة") تظهر بجانب الاسم
   * فقط والسماعة على الموقع (draw(true, true)). القماش بعرض النص الأطول، والبطاقة
   * الأقصر ملتصقة بطرف التثبيت (anchorLeft = طرفها القريب من الجسم يسار القماش).
   */
  _labelSprite(text, note = '', anchorLeft = true) {
    const T = this.THREE, H = 96, pad = 26, font = 'bold 50px "Segoe UI", Tahoma, Arial, sans-serif';
    const full = note ? text + ' — ' + note : text;
    const cv = document.createElement('canvas');
    let ctx = cv.getContext('2d'); ctx.font = font;
    const width = (s) => Math.ceil(ctx.measureText(s).width) + pad * 2;
    const W = width(full), Wtext = width(text);
    cv.width = W; cv.height = H;
    const tex = new T.CanvasTexture(cv);
    if (T.SRGBColorSpace) tex.colorSpace = T.SRGBColorSpace;
    const sp = new T.Sprite(new T.SpriteMaterial({ map: tex, transparent: true, toneMapped: false, depthWrite: false }));
    sp.scale.set(LABEL_H * W / H, LABEL_H, 1);
    sp.userData.draw = (lit, withNote = false) => {
      const s = (withNote && note) ? full : text;
      const w = (withNote && note) ? W : Wtext, x0 = anchorLeft ? 0 : W - w;
      ctx = cv.getContext('2d'); ctx.clearRect(0, 0, W, H);
      ctx.fillStyle = lit ? 'rgba(13,138,128,0.96)' : 'rgba(27,29,34,0.86)';
      ctx.strokeStyle = lit ? '#fff3a0' : 'rgba(255,255,255,0.55)'; ctx.lineWidth = 4;
      const r = 22, L = x0 + 2, R = x0 + w - 2; ctx.beginPath();
      ctx.moveTo(L + r, 2); ctx.arcTo(R, 2, R, H - 2, r); ctx.arcTo(R, H - 2, L, H - 2, r);
      ctx.arcTo(L, H - 2, L, 2, r); ctx.arcTo(L, 2, R, 2, r); ctx.closePath(); ctx.fill(); ctx.stroke();
      ctx.font = font; ctx.fillStyle = '#ffffff'; ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
      try { ctx.direction = 'rtl'; } catch (e) {}
      ctx.fillText(s, x0 + w / 2, H / 2 + 3);
      tex.needsUpdate = true;
    };
    sp.userData.draw(false);
    return sp;
  }

  /**
   * كل إطار: يُظهر نقاط الوجه المواجه للناظر فقط، ويضوّي القريبة من السماعة.
   * @param camPos موضع عين الناظر بالعالم  @param probe رأس السماعة بالعالم أو null
   * @param hover موقع يشير له المؤشّر/الشعاع أو null
   */
  tick(camPos, probe = null, hover = null) {
    if (!this._guides || !this._guides.visible || !this.anchor) return;
    for (const key of Object.keys(this._guideItems)) {
      const it = this._guideItems[key], pose = this.sitePose(key);
      const toCam = camPos.clone().sub(pose.point).normalize();
      const shown = pose.normal.dot(toCam) > 0.12;
      if (shown !== it.shown) { it.shown = shown; it.node.visible = it.label.visible = it.line.visible = shown; }
      if (!shown) continue;
      let k = 0;
      if (probe) k = Math.max(0, 1 - pose.point.distanceTo(probe) / GUIDE_NEAR);
      const onSite = k >= 0.6;                                     // السماعة نفسها على الموقع
      if (hover === key) k = Math.max(k, 0.85);
      k = Math.round(k * 10) / 10;
      // الملاحظة (غائبة/منخفضة) تظهر فقط والسماعة على الموقع، لا بمرور المؤشّر.
      const card = k >= 0.6 ? (onSite ? 2 : 1) : 0;
      if (card !== it.card) { it.card = card; it.label.userData.draw(card > 0, card === 2); }
      if (k === it.lit) continue;
      it.lit = k;
      const pulse = 1 + 0.9 * k;
      it.dot.scale.set(pulse, pulse, 0.45 * pulse);
      it.ring.scale.setScalar(1 + 0.6 * k);
      it.ring.material.opacity = 0.55 + 0.45 * k;
      it.dot.material.color.copy(it.base).lerp(new this.THREE.Color(COL_LIT), k);
      it.ring.material.color.set(k > 0.3 ? COL_LIT : 0xffffff);
    }
  }

  /** الموقع الذي يصيب الشعاع نقطته (من الوجه الظاهر فقط)، أو null. */
  guideHit(raycaster) {
    if (!this._guides || !this._guides.visible) return null;
    const hits = Object.values(this._guideItems).filter(it => it.shown).map(it => it.hit);
    let h = null;
    try { h = raycaster.intersectObjects(hits, false)[0] || null; } catch (e) { h = null; }
    return h ? { site: h.object.userData.site, distance: h.distance } : null;
  }

  _disposeGuides() {
    const g = this._guides; this._guides = null; this._guideItems = {};
    if (!g) return;
    if (g.parent) g.parent.remove(g);
    g.traverse(o => {
      if (o.geometry) o.geometry.dispose();
      if (o.material) { if (o.material.map) o.material.map.dispose(); o.material.dispose(); }
    });
  }

  dispose() { this.stop(); this._disposeGuides(); this.anchor = null; this.meshes = []; }
}

/**
 * سماعة 3D بسيطة. رأس السماعة (القرص) عند أصل المجموعة ووجهه نحو -Z،
 * والخرطوم يمتد للخلف (+Z) ثم يتفرّع لقطعتي الأذن.
 */
export function createStethoscope(THREE) {
  const g = new THREE.Group(); g.name = 'stethoscope';
  const metal = new THREE.MeshStandardMaterial({ color: 0xc9ccd1, metalness: 0.85, roughness: 0.3 });
  const rubber = new THREE.MeshStandardMaterial({ color: 0x23272e, metalness: 0, roughness: 0.75 });
  const disc = new THREE.Mesh(new THREE.CylinderGeometry(0.023, 0.023, 0.012, 28), metal);
  disc.rotation.x = Math.PI / 2; disc.position.z = 0.006;
  const rim = new THREE.Mesh(new THREE.TorusGeometry(0.023, 0.003, 10, 28), rubber);
  rim.position.z = 0.0;
  const stem = new THREE.Mesh(new THREE.CylinderGeometry(0.005, 0.005, 0.03, 12), metal);
  stem.rotation.x = Math.PI / 2; stem.position.z = 0.027;
  const tubePath = new THREE.CatmullRomCurve3([
    new THREE.Vector3(0, 0, 0.04), new THREE.Vector3(0, -0.02, 0.12),
    new THREE.Vector3(0, -0.05, 0.22), new THREE.Vector3(0, -0.04, 0.30)]);
  const tube = new THREE.Mesh(new THREE.TubeGeometry(tubePath, 24, 0.0045, 8), rubber);
  const ear = (sx) => {
    const p = new THREE.CatmullRomCurve3([
      new THREE.Vector3(0, -0.04, 0.30), new THREE.Vector3(sx * 0.035, -0.02, 0.36),
      new THREE.Vector3(sx * 0.05, 0.02, 0.42)]);
    const m = new THREE.Mesh(new THREE.TubeGeometry(p, 14, 0.0035, 8), metal);
    const tip = new THREE.Mesh(new THREE.SphereGeometry(0.006, 10, 8), rubber);
    tip.position.set(sx * 0.05, 0.02, 0.42);
    g.add(m, tip);
  };
  g.add(disc, rim, stem, tube); ear(1); ear(-1);
  return g;
}
