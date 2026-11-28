from fastapi import APIRouter, Depends, Response

from app.osce.schemas import (
    ActionRequest,
    ActionResponse,
    CaseListResponse,
    CreateSessionRequest,
    CreateSessionResponse,
    PanelResponse,
    PostMessageRequest,
    PostMessageResponse,
    ResultResponse,
)
from app.osce.service import (
    create_session,
    get_panel,
    get_result,
    list_active_cases,
    post_action,
    post_message,
    synthesize_patient_audio,
)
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
