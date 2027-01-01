"""اختبارات الجلسة المشتركة (كود الانضمام + صلاحية المشاركين).

لا Groq هنا (المصنّف مُستبدَل). قاعدة الاختبار المنفصلة فقط (MED_TEST_DB،
افتراضيًا med_companion_test). كل اختبار داخل معاملة واحدة تُتراجَع في النهاية.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_shared.py
"""

import os
import sys
from contextlib import contextmanager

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
from app.osce.schemas import (  # noqa: E402
    CreateSessionResponse,
    FinalReportResponse,
    JoinSessionRequest,
    SessionStateResponse,
)
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED


def _connect():
    return psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row,
    )


@contextmanager
def ctx():
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn

    s_orig, o_orig, c_orig = (seed_mod.get_connection, osce.get_connection,
                              osce.classify_question)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce.classify_question = lambda q, pairs, **kw: (["pain_onset"], "fact") \
        if any(k == "pain_onset" for k, _ in pairs) else ([], "unknown")
    try:
        yield conn
    finally:
        seed_mod.get_connection = s_orig
        osce.get_connection = o_orig
        osce.classify_question = c_orig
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


def _status(fn, *a):
    try:
        fn(*a)
    except HTTPException as e:
        return e.status_code
    return 200


def _first_finding(conn, sid):
    return conn.execute(
        "SELECT f.finding_key FROM public.case_findings AS f "
        "JOIN public.osce_sessions AS s ON s.case_version_id = f.case_version_id "
        "WHERE s.id = %s ORDER BY f.display_order, f.id LIMIT 1;",
        (sid,)).fetchone()["finding_key"]


def test_create_returns_code_and_host():
    with ctx() as conn:
        a = _mk_student(conn, "Shared Host One")
        res = osce.create_session(a, _case_id(conn))
        CreateSessionResponse(**res)
        code = res["join_code"]
        assert len(code) == 6 and code.isalnum() and code == code.upper()
        assert not set(code) & set("ILO01")
        rows = conn.execute(
            "SELECT student_id, role FROM public.osce_session_participants "
            "WHERE session_id=%s;", (res["session_id"],)).fetchall()
        assert [(r["student_id"], r["role"]) for r in rows] == [(a, "host")]


def test_outsider_blocked_until_join():
    with ctx() as conn:
        a = _mk_student(conn, "Shared Host Two")
        b = _mk_student(conn, "Shared Member Two")
        res = osce.create_session(a, _case_id(conn))
        sid = res["session_id"]
        key = _first_finding(conn, sid)
        # قبل الانضمام: كل المسارات 404 للطالب الثاني
        assert _status(osce.get_panel, sid, b) == 404
        assert _status(osce.post_action, sid, b, "finding", key) == 404
        assert _status(osce.get_live_score, sid, b) == 404
        assert _status(osce.get_session_state, sid, b) == 404
        assert _status(osce.post_message, sid, b, "متى بلش الوجع؟") == 404
        assert _status(osce.submit_session, sid, b, {}) == 404
        # بعد الانضمام: يدخل
        state = osce.join_session(b, res["join_code"].lower() + " ")
        SessionStateResponse(**state)
        assert state["session_id"] == sid and state["you"] == b
        assert [(p["student_id"], p["role"]) for p in state["participants"]] \
            == [(a, "host"), (b, "member")]
        assert state["messages"][0]["speaker"] == "patient"
        assert _status(osce.get_panel, sid, b) == 200


def test_shared_actions_and_messages():
    with ctx() as conn:
        a = _mk_student(conn, "Shared Host Three")
        b = _mk_student(conn, "Shared Member Three")
        res = osce.create_session(a, _case_id(conn))
        sid = res["session_id"]
        osce.join_session(b, res["join_code"])
        key = _first_finding(conn, sid)

        # الطالب الثاني يطلب فحصًا ⇒ يظهر مطلوبًا عند الأول
        osce.post_action(sid, b, "finding", key)
        items = [i for t in osce.get_panel(sid, a)["tabs"] for i in t["items"]]
        assert next(i for i in items if i["key"] == key)["state"] != "not_requested"
        # والأول يفتح نتيجته
        assert osce.get_result(sid, a, key)["status"] == "ready"
        actors = conn.execute(
            "SELECT action_type, actor_student_id FROM public.session_actions "
            "WHERE session_id=%s ORDER BY id;", (sid,)).fetchall()
        assert [(r["action_type"], r["actor_student_id"]) for r in actors] == [
            ("finding_requested", b), ("finding_viewed", a)]

        # كلاهما يسأل المريض ⇒ أرقام تسلسل متتالية ومحادثة واحدة
        osce.post_message(sid, a, "متى بلش الوجع؟")
        osce.post_message(sid, b, "من ايمتى الوجع؟")
        state = osce.get_session_state(sid, a)
        speakers = [(m["speaker"], m["actor_student_id"]) for m in state["messages"]]
        assert speakers == [("patient", None), ("student", a), ("patient", None),
                            ("student", b), ("patient", None)]
        # التقييم جماعي: نفس الدرجة للاثنين
        assert osce.get_live_score(sid, a) == osce.get_live_score(sid, b)


def test_join_rules():
    with ctx() as conn:
        cid = _case_id(conn)
        a = _mk_student(conn, "Shared Host Four")
        res = osce.create_session(a, cid)
        sid, code = res["session_id"], res["join_code"]

        assert _status(osce.join_session, a, "ZZZZZZ") == 404  # كود غير موجود
        # صاحب الجلسة ينضمّ بكوده: لا تكرار
        osce.join_session(a, code)
        members = [_mk_student(conn, f"Shared Member Four {i}") for i in range(4)]
        for m in members[:3]:
            osce.join_session(m, code)
        osce.join_session(members[0], code)  # انضمام مكرّر: لا تكرار
        n = conn.execute(
            "SELECT COUNT(*) AS n FROM public.osce_session_participants "
            "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        assert n == osce.MAX_PARTICIPANTS == 4
        assert _status(osce.join_session, members[3], code) == 409  # ممتلئة

        # مشارك يسلّم ⇒ تنتهي للجميع، والكود لا يعمل بعدها
        report = osce.submit_session(sid, members[0], {})
        assert "evaluation_id" in report
        assert _status(osce.submit_session, sid, a, {}) == 409
        assert _status(osce.join_session, members[3], code) == 404
        assert osce.get_session_state(sid, a)["status"] == "completed"


def test_panel_shows_who_did_it():
    with ctx() as conn:
        a = _mk_student(conn, "Shared Host Five")
        b = _mk_student(conn, "Shared Member Five")
        res = osce.create_session(a, _case_id(conn))
        sid = res["session_id"]
        osce.join_session(b, res["join_code"])
        key = _first_finding(conn, sid)
        osce.post_action(sid, b, "finding", key)
        osce.post_action(sid, a, "intervention", "aspirin_300")
        items = {i["key"]: i for t in osce.get_panel(sid, a)["tabs"]
                 for i in t["items"]}
        assert items[key]["by"] == b
        assert items["aspirin_300"]["by"] == a
        untouched = [i for i in items.values() if i["state"] == "not_requested"]
        assert untouched and all(i["by"] is None for i in untouched)


def test_group_report_with_contributions():
    with ctx() as conn:
        a = _mk_student(conn, "Shared Host Six")
        b = _mk_student(conn, "Shared Member Six")
        c = _mk_student(conn, "Shared Outsider Six")
        res = osce.create_session(a, _case_id(conn))
        sid = res["session_id"]
        osce.join_session(b, res["join_code"])
        assert _status(osce.get_report, sid, a) == 409  # لم تنتهِ بعد

        osce.post_message(sid, a, "متى بلش الوجع؟")       # سؤال من أ
        osce.post_action(sid, b, "finding", "ecg_12_lead")  # فحص من ب
        osce.get_result(sid, b, "ecg_12_lead")
        osce.get_result(sid, b, "ecg_12_lead")              # فتح مكرّر: يُعدّ مرّة
        osce.get_result(sid, a, "ecg_12_lead")
        osce.post_action(sid, b, "intervention", "aspirin_300")
        osce.post_action(sid, a, "intervention", "call_cardiology_ppci")

        report = osce.submit_session(sid, b, {"proposed_diagnosis": "Anterior STEMI"})
        FinalReportResponse(**report)
        by = {x["student_id"]: x for x in report["contributions"]}
        assert set(by) == {a, b}
        assert (by[a]["role"], by[b]["role"]) == ("host", "member")
        assert (by[a]["questions"], by[b]["questions"]) == (1, 0)
        assert (by[a]["findings_requested"], by[b]["findings_requested"]) == (0, 1)
        assert (by[a]["results_opened"], by[b]["results_opened"]) == (1, 1)
        assert (by[a]["interventions"], by[b]["interventions"]) == (1, 1)
        # نقاط الأدلّة موزّعة ولا تتجاوز الدرجة الجماعية
        assert by[a]["points_from_evidence"] > 0 and by[b]["points_from_evidence"] > 0
        assert (by[a]["points_from_evidence"] + by[b]["points_from_evidence"]
                <= report["current_score"] + 1e-9)

        # نفس التقرير يُقرأ لاحقًا لأي مشارك (لمن لم يكن متصلًا لحظة التسليم)
        again = osce.get_report(sid, a)
        FinalReportResponse(**again)
        for k in ("current_score", "total", "max_possible", "passed", "pass_mark",
                  "critical_failed", "evaluation_id", "contributions"):
            assert again[k] == report[k], k
        flat = lambda r: [(i["key"], i["status"], i["points"])  # noqa: E731
                          for sec in r["sections"] for i in sec["items"]]
        assert flat(again) == flat(report)
        assert _status(osce.get_report, sid, c) == 404


def test_code_validation():
    assert JoinSessionRequest(code=" ab2c3d ").code == "AB2C3D"
    assert JoinSessionRequest(code="abc-2de").code == "ABC2DE"
    assert JoinSessionRequest(code="ABC 2DE").code == "ABC2DE"
    for bad in ("", "abc", "abc-12", "abcdefghi", "abc_2de", "ابجدهو"):
        try:
            JoinSessionRequest(code=bad)
        except ValueError:
            continue
        raise AssertionError(f"accepted bad code {bad!r}")


if __name__ == "__main__":
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    failed = 0
    for t in tests:
        try:
            t()
            print(f"PASS {t.__name__}")
        except Exception as e:  # noqa: BLE001
            failed += 1
            import traceback
            traceback.print_exc()
            print(f"FAIL {t.__name__}: {type(e).__name__}: {e}")
    print(f"\n{len(tests) - failed}/{len(tests)} passed")
    sys.exit(1 if failed else 0)
