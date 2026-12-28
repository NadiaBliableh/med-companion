"""Tests for GET /students/me/weak-areas (read-only evidence for the study plan).

Separate test DB only (MED_TEST_DB, default med_companion_test; needs 017-020).
Every test runs inside one transaction that is rolled back at the end; the module
sees the same transaction. Router functions are called directly (no httpx in the venv).

Run:
    .\\.venv\\Scripts\\python.exe tests\\test_weak_areas.py
"""

import json
import os
import sys
import uuid
from contextlib import contextmanager
from datetime import timedelta

import psycopg
from fastapi import HTTPException, Response
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.dependencies import get_current_session  # noqa: E402
from app.students import router as students_router  # noqa: E402
from app.students import weak_areas  # noqa: E402
from app.students.schemas import WeakAreasResponse  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SECRET_ANSWER = "SECRET-FREE-TEXT-answer"
SECRET_TRANSCRIPT = "SECRET-transcript"
SECRET_FLAG = "SECRET-flag-text"

_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if (extra != "" and not cond) else "")
    return bool(cond)


def _connect():
    conn = psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user,
        password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)
    assert conn.info.dbname == TEST_DB
    return conn


@contextmanager
def tx():
    conn = _connect()
    original = weak_areas.get_connection

    @contextmanager
    def _shared():
        yield conn

    weak_areas.get_connection = _shared
    try:
        yield conn
    finally:
        weak_areas.get_connection = original
        conn.rollback()
        conn.close()


# ------------------------------ seed ------------------------------

def _mk_student(c, name):
    uid = c.execute(
        "INSERT INTO public.users (full_name, email, password_hash, role) "
        "VALUES (%s, %s, 'x', 'student') RETURNING id;",
        (name, f"{name.replace(' ', '.').lower()}.{uuid.uuid4().hex[:6]}@test.local"),
    ).fetchone()["id"]
    c.execute(
        "INSERT INTO public.student_profiles (user_id, university, study_year, "
        "preferred_language) VALUES (%s, 'Test U', 'year_3', 'en');",
        (uid,))
    return uid


def _case_version(c):
    row = c.execute(
        "SELECT cv.id FROM public.case_versions AS cv "
        "WHERE (SELECT count(*) FROM public.rubric_items AS r "
        "       WHERE r.case_version_id = cv.id AND r.retired_at IS NULL) >= 3 "
        "ORDER BY cv.id LIMIT 1;").fetchone()
    return row["id"] if row else None


def _session(c, sid, cvid, days_ago=1, status="completed"):
    now = c.execute("SELECT CURRENT_TIMESTAMP AS t;").fetchone()["t"]
    started = now - timedelta(days=days_ago, minutes=20)
    ended = now - timedelta(days=days_ago) if status != "in_progress" else None
    return c.execute(
        "INSERT INTO public.osce_sessions (student_id, case_version_id, status, "
        "started_at, ended_at) VALUES (%s, %s, %s, %s, %s) RETURNING id;",
        (sid, cvid, status, started, ended)).fetchone()["id"]


def _evaluate(c, session_id, cvid, statuses):
    """statuses: list of 'earned' / 'lost' / 'deferred' for the first rubric items."""
    eid = c.execute(
        "INSERT INTO public.session_evaluations (session_id, case_version_id, "
        "evaluation_method, evaluator_version, overall_feedback) "
        "VALUES (%s, %s, 'rules', 'test', 'test') RETURNING id;",
        (session_id, cvid)).fetchone()["id"]
    items = c.execute(
        "SELECT id, criterion_key, max_score FROM public.rubric_items "
        "WHERE case_version_id = %s AND retired_at IS NULL "
        "ORDER BY display_order, id LIMIT %s;", (cvid, len(statuses))).fetchall()
    for it, st in zip(items, statuses):
        awarded = it["max_score"] if st == "earned" else 0
        c.execute(
            "INSERT INTO public.evaluation_items (evaluation_id, session_id, "
            "case_version_id, rubric_item_id, max_score, awarded_score, rationale) "
            "VALUES (%s, %s, %s, %s, %s, %s, %s);",
            (eid, session_id, cvid, it["id"], it["max_score"], awarded, st))
    return [it["criterion_key"] for it in items]


def _probe_question(c, cvid):
    return c.execute(
        "INSERT INTO public.case_probe_questions (case_version_id, question_key, "
        "domain, prompt_ar, key_points, model_answer) "
        "VALUES (%s, %s, 'management', 'سؤال', %s, 'model') RETURNING id;",
        (cvid, "wa_test_" + uuid.uuid4().hex[:6],
         json.dumps([{"key": "k1", "label": "Label one"},
                     {"key": "k2", "label": "Label two"},
                     {"key": "k3", "label": "Label three"}]))).fetchone()["id"]


def _probe_answer(c, session_id, sid, qid, flagged_key=None):
    hits = [{"key": "k1", "label": "Label one", "hit": True},
            {"key": "k2", "label": "Label two", "hit": False},
            {"key": "k3", "label": "Label three", "hit": False}]
    flags = ([{"key": flagged_key, "text": SECRET_FLAG,
               "flagged_at": "2026-12-20T10:00:00Z"}] if flagged_key else [])
    c.execute(
        "INSERT INTO public.session_probe_answers (session_id, student_id, "
        "question_id, input_method, transcript_raw, answer_text, hits, points_hit, "
        "points_total, review_flags) VALUES (%s, %s, %s, 'speech', %s, %s, %s, 1, 3, %s);",
        (session_id, sid, qid, SECRET_TRANSCRIPT, SECRET_ANSWER,
         json.dumps(hits), json.dumps(flags)))


def _get(sid, days=30):
    resp = Response()
    out = students_router.read_my_weak_areas(
        resp, days=days, session={"id": sid, "role": "student"})
    WeakAreasResponse.model_validate(out)  # response_model contract
    return resp, out


# ------------------------------ tests ------------------------------

def test_auth():
    try:
        get_current_session(None)
        check("no token -> 401", False)
    except HTTPException as e:
        check("no token -> 401", e.status_code == 401, e.status_code)
    try:
        students_router.get_student_session({"id": 1, "role": "admin"})
        check("non-student -> 403", False)
    except HTTPException as e:
        check("non-student -> 403", e.status_code == 403, e.status_code)
    for bad in (0, 91, -5):
        try:
            weak_areas.get_weak_areas(1, bad)
            check(f"days={bad} rejected", False)
        except HTTPException as e:
            check(f"days={bad} rejected", e.status_code == 422, e.status_code)


def test_rubric_misses_and_isolation(cvid):
    with tx() as c:
        a = _mk_student(c, "Weak A")
        b = _mk_student(c, "Weak B")
        s = _session(c, a, cvid)
        keys = _evaluate(c, s, cvid, ["earned", "lost", "deferred", "lost"])
        resp, out = _get(a)
        got = sorted(i["key"] for i in out["items"] if i["source"] == "osce_rubric")
        check("rubric: only lost items are evidence (earned + deferred skipped)",
              got == sorted([keys[1], keys[3]]), got)
        check("no-store header", resp.headers.get("Cache-Control") == "no-store")
        check("days echoed", out["days"] == 30 and out["truncated"] is False)
        row = out["items"][0]
        check("evidence row has session, specialty, section",
              row["session_id"] == s and row["specialty"] and row["section"], row)
        _, other = _get(b)
        check("another student sees nothing", other["items"] == [], other)

        # old session outside the window, and an abandoned one
        old = _session(c, a, cvid, days_ago=40)
        _evaluate(c, old, cvid, ["lost"])
        ab = _session(c, a, cvid, days_ago=1, status="abandoned")
        _evaluate(c, ab, cvid, ["lost"])
        _, again = _get(a)
        ids = {i["session_id"] for i in again["items"]}
        check("session older than days=30 excluded", old not in ids, ids)
        check("abandoned session excluded", ab not in ids, ids)
        _, wide = _get(a, days=60)
        check("days=60 includes the 40-day-old session",
              old in {i["session_id"] for i in wide["items"]})


def test_shared_session(cvid):
    with tx() as c:
        host = _mk_student(c, "Weak Host")
        member = _mk_student(c, "Weak Member")
        outsider = _mk_student(c, "Weak Out")
        s = _session(c, host, cvid)
        c.execute("INSERT INTO public.osce_session_participants (session_id, "
                  "student_id, role) VALUES (%s, %s, 'host'), (%s, %s, 'member');",
                  (s, host, s, member))
        keys = _evaluate(c, s, cvid, ["lost", "earned"])
        _, m = _get(member)
        check("shared session: participant sees the group's rubric misses",
              [i["key"] for i in m["items"]] == [keys[0]], m["items"])
        _, h = _get(host)
        check("shared session: host sees them once (no duplicate rows)",
              [i["key"] for i in h["items"]] == [keys[0]], h["items"])
        _, o = _get(outsider)
        check("shared session: non-participant sees nothing", o["items"] == [])


def test_probe_rows(cvid):
    with tx() as c:
        a = _mk_student(c, "Probe A")
        b = _mk_student(c, "Probe B")
        s = _session(c, a, cvid)
        c.execute("INSERT INTO public.osce_session_participants (session_id, "
                  "student_id, role) VALUES (%s, %s, 'host'), (%s, %s, 'member');",
                  (s, a, s, b))
        qid = _probe_question(c, cvid)
        _probe_answer(c, s, a, qid, flagged_key="k3")
        _, out = _get(a)
        probe = [i for i in out["items"] if i["source"] == "osce_probe"]
        check("probe: missed key points only (2 of 3)", len(probe) == 2, probe)
        by_key = {i["key"].split(":")[-1]: i for i in probe}
        check("probe: key = question_key:point", set(by_key) == {"k2", "k3"}, by_key)
        check("probe: flagged point marked", by_key.get("k3", {}).get("flagged") is True
              and by_key.get("k2", {}).get("flagged") is False)
        check("probe: section = domain", all(i["section"] == "management" for i in probe))
        blob = json.dumps(out, default=str)
        check("no free text from the student leaves the API",
              SECRET_ANSWER not in blob and SECRET_TRANSCRIPT not in blob
              and SECRET_FLAG not in blob)
        _, other = _get(b)
        check("probe answers stay personal in a shared session",
              not [i for i in other["items"] if i["source"] == "osce_probe"])


def test_truncation(cvid):
    old_max = weak_areas.WEAK_AREAS_MAX_ROWS
    weak_areas.WEAK_AREAS_MAX_ROWS = 2
    try:
        with tx() as c:
            a = _mk_student(c, "Trunc A")
            s = _session(c, a, cvid)
            _evaluate(c, s, cvid, ["lost", "lost", "lost"])
            _, out = _get(a)
            check("row cap -> truncated flag", len(out["items"]) == 2
                  and out["truncated"] is True, out)
    finally:
        weak_areas.WEAK_AREAS_MAX_ROWS = old_max


def run():
    try:
        conn = _connect()
        ready = conn.execute(
            "SELECT column_name FROM information_schema.columns "
            "WHERE table_name = 'session_probe_answers' "
            "AND column_name = 'review_flags';").fetchone()
        cvid = _case_version(conn)
        conn.close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach test DB '{TEST_DB}': {exc}")
        return
    if ready is None:
        print("SKIP: apply sql/019 and sql/020 to the test DB first.")
        return
    if cvid is None:
        print("SKIP: no case version with rubric items in the test DB.")
        return

    test_auth()
    test_rubric_misses_and_isolation(cvid)
    test_shared_session(cvid)
    test_probe_rows(cvid)
    test_truncation(cvid)

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
