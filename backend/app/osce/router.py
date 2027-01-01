from typing import Annotated

from fastapi import (APIRouter, BackgroundTasks, Depends, File, Form, HTTPException, Path,
                     Query, Response, UploadFile)
from fastapi.concurrency import run_in_threadpool

from app.osce.realtime import hub
from app.osce.turn import get_ice_servers

from app.osce.schemas import (
    ActionRequest,
    ActionResponse,
    AlignResponse,
    AudioMessageResponse,
    AuscultationRequest,
    AuscultationResponse,
    ProtocolActionRequest,
    ProtocolActionResponse,
    BeginSessionResponse,
    CaseListResponse,
    CreateSessionRequest,
    CreateSessionResponse,
    ExaminerOverrideRequest,
    ExaminerOverrideResponse,
    FinalReportResponse,
    IceServersResponse,
    JoinSessionRequest,
    LiveScoreResponse,
    PanelResponse,
    PatientVoiceResponse,
    PostMessageRequest,
    PostMessageResponse,
    ProbeAnswerRequest,
    ProbeAnswerResponse,
    ProbeFlagRequest,
    ProbeFlagResponse,
    ProbeResponse,
    ProbeTranscribeResponse,
    ResultResponse,
    SessionStateResponse,
    SubmitRequest,
)
from app.osce.service import (
    align_audio,
    create_session,
    get_live_score,
    get_panel,
    get_patient_voice,
    get_patient_voice_part,
    get_report,
    get_result,
    get_session_state,
    join_session,
    list_active_cases,
    post_action,
    post_auscultation,
    post_protocol_action,
    begin_session,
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
from app.dependencies import get_current_session
from app.osce import ai_grader_service, inside_patient, probe_service
from app.students.router import get_student_session


router = APIRouter(prefix="/osce")


@router.get("/cases", response_model=CaseListResponse)
def read_cases(
    response: Response,
    case_key: str | None = Query(default=None, max_length=100,
                                 pattern=r"^[a-z0-9_]+$"),
    session=Depends(get_student_session),
):
    # ?case_key= : بحث OSCE Prep عن حالة درسه بمفتاحها الثابت (لا بعنوانها).
    cases = list_active_cases(case_key)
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
    result = create_session(session["id"], body.case_id, body.mode)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/join",
    response_model=SessionStateResponse,
    responses={
        404: {"description": "No active session with this code"},
        409: {"description": "Session is full"},
    },
)
def join(
    body: JoinSessionRequest,
    response: Response,
    session=Depends(get_student_session),
):
    result = join_session(session["id"], body.code)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/begin",
    response_model=BeginSessionResponse,
    responses={
        404: {"description": "Session not found"},
        409: {"description": "Session is not active"},
    },
)
def begin(
    session_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    """زر «بدء المحطة» على بطاقة تعليمات المرشّح: ساعة المحطة تبدأ الآن (مرة واحدة)."""
    result = begin_session(session_id, session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get(
    "/sessions/{session_id}/state",
    response_model=SessionStateResponse,
    responses={404: {"description": "Session not found"}},
)
def read_state(
    session_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    result = get_session_state(session_id, session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get(
    "/sessions/{session_id}/ice",
    response_model=IceServersResponse,
    response_model_exclude_none=True,
    responses={
        404: {"description": "Session not found"},
        503: {"description": "TURN unavailable (page continues with STUN only)"},
    },
)
def read_ice_servers(
    session_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    """خوادم ICE لمكالمة الزملاء: بيانات TURN مؤقّتة، للمشاركين في الجلسة فقط."""
    result = get_ice_servers(session_id, session["id"])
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
    hub.publish(session_id, {
        "type": "message", "from": session["id"], "input_method": "text",
        "student_text": body.text, "reply": result["reply"],
        "patient_message_id": result["patient_message_id"],
        "label": result.get("label"),
    }, exclude=session["id"])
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
    # في threadpool: نداءات Groq تأخذ ثوانيَ، وحجز حلقة الأحداث يجمّد كل
    # اتصالات WebSocket (حركة الزملاء وإشارات المكالمة) طوال تلك المدة.
    result = await run_in_threadpool(
        transcribe_and_reply,
        session_id, session["id"], data, file.filename or "audio", ctype)
    hub.publish(session_id, {
        "type": "message", "from": session["id"], "input_method": "speech",
        "student_text": result["transcript"], "reply": result["reply"],
        "patient_message_id": result["patient_message_id"],
        "label": result.get("label"),
    }, exclude=session["id"])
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
    result = await run_in_threadpool(
        align_audio,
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
    "/sessions/{session_id}/messages/{message_id}/voice",
    response_model=PatientVoiceResponse,
    responses={404: {"description": "Session or patient message not found"}},
)
def read_message_voice(
    session_id: int,
    message_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    """كيف يُنطَق ردّ المريض: ملفات مسجَّلة بالترتيب، أو الصوت المولَّد (.../audio)."""
    result = get_patient_voice(session_id, session["id"], message_id)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get(
    "/sessions/{session_id}/messages/{message_id}/voice/{part}",
    responses={
        200: {"content": {"audio/mpeg": {}}, "description": "Recorded patient voice (MP3)"},
        404: {"description": "Session, patient message or part not found"},
    },
)
def read_message_voice_part(
    session_id: int,
    message_id: int,
    part: Annotated[int, Path(ge=0, le=9)],
    session=Depends(get_student_session),
):
    audio = get_patient_voice_part(session_id, session["id"], message_id, part)
    return Response(
        content=audio,
        media_type="audio/mpeg",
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
    hub.publish(session_id, {
        "type": "action", "from": session["id"], "kind": body.kind,
        "key": body.key, "status": result["status"],
        "response_text": result.get("response_text"),
        "presentation": result.get("presentation"),
    }, exclude=session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/auscultation",
    response_model=AuscultationResponse,
    responses={
        404: {"description": "Session / auscultation site not found"},
        409: {"description": "Session is not active"},
    },
)
def log_auscultation(
    session_id: int,
    body: AuscultationRequest,
    response: Response,
    session=Depends(get_student_session),
):
    result = post_auscultation(session_id, session["id"], body.site, body.seconds)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/protocol",
    response_model=ProtocolActionResponse,
    responses={
        404: {"description": "Session / protocol action not found"},
        409: {"description": "Session is not active"},
    },
)
def log_protocol_action(
    session_id: int,
    body: ProtocolActionRequest,
    response: Response,
    session=Depends(get_student_session),
):
    result = post_protocol_action(session_id, session["id"], body.action)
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
    if result["status"] == "ready":
        # النتيجة نفسها ضمن الحدث: الزملاء يرونها بلا طلب /results من كلٍّ منهم
        # (كل طلب يُسجَّل finding_viewed، فيُنسَب الفتح خطأً لمن لم يفتح).
        hub.publish(session_id, {
            "type": "result_viewed", "from": session["id"], "key": finding_key,
            "result": result,
        }, exclude=session["id"])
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


@router.get(
    "/sessions/{session_id}/report",
    response_model=FinalReportResponse,
    responses={
        404: {"description": "Session or report not found"},
        409: {"description": "Session is still active"},
    },
)
def read_report(
    session_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    result = get_report(session_id, session["id"])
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
    background_tasks: BackgroundTasks = None,
    session=Depends(get_student_session),
):
    result = submit_session(session_id, session["id"], body.model_dump())
    # اقتراح الذكاء الاصطناعي لبنود الممتحن: بعد إرسال الردّ، خارج التقييم، ولا يفعل
    # شيئًا والخاصية مطفأة (AI_GRADER_ENABLED). التقرير أعلاه لا ينتظره.
    if background_tasks is not None:
        background_tasks.add_task(ai_grader_service.run_rubric, session_id)
    # التقييم جماعي: التقرير نفسه يصل لكل المشاركين، والجلسة تنتهي عند الجميع.
    hub.publish(session_id, {
        "type": "ended", "from": session["id"], "report": result,
    }, exclude=session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


# ---------------------------------------------------------------------------
# Inside the patient (after submit, practice mode only): the view and its 3D model.
# Both reveal the diagnosis, so they come from a private folder through these two
# endpoints and never from a static path. See app/osce/inside_patient.py.
# ---------------------------------------------------------------------------
_INSIDE_ERRORS = {
    403: {"description": "Not available (session not submitted, or not practice mode)"},
    404: {"description": "Session not found, or the case has no inside view"},
}


@router.get("/sessions/{session_id}/inside-patient", responses=_INSIDE_ERRORS)
def read_inside_patient(
    session_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    result = inside_patient.get_view(session_id, session["id"])
    response.headers["Cache-Control"] = "private, no-store"
    return result


@router.get(
    "/sessions/{session_id}/inside-patient/model",
    responses={200: {"content": {"model/gltf-binary": {}}, "description": "3D model (GLB)"},
               **_INSIDE_ERRORS},
)
def read_inside_patient_model(
    session_id: int,
    session=Depends(get_student_session),
):
    data = inside_patient.get_model(session_id, session["id"])
    return Response(content=data, media_type="model/gltf-binary",
                    headers={"Cache-Control": "private, no-store"})


# ---------------------------------------------------------------------------
# أسئلة الفاحص بعد التسليم (Post-Encounter Probe): وضع التدريب فقط، تدريبية ولا
# تدخل في الدرجة. كل مشارك يجيب وحده (لا بثّ للزملاء).
# ---------------------------------------------------------------------------
_PROBE_ERRORS = {
    404: {"description": "Session not found, or the case has no examiner questions"},
    409: {"description": "Session not submitted yet, or not in practice mode"},
}


@router.get(
    "/sessions/{session_id}/probe",
    response_model=ProbeResponse,
    responses=_PROBE_ERRORS,
)
def read_probe(
    session_id: int,
    response: Response,
    session=Depends(get_student_session),
):
    result = probe_service.get_probe(session_id, session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get(
    "/sessions/{session_id}/probe/questions/{question_key}/audio",
    responses={
        200: {"content": {"audio/wav": {}}, "description": "Examiner voice (WAV)"},
        **_PROBE_ERRORS,
        503: {"description": "Examiner voice unavailable"},
    },
)
def read_probe_audio(
    session_id: int,
    question_key: str,
    session=Depends(get_student_session),
):
    audio = probe_service.question_audio(session_id, session["id"], question_key)
    return Response(content=audio, media_type="audio/wav",
                    headers={"Cache-Control": "no-store"})


@router.post(
    "/sessions/{session_id}/probe/transcribe",
    response_model=ProbeTranscribeResponse,
    responses={
        **_PROBE_ERRORS,
        413: {"description": "Audio too large (max 25 MB)"},
        415: {"description": "Unsupported audio type"},
        422: {"description": "Empty transcript"},
        429: {"description": "Too many recordings this hour"},
        503: {"description": "Speech service unavailable"},
    },
)
async def post_probe_transcribe(
    session_id: int,
    response: Response,
    file: UploadFile = File(...),
    # اختياري: مفتاح السؤال، ليأخذ Whisper تلميحًا بمصطلحاته الإنجليزية.
    question_key: Annotated[str | None,
                            Form(max_length=100, pattern=r"^[a-z0-9_]+$")] = None,
    session=Depends(get_student_session),
):
    ctype = (file.content_type or "").split(";")[0].strip().lower()
    if ctype and ctype not in _ALLOWED_AUDIO:
        raise HTTPException(status_code=415, detail="Unsupported audio type.")
    data = await file.read()
    if len(data) > _MAX_AUDIO_BYTES:
        raise HTTPException(status_code=413, detail="Audio too large (max 25 MB).")
    result = await run_in_threadpool(
        probe_service.transcribe,
        session_id, session["id"], data, file.filename or "audio", ctype, question_key)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/probe/answers",
    response_model=ProbeAnswerResponse,
    responses=_PROBE_ERRORS,
)
def post_probe_answer(
    session_id: int,
    body: ProbeAnswerRequest,
    response: Response,
    background_tasks: BackgroundTasks = None,
    session=Depends(get_student_session),
):
    result = probe_service.submit_answer(session_id, session["id"], body.model_dump())
    # اقتراح الذكاء الاصطناعي لإجابات هذا الطالب: نداء واحد بعد آخر سؤال، بعد إرسال
    # الردّ. لا يغيّر ما حُفظ أعلاه (hits وعدّاد الكلمات).
    if background_tasks is not None:
        background_tasks.add_task(ai_grader_service.run_probe, session_id, session["id"])
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/sessions/{session_id}/probe/answers/{question_key}/flags",
    response_model=ProbeFlagResponse,
    responses={**_PROBE_ERRORS,
               409: {"description": "Not submitted / not practice / key point already counted"}},
)
def post_probe_flag(
    session_id: int,
    question_key: str,
    body: ProbeFlagRequest,
    response: Response,
    session=Depends(get_student_session),
):
    """«قلتها بصياغة ثانية»: يرسل نقطة لم تُحتسب للمراجعة لاحقًا. لا يغيّر الدرجة."""
    result = probe_service.flag_key_point(
        session_id, session["id"], question_key, body.key_point)
    response.headers["Cache-Control"] = "no-store"
    return result


# ---------------------------------------------------------------------------
# قرار الممتحن على بنود الممتحن ونقاط إجابات أسئلة الفاحص (migration 021).
# للممتحن فقط (users.role = reviewer). تخزين فقط: لا يغيّر الدرجة الآلية ولا حدّ
# النجاح ولا عدّاد الكلمات. يعمل مع AI_GRADER_ENABLED فقط، ولجلسات التدريب المسلَّمة.
# ---------------------------------------------------------------------------
def get_reviewer_session(session=Depends(get_current_session)):
    if session["role"] != "reviewer":
        raise HTTPException(status_code=403, detail="Only examiners can do this.")
    return session


@router.post(
    "/sessions/{session_id}/ai-review/overrides",
    response_model=ExaminerOverrideResponse,
    responses={
        403: {"description": "Not an examiner"},
        404: {"description": "Feature off, session, examiner item or key point not found"},
        409: {"description": "Session not submitted yet, or not in practice mode"},
    },
)
def post_examiner_override(
    session_id: int,
    body: ExaminerOverrideRequest,
    response: Response,
    session=Depends(get_reviewer_session),
):
    result = ai_grader_service.add_override(session_id, session["id"], body.model_dump())
    response.headers["Cache-Control"] = "no-store"
    return result
