from fastapi import APIRouter, Depends, HTTPException, Query, Response

from app.dependencies import get_current_session
from app.i18n import request_language
from app.students.focus import save_focus_session
from app.students.journey import get_journey, save_city_layout
from app.students.schemas import (
    ActivityEventCreate,
    ActivityEventResponse,
    CityLayoutResponse,
    CityLayoutSave,
    FocusSessionCreate,
    FocusSessionResponse,
    JourneyResponse,
    ProfileOverviewResponse,
    StudentProfileResponse,
    StudentProfileUpdate,
    WeakAreasResponse,
)
from app.students.service import (
    get_profile_overview,
    record_activity,
    get_student_profile,
    update_student_profile,
)
from app.students.weak_areas import (
    WEAK_AREAS_DEFAULT_DAYS,
    WEAK_AREAS_MAX_DAYS,
    get_weak_areas,
)


router = APIRouter(prefix="/students")


def get_student_session(session=Depends(get_current_session)):
    # user_id يُؤخذ من الجلسة فقط، ولا يُقبل من المستخدم.
    if session["role"] != "student":
        raise HTTPException(
            status_code=403,
            detail="Only students can access the student profile.",
        )
    return session


@router.get("/me", response_model=StudentProfileResponse)
def read_my_profile(
    response: Response,
    session=Depends(get_student_session),
):
    profile = get_student_profile(session["id"])
    response.headers["Cache-Control"] = "no-store"
    return profile


@router.patch("/me", response_model=StudentProfileResponse)
def update_my_profile(
    body: StudentProfileUpdate,
    response: Response,
    session=Depends(get_student_session),
):
    changes = body.model_dump(exclude_unset=True)
    profile = update_student_profile(session["id"], changes)
    response.headers["Cache-Control"] = "no-store"
    return profile


@router.get("/me/profile-overview", response_model=ProfileOverviewResponse)
def read_my_profile_overview(
    response: Response,
    session=Depends(get_student_session),
):
    overview = get_profile_overview(session["id"])
    response.headers["Cache-Control"] = "no-store"
    return overview


@router.post("/me/activity", response_model=ActivityEventResponse,
             status_code=201)
def post_my_activity(
    body: ActivityEventCreate,
    response: Response,
    session=Depends(get_student_session),
    lang: str = Depends(request_language),
):
    # 201 = حدث جديد؛ 200 = نفس client_event_id من قبل (إعادة إرسال، بلا تغيير).
    created, occurred_at = record_activity(
        session["id"], body.kind, body.ref, body.client_event_id,
        body.occurred_at, lang=lang,
    )
    response.headers["Cache-Control"] = "no-store"
    if not created:
        response.status_code = 200
    return {
        "status": "recorded" if created else "duplicate",
        "occurred_at": occurred_at,
    }


@router.post("/me/focus-sessions", response_model=FocusSessionResponse,
             status_code=201)
def post_my_focus_session(
    body: FocusSessionCreate,
    response: Response,
    session=Depends(get_student_session),
    lang: str = Depends(request_language),
):
    # 201 = جلسة جديدة؛ 200 = نفس client_id من قبل (إعادة إرسال، بلا تغيير).
    created, result = save_focus_session(session["id"], body, lang=lang)
    response.headers["Cache-Control"] = "no-store"
    if not created:
        response.status_code = 200
    return result


@router.get("/me/journey", response_model=JourneyResponse)
def read_my_journey(
    response: Response,
    session=Depends(get_student_session),
):
    result = get_journey(session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post("/me/journey/cities/{city_id}", response_model=CityLayoutResponse)
def post_my_city_layout(
    city_id: str,
    body: CityLayoutSave,
    response: Response,
    session=Depends(get_student_session),
    lang: str = Depends(request_language),
):
    # يستبدل تخطيط المدينة كله. POST لا PUT: قائمة CORS بلا PUT.
    result = save_city_layout(session["id"], city_id, body.items, lang=lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get("/me/weak-areas", response_model=WeakAreasResponse)
def read_my_weak_areas(
    response: Response,
    days: int = Query(WEAK_AREAS_DEFAULT_DAYS, ge=1, le=WEAK_AREAS_MAX_DAYS),
    session=Depends(get_student_session),
):
    # Read-only evidence for the study plan (missed rubric items / probe key points).
    result = get_weak_areas(session["id"], days)
    response.headers["Cache-Control"] = "no-store"
    return result
