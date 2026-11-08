from fastapi import APIRouter, Depends, Response

from app.learning.schemas import (
    LessonDetailResponse,
    LessonProgressResponse,
    LessonProgressUpdate,
    SubjectListResponse,
    SubjectOutlineResponse,
)
from app.learning.service import (
    get_lesson_detail,
    get_subject_outline,
    list_published_subjects,
    set_lesson_progress,
)
from app.students.router import get_student_session


router = APIRouter(prefix="/learning")


@router.get("/subjects", response_model=SubjectListResponse)
def read_subjects(
    response: Response,
    session=Depends(get_student_session),
):
    subjects = list_published_subjects()
    response.headers["Cache-Control"] = "no-store"
    return {"subjects": subjects}


@router.get(
    "/subjects/{subject_id}/outline",
    response_model=SubjectOutlineResponse,
    responses={404: {"description": "Published subject not found"}},
)
def read_subject_outline(
    subject_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    outline = get_subject_outline(subject_id, session["id"])
    response.headers["Cache-Control"] = "no-store"
    return outline


@router.get(
    "/lessons/{lesson_id}",
    response_model=LessonDetailResponse,
    responses={404: {"description": "Lesson not found or not available"}},
)
def read_lesson(
    lesson_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    # يُعرَض محتوى الدرس المنشور القابل للفتح (له محتوى) حتى لو لم يكتمل
    # تجهيزه. غير المنشور أو بلا محتوى ("Coming soon") ⇒ 404.
    lesson = get_lesson_detail(lesson_id, session["id"])
    response.headers["Cache-Control"] = "no-store"
    return lesson


@router.post(
    "/lessons/{lesson_id}/progress",
    response_model=LessonProgressResponse,
    responses={404: {"description": "Lesson not found or not published"}},
)
def mark_lesson_progress(
    lesson_id: int,
    body: LessonProgressUpdate,
    response: Response,
    session=Depends(get_student_session),
):
    # يسجّل/يحدّث تقدّم الطالب (in_progress/completed). الطالب من الجلسة فقط.
    # درس غير منشور/غير موجود ⇒ 404 دون كتابة أي صف.
    result = set_lesson_progress(lesson_id, session["id"], body.status)
    response.headers["Cache-Control"] = "no-store"
    return result
