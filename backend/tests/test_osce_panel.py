"""اختبارات لوحة الفحوصات والإجراءات (OSCE phase 2, step A).

لا Groq هنا. الوقت يُتحكَّم به عبر استبدال osce._now (ساعة الخادم).
قاعدة الاختبار المنفصلة فقط (MED_TEST_DB، افتراضيًا med_companion_test). كل
اختبار يزرع داخل معاملة واحدة تُتراجَع في النهاية.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_panel.py
"""

import json
import os
import sys
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import service as osce  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED
T0 = datetime(2026, 1, 1, 12, 0, 0, tzinfo=timezone.utc)


def _connect():
    return psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row,
    )


class Clock:
    def __init__(self):
        self.t = T0

    def __call__(self):
        return self.t


@contextmanager
def ctx():
    conn = _connect()
    clock = Clock()

    @contextmanager
    def _shared():
        yield conn

    s_orig, o_orig, n_orig = (seed_mod.get_connection,
                              osce.get_connection, osce._now)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._now = clock
    try:
        yield conn, clock
    finally:
        seed_mod.get_connection = s_orig
        osce.get_connection = o_orig
        osce._now = n_orig
        conn.rollback()
        conn.close()


def _mk_student(conn, name):
    uid = conn.execute(
        "INSERT INTO public.users (full_name, email, password_hash, role) "
        "VALUES (%s, %s, 'x', 'student') RETURNING id;",
        (name, f"{name.replace(' ', '.').lower()}@test.local"),
    ).fetchone()["id"]
    conn.execute(
        "INSERT INTO public.student_profiles (user_id, university, study_year, "
        "preferred_language) VALUES (%s, 'Test U', 'year_4', 'ar');", (uid,))
    return uid


def _case_id(conn):
    seed_mod.seed_case(SEED_FILE)
    return conn.execute(
        "SELECT id FROM public.clinical_cases "
        "WHERE title='Chest pain – Anterior STEMI';").fetchone()["id"]


def _cvid(conn, sid):
    return conn.execute(
        "SELECT case_version_id FROM public.osce_sessions WHERE id=%s;",
        (sid,)).fetchone()["case_version_id"]


def _action_rows(conn, sid, atype):
    return conn.execute(
        "SELECT finding_id, case_intervention_id FROM public.session_actions "
        "WHERE session_id=%s AND action_type=%s;", (sid, atype)).fetchall()


def _ivid(conn, cvid, key):
    return conn.execute(
        "SELECT id FROM public.case_interventions "
        "WHERE case_version_id=%s AND intervention_key=%s;",
        (cvid, key)).fetchone()["id"]


_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")
    return bool(cond)


# ------------------------------ الاختبارات ------------------------------


def test_panel_hides_results():
    with ctx() as (conn, _):
        uid = _mk_student(conn, "Panel Hide")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        panel = osce.get_panel(sid, uid)
        blob = json.dumps(panel, ensure_ascii=False, default=str)

        cvid = _cvid(conn, sid)
        texts = [r["result_text"] for r in conn.execute(
            "SELECT result_text FROM public.case_findings "
            "WHERE case_version_id=%s;", (cvid,)).fetchall()]
        leaked = [t for t in texts if t and t in blob]
        check("panel contains none of the result_text values",
              leaked == [], leaked[:1])
        for bad in ("result_text", "unit", "reference_range", "resource_url",
                    "result_delay_seconds"):
            check(f'panel has no "{bad}" field', ('"' + bad + '"') not in blob, bad)

        # تبويبات متوقّعة موجودة
        keys = [t["key"] for t in panel["tabs"]]
        check("has 7 tabs", keys == ["vitals", "exam", "bedside", "bloods",
              "imaging", "treatment", "escalate"], keys)


def test_troponin_ready_immediately():
    """تأخير النتائج أُزيل قصدًا من الحالة: التروبونين يجهز فور طلبه."""
    with ctx() as (conn, clock):
        uid = _mk_student(conn, "Trop Now")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]

        clock.t = T0
        out = osce.post_action(sid, uid, "finding", "hs_troponin_0h")
        check("troponin request -> ready immediately",
              out["status"] == "ready" and out["ready_in_seconds"] is None, out)
        r = osce.get_result(sid, uid, "hs_troponin_0h")
        check("troponin result opens at once", r["status"] == "ready", r["status"])
        check("ready returns result_text", bool(r["result_text"]), "")


def test_no_wait_troponin_order_rule():
    """القاعدة التي حلّت محلّ التأخير: sf_no_wait_troponin — طلب PPCI قبل فتح نتيجة
    التروبونين المكرّر (قاعدة ترتيب؛ لا درجات على الوقت منذ 2026-12-16)."""
    def status(sid, uid):
        items = [i for s in osce.get_live_score(sid, uid)["sections"]
                 for i in s["items"]]
        return next(i for i in items if i["key"] == "sf_no_wait_troponin")["status"]

    with ctx() as (conn, clock):  # ECG ثم PPCI ثم التروبونين المكرّر => earned
        uid = _mk_student(conn, "PPCI First")
        sid = osce.create_session(uid, _case_id(conn))["session_id"]
        clock.t = T0 + timedelta(seconds=30)
        osce.post_action(sid, uid, "finding", "ecg_12_lead")
        osce.get_result(sid, uid, "ecg_12_lead")
        clock.t = T0 + timedelta(seconds=60)
        osce.post_action(sid, uid, "intervention", "call_cardiology_ppci")
        check("PPCI called, repeat troponin not viewed -> earned",
              status(sid, uid) == "earned", status(sid, uid))
        clock.t = T0 + timedelta(seconds=90)
        osce.post_action(sid, uid, "finding", "hs_troponin_repeat")
        osce.get_result(sid, uid, "hs_troponin_repeat")
        check("repeat troponin viewed after the PPCI call -> still earned",
              status(sid, uid) == "earned", status(sid, uid))

    with ctx() as (conn, clock):  # فتح التروبونين المكرّر قبل الاتصال => lost
        uid = _mk_student(conn, "PPCI Waited")
        sid = osce.create_session(uid, _case_id(conn))["session_id"]
        clock.t = T0 + timedelta(seconds=30)
        osce.post_action(sid, uid, "finding", "hs_troponin_repeat")
        osce.get_result(sid, uid, "hs_troponin_repeat")
        clock.t = T0 + timedelta(seconds=60)
        osce.post_action(sid, uid, "intervention", "call_cardiology_ppci")
        check("repeat troponin viewed before the PPCI call -> lost",
              status(sid, uid) == "lost", status(sid, uid))


def test_delay_mechanism_still_works():
    """الحالة لا تستعمل التأخير الآن، لكن الآلية باقية في الكود لحالات لاحقة:
    نضع تأخيرًا داخل معاملة الاختبار فقط (يُتراجَع عنه، والـseed لا يتغيّر)."""
    with ctx() as (conn, clock):
        uid = _mk_student(conn, "Delay Mech")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        conn.execute(
            "UPDATE public.case_findings SET result_delay_seconds = 120 "
            "WHERE case_version_id=%s AND finding_key='hs_troponin_0h';",
            (_cvid(conn, sid),))

        clock.t = T0
        out = osce.post_action(sid, uid, "finding", "hs_troponin_0h")
        check("delayed finding request -> pending 120",
              out["status"] == "pending" and out["ready_in_seconds"] == 120, out)

        clock.t = T0 + timedelta(seconds=10)
        r = osce.get_result(sid, uid, "hs_troponin_0h")
        check("before 120s -> pending", r["status"] == "pending", r["status"])
        check("ready_in ~110", r.get("ready_in_seconds") == 110, r)

        clock.t = T0 + timedelta(seconds=130)
        r = osce.get_result(sid, uid, "hs_troponin_0h")
        check("after 120s -> ready", r["status"] == "ready", r["status"])


def test_intervention_action_types():
    with ctx() as (conn, _):
        uid = _mk_student(conn, "Interv Types")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = _cvid(conn, sid)

        a = osce.post_action(sid, uid, "intervention", "aspirin_300")
        check("aspirin -> given / intervention_given",
              a["status"] == "given" and a["action_type"] == "intervention_given", a)
        rows = _action_rows(conn, sid, "intervention_given")
        check("aspirin stored with its intervention id",
              len(rows) == 1 and rows[0]["case_intervention_id"]
              == _ivid(conn, cvid, "aspirin_300"), rows)

        e = osce.post_action(sid, uid, "intervention", "call_cardiology_ppci")
        check("escalation -> given / escalation",
              e["status"] == "given" and e["action_type"] == "escalation", e)
        erows = _action_rows(conn, sid, "escalation")
        check("escalation stored as 'escalation' with its id",
              len(erows) == 1 and erows[0]["case_intervention_id"]
              == _ivid(conn, cvid, "call_cardiology_ppci"), erows)
        check("aspirin response_text returned", bool(a["response_text"]), "")


def test_duplicates_insert_nothing():
    with ctx() as (conn, _):
        uid = _mk_student(conn, "Dups")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]

        osce.post_action(sid, uid, "finding", "heart_rate")
        osce.post_action(sid, uid, "finding", "heart_rate")  # مكرّر
        fr = _action_rows(conn, sid, "finding_requested")
        check("duplicate finding request -> one row", len(fr) == 1, len(fr))

        osce.post_action(sid, uid, "intervention", "aspirin_300")
        dup = osce.post_action(sid, uid, "intervention", "aspirin_300")
        check("duplicate intervention -> already_given",
              dup["status"] == "already_given", dup)
        ir = _action_rows(conn, sid, "intervention_given")
        check("duplicate intervention -> one row", len(ir) == 1, len(ir))


def test_result_before_request_409():
    with ctx() as (conn, _):
        uid = _mk_student(conn, "No Req")
        sess = osce.create_session(uid, _case_id(conn))
        code = None
        try:
            osce.get_result(sess["session_id"], uid, "heart_rate")
        except HTTPException as ex:
            code = ex.status_code
        check("result before request -> 409", code == 409, code)


def test_other_student_404():
    with ctx() as (conn, _):
        owner = _mk_student(conn, "Owner P")
        intruder = _mk_student(conn, "Intruder P")
        sess = osce.create_session(owner, _case_id(conn))
        code = None
        try:
            osce.get_panel(sess["session_id"], intruder)
        except HTTPException as ex:
            code = ex.status_code
        check("other student's panel -> 404", code == 404, code)


def test_ended_session_409_on_action():
    with ctx() as (conn, _):
        uid = _mk_student(conn, "Ended")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        conn.execute("UPDATE public.osce_sessions SET status='completed', "
                     "ended_at=CURRENT_TIMESTAMP WHERE id=%s;", (sid,))
        code = None
        try:
            osce.post_action(sid, uid, "finding", "heart_rate")
        except HTTPException as ex:
            code = ex.status_code
        check("action on ended session -> 409", code == 409, code)


def test_finding_viewed_logged():
    with ctx() as (conn, clock):
        uid = _mk_student(conn, "Viewed")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        osce.post_action(sid, uid, "finding", "heart_rate")  # delay 0 -> ready
        osce.get_result(sid, uid, "heart_rate")
        v1 = _action_rows(conn, sid, "finding_viewed")
        check("opening ready result logs finding_viewed", len(v1) == 1, len(v1))
        osce.get_result(sid, uid, "heart_rate")  # كل فتح يُسجَّل
        v2 = _action_rows(conn, sid, "finding_viewed")
        check("every view logged (2)", len(v2) == 2, len(v2))


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach test DB '{TEST_DB}': {exc}")
        return

    test_panel_hides_results()
    test_troponin_ready_immediately()
    test_no_wait_troponin_order_rule()
    test_delay_mechanism_still_works()
    test_intervention_action_types()
    test_duplicates_insert_nothing()
    test_result_before_request_409()
    test_other_student_404()
    test_ended_session_409_on_action()
    test_finding_viewed_logged()

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
