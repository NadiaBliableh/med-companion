import mimetypes
from pathlib import Path

from fastapi.middleware.cors import CORSMiddleware
from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles

from app.config import BASE_DIR, settings
from app.ai_tutor.router import router as ai_tutor_router
from app.auth.router import router as auth_router
from app.exception_handlers import register_exception_handlers
from app.learning.router import router as learning_router
from app.osce.realtime import router as osce_realtime_router
from app.osce.router import router as osce_router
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
app.include_router(students_router)
app.include_router(learning_router)
app.include_router(osce_router)
app.include_router(osce_realtime_router)
app.include_router(ai_tutor_router)


# ---- صفحة محطة المريض من نفس الأصل (/station) ----
# أصل واحد = لا CORS، وسياق آمن واحد لـWebXR والميكروفون خلف HTTPS.
# الأنواع تُسجَّل صراحةً: جدول mimetypes يختلف بين الأنظمة (ويندوز يقرأ السجلّ)،
# والمتصفّح يرفض تحميل وحدة ES (.mjs) إن لم يكن نوعها JavaScript.
mimetypes.add_type("text/javascript", ".mjs")
mimetypes.add_type("text/javascript", ".js")
mimetypes.add_type("model/gltf-binary", ".glb")
mimetypes.add_type("application/json", ".json")
mimetypes.add_type("text/css", ".css")

_station_dir = (
    Path(settings.station_dir)
    if settings.station_dir
    else BASE_DIR.parent / "mobile" / "web" / "patient_station"
)
if _station_dir.is_dir():
    # يُركَّب بعد الـrouters: مسارات الـAPI لها الأولوية دائمًا.
    app.mount(
        "/station",
        StaticFiles(directory=_station_dir, html=True),
        name="station",
    )
