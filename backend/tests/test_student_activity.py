"""اختبارات POST /students/me/activity وتعريف يوم الدراسة الجديد (migration 018).

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB، افتراضيًا med_companion_test، تحتاج 018).
كل اختبار داخل معاملة تُتراجَع في النهاية؛ الـservice يرى نفس المعاملة.
دوال الـrouter تُستدعى مباشرة (لا httpx في الـvenv)، والتحقق من الجسم عبر الـschema.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_student_activity.py
"""

import os
import sys
import uuid
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

import psycopg
from fastapi import HTTPException, Response
from psycopg.rows import dict_row
from pydantic import ValidationError

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.dependencies import get_current_session  # noqa: E402
from app.students import router as students_router  # noqa: E402
from app.students import service  # noqa: E402
from app.students.schemas import ActivityEventCreate  # noqa: E402

TZ = "Asia/Hebron"
TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")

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
def tx(limit=None):
    conn = _connect()
    original = service.get_connection
    old_limit = settings.activity_max_per_hour

    @contextmanager
    def _shared():
        yield conn

    service.get_connection = _shared
    if limit is not None:
        settings.activity_max_per_hour = limit
    try:
        yield conn
    finally:
        service.get_connection = original
        settings.activity_max_per_hour = old_limit
        conn.rollback()
        conn.close()


# ------------------------------ زرع ------------------------------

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


def _local(c, days_ago, clock):
    """timestamptz لساعة محلية (Asia/Hebron) قبل N يومًا."""
    return c.execute(
        "SELECT (((CURRENT_TIMESTAMP AT TIME ZONE %(tz)s)::date "
        "- make_interval(days => %(n)s) + %(t)s::time) AT TIME ZONE %(tz)s) AS ts;",
        {"tz": TZ, "n": days_ago, "t": clock}).fetchone()["ts"]


def _today(c):
    return c.execute("SELECT (CURRENT_TIMESTAMP AT TIME ZONE %s)::date AS d;",
                     (TZ,)).fetchone()["d"]


def _event_raw(c, sid, days_ago, kind="ecg_exercise"):
    # إدخال مباشر (يتجاوز حصر اليومين) لبناء تاريخ streak طويل.
    c.execute(
        "INSERT INTO public.student_activity_events "
        "(student_id, kind, ref, occurred_at, client_event_id) "
        "VALUES (%s, %s, 'seed', %s, %s);",
        (sid, kind, _local(c, days_ago, "12:00"), uuid.uuid4()))


def _case_version(c):
    row = c.execute("SELECT id FROM public.case_versions ORDER BY id LIMIT 1;").fetchone()
    return row["id"] if row else None


def _osce(c, sid, cvid, started, ended=None, status="completed"):
    return c.execute(
        "INSERT INTO public.osce_sessions (student_id, case_version_id, status, "
        "started_at, ended_at) VALUES (%s, %s, %s, %s, %s) RETURNING id;",
        (sid, cvid, status, started, ended)).fetchone()["id"]


def _post(sid, **body):
    body.setdefault("kind", "ecg_exercise")
    body.setdefault("ref", "ptbxl-00003")
    body.setdefault("client_event_id", str(uuid.uuid4()))
    payload = ActivityEventCreate.model_validate(body)
    resp = Response()
    resp.status_code = None  # كما يحقنه FastAPI: None = كود الـdecorator (201)
    out = students_router.post_my_activity(
        payload, resp, session={"id": sid, "role": "student"}, lang="en")
    # status_code=201 في الـdecorator؛ Response() هنا لا يعرفه ⇒ None يعني 201.
    return (resp.status_code or 201), out


def _overview(sid):
    return service.get_profile_overview(sid)


# ------------------------------ الاختبارات ------------------------------

def test_record_and_idempotency():
    with tx() as c:
        a = _mk_student(c, "Act A")
        ceid = str(uuid.uuid4())
        s1, o1 = _post(a, client_event_id=ceid)
        s2, o2 = _post(a, client_event_id=ceid, ref="ptbxl-00103")
        n = c.execute("SELECT count(*) n FROM public.student_activity_events "
                      "WHERE student_id=%s;", (a,)).fetchone()["n"]
        check("first POST -> 201 recorded", s1 == 201 and o1["status"] == "recorded", (s1, o1))
        check("same client_event_id -> 200 duplicate", s2 == 200 and o2["status"] == "duplicate", (s2, o2))
        check("duplicate keeps one row", n == 1, n)
        check("duplicate returns the original occurred_at", o1["occurred_at"] == o2["occurred_at"])
        ref = c.execute("SELECT ref FROM public.student_activity_events WHERE student_id=%s;",
                        (a,)).fetchone()["ref"]
        check("duplicate does not overwrite ref", ref == "ptbxl-00003", ref)
        ov = _overview(a)
        check("one ECG answer today -> streak 1", ov["stats"]["current_streak_days"] == 1,
              ov["stats"])
        check("weekly today studied=true, study_seconds unchanged (0)",
              ov["weekly_activity"][-1]["studied"] is True
              and ov["weekly_activity"][-1]["study_seconds"] == 0
              and not any(d["studied"] for d in ov["weekly_activity"][:-1]),
              ov["weekly_activity"])


def test_isolation():
    with tx() as c:
        a = _mk_student(c, "Iso A")
        b = _mk_student(c, "Iso B")
        ceid = str(uuid.uuid4())
        sa, _ = _post(a, client_event_id=ceid)
        # نفس الـUUID لطالب آخر: صفّ مستقل (الفرادة لكل طالب).
        sb, ob = _post(b, client_event_id=ceid)
        check("same UUID for another student -> recorded for them",
              sa == 201 and sb == 201 and ob["status"] == "recorded")
        c2 = _mk_student(c, "Iso C")
        check("student without activity -> streak 0",
              _overview(c2)["stats"]["current_streak_days"] == 0)
        _event_raw(c, a, 1)
        check("A's yesterday does not leak to B",
              _overview(a)["stats"]["current_streak_days"] == 2
              and _overview(b)["stats"]["current_streak_days"] == 1)


def test_schema_rules():
    def bad(**body):
        body.setdefault("kind", "ecg_exercise")
        body.setdefault("ref", "x")
        body.setdefault("client_event_id", str(uuid.uuid4()))
        try:
            ActivityEventCreate.model_validate(body)
            return False
        except ValidationError:
            return True

    check("student_id in body rejected (extra=forbid)", bad(student_id=5))
    check("kind osce_session rejected from the client", bad(kind="osce_session"))
    check("unknown kind rejected", bad(kind="quiz"))
    check("client_event_id must be a UUID", bad(client_event_id="abc"))
    check("client_event_id required",
          bad(client_event_id=None))
    check("ref with spaces/slash rejected", bad(ref="a b/c"))
    check("ref over 120 chars rejected", bad(ref="a" * 121))
    check("naive occurred_at rejected", bad(occurred_at="2026-12-20T10:00:00"))
    ok = ActivityEventCreate.model_validate({
        "kind": "osce_prep_activity", "ref": "im.cvs.chest-pain:viva",
        "client_event_id": str(uuid.uuid4()), "occurred_at": "2026-12-20T10:00:00Z"})
    check("prep activity ref with dots/colon accepted", ok.ref == "im.cvs.chest-pain:viva")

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


def test_clamping():
    with tx() as c:
        a = _mk_student(c, "Clamp A")
        now = c.execute("SELECT CURRENT_TIMESTAMP AS t;").fetchone()["t"]
        _, fut = _post(a, occurred_at=(now + timedelta(days=3)).isoformat())
        _, old = _post(a, occurred_at=(now - timedelta(days=30)).isoformat())
        _, none = _post(a)
        inside = now - timedelta(hours=30)
        _, mid = _post(a, occurred_at=inside.isoformat())
        check("future occurred_at clamped to now",
              abs((fut["occurred_at"] - now).total_seconds()) < 5, fut)
        check("30 days ago clamped to now - 2 days",
              abs((old["occurred_at"] - (now - timedelta(days=2))).total_seconds()) < 5, old)
        check("missing occurred_at = now",
              abs((none["occurred_at"] - now).total_seconds()) < 5, none)
        check("occurred_at inside the window kept",
              abs((mid["occurred_at"] - inside).total_seconds()) < 1, mid)


def test_midnight_hebron():
    """23:59:30 أمس و00:00:30 اليوم (محلي) = نفس يوم UTC لكن يومان محليان."""
    with tx() as c:
        a = _mk_student(c, "Midnight A")
        before = _local(c, 1, "23:59:30")
        after = _local(c, 0, "00:00:30")
        same_utc = (before.astimezone(timezone.utc).date()
                    == after.astimezone(timezone.utc).date())
        _post(a, occurred_at=before.isoformat())
        _post(a, occurred_at=after.isoformat())
        ov = _overview(a)
        check("events 1 minute apart across local midnight -> streak 2",
              ov["stats"]["current_streak_days"] == 2, (same_utc, ov["stats"]))
        check("weekly: yesterday and today both studied",
              ov["weekly_activity"][-1]["studied"] and ov["weekly_activity"][-2]["studied"])

        b = _mk_student(c, "Midnight B")
        _post(b, occurred_at=_local(c, 1, "23:59:30").isoformat())
        ovb = _overview(b)
        check("only yesterday 23:59 -> today not studied, streak still 1",
              ovb["stats"]["current_streak_days"] == 1
              and not ovb["weekly_activity"][-1]["studied"]
              and ovb["weekly_activity"][-2]["studied"], ovb["stats"])


def test_streak_continuity():
    with tx() as c:
        a = _mk_student(c, "Cont A")
        for d in (1, 2, 3):
            _event_raw(c, a, d, kind="abg_case")
        check("yesterday..3 days ago, today nothing -> streak 3 (today does not break)",
              _overview(a)["stats"]["current_streak_days"] == 3)
        _post(a, kind="osce_prep_lesson", ref="im.cvs.chest-pain")
        check("plus today -> streak 4", _overview(a)["stats"]["current_streak_days"] == 4)

        b = _mk_student(c, "Cont B")
        _event_raw(c, b, 2)
        _event_raw(c, b, 3)
        check("gap yesterday and today -> streak 0",
              _overview(b)["stats"]["current_streak_days"] == 0)

        m = _mk_student(c, "Cont Mixed")
        # يوم بعد يوم بمصادر مختلفة: تركيز، درس... كلها تتّصل.
        c.execute(
            "INSERT INTO public.focus_sessions (student_id, lesson_id, phase, "
            "planned_seconds, status, started_at, accumulated_active_seconds, ended_at, "
            "version) VALUES (%s, NULL, 'study', 3600, 'completed', %s, 600, %s, 1);",
            (m, _local(c, 2, "12:00"), _local(c, 2, "12:10")))
        _event_raw(c, m, 1, kind="osce_prep_activity")
        _post(m, kind="abg_case", ref="L2-12345")
        ov = _overview(m)
        check("focus (2d ago) + prep activity (1d) + ABG (today) -> streak 3",
              ov["stats"]["current_streak_days"] == 3, ov["stats"])
        check("weekly study_seconds still focus only (600 on day -2)",
              ov["weekly_activity"][-3]["study_seconds"] == 600
              and sum(d["study_seconds"] for d in ov["weekly_activity"]) == 600)


def test_osce_session_counted():
    with tx() as c:
        cvid = _case_version(c)
        if cvid is None:
            print("SKIP osce: no case_versions row in the test DB")
            return
        a = _mk_student(c, "Osce A")
        start = _local(c, 1, "22:30")
        _osce(c, a, cvid, start, _local(c, 0, "00:15"))  # تسليم بعد منتصف الليل
        ov = _overview(a)
        check("submitted OSCE session counts on its submit day (today), no client call",
              ov["stats"]["current_streak_days"] == 1
              and ov["weekly_activity"][-1]["studied"]
              and not ov["weekly_activity"][-2]["studied"], ov["weekly_activity"][-2:])

        b = _mk_student(c, "Osce B")
        _osce(c, b, cvid, _local(c, 0, "09:00"), None, status="in_progress")
        _osce(c, b, cvid, _local(c, 1, "09:00"), _local(c, 1, "09:20"), status="abandoned")
        check("in_progress / abandoned sessions do not count",
              _overview(b)["stats"]["current_streak_days"] == 0)

        h = _mk_student(c, "Osce Host")
        mbr = _mk_student(c, "Osce Member")
        sid = _osce(c, h, cvid, _local(c, 0, "10:00"), _local(c, 0, "10:20"))
        c.execute("INSERT INTO public.osce_session_participants (session_id, student_id, role) "
                  "VALUES (%s, %s, 'member');", (sid, mbr))
        check("shared session counts for host and member",
              _overview(h)["stats"]["current_streak_days"] == 1
              and _overview(mbr)["stats"]["current_streak_days"] == 1)

        s = _mk_student(c, "Osce Stale")
        # اختبار انتهى وقته وأُغلق تلقائيًا بعد 3 أيام ⇒ يُحتسب يوم البدء.
        _osce(c, s, cvid, _local(c, 4, "12:00"), _local(c, 1, "12:00"))
        ov = _overview(s)
        today = _today(c)
        check("lazily auto-closed session counts its start day, not the close day",
              ov["stats"]["current_streak_days"] == 0
              and not ov["weekly_activity"][-2]["studied"]
              and ov["weekly_activity"][-5]["studied"]
              and ov["weekly_activity"][-5]["date"] == today - timedelta(days=4),
              ov["weekly_activity"])


def test_rate_limit():
    with tx(limit=3) as c:
        a = _mk_student(c, "Rate A")
        for _ in range(3):
            _post(a)
        ceid_old = c.execute("SELECT client_event_id FROM public.student_activity_events "
                             "WHERE student_id=%s LIMIT 1;", (a,)).fetchone()["client_event_id"]
        try:
            _post(a)
            check("4th new event in the hour -> 429", False)
        except HTTPException as e:
            check("4th new event in the hour -> 429 with Retry-After",
                  e.status_code == 429 and int(e.headers["Retry-After"]) >= 1
                  and e.headers["X-Error-Code"] == "activity_rate_limited", e.headers)
        s, o = _post(a, client_event_id=str(ceid_old))
        check("retry of an already stored event still 200 while limited",
              s == 200 and o["status"] == "duplicate")
        b = _mk_student(c, "Rate B")
        s, _ = _post(b)
        check("limit is per student (B not blocked)", s == 201)


def run():
    try:
        conn = _connect()
        ready = conn.execute(
            "SELECT to_regclass('public.student_activity_events') AS t;").fetchone()["t"]
        conn.close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach test DB '{TEST_DB}': {exc}")
        return
    if ready is None:
        print("SKIP: apply sql/018_student_activity_events.sql to the test DB first.")
        return

    test_record_and_idempotency()
    test_isolation()
    test_schema_rules()
    test_clamping()
    test_midnight_hebron()
    test_streak_continuity()
    test_osce_session_counted()
    test_rate_limit()

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
