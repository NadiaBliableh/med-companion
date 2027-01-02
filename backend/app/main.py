import mimetypes
import os
from pathlib import Path

from fastapi.middleware.cors import CORSMiddleware
from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles

from app.config import BASE_DIR, settings
from app.auth.router import router as auth_router
from app.ai_tutor.router import router as ai_tutor_router
from app.exception_handlers import register_exception_handlers
from app.learning.router import router as learning_router
from app.osce.realtime import router as osce_realtime_router
from app.osce.router import router as osce_router
from app.students.journey_rules import rules_path
from app.students.router import router as students_router


app = FastAPI(
    title="Med Companion API",
    version="0.1.0",
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins_list,
    # أصول التطوير المحلّية بأي منفذ (مطابقة كاملة للأصل، لا جزء منه).
    allow_origin_regex=settings.cors_origin_regex.strip() or None,
    allow_methods=["GET", "POST", "PATCH", "DELETE"],
    allow_headers=["Content-Type", "Authorization", "Accept-Language",
                   "X-Device-Id", "X-Device-Name"],
    # رمز الخطأ ومدة الحظر تقرؤهما الواجهات (تطبيق الويب وصفحة المحطة).
    expose_headers=["X-Error-Code", "Retry-After"],
)

register_exception_handlers(app)


@app.get("/health")
def health():
    return {"status": "ok"}


app.include_router(auth_router)
app.include_router(ai_tutor_router)
app.include_router(students_router)
app.include_router(learning_router)
app.include_router(osce_router)
app.include_router(osce_realtime_router)


# ---- صفحة محطة المريض من نفس الأصل (/station) ----
# أصل واحد = لا CORS، وسياق آمن واحد لـWebXR والميكروفون خلف HTTPS.
# الأنواع تُسجَّل صراحةً: جدول mimetypes يختلف بين الأنظمة (ويندوز يقرأ السجلّ)،
# والمتصفّح يرفض تحميل وحدة ES (.mjs) إن لم يكن نوعها JavaScript.
mimetypes.add_type("text/javascript", ".mjs")
mimetypes.add_type("text/javascript", ".js")
mimetypes.add_type("model/gltf-binary", ".glb")
mimetypes.add_type("application/json", ".json")
mimetypes.add_type("text/css", ".css")
mimetypes.add_type("text/html", ".html")

# الكلاس معرَّف هنا (قبل /station) لأن كل الصفحات الثابتة تستعمله: /station ثم
# /heart و /body و /journey و /lab و /lab-sounds بالأسفل.
class _HeartStaticFiles(StaticFiles):
    """StaticFiles مع Cache-Control: النموذج (.glb) ثقيل ونادر التغيّر فيُخزَّن
    يومًا؛ الصفحات والسكربتات تُراجَع عند كل فتح (ETag ⇒ 304) فلا تبقى نسخة
    قديمة من الصفحة مع سكربت جديد بعد أي نشر."""

    def file_response(self, full_path, *args, **kwargs):
        response = super().file_response(full_path, *args, **kwargs)
        is_model = str(full_path).lower().endswith(".glb")
        response.headers["Cache-Control"] = (
            "public, max-age=86400" if is_model else "no-cache"
        )
        return response


_station_dir = (
    Path(settings.station_dir)
    if settings.station_dir
    else BASE_DIR.parent / "mobile" / "web" / "patient_station"
)
if _station_dir.is_dir():
    # يُركَّب بعد الـrouters: مسارات الـAPI لها الأولوية دائمًا.
    app.mount(
        "/station",
        _HeartStaticFiles(directory=_station_dir, html=True),
        name="station",
    )


# ---- مستكشف القلب 3D من نفس الأصل (/heart) ----
# ملفات ثابتة عامة للقراءة فقط (لا توكن ولا API): يفتحها التطبيق داخل WebView
# على أندرويد و iOS، بنفس نمط /station. المسار من HEART_DIR (داخل Docker:
# /app/heart)، وإن غاب يُستعمل mobile/web/heart_explorer من المستودع.
_heart_env = os.environ.get("HEART_DIR", "").strip()
_heart_dir = (
    Path(_heart_env)
    if _heart_env
    else BASE_DIR.parent / "mobile" / "web" / "heart_explorer"
)
if _heart_dir.is_dir():
    app.mount(
        "/heart",
        _HeartStaticFiles(directory=_heart_dir, html=True),
        name="heart",
    )


# ---- مستكشف الجسم 3D من نفس الأصل (/body) ----
# نفس نمط /heart حرفيًا (ملفات عامة للقراءة فقط، ونفس التخزين المؤقت). المسار من
# BODY_DIR (داخل Docker: /app/body)، وإن غاب يُستعمل mobile/web/body_explorer.
_body_env = os.environ.get("BODY_DIR", "").strip()
_body_dir = (
    Path(_body_env)
    if _body_env
    else BASE_DIR.parent / "mobile" / "web" / "body_explorer"
)
if _body_dir.is_dir():
    app.mount(
        "/body",
        _HeartStaticFiles(directory=_body_dir, html=True),
        name="body",
    )


# ---- صفحة «مدينتي» من نفس الأصل (/journey) ----
# نفس نمط /heart و /body. المسار من JOURNEY_DIR (داخل Docker: /app/journey)، وهو
# نفس المجلد الذي تقرأ منه journey_rules.py ملف data.json، فالصفحة والخادم على
# نفس القواعد دائمًا.
_journey_dir = rules_path().parent
if _journey_dir.is_dir():
    app.mount(
        "/journey",
        _HeartStaticFiles(directory=_journey_dir, html=True),
        name="journey",
    )


# ---- المختبر التفاعلي من نفس الأصل (/lab) ----
# نفس نمط /heart و /body. المسار من LAB_DIR (داخل Docker: /app/lab)، وإن غاب
# يُستعمل mobile/web/break_it_lab.
_lab_env = os.environ.get("LAB_DIR", "").strip()
_lab_dir = (
    Path(_lab_env)
    if _lab_env
    else BASE_DIR.parent / "mobile" / "web" / "break_it_lab"
)
if _lab_dir.is_dir():
    app.mount(
        "/lab",
        _HeartStaticFiles(directory=_lab_dir, html=True),
        name="lab",
    )


# ---- مختبر أصوات القلب من نفس الأصل (/lab-sounds) ----
# نفس نمط /lab. المسار من LAB_SOUNDS_DIR (داخل Docker: /app/lab-sounds)، وإن غاب
# يُستعمل mobile/web/heart_sounds_lab. الصفحة تقرأ نموذج القلب من /heart ونماذج
# الصدر من /body (لا نسخة ثانية من النماذج).
_lab_sounds_env = os.environ.get("LAB_SOUNDS_DIR", "").strip()
_lab_sounds_dir = (
    Path(_lab_sounds_env)
    if _lab_sounds_env
    else BASE_DIR.parent / "mobile" / "web" / "heart_sounds_lab"
)
if _lab_sounds_dir.is_dir():
    app.mount(
        "/lab-sounds",
        _HeartStaticFiles(directory=_lab_sounds_dir, html=True),
        name="lab-sounds",
    )
