"""AI suggestions for examiner items and post-encounter answers (service layer).

Rules, the same for both calls:
  - AI_GRADER_ENABLED off (the default) -> nothing runs, nothing is read or written.
  - practice sessions only, and only after submit.
  - one call only: the review row is inserted before the call and two unique indexes
    refuse a second one (run_rubric: once per session; run_probe: once per session and
    student, after the student's last answer). No retry.
  - no connection is held while the model is called.
  - any failure (no key, timeout, rate limit, bad answer) is stored as 'failed' with a
    code; the report stays as it is and says "not available". Nothing is raised to
    the caller: both functions run as background tasks after the response was sent.
Nothing here touches session_evaluations, evaluation_items or the probe's hits: the
automatic score, the pass mark and the keyword count stay exactly as they were.

The only network line is _post_json (tests replace it; no real call is made there).
The student's name and ids are never sent: messages travel as M1, M2..., answers as
A1, A2... Logs carry codes, counts and durations only, never text.
"""

import json
import logging
import time
import urllib.error
import urllib.request

from fastapi import HTTPException
from psycopg.types.json import Json

from app.config import settings
from app.osce import ai_grader, probe
from app.osce import service as svc

log = logging.getLogger("uvicorn.error").getChild("osce.ai_grader")

GROQ_URL = "https://api.groq.com/openai/v1/chat/completions"
MAX_COMPLETION_TOKENS = 4000
REASONING_EFFORT = "low"          # gpt-oss models on Groq: low | medium | high
RAW_TEXT_MAX = 4000               # a bad answer is kept (cut) for debugging


class GraderUnavailable(Exception):
    """No usable answer from the model. code goes to osce_ai_reviews.error_code."""

    def __init__(self, code, raw=None):
        super().__init__(code)
        self.code, self.raw = code, raw


# ---------------------------------------------------------------------------
# The only network line (replaced in tests)
# ---------------------------------------------------------------------------
def _post_json(url, key, body, timeout):
    req = urllib.request.Request(
        url,
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Authorization": "Bearer " + key,
            "Content-Type": "application/json",
            # Same header as osce/service.py (some gateways refuse Python's default).
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read())


def _key():
    key = settings.groq_api_key
    value = key.get_secret_value().strip() if key is not None else ""
    return value or None


def build_body(payload, refs):
    model = settings.ai_grader_model
    body = {
        "model": model,
        "messages": ai_grader.chat_messages(payload),
        "temperature": 0,
        "max_completion_tokens": MAX_COMPLETION_TOKENS,
        "response_format": {"type": "json_schema", "json_schema": {
            "name": "osce_review", "strict": True,
            "schema": ai_grader.response_schema(refs)}},
    }
    if model.startswith("openai/gpt-oss"):
        body["reasoning_effort"] = REASONING_EFFORT
    return body


def _ask_model(payload, refs):
    """One call. Returns (results, raw, usage, latency_ms) or raises GraderUnavailable."""
    key = _key()
    if key is None:
        raise GraderUnavailable("not_configured")
    started = time.monotonic()
    try:
        out = _post_json(GROQ_URL, key, build_body(payload, refs),
                         settings.ai_grader_timeout_seconds)
    except urllib.error.HTTPError as exc:
        raise GraderUnavailable(
            "rate_limited" if exc.code == 429 else f"http_{exc.code}") from None
    except TimeoutError:
        raise GraderUnavailable("timeout") from None
    except urllib.error.URLError as exc:
        timed_out = isinstance(getattr(exc, "reason", None), TimeoutError)
        raise GraderUnavailable("timeout" if timed_out else "network") from None
    except ValueError:
        raise GraderUnavailable("bad_output") from None
    except OSError:
        raise GraderUnavailable("network") from None
    latency_ms = int((time.monotonic() - started) * 1000)
    try:
        text = out["choices"][0]["message"]["content"]
        usage = out.get("usage") or {}
    except (KeyError, IndexError, TypeError, AttributeError):
        raise GraderUnavailable("bad_output") from None
    try:
        results = ai_grader.parse_output(text, refs)
        raw = json.loads(text)
    except (ValueError, TypeError):
        raise GraderUnavailable("bad_output", raw=str(text or "")[:RAW_TEXT_MAX]) from None
    return results, raw, usage, latency_ms


# ---------------------------------------------------------------------------
# Claiming a review (the "one call only" guard) and building its job
# ---------------------------------------------------------------------------
def _practice_done(conn, session_id):
    return conn.execute(
        "SELECT started_at FROM public.osce_sessions "
        "WHERE id = %s AND status = 'completed' AND mode = 'practice';",
        (session_id,)).fetchone()


def _insert_review(conn, session_id, scope, student_id):
    row = conn.execute(
        "INSERT INTO public.osce_ai_reviews (session_id, scope, student_id, model_name, "
        "prompt_version, rule_version) VALUES (%s,%s,%s,%s,%s,%s) "
        "ON CONFLICT DO NOTHING RETURNING id;",
        (session_id, scope, student_id, settings.ai_grader_model,
         ai_grader.PROMPT_VERSION, ai_grader.RULE_VERSION)).fetchone()
    return row["id"] if row else None      # None = another call already has it


def _preset(final, reason, critical):
    """A result decided without the model (nothing to read, or text held back)."""
    if final == "unclear":
        return final, reason, "needs_examiner"
    if critical:
        return final, "critical_item", "needs_examiner"
    return final, reason, final


def _claim_rubric(conn, session_id):
    sess = _practice_done(conn, session_id)
    if sess is None:
        return None
    items = ai_grader.deferred_llm_items(conn, session_id)
    if not items:
        return None
    review_id = _insert_review(conn, session_id, "rubric", None)
    if review_id is None:
        return None
    started = sess["started_at"]
    rows = conn.execute(
        "SELECT id, message_text, actor_student_id, created_at "
        "FROM public.session_messages WHERE session_id = %s AND speaker = 'student' "
        "ORDER BY sequence_number, id;", (session_id,)).fetchall()
    sent, skipped, truncated = ai_grader.select_messages([{
        "message_id": r["id"], "text": r["message_text"],
        "student_id": r["actor_student_id"],
        "t_seconds": max(0, int((r["created_at"] - started).total_seconds())),
    } for r in rows])
    sources = [{"ref": m["ref"], "text": m["text"], "message_id": m["message_id"],
                "student_id": m["student_id"], "t_seconds": m["t_seconds"]} for m in sent]
    if sent:
        preset = None
    elif skipped:
        preset = ("unclear", "flagged_message")
    else:
        preset = ("not_met", "no_student_text")
    targets, asked = [], []
    for n, i in enumerate(items, 1):
        # "Always for the examiner" applies only while critical items are switched on.
        critical = bool(i["is_critical"]) and settings.osce_critical_items
        t = {"ref": f"R{n}", "target_type": "rubric_item", "rubric_item_id": i["id"],
             "probe_answer_id": None, "key_point": None, "critical": critical,
             "keyword_hit": None, "truncated": truncated, "sources": sources,
             "preset": _preset(*preset, critical) if preset else None}
        targets.append(t)
        if preset is None:
            asked.append({"ref": t["ref"], "criterion": i["criterion_text"],
                          "definition": (i["evidence_rule"] or {}).get("definition")
                          or i["criterion_text"]})
    return {"review_id": review_id, "scope": "rubric", "targets": targets,
            "refs": [a["ref"] for a in asked], "skipped": skipped, "truncated": truncated,
            "payload": ai_grader.rubric_payload(asked, sent) if asked else None}


def _claim_probe(conn, session_id, student_id):
    try:
        svc._owned_session(conn, session_id, student_id)
    except HTTPException:
        return None
    if _practice_done(conn, session_id) is None:
        return None
    answers = ai_grader.probe_answers(conn, session_id, student_id)
    if not answers or not ai_grader.all_answered(conn, session_id, answers):
        return None                            # the call waits for the last answer
    review_id = _insert_review(conn, session_id, "probe", student_id)
    if review_id is None:
        return None
    targets, asked, skipped, n = [], [], 0, 0
    for a_no, a in enumerate(answers, 1):
        text = (a["answer_text"] or "").strip()
        if not text:
            preset = ("not_met", "no_student_text")
        elif probe.is_dont_know(text):         # "I don't know" is never sent to the model
            preset = ("not_met", "dont_know")
        elif ai_grader.addresses_grader(text):
            preset, skipped = ("unclear", "flagged_message"), skipped + 1
        else:
            preset = None
        rules = {kp.get("key"): kp for kp in a["key_points"] or [] if isinstance(kp, dict)}
        source = {"ref": f"A{a_no}", "text": text}
        points = []
        for h in a["hits"] or []:
            if not isinstance(h.get("key"), str):
                continue
            n += 1
            targets.append({
                "ref": f"K{n}", "target_type": "key_point", "rubric_item_id": None,
                "probe_answer_id": a["id"], "key_point": h["key"], "critical": False,
                "keyword_hit": bool(h.get("hit")), "truncated": False,
                "sources": [source],
                "preset": _preset(*preset, False) if preset else None})
            points.append({"ref": f"K{n}", "label": h.get("label") or h["key"],
                           "hints": ai_grader.hint_words(rules.get(h["key"]))})
        if preset is None and points:
            asked.append({"ref": source["ref"], "text": text, "points": points,
                          "question": a["prompt_en"] or a["prompt_ar"]})
    return {"review_id": review_id, "scope": "probe", "targets": targets,
            "refs": [p["ref"] for a in asked for p in a["points"]],
            "skipped": skipped, "truncated": False,
            "payload": ai_grader.probe_payload(asked) if asked else None}


# ---------------------------------------------------------------------------
# Calling the model and storing what the fixed rule made of its answer
# ---------------------------------------------------------------------------
def _finish(job):
    results, raw, usage, latency_ms, error = {}, None, {}, None, None
    if job["refs"]:
        try:
            results, raw, usage, latency_ms = _ask_model(job["payload"], job["refs"])
        except GraderUnavailable as exc:
            error, raw = exc.code, ({"text": exc.raw} if exc.raw else None)
    with svc.get_connection() as conn:
        if error:
            conn.execute(
                "UPDATE public.osce_ai_reviews SET status = 'failed', error_code = %s, "
                "skipped_messages = %s, input_truncated = %s, raw_output = %s, "
                "finished_at = CURRENT_TIMESTAMP WHERE id = %s;",
                (error[:40], job["skipped"], job["truncated"],
                 Json(raw) if raw is not None else None, job["review_id"]))
            log.warning("ai grader: %s review %s failed (%s)",
                        job["scope"], job["review_id"], error)
            return "failed"
        counts = {"met": 0, "not_met": 0, "needs_examiner": 0}
        for t in job["targets"]:
            if t["preset"] is not None:
                verdict, good = None, []
                final, reason, suggestion = t["preset"]
            else:
                res = results.get(t["ref"])
                verdict = res.get("verdict") if res else None
                good, bad = ai_grader.check_quotes(res, t["target_type"], t["sources"])
                final, reason, suggestion = ai_grader.decide(
                    t["target_type"], verdict, good, bad, critical=t["critical"],
                    keyword_hit=t["keyword_hit"], truncated=t["truncated"])
            counts[suggestion] += 1
            conn.execute(
                "INSERT INTO public.osce_ai_review_items (review_id, target_type, "
                "rubric_item_id, probe_answer_id, key_point, model_verdict, "
                "final_verdict, reason_code, suggestion, quotes) "
                "VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s);",
                (job["review_id"], t["target_type"], t["rubric_item_id"],
                 t["probe_answer_id"], t["key_point"],
                 verdict if verdict in ai_grader.VERDICTS else None,
                 final, reason, suggestion, Json(good)))
        conn.execute(
            "UPDATE public.osce_ai_reviews SET status = 'ready', skipped_messages = %s, "
            "input_truncated = %s, input_tokens = %s, output_tokens = %s, "
            "latency_ms = %s, raw_output = %s, finished_at = CURRENT_TIMESTAMP "
            "WHERE id = %s;",
            (job["skipped"], job["truncated"], _int(usage.get("prompt_tokens")),
             _int(usage.get("completion_tokens")), latency_ms,
             Json(raw) if raw is not None else None, job["review_id"]))
    log.info("ai grader: %s review %s ready in %s ms (met %s, not met %s, examiner %s, "
             "skipped %s)", job["scope"], job["review_id"], latency_ms, counts["met"],
             counts["not_met"], counts["needs_examiner"], job["skipped"])
    return "ready"


def _int(value):
    return value if isinstance(value, int) and not isinstance(value, bool) and value >= 0 \
        else None


def _run(scope, claim, *args):
    if not settings.ai_grader_enabled:
        return None
    if _key() is None:
        log.warning("ai grader: GROQ_API_KEY is not set; no suggestion")
        return None                            # no row: nothing was tried
    try:
        with svc.get_connection() as conn:
            job = claim(conn, *args)
        if job is None:
            return None
        return _finish(job)
    except Exception as exc:  # noqa: BLE001  (background task: never raise, never log text)
        log.warning("ai grader: %s review stopped (%s)", scope, type(exc).__name__)
        return None


def run_rubric(session_id):
    """After submit: one call for the session's examiner (llm) items.
    Returns 'ready' | 'failed' | None (not applicable, or already claimed)."""
    return _run("rubric", _claim_rubric, session_id)


def run_probe(session_id, student_id):
    """After a post-encounter answer: one call for this student's answers, made when
    every question is answered. Returns 'ready' | 'failed' | None."""
    return _run("probe", _claim_probe, session_id, student_id)


# ---------------------------------------------------------------------------
# Human examiner (users.role 'reviewer')
# ---------------------------------------------------------------------------
def add_override(session_id, examiner_user_id, fields):
    """Stores an examiner's decision on an examiner item or on a key point of a
    student's answer. Append-only: the newest decision of a target is the one shown.
    Changes no score, no pass mark, no keyword hit."""
    if not settings.ai_grader_enabled:
        raise HTTPException(status_code=404, detail="Not found.")
    with svc.get_connection() as conn:
        sess = conn.execute(
            "SELECT status, mode FROM public.osce_sessions WHERE id = %s;",
            (session_id,)).fetchone()
        if sess is None:
            raise HTTPException(status_code=404, detail="Session not found.")
        if sess["status"] != "completed":
            raise HTTPException(status_code=409, detail="Session is not submitted yet.")
        if sess["mode"] != "practice":
            raise HTTPException(status_code=409, detail="Practice sessions only.")
        rubric_item_id = answer_id = key_point = None
        if fields["target"] == "rubric_item":
            item = next((i for i in ai_grader.deferred_llm_items(conn, session_id)
                         if i["criterion_key"] == fields["criterion_key"]), None)
            if item is None:
                raise HTTPException(status_code=404, detail="Examiner item not found.")
            rubric_item_id = item["id"]
        else:
            answer = next(
                (a for a in ai_grader.probe_answers(conn, session_id, fields["student_id"])
                 if a["question_key"] == fields["question_key"]), None)
            if answer is None or not any(
                    h.get("key") == fields["key_point"] for h in answer["hits"] or []):
                raise HTTPException(status_code=404, detail="Key point not found.")
            answer_id, key_point = answer["id"], fields["key_point"]
        note = (fields.get("note") or "").strip() or None
        row = conn.execute(
            "INSERT INTO public.osce_examiner_overrides (session_id, target_type, "
            "rubric_item_id, probe_answer_id, key_point, decision, note, "
            "examiner_user_id) VALUES (%s,%s,%s,%s,%s,%s,%s,%s) "
            "RETURNING id, to_char(created_at AT TIME ZONE 'UTC', "
            "'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS created_at;",
            (session_id, fields["target"], rubric_item_id, answer_id, key_point,
             fields["decision"], note, examiner_user_id)).fetchone()
    return {"override_id": row["id"], "target": fields["target"],
            "criterion_key": fields.get("criterion_key"),
            "student_id": fields.get("student_id"),
            "question_key": fields.get("question_key"),
            "key_point": fields.get("key_point"),
            "decision": fields["decision"], "note": note,
            "created_at": row["created_at"]}
