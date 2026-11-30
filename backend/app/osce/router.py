from fastapi import APIRouter, Depends, File, HTTPException, Response, UploadFile

from app.osce.schemas import (
    ActionRequest,
    ActionResponse,
    AlignResponse,
    AudioMessageResponse,
    CaseListResponse,
    CreateSessionRequest,
    CreateSessionResponse,
    FinalReportResponse,
    LiveScoreResponse,
    PanelResponse,
    PostMessageRequest,
    PostMessageResponse,
    ResultResponse,
    SubmitRequest,
)
from app.osce.service import (
    align_audio,
    create_session,
    get_live_score,
    get_panel,
    get_result,
    list_active_cases,
    post_action,
    post_message,
    submit_session,
    synthesize_patient_audio,
    transcribe_and_reply,
)

_MAX_AUDIO_BYTES = 25 * 1024 * 1024  # 25 ميغابايت
_ALLOWED_AUDIO = {
    "audio/webm", "audio/ogg", "audio/wav", "audio/x-wav", "audio/wave",
    "audio/mp4", "video/mp4", "audio/mpeg", "audio/x-m4a", "audio/m4a",
}
from app.students.router import get_student_session


router = APIRouter(prefix="/osce")


@router.get("/cases", response_model=CaseListResponse)
def read_cases(
    response: Response,
    session=Depends(get_student_session),
):
    cases = list_active_cases()
    response.headers["Cache-Control"] = "no-store"
    return {"cases": cases}


@router.post(
    "/sessions",
    response_model=CreateSessionResponse,
    responses={404: {"description": "Case not found"}},
)
def start_session(
    body: CreateSessionRequest,
    response: Response,
    session=Depends(get_student_session),
):
    result = create_session(session["id"], body.case_id)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/messages",
    response_model=PostMessageResponse,
    responses={
        404: {"description": "Session not found"},
        409: {"description": "Session is not active"},
        503: {"description": "Patient brain unavailable"},
    },
)
def send_message(
    session_id: int,
    body: PostMessageRequest,
    response: Response,
    session=Depends(get_student_session),
):
    result = post_message(session_id, session["id"], body.text)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/audio",
    response_model=AudioMessageResponse,
    responses={
        404: {"description": "Session not found"},
        409: {"description": "Session is not active"},
        413: {"description": "Audio too large (max 25 MB)"},
        415: {"description": "Unsupported audio type"},
        422: {"description": "Empty transcript"},
        503: {"description": "Speech service unavailable"},
    },
)
async def post_audio(
    session_id: int,
    response: Response,
    file: UploadFile = File(...),
    session=Depends(get_student_session),
):
    ctype = (file.content_type or "").split(";")[0].strip().lower()
    if ctype and ctype not in _ALLOWED_AUDIO:
        raise HTTPException(status_code=415, detail="Unsupported audio type.")
    data = await file.read()
    if len(data) > _MAX_AUDIO_BYTES:
        raise HTTPException(status_code=413, detail="Audio too large (max 25 MB).")
    result = transcribe_and_reply(
        session_id, session["id"], data, file.filename or "audio", ctype)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/align",
    response_model=AlignResponse,
    responses={
        404: {"description": "Session not found"},
        413: {"description": "Audio too large (max 25 MB)"},
        415: {"description": "Unsupported audio type"},
        503: {"description": "Alignment unavailable"},
    },
)
async def post_align(
    session_id: int,
    response: Response,
    file: UploadFile = File(...),
    session=Depends(get_student_session),
):
    ctype = (file.content_type or "").split(";")[0].strip().lower()
    if ctype and ctype not in _ALLOWED_AUDIO:
        raise HTTPException(status_code=415, detail="Unsupported audio type.")
    data = await file.read()
    if len(data) > _MAX_AUDIO_BYTES:
        raise HTTPException(status_code=413, detail="Audio too large (max 25 MB).")
    result = align_audio(
        session_id, session["id"], data, file.filename or "audio", ctype)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get(
    "/sessions/{session_id}/messages/{message_id}/audio",
    responses={
        200: {"content": {"audio/wav": {}}, "description": "Patient voice (WAV)"},
        404: {"description": "Session or patient message not found"},
        503: {"description": "Patient voice unavailable"},
    },
)
def read_message_audio(
    session_id: int,
    message_id: int,
    session=Depends(get_student_session),
):
    audio = synthesize_patient_audio(session_id, session["id"], message_id)
    return Response(
        content=audio,
        media_type="audio/wav",
        headers={"Cache-Control": "no-store"},
    )


@router.get(
    "/sessions/{session_id}/panel",
    response_model=PanelResponse,
    responses={404: {"description": "Session not found"}},
)
def read_panel(
    session_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    result = get_panel(session_id, session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/actions",
    response_model=ActionResponse,
    responses={
        404: {"description": "Session / finding / intervention not found"},
        409: {"description": "Session is not active"},
    },
)
def do_action(
    session_id: int,
    body: ActionRequest,
    response: Response,
    session=Depends(get_student_session),
):
    result = post_action(session_id, session["id"], body.kind, body.key)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get(
    "/sessions/{session_id}/results/{finding_key}",
    response_model=ResultResponse,
    responses={
        404: {"description": "Session / finding not found"},
        409: {"description": "Finding not requested"},
    },
)
def read_result(
    session_id: int,
    finding_key: str,
    response: Response,
    session=Depends(get_student_session),
):
    result = get_result(session_id, session["id"], finding_key)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get(
    "/sessions/{session_id}/live-score",
    response_model=LiveScoreResponse,
    responses={404: {"description": "Session not found"}},
)
def read_live_score(
    session_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    result = get_live_score(session_id, session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/submit",
    response_model=FinalReportResponse,
    responses={
        404: {"description": "Session not found"},
        409: {"description": "Session is already completed"},
    },
)
def submit(
    session_id: int,
    body: SubmitRequest,
    response: Response,
    session=Depends(get_student_session),
):
    result = submit_session(session_id, session["id"], body.model_dump())
    response.headers["Cache-Control"] = "no-store"
    return result
