"""Post-Encounter Probe endpoints (service layer).

Rules, the same for every endpoint:
  - the caller must take part in the session            -> 404 otherwise
  - the session must be submitted (status 'completed')  -> 409 otherwise
  - practice mode only                                  -> 409 (probe_practice_only)
  - the case must have questions                        -> 404 otherwise
Each participant of a shared session answers alone; nothing is broadcast.
Nothing here touches session_evaluations / evaluation_items: the automatic score and
the pass mark stay exactly as they were at submit.

Groq (speech-to-text, text-to-speech) is reached only through the service module's
existing helpers, so tests replace them there. No audio is stored.
"""

import hashlib
import logging

import psycopg
from fastapi import HTTPException
from psycopg.types.json import Json

from app.config import settings
from app.osce import probe, voices
from app.osce import service as svc

# Same logger family as the rest of the station (docker compose logs api).
log = logging.getLogger("uvicorn.error").getChild("osce.probe")

PROBE_ATTEMPT_IP = "osce-probe"       # marker, not an address (see ai_tutor/limits.py)
WINDOW_SECONDS = 3600

MESSAGES = {
    "probe_practice_only": (
        "أسئلة الفاحص متاحة في وضع التدريب فقط.",
        "The examiner's questions are available in practice mode only."),
    "probe_rate_limited": (
        "تم الوصول إلى الحدّ الأقصى للتسجيلات الصوتية في هذه الساعة. يمكن كتابة الإجابة.",
        "The hourly limit for voice recordings has been reached. The answer can be typed."),
    "probe_unavailable": (
        "تعذّر حفظ الإجابة وتقييمها الآن. النص باقٍ؛ يمكن المحاولة مرة أخرى أو تخطّي السؤال.",
        "The answer could not be saved and assessed now. The text is kept; try again or "
        "skip the question."),
}

# SQLSTATE class 42 with these codes = an object the code needs is not in this database
# (a migration was not applied). Everything else from the database is "database_error".
_SCHEMA_STATES = {"42703": "column", "42P01": "table"}


def failure_reason(exc):
    """A short reason for the log when an answer could not be scored or stored.
    Never the answer, never a key: a code, plus the database's own name of the missing
    column or table (a schema identifier) when that is the cause."""
    if isinstance(exc, psycopg.Error):
        state = getattr(exc, "sqlstate", None) or ""
        if state in _SCHEMA_STATES:
            primary = getattr(getattr(exc, "diag", None), "message_primary", None) or ""
            return ("schema_missing", f"sqlstate {state}: {primary[:120]} "
                    "(a migration in backend/sql is not applied to this database)")
        if isinstance(exc, psycopg.OperationalError):
            return ("database_unreachable", f"sqlstate {state or '-'}")
        return ("database_error", f"sqlstate {state or '-'}")
    if isinstance(exc, TimeoutError):
        return ("timeout", type(exc).__name__)
    return ("scorer_error", type(exc).__name__)


def _error(status, code, headers=None):
    ar, _en = MESSAGES[code]
    return HTTPException(
        status_code=status, detail=ar,
        headers={"X-Error-Code": code, "Cache-Control": "no-store", **(headers or {})})


def _context(conn, session_id, student_id):
    """Checks the rules above and returns (session row, questions)."""
    svc._owned_session(conn, session_id, student_id)          # 404
    sess = conn.execute(
        "SELECT s.status, s.mode, s.case_version_id, v.probe_settings, "
        "v.avatar_settings, v.patient_sex "
        "FROM public.osce_sessions AS s "
        "JOIN public.case_versions AS v ON v.id = s.case_version_id "
        "WHERE s.id = %s;",
        (session_id,),
    ).fetchone()
    if sess["status"] != "completed":
        raise HTTPException(status_code=409, detail="Session is not submitted yet.")
    if sess["mode"] != "practice":
        raise _error(409, "probe_practice_only")
    questions = probe.load_questions(conn, sess["case_version_id"])
    if not questions:
        raise HTTPException(status_code=404, detail="No examiner questions for this case.")
    return sess, questions


def _examiner(sess):
    return probe.examiner_avatar(
        sess["probe_settings"], sess["avatar_settings"], sess["patient_sex"])


def get_probe(session_id, student_id):
    """The questions as the student sees them before answering: prompts only."""
    with svc.get_connection() as conn:
        sess, questions = _context(conn, session_id, student_id)
        done = {r["question_id"] for r in conn.execute(
            "SELECT question_id FROM public.session_probe_answers "
            "WHERE session_id = %s AND student_id = %s;",
            (session_id, student_id)).fetchall()}
    return {
        "examiner_avatar": _examiner(sess),
        "seconds_per_question": probe.seconds_per_question(sess["probe_settings"]),
        "questions": [
            {"key": q["question_key"], "order": i + 1, "domain": q["domain"],
             "prompt_ar": q["prompt_ar"], "prompt_en": q["prompt_en"],
             "answered": q["id"] in done}
            for i, q in enumerate(questions)],
    }


def _question(questions, question_key):
    for q in questions:
        if q["question_key"] == question_key:
            return q
    raise HTTPException(status_code=404, detail="Question not found.")


def question_audio(session_id, student_id, question_key):
    """The examiner's voice for one question (WAV). Generated once per question and
    kept in the same in-memory cache as the patient's voice (key: ('probe', id))."""
    with svc.get_connection() as conn:
        sess, questions = _context(conn, session_id, student_id)
        q = _question(questions, question_key)
    voice = voices.voice_for({"avatar": _examiner(sess)})
    try:
        return svc._patient_audio_once(("probe", q["id"]), q["prompt_ar"], voice)
    except svc.GroqUnavailable:
        raise HTTPException(status_code=503, detail="Examiner voice unavailable.")


def _reserve_transcription(student_id):
    """Sliding hourly limit per student (same table and method as ai_tutor/limits.py)."""
    limit = settings.probe_transcribe_max_per_hour
    if not limit:
        return
    marker = f"osce-probe:{student_id}"
    key = hashlib.sha256(marker.encode("utf-8")).hexdigest()
    blocked_for = None
    with svc.get_connection() as conn:
        conn.execute("SELECT pg_advisory_xact_lock(hashtext(%s));", (marker,))
        conn.execute(
            "DELETE FROM public.login_attempts WHERE identifier_hash = %s AND ip = %s "
            "AND attempted_at <= CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');",
            (key, PROBE_ATTEMPT_IP, WINDOW_SECONDS))
        seen = conn.execute(
            "SELECT COUNT(*) AS n, "
            "EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - MIN(attempted_at)))::int AS oldest_age "
            "FROM public.login_attempts WHERE identifier_hash = %s AND ip = %s "
            "AND attempted_at > CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');",
            (key, PROBE_ATTEMPT_IP, WINDOW_SECONDS)).fetchone()
        if seen["n"] >= limit:
            blocked_for = WINDOW_SECONDS - (seen["oldest_age"] or 0)
        else:
            conn.execute(
                "INSERT INTO public.login_attempts (identifier_hash, ip) VALUES (%s, %s);",
                (key, PROBE_ATTEMPT_IP))
    if blocked_for is not None:
        raise _error(429, "probe_rate_limited",
                     {"Retry-After": str(max(1, int(blocked_for)))})


def transcribe(session_id, student_id, audio_bytes, filename, content_type,
               question_key=None):
    """Speech to text for an answer. Returns the transcript only; stores nothing
    (the student may correct it before it is scored).
    question_key (optional): Whisper gets a prompt with that question's English terms
    (probe.stt_prompt) so medical words come back in Latin letters; language stays ar."""
    prompt = None
    with svc.get_connection() as conn:
        _sess, questions = _context(conn, session_id, student_id)   # fail before spending
        if question_key:
            prompt = probe.stt_prompt(_question(questions, question_key)["key_points"])
    _reserve_transcription(student_id)
    try:
        transcript = svc._groq_transcribe(audio_bytes, filename, content_type, prompt=prompt)
    except svc.GroqUnavailable:
        raise HTTPException(status_code=503, detail="Speech service unavailable.")
    transcript = (transcript or "").strip()
    if len(transcript) < svc.MIN_TRANSCRIPT_CHARS:
        raise HTTPException(status_code=422, detail="لم يُسمع الصوت بوضوح. يمكن كتابة الإجابة.")
    return {"transcript": transcript[:probe.MAX_ANSWER_CHARS]}


def submit_answer(session_id, student_id, fields):
    """Scores one answer and stores it. One answer per session, student and question:
    a second call for the same question returns the first result (created=False).
    Scoring is the keyword matcher (probe.score_answer): no model is called here, and
    an "I don't know" answer is not even matched. If scoring or storing fails, the
    reason is logged by name (failure_reason) and the caller gets 503
    probe_unavailable; nothing is stored and the student keeps the text."""
    try:
        with svc.get_connection() as conn:
            _sess, questions = _context(conn, session_id, student_id)
            q = _question(questions, fields["question_key"])
            text = (fields.get("answer_text") or "").strip()
            method = fields.get("input_method") or "text"
            result = probe.score_answer(text, q["key_points"])
            inserted = conn.execute(
                """
                INSERT INTO public.session_probe_answers
                    (session_id, student_id, question_id, input_method, transcript_raw,
                     answer_text, answer_seconds, timed_out, hits, points_hit,
                     points_total, client_answer_id)
                VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
                ON CONFLICT (session_id, student_id, question_id) DO NOTHING
                RETURNING id;
                """,
                (session_id, student_id, q["id"], method,
                 fields.get("transcript_raw") if method == "speech" else None,
                 text, fields.get("answer_seconds"), bool(fields.get("timed_out")),
                 Json(result["hits"]), result["points_hit"], result["points_total"],
                 fields.get("client_answer_id")),
            ).fetchone()
            row = conn.execute(
                probe.ANSWER_SELECT
                + "WHERE a.session_id = %s AND a.student_id = %s AND a.question_id = %s;",
                (session_id, student_id, q["id"]),
            ).fetchone()
            view = probe.answer_view(row)
    except HTTPException:
        raise                                   # the guards above (404 / 409)
    except Exception as exc:  # noqa: BLE001  (named in the log, never with the answer)
        code, detail = failure_reason(exc)
        log.error("probe: answer not scored, session %s question %s: %s (%s)",
                  session_id, fields.get("question_key"), code, detail)
        raise _error(503, "probe_unavailable", {"X-Probe-Reason": code}) from None
    return {**view, "created": inserted is not None}


def flag_key_point(session_id, student_id, question_key, key_point):
    """"I said it in other words": the student marks a missed key point of an answer
    for a later synonym review. Stored on the answer (review_flags) as
    {key, text (the answer as scored), flagged_at}. One flag per key point: a second
    call returns created=False. Changes no hit, no points and no score."""
    with svc.get_connection() as conn:
        _sess, questions = _context(conn, session_id, student_id)
        q = _question(questions, question_key)
        row = conn.execute(
            "SELECT id, hits FROM public.session_probe_answers "
            "WHERE session_id = %s AND student_id = %s AND question_id = %s;",
            (session_id, student_id, q["id"])).fetchone()
        if row is None:
            raise HTTPException(status_code=404, detail="Answer not found.")
        hit = next((h for h in (row["hits"] or []) if h.get("key") == key_point), None)
        if hit is None:
            raise HTTPException(status_code=404, detail="Key point not found.")
        if hit.get("hit"):
            raise HTTPException(status_code=409, detail="Key point already counted.")
        updated = conn.execute(
            """
            UPDATE public.session_probe_answers
               SET review_flags = review_flags || jsonb_build_array(jsonb_build_object(
                       'key', %s::text, 'text', answer_text,
                       'flagged_at', to_char(CURRENT_TIMESTAMP AT TIME ZONE 'UTC',
                                             'YYYY-MM-DD"T"HH24:MI:SS"Z"')))
             WHERE id = %s
               AND NOT review_flags @> jsonb_build_array(jsonb_build_object('key', %s::text))
            RETURNING id;
            """,
            (key_point, row["id"], key_point)).fetchone()
        flags = conn.execute(
            "SELECT review_flags FROM public.session_probe_answers WHERE id = %s;",
            (row["id"],)).fetchone()["review_flags"]
    return {"question_key": question_key, "key_point": key_point,
            "created": updated is not None,
            "flagged_keys": probe.flagged_keys(flags)}
