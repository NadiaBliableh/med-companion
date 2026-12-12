from fastapi.middleware.cors import CORSMiddleware
from fastapi import FastAPI

from app.auth.router import router as auth_router
from app.exception_handlers import register_exception_handlers
from app.learning.router import router as learning_router
from app.students.router import router as students_router
from app.ai_tutor import router as ai_tutor_router


app = FastAPI(
    title="Med Companion API",
    version="0.1.0",
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://localhost:3000",
        "http://127.0.0.1:3000",
    ],
    # Flutter Web uses a dynamically assigned localhost port in development.
    # Keep this limited to plain HTTP loopback origins; explicit allowed
    # origins above remain in effect as well.
    allow_origin_regex=r"^http://(localhost|127\.0\.0\.1)(:\d+)?$",
    allow_methods=["GET", "POST", "PATCH", "OPTIONS"],
    allow_headers=["Content-Type", "Authorization"],
)

register_exception_handlers(app)


@app.get("/health")
def health():
    return {"status": "ok"}


app.include_router(auth_router)
app.include_router(students_router)
app.include_router(learning_router)
app.include_router(ai_tutor_router)
