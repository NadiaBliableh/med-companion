"""السماعة (auscultation): مواقع الفحص، أسماء الأصوات، وصوت كل موقع في الحالة.

المحطة تحدّد المواقع على جسم الأفاتار وتشغّل الصوت؛ هنا فقط الأسماء المشتركة:
الخادم يتحقّق من اسم الموقع عند تسجيل الاستخدام، ويحسب المواقع المفحوصة للتقييم.
"""

import re

HEART_SITES = ("aortic", "pulmonary", "tricuspid", "mitral")
LUNG_SITES = (
    "lung_front_upper_right", "lung_front_upper_left",
    "lung_front_lower_right", "lung_front_lower_left",
    "lung_back_upper_right", "lung_back_upper_left",
    "lung_back_lower_right", "lung_back_lower_left",
)
SITES = HEART_SITES + LUNG_SITES

# أسماء ملفات الصوت المتوقعة (mp3) في مجلد المحطة sounds/auscultation/.
SOUNDS = (
    "normal", "s31", "s41", "as-early", "ms", "mr", "ar", "ps", "asd", "vsd",
    "rub2", "splits21", "vesicular", "b_breath", "wheeze", "crackles",
    "pleuralr",
)
DEFAULT_HEART = "normal"
DEFAULT_LUNGS = "vesicular"

# أقل مدة استماع (مجموع الثواني على الموقع) حتى يُحسب الموقع «مفحوصًا».
MIN_SECONDS = 2.0
# أطول مدة تُقبل في تسجيل واحد (ثوانٍ).
MAX_SECONDS = 600.0


def site_settings(settings):
    """صوت كل موقع وشدّته من avatar_settings.auscultation:
    {"heart": name, "lungs": name, "sites": {site: name | {...}}} — كلها اختيارية.

    قيمة الموقع في sites إمّا اسم صوت، أو كائن:
      {"absent": true}                  صمت (مثل استرواح الصدر)
      {"gain": 0.4}                     نفس الصوت بشدّة أقل (0..1)
      {"sound": "crackles", "gain": 0.4}
    يُرجع {site: {"sound": name | None, "gain": 0..1}}؛ None = صمت.
    نفس المنطق في المحطة: siteSettings في lib/auscultation.mjs."""
    cfg = (settings or {}).get("auscultation") or {}
    heart = cfg.get("heart") or DEFAULT_HEART
    lungs = cfg.get("lungs") or DEFAULT_LUNGS
    out = {s: {"sound": heart, "gain": 1.0} for s in HEART_SITES}
    out.update({s: {"sound": lungs, "gain": 1.0} for s in LUNG_SITES})
    for site, v in (cfg.get("sites") or {}).items():
        if site not in out or not v:
            continue
        if isinstance(v, str):
            out[site] = {"sound": v, "gain": 1.0}
            continue
        if not isinstance(v, dict):
            continue
        gain = v.get("gain")
        if isinstance(gain, bool) or not isinstance(gain, (int, float)):
            gain = 1.0
        gain = min(1.0, max(0.0, float(gain)))
        if v.get("absent") is True or gain <= 0:
            out[site] = {"sound": None, "gain": 0.0}
        else:
            out[site] = {"sound": v.get("sound") or out[site]["sound"],
                         "gain": gain}
    return out


def site_sounds(settings):
    """صوت كل موقع فقط: {site: name | None} (None = صمت)."""
    return {s: v["sound"] for s, v in site_settings(settings).items()}


# نبض الحالة لصوت القلب: أول رقم في نتيجة heart_rate (مثل "105, regular").
HR_MIN, HR_MAX = 20, 250


def heart_rate_from_text(text):
    """'118, regular, weak' => 118. نص بلا رقم معقول => None."""
    m = re.match(r"\s*(\d{2,3})(?!\d)", text or "")
    if not m:
        return None
    hr = int(m.group(1))
    return hr if HR_MIN <= hr <= HR_MAX else None


def with_heart_rate(presentation, heart_rate_text):
    """نسخة من العرض فيها auscultation.heart_rate من نتيجة heart_rate في الحالة،
    حتى تضبط المحطة سرعة صوت القلب. بلا نبض معروف => العرض كما هو."""
    hr = heart_rate_from_text(heart_rate_text)
    if hr is None:
        return presentation
    out = dict(presentation or {})
    out["auscultation"] = {**(out.get("auscultation") or {}), "heart_rate": hr}
    return out
