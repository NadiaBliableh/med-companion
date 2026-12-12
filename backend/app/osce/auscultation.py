"""السماعة (auscultation): مواقع الفحص، أسماء الأصوات، وصوت كل موقع في الحالة.

المحطة تحدّد المواقع على جسم الأفاتار وتشغّل الصوت؛ هنا فقط الأسماء المشتركة:
الخادم يتحقّق من اسم الموقع عند تسجيل الاستخدام، ويحسب المواقع المفحوصة للتقييم.
"""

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


def site_sounds(settings):
    """صوت كل موقع من avatar_settings.auscultation:
    {"heart": name, "lungs": name, "sites": {site: name}} — كلها اختيارية."""
    cfg = (settings or {}).get("auscultation") or {}
    heart = cfg.get("heart") or DEFAULT_HEART
    lungs = cfg.get("lungs") or DEFAULT_LUNGS
    out = {s: heart for s in HEART_SITES}
    out.update({s: lungs for s in LUNG_SITES})
    for site, name in (cfg.get("sites") or {}).items():
        if site in out and name:
            out[site] = name
    return out
