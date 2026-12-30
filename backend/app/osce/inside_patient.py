"""Inside-the-patient view: what went wrong inside this patient's body, shown after submit.

The view (steps and texts) and the 3D model reveal the diagnosis, so they live in a
private folder of the backend package (app/osce/inside_patient/) and never in a static
folder. One pair of files per case, named by case_key:

    <case_key>.view.json      steps, texts and what the body viewer shows
    <case_key>.inside.glb     the model for VR (optional)

Adding a case = adding its files. No code change, no migration.

Rules, the same for both endpoints:
  - the caller must take part in the session (owner or member)   -> 404 otherwise
  - the session must be submitted and in practice mode           -> 403, one message for
    both, so the answer says nothing about the case or why
  - the case must have a view (and, for the model, a model)      -> 404 otherwise
The rule order matters: an active or exam session answers 403 whether or not the case has
a view, so nothing about the case leaks before submission.
"""

import json
import os
import re

from fastapi import HTTPException

from app.osce import service as svc

VIEWS_DIR = os.environ.get("INSIDE_PATIENT_DIR") or os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "inside_patient")
_KEY_RE = re.compile(r"^[a-z0-9_]{1,80}$")
NOT_AVAILABLE = "Not available."
NO_STORE = {"Cache-Control": "private, no-store"}


def _path(case_key, suffix):
    """Path of one file of a case, or None. The key comes from the database, but it is
    still checked so it can never leave the folder."""
    if not case_key or not _KEY_RE.match(case_key):
        return None
    path = os.path.join(VIEWS_DIR, case_key + suffix)
    return path if os.path.isfile(path) else None


def has_view(case_key):
    return _path(case_key, ".view.json") is not None


def has_model(case_key):
    return _path(case_key, ".inside.glb") is not None


def _session(conn, session_id):
    return conn.execute(
        "SELECT s.status, s.mode, c.case_key "
        "FROM public.osce_sessions AS s "
        "JOIN public.case_versions AS v ON v.id = s.case_version_id "
        "JOIN public.clinical_cases AS c ON c.id = v.case_id "
        "WHERE s.id = %s;",
        (session_id,),
    ).fetchone()


def available(conn, session_id):
    """True when the report may offer the view: submitted, practice mode, and the case
    has a view file. Used only when a report is built."""
    row = _session(conn, session_id)
    return bool(row and row["status"] == "completed" and row["mode"] == "practice"
                and has_view(row["case_key"]))


def _context(conn, session_id, student_id):
    svc._owned_session(conn, session_id, student_id)             # 404
    row = _session(conn, session_id)
    if row["status"] != "completed" or row["mode"] != "practice":
        raise HTTPException(status_code=403, detail=NOT_AVAILABLE, headers=dict(NO_STORE))
    return row["case_key"]


def get_view(session_id, student_id):
    """The view of this session's case: {"case": <view file>, "has_model": bool}."""
    with svc.get_connection() as conn:
        case_key = _context(conn, session_id, student_id)
    path = _path(case_key, ".view.json")
    if path is None:
        raise HTTPException(status_code=404, detail="No inside view for this case.",
                            headers=dict(NO_STORE))
    with open(path, encoding="utf-8") as fh:
        view = json.load(fh)
    return {"case": view, "has_model": has_model(case_key)}


def get_model(session_id, student_id):
    """The .glb bytes of this session's case."""
    with svc.get_connection() as conn:
        case_key = _context(conn, session_id, student_id)
    path = _path(case_key, ".inside.glb") if has_view(case_key) else None
    if path is None:
        raise HTTPException(status_code=404, detail="No inside view for this case.",
                            headers=dict(NO_STORE))
    with open(path, "rb") as fh:
        return fh.read()
