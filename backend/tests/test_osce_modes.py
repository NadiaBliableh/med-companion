"""اختبارات وضع المحطة: تدريب / اختبار (migration 012).

- الوضع يُحفظ على الجلسة ويرجع من الـAPI (الافتراضي تدريب).
- الجلسة المشتركة: وضع صاحب الجلسة يسري على المنضمّين.
- exam_minutes لكل حالة (الافتراضي 8).
- التدريب بلا حدّ زمني. الاختبار: بعد max(time_limit, exam + 2) تتوقف الأسئلة والأفعال
  (409) والتسليم يبقى مقبولًا؛ الجلسة المتروكة تُغلق بإجابات فارغة بعد 15 دقيقة أخرى.
  محطة لم يُضغط فيها «بدء» لا تُغلق أبدًا.
- التقرير: الوضع + مدة الجلسة + توقيت الأفعال المهمة، والدرجة نفسها لا تتغيّر بالوضع.

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB، افتراضيًا med_companion_test). كل اختبار
داخل معاملة واحدة تُتراجَع في النهاية. لا Groq.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_modes.py
"""

import os
import sys
import threading
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row
from pydantic import ValidationError

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import service as osce  # noqa: E402
from app.osce.schemas import (  # noqa: E402
    CreateSessionRequest,
    CreateSessionResponse,
    FinalReportResponse,
    SessionStateResponse,
)
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED
T0 = datetime(2026, 1, 1, 12, 0, 0, tzinfo=timezone.utc)
SUBMISSION = {
    "proposed_diagnosis": "Anterior STEMI",
    "differential_diagnosis": "pericarditis, PE, aortic dissection",
    "diagnostic_reasoning": "ST elevation in V1-V4 (anterior).",
    "management_plan": "aspirin, dual antiplatelet, stop smoking",
}


def _connect():
    return psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row,
    )


class Clock:
    def __init__(self):
        self.now = T0

    def at(self, seconds):
        self.now = T0 + timedelta(seconds=seconds)


@contextmanager
def ctx():
    conn = _connect()
    clock = Clock()

    @contextmanager
    def _shared():
        yield conn

    s_o, o_o, n_o = seed_mod.get_connection, osce.get_connection, osce._now
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._now = lambda: clock.now
    try:
        yield conn, clock
    finally:
        seed_mod.get_connection = s_o
        osce.get_connection = o_o
        osce._now = n_o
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


def _start(conn, clock, uid, mode=None):
    clock.at(0)
    args = (uid, _case_id(conn)) if mode is None else (uid, _case_id(conn), mode)
    res = osce.create_session(*args)
    conn.execute("UPDATE public.osce_sessions SET started_at=%s WHERE id=%s;",
                 (T0, res["session_id"]))
    return res


def _begin(clock, sid, uid, at=0):
    """زر «بدء المحطة» عند الثانية at: الساعة تبدأ من هنا."""
    clock.at(at)
    out = osce.begin_session(sid, uid)
    assert out["started"] is True, out
    return out


def _db_status(conn, sid):
    return conn.execute("SELECT status FROM public.osce_sessions WHERE id=%s;",
                        (sid,)).fetchone()["status"]


def _evaluations(conn, sid):
    return conn.execute("SELECT count(*) AS n FROM public.session_evaluations "
                        "WHERE session_id=%s;", (sid,)).fetchone()["n"]


def _item(rep, key):
    for sec in rep["sections"]:
        for i in sec["items"]:
            if i["key"] == key:
                return i
    return None


def _status(fn, *a):
    try:
        fn(*a)
    except HTTPException as e:
        return e.status_code
    return 200


def _db_mode(conn, sid):
    return conn.execute("SELECT mode FROM public.osce_sessions WHERE id=%s;",
                        (sid,)).fetchone()["mode"]


# ------------------------------ الحفظ والإرجاع ------------------------------
def test_default_is_practice():
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Mode Default")
        res = _start(conn, clock, a)
        CreateSessionResponse(**res)
        assert res["mode"] == "practice", res["mode"]
        assert res["exam_minutes"] == osce.DEFAULT_EXAM_MINUTES == 8
        assert _db_mode(conn, res["session_id"]) == "practice"
        st = osce.get_session_state(res["session_id"], a)
        SessionStateResponse(**st)
        assert st["mode"] == "practice" and st["exam_minutes"] == 8
        # الطلب بلا mode (عميل قديم) = تدريب
        assert CreateSessionRequest(case_id=1).mode == "practice"


def test_exam_stored_and_returned():
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Mode Exam")
        res = _start(conn, clock, a, "exam")
        assert res["mode"] == "exam"
        assert _db_mode(conn, res["session_id"]) == "exam"
        assert osce.get_session_state(res["session_id"], a)["mode"] == "exam"


def test_bad_mode_rejected():
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Mode Bad")
        assert _status(osce.create_session, a, _case_id(conn), "test") == 422
    try:
        CreateSessionRequest(case_id=1, mode="hard")
    except ValidationError:
        pass
    else:
        raise AssertionError("mode='hard' accepted")


def test_shared_session_uses_creator_mode():
    with ctx() as (conn, clock):
        host = _mk_student(conn, "Mode Host")
        guest = _mk_student(conn, "Mode Guest")
        res = _start(conn, clock, host, "exam")
        st = osce.join_session(guest, res["join_code"])
        assert st["mode"] == "exam", st["mode"]
        assert osce.get_session_state(res["session_id"], guest)["mode"] == "exam"


def test_exam_minutes_per_case():
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Mode Minutes")
        cid = _case_id(conn)
        conn.execute("UPDATE public.case_versions SET exam_minutes=6 "
                     "WHERE case_id=%s;", (cid,))
        clock.at(0)
        res = osce.create_session(a, cid, "exam")
        assert res["exam_minutes"] == 6
        assert osce.get_session_state(res["session_id"], a)["exam_minutes"] == 6


# ------------------------------ الإغلاق التلقائي ------------------------------
def test_practice_has_no_time_limit():
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Mode Practice Long")
        sid = _start(conn, clock, a)["session_id"]
        clock.at(45 * 60)                     # بعد الحدّ (10 دقائق) بكثير
        assert _status(osce.post_action, sid, a, "finding", "heart_rate") == 200
        st = osce.get_session_state(sid, a)
        assert st["status"] == "in_progress" and st["elapsed_seconds"] == 45 * 60


def test_exam_closes_after_limit_and_grace():
    """بعد الحدّ: الأسئلة والأفعال 409 والجلسة تبقى مفتوحة (التسليم مقبول).
    بعد الحدّ + 15 دقيقة بلا تسليم: قراءة الحالة تُغلقها بتقييم فارغ."""
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Mode Exam Close")
        cid = _case_id(conn)
        # exam 12 + مهلة 2 = 14 > time_limit 10 ⇒ الحدّ عند 14
        conn.execute("UPDATE public.case_versions SET exam_minutes=12 "
                     "WHERE case_id=%s;", (cid,))
        clock.at(0)
        sid = osce.create_session(a, cid, "exam")["session_id"]
        _begin(clock, sid, a)
        clock.at(13 * 60)
        assert osce.get_session_state(sid, a)["status"] == "in_progress"
        assert _status(osce.post_action, sid, a, "finding", "heart_rate") == 200
        clock.at(14 * 60 + 1)                 # انقضى الوقت: لا أفعال، ولا إغلاق
        assert osce._time_is_up(conn, sid) is True
        assert _status(osce.post_action, sid, a, "finding", "ecg_12_lead") == 409
        assert _status(osce.post_auscultation, sid, a, "mitral", 3.0) == 409
        assert _status(osce.post_protocol_action, sid, a, "hand_hygiene") == 409
        assert _status(osce.post_message, sid, a, "مرحبا") == 409
        assert osce.get_session_state(sid, a)["status"] == "in_progress"
        assert _status(osce.get_report, sid, a) == 409      # لم تنتهِ بعد
        assert _db_status(conn, sid) == "in_progress" and _evaluations(conn, sid) == 0
        clock.at((14 + osce.EXAM_ABANDON_MINUTES) * 60)      # لم تُترك بعد
        assert osce.get_session_state(sid, a)["status"] == "in_progress"
        clock.at((14 + osce.EXAM_ABANDON_MINUTES) * 60 + 1)  # متروكة ⇒ إغلاق
        assert osce.get_session_state(sid, a)["status"] == "completed"
        assert _evaluations(conn, sid) == 1
        rep = osce.get_report(sid, a)
        FinalReportResponse(**rep)
        assert rep["mode"] == "exam" and rep["late_seconds"] is None
        assert _item(rep, "cr_dx_anterior_stemi")["status"] == "lost"   # إجابات فارغة
        # بعد الإغلاق التلقائي: التسليم 409
        assert _status(osce.submit_session, sid, a, SUBMISSION) == 409


def test_exam_default_keeps_time_limit():
    # بالقيم الافتراضية: exam 8 + 2 = 10 = time_limit ⇒ نفس الحدّ القديم (10 دقائق)
    # للأسئلة والأفعال؛ الإغلاق التلقائي للجلسة المتروكة عند 10 + 15.
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Mode Exam Default")
        sid = _start(conn, clock, a, "exam")["session_id"]
        _begin(clock, sid, a)
        clock.at(9 * 60 + 59)
        assert _status(osce.post_action, sid, a, "finding", "heart_rate") == 200
        clock.at(10 * 60 + 1)
        assert _status(osce.post_action, sid, a, "finding", "ecg_12_lead") == 409
        assert osce.get_session_state(sid, a)["status"] == "in_progress"
        clock.at(25 * 60)
        assert osce.get_session_state(sid, a)["status"] == "in_progress"
        clock.at(25 * 60 + 1)
        assert osce.get_session_state(sid, a)["status"] == "completed"


def test_exam_not_begun_is_never_closed():
    """محطة لم يُضغط فيها «بدء»: وقت بطاقة التعليمات وانتظار الزملاء لا يُحسب."""
    with ctx() as (conn, clock):
        host = _mk_student(conn, "NotBegun Host")
        mate = _mk_student(conn, "NotBegun Mate")
        res = _start(conn, clock, host, "exam")
        sid = res["session_id"]
        clock.at(11 * 60)
        st = osce.get_session_state(sid, host)
        assert st["status"] == "in_progress" and st["begun"] is False, st["status"]
        assert osce._time_is_up(conn, sid) is False
        # زميل ينضمّ بالكود قبل «بدء»
        joined = osce.join_session(mate, res["join_code"])
        assert joined["status"] == "in_progress" and joined["begun"] is False
        clock.at(3 * 60 * 60)                 # ساعات: ما زالت مفتوحة
        assert osce.get_session_state(sid, host)["status"] == "in_progress"
        assert _status(osce.get_report, sid, host) == 409
        assert _evaluations(conn, sid) == 0
        out = osce.begin_session(sid, host)
        assert out == {"begun": True, "started": True, "elapsed_seconds": 0}, out
        # الوقت يُحسب من زر البدء
        clock.at(3 * 60 * 60 + 9 * 60)
        assert _status(osce.post_action, sid, mate, "finding", "heart_rate") == 200
        clock.at(3 * 60 * 60 + 10 * 60 + 1)
        assert _status(osce.post_action, sid, mate, "finding", "ecg_12_lead") == 409


def test_late_submission_is_stored_and_scored():
    """تسليم بعد انقضاء الوقت: الإجابة تُحفظ وتُصحَّح، والتأخّر معلومة في التقرير فقط."""
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Late Submit")
        sid = _start(conn, clock, a, "exam")["session_id"]
        _begin(clock, sid, a)
        clock.at(10 * 60 + 30)
        assert _status(osce.post_action, sid, a, "finding", "heart_rate") == 409
        rep = osce.submit_session(sid, a, SUBMISSION)
        FinalReportResponse(**rep)
        assert _item(rep, "cr_dx_anterior_stemi")["status"] == "earned"
        row = conn.execute("SELECT status, proposed_diagnosis, management_plan "
                           "FROM public.osce_sessions WHERE id=%s;", (sid,)).fetchone()
        assert row["status"] == "completed"
        assert row["proposed_diagnosis"] == SUBMISSION["proposed_diagnosis"]
        assert row["management_plan"] == SUBMISSION["management_plan"]
        assert rep["late_seconds"] == 30, rep["late_seconds"]
        again = osce.get_report(sid, a)
        assert again["late_seconds"] == 30
        assert again["current_score"] == rep["current_score"]
        assert _evaluations(conn, sid) == 1
        assert _status(osce.submit_session, sid, a, SUBMISSION) == 409

        # نفس الإجابة في الوقت: نفس بنود الإجابة المكتوبة، وبلا معلومة تأخّر
        b = _mk_student(conn, "On Time Submit")
        sid2 = _start(conn, clock, b, "exam")["session_id"]
        _begin(clock, sid2, b)
        clock.at(9 * 60)
        rep2 = osce.submit_session(sid2, b, SUBMISSION)
        assert rep2["late_seconds"] is None
        written = lambda r: [(i["key"], i["status"]) for s in r["sections"]  # noqa: E731
                             for i in s["items"] if i["evidence_type"] == "submission"]
        assert written(rep) == written(rep2) and written(rep)
        # بعد الحدّ + 15 دقيقة ولم يقرأ أحد الحالة: التسليم ما زال مقبولًا ويُصحَّح
        c = _mk_student(conn, "Very Late Submit")
        sid3 = _start(conn, clock, c, "exam")["session_id"]
        _begin(clock, sid3, c)
        clock.at(40 * 60)
        rep3 = osce.submit_session(sid3, c, SUBMISSION)
        assert _item(rep3, "cr_dx_anterior_stemi")["status"] == "earned"
        assert rep3["late_seconds"] == 30 * 60
        # التدريب: بلا وقت ⇒ بلا معلومة تأخّر
        d = _mk_student(conn, "Practice Submit")
        sid4 = _start(conn, clock, d)["session_id"]
        clock.at(50 * 60)
        assert osce.submit_session(sid4, d, SUBMISSION)["late_seconds"] is None


def test_submit_after_abandoned_close_is_409():
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Abandoned Submit")
        sid = _start(conn, clock, a, "exam")["session_id"]
        _begin(clock, sid, a)
        clock.at(25 * 60 + 1)
        assert osce.get_session_state(sid, a)["status"] == "completed"
        assert _status(osce.submit_session, sid, a, SUBMISSION) == 409
        row = conn.execute("SELECT proposed_diagnosis FROM public.osce_sessions "
                           "WHERE id=%s;", (sid,)).fetchone()
        assert row["proposed_diagnosis"] is None
        assert _evaluations(conn, sid) == 1


def test_two_requests_at_the_time_limit_close_once():
    """طلبان بنفس اللحظة على جلسة متروكة: واحد يُغلق ويُقيّم والآخر يرى النتيجة.
    يحتاج اتصالات حقيقية منفصلة (كل نداء يفتح اتصاله ويثبّت)، فيكتب في قاعدة
    الاختبار وينظّف صفوفه في finally."""
    def _own_connection():
        return _connect()          # psycopg: commit عند الخروج السليم، rollback عند الخطأ

    setup = _connect()
    sid, users = None, []
    o_conn = osce.get_connection
    osce.get_connection = _own_connection
    try:
        cid = setup.execute(
            "SELECT id FROM public.clinical_cases WHERE case_key='abu_ahmad_stemi';"
        ).fetchone()
        assert cid is not None, ("the test database has no seeded abu_ahmad_stemi case: "
                                 "seed it on the TEST database first")
        for name in ("Race Host", "Race Mate"):
            users.append(_mk_student(setup, name))
        setup.commit()
        res = osce.create_session(users[0], cid["id"], "exam")
        sid = res["session_id"]
        osce.join_session(users[1], res["join_code"])
        assert osce.begin_session(sid, users[0])["started"] is True
        # بدأت قبل 40 دقيقة: بعد الحدّ (10) + مهلة الترك (15)
        setup.execute("UPDATE public.osce_sessions SET started_at = now() - interval "
                      "'40 minutes' WHERE id=%s;", (sid,))
        setup.commit()

        gate, errors, out = threading.Barrier(4), [], []

        def call(fn, uid):
            try:
                gate.wait(timeout=10)
                out.append(fn(sid, uid))
            except Exception as e:  # noqa: BLE001
                errors.append(f"{fn.__name__}: {type(e).__name__}: "
                              f"{getattr(e, 'status_code', '')} {getattr(e, 'detail', e)}")

        threads = [threading.Thread(target=call, args=(fn, uid))
                   for uid in users
                   for fn in (osce.get_session_state, osce.get_report)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(timeout=60)
        assert errors == [], errors
        assert len(out) == 4
        assert _evaluations(setup, sid) == 1
        assert _db_status(setup, sid) == "completed"
        setup.commit()
    finally:
        osce.get_connection = o_conn
        setup.rollback()
        if sid is not None:
            for sql in (
                "DELETE FROM public.evaluation_items WHERE session_id=%s;",
                "DELETE FROM public.session_evaluations WHERE session_id=%s;",
                "DELETE FROM public.session_actions WHERE session_id=%s;",
                "DELETE FROM public.session_messages WHERE session_id=%s;",
                "DELETE FROM public.osce_session_participants WHERE session_id=%s;",
                "DELETE FROM public.osce_sessions WHERE id=%s;",
            ):
                setup.execute(sql, (sid,))
        for uid in users:
            setup.execute("DELETE FROM public.student_profiles WHERE user_id=%s;", (uid,))
            setup.execute("DELETE FROM public.users WHERE id=%s;", (uid,))
        setup.commit()
        setup.close()


# ------------------------------ التقرير ------------------------------
def _run_actions(conn, clock, sid, uid):
    clock.at(15)
    osce.post_protocol_action(sid, uid, "hand_hygiene")
    clock.at(40)
    osce.post_protocol_action(sid, uid, "hand_hygiene")    # التكرار لا يظهر
    clock.at(70)
    osce.post_auscultation(sid, uid, "mitral", 3.0)
    clock.at(130)
    osce.post_action(sid, uid, "finding", "ecg_12_lead")
    clock.at(131)
    osce.post_action(sid, uid, "finding", "ecg_12_lead")    # طلب ثانٍ لنفس الفحص
    clock.at(200)
    osce.post_action(sid, uid, "intervention", "aspirin_300")
    clock.at(260)
    osce.post_action(sid, uid, "intervention", "call_cardiology_ppci")
    clock.at(300)
    return osce.submit_session(sid, uid, SUBMISSION)


def test_report_mode_duration_timeline():
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Mode Report")
        sid = _start(conn, clock, a, "exam")["session_id"]
        rep = _run_actions(conn, clock, sid, a)
        FinalReportResponse(**rep)
        assert rep["mode"] == "exam"
        assert rep["duration_seconds"] == 300
        got = [(i["t_seconds"], i["kind"], i["key"]) for i in rep["timeline"]]
        assert got == [
            (15, "protocol", "hand_hygiene"),
            (70, "auscultation", "mitral"),
            (130, "finding", "ecg_12_lead"),
            (200, "intervention", "aspirin_300"),
            (260, "escalation", "call_cardiology_ppci"),
        ], got
        assert all(i["by"] == a for i in rep["timeline"])
        ecg = next(i for i in rep["timeline"] if i["key"] == "ecg_12_lead")
        assert ecg["label"] and ecg["label"] != "ecg_12_lead"   # اسم الفحص من الحالة
        # التقرير المحفوظ (GET /report) يعطي نفس المعلومات
        again = osce.get_report(sid, a)
        assert again["timeline"] == rep["timeline"]
        assert again["mode"] == "exam" and again["duration_seconds"] == 300


def test_score_same_in_both_modes():
    with ctx() as (conn, clock):
        reports = {}
        for mode in ("practice", "exam"):
            uid = _mk_student(conn, "Mode Score " + mode)
            sid = _start(conn, clock, uid, mode)["session_id"]
            reports[mode] = _run_actions(conn, clock, sid, uid)
        p, e = reports["practice"], reports["exam"]
        assert p["mode"] == "practice" and e["mode"] == "exam"
        for k in ("current_score", "max_possible", "total", "passed", "critical_failed"):
            assert p[k] == e[k], (k, p[k], e[k])
        items = lambda r: [(i["key"], i["status"], i["points"])  # noqa: E731
                           for s in r["sections"] for i in s["items"]]
        assert items(p) == items(e)


def test_begin_starts_the_clock_once():
    """I-019: بطاقة تعليمات المرشّح أولًا؛ الساعة تبدأ عند زر البدء، مرة واحدة."""
    from app.osce.schemas import BeginSessionResponse, CreateSessionResponse, SessionStateResponse
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Begin Host")
        b = _mk_student(conn, "Begin Other")
        cid = _case_id(conn)
        clock.at(0)
        res = osce.create_session(a, cid, "exam")
        CreateSessionResponse(**res)
        sid = res["session_id"]
        conn.execute("UPDATE public.osce_sessions SET started_at=%s WHERE id=%s;", (T0, sid))
        assert res["begun"] is False and res["student_instructions"].strip()
        # التعليمات لا تسمّي التشخيص
        low = res["student_instructions"].lower()
        assert "stemi" not in low and "احتشاء" not in low and "جلطة" not in low
        st = osce.get_session_state(sid, a)
        SessionStateResponse(**st)
        assert st["begun"] is False and st["student_instructions"] == res["student_instructions"]
        # الطالب قرأ البطاقة 95 ثانية ثم ضغط «بدء المحطة»: الساعة من الآن
        clock.at(95)
        assert osce.get_session_state(sid, a)["elapsed_seconds"] == 95
        out = osce.begin_session(sid, a)
        BeginSessionResponse(**out)
        assert out == {"begun": True, "started": True, "elapsed_seconds": 0}, out
        clock.at(95 + 40)
        st = osce.get_session_state(sid, a)
        assert st["begun"] is True and st["elapsed_seconds"] == 40, st["elapsed_seconds"]
        # ضغطة ثانية لا تصفّر الساعة
        out = osce.begin_session(sid, a)
        assert out == {"begun": True, "started": False, "elapsed_seconds": 40}, out
        # ملاحظة البدء لا تظهر في توقيت الأفعال ولا تُحسب فحصًا أو بروتوكولًا
        sd = osce._build_session_data(conn, sid)
        assert sd["protocol"] == {} and sd["first_exam"] is None and sd["interventions"] == {}
        # ليست جلسته ⇒ 404
        assert _status(osce.begin_session, sid, b) == 404
        # زمن الاختبار يُحسب من زر البدء: exam 8 + مهلة 2 = 10 دقائق بعد الضغط.
        # بعدها لا أفعال (409) والجلسة مفتوحة للتسليم؛ تُغلق متروكةً بعد 15 دقيقة أخرى.
        clock.at(95 + 9 * 60)
        assert osce.get_session_state(sid, a)["status"] == "in_progress"
        clock.at(95 + 10 * 60 + 1)
        assert _status(osce.post_action, sid, a, "finding", "heart_rate") == 409
        assert osce.get_session_state(sid, a)["status"] == "in_progress"
        clock.at(95 + 25 * 60 + 1)
        assert osce.get_session_state(sid, a)["status"] == "completed"
        assert _status(osce.begin_session, sid, a) == 409
        rep = osce.get_report(sid, a)
        assert all(t["kind"] != "begin" for t in rep["timeline"]), rep["timeline"]


def test_begin_never_resets_a_station_in_progress():
    """جلسة فيها نشاط (أو جلسة أقدم من بطاقة التعليمات) تُعدّ بادئة: لا تصفير للساعة."""
    with ctx() as (conn, clock):
        a = _mk_student(conn, "Begin Late")
        res = _start(conn, clock, a, "exam")
        sid = res["session_id"]
        clock.at(60)
        osce.post_protocol_action(sid, a, "hand_hygiene")
        clock.at(200)
        st = osce.get_session_state(sid, a)
        assert st["begun"] is True and st["elapsed_seconds"] == 200
        out = osce.begin_session(sid, a)
        assert out == {"begun": True, "started": False, "elapsed_seconds": 200}, out
        assert osce.get_session_state(sid, a)["elapsed_seconds"] == 200


if __name__ == "__main__":
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}")
        sys.exit(0)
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
