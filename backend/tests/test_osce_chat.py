"""اختبارات محادثة OSCE النصّية (step 1b). Groq مُستبدَل (mock) — لا مكالمات حقيقية.

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB، افتراضيًا med_companion_test). كل
اختبار يزرع داخل معاملة واحدة تُتراجَع في النهاية.

شرط مسبق: المخطط + migrations 005 و006 محمّلة على قاعدة الاختبار.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_chat.py
"""

import json
import os
import sys
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:  # السماح بطباعة العربية على console بترميز cp1252
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import service as osce  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED


def _connect():
    return psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row,
    )


class FakeGroq:
    """بديل _groq_chat: يسجّل المكالمات ويُرجع ردودًا معلّبة حسب json_mode."""

    def __init__(self, classifier=None, phrasing="يا دكتور، بوجعني صدري.",
                 fail=False):
        self.calls = []
        self.classifier = classifier or {"fact_keys": [], "kind": "unknown"}
        self.phrasing = phrasing
        self.fail = fail

    def __call__(self, messages, *, temperature, json_mode, model=None):
        self.calls.append({"messages": messages, "temperature": temperature,
                           "json_mode": json_mode, "model": model})
        if self.fail:
            raise osce.GroqUnavailable("mock failure")
        if json_mode:
            return json.dumps(self.classifier, ensure_ascii=False)
        return self.phrasing

    @property
    def phrasing_calls(self):
        return [c for c in self.calls if not c["json_mode"]]


@contextmanager
def ctx(fake):
    """معاملة مشتركة: يراها seed_case والخدمة؛ و_groq_chat مُستبدَل."""
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn

    s_orig, o_orig, g_orig = (seed_mod.get_connection,
                              osce.get_connection, osce._groq_chat)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._groq_chat = fake
    try:
        yield conn
    finally:
        seed_mod.get_connection = s_orig
        osce.get_connection = o_orig
        osce._groq_chat = g_orig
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


def _seqs(conn, session_id):
    return conn.execute(
        "SELECT sequence_number, speaker FROM public.session_messages "
        "WHERE session_id=%s ORDER BY sequence_number;", (session_id,)
    ).fetchall()


_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if extra else "")
    return bool(cond)


# ------------------------------ الاختبارات ------------------------------


def test_unknown_key_dropped():
    fake = FakeGroq(classifier={"fact_keys": ["pain_site", "not_a_real_key"],
                                "kind": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Key Drop")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid, "وين الوجع؟")
        check("unknown classifier key dropped", out["matched_fact_keys"] ==
              ["pain_site"], out["matched_fact_keys"])
        saved = conn.execute(
            "SELECT matched_fact_keys FROM public.session_messages "
            "WHERE session_id=%s AND speaker='student';",
            (sess["session_id"],)).fetchone()["matched_fact_keys"]
        check("saved student matched_fact_keys = [pain_site]",
              saved == ["pain_site"], saved)
        # patient_message_id يطابق صفّ المريض الأخير المحفوظ
        pid = conn.execute(
            "SELECT id FROM public.session_messages WHERE session_id=%s "
            "AND speaker='patient' ORDER BY sequence_number DESC LIMIT 1;",
            (sess["session_id"],)).fetchone()["id"]
        check("post_message returns patient_message_id",
              out.get("patient_message_id") == pid, out.get("patient_message_id"))


def test_unknown_question_fixed_reply():
    fake = FakeGroq(classifier={"fact_keys": [], "kind": "unknown"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Unknown Q")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid, "شو رأيك بالطقس؟")
        check("fixed reply for unknown", out["reply"] == osce.UNKNOWN_REPLY,
              out["reply"])
        check("no matched keys", out["matched_fact_keys"] == [],
              out["matched_fact_keys"])
        check("phrasing NOT called", fake.phrasing_calls == [],
              len(fake.phrasing_calls))


def test_single_fact_is_verbatim_no_phrasing():
    # حقيقة واحدة -> إجابتها المخزّنة حرفيًا، بلا أي مكالمة صياغة.
    fake = FakeGroq(classifier={"fact_keys": ["pain_site", "not_a_real_key"],
                                "kind": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Verbatim")
        sess = osce.create_session(uid, _case_id(conn))
        answer = conn.execute(
            "SELECT patient_answer FROM public.case_facts WHERE "
            "case_version_id=(SELECT case_version_id FROM public.osce_sessions "
            "WHERE id=%s) AND fact_key='pain_site';",
            (sess["session_id"],)).fetchone()["patient_answer"]
        out = osce.post_message(sess["session_id"], uid, "وين الوجع بالضبط؟")
        check("single fact -> verbatim stored answer", out["reply"] == answer, out["reply"])
        check("phrasing NOT called for single fact", fake.phrasing_calls == [],
              len(fake.phrasing_calls))


def test_two_facts_phrasing_no_secrets():
    # حقيقتان -> مكالمة صياغة؛ البرومبت يحوي الإجابات ولا يحوي أسرارًا.
    fake = FakeGroq(classifier={"fact_keys": ["pain_site", "sweating"],
                                "kind": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "No Secrets")
        sess = osce.create_session(uid, _case_id(conn))
        osce.post_message(sess["session_id"], uid, "وين الوجع وبتعرق؟")
        check("phrasing called once", len(fake.phrasing_calls) == 1,
              len(fake.phrasing_calls))
        blob = json.dumps(fake.phrasing_calls[0]["messages"], ensure_ascii=False)
        check("prompt has no expected_diagnosis",
              "Anterior STEMI (LAD)" not in blob and "STEMI" not in blob, blob[:80])
        rubric_texts = ["Diagnoses anterior STEMI", "Aspirin 300 mg immediately",
                        "Introduces self", "secondary prevention"]
        check("prompt has no rubric text",
              [t for t in rubric_texts if t in blob] == [], "")
        check("prompt includes matched patient_answer (بنص صدري)",
              "بنص صدري" in blob, "missing matched answer")


def test_greeting_fixed_reply():
    fake = FakeGroq(classifier={"fact_keys": [], "kind": "greeting"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Greeter")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid, "أهلين كيفك؟")
        check("greeting -> fixed greeting reply",
              out["reply"] == osce.GREETING_REPLY, out["reply"])
        check("greeting: no phrasing call", fake.phrasing_calls == [],
              len(fake.phrasing_calls))


def test_other_students_session_404():
    fake = FakeGroq(classifier={"fact_keys": [], "kind": "unknown"})
    with ctx(fake) as conn:
        owner = _mk_student(conn, "Owner A")
        intruder = _mk_student(conn, "Intruder B")
        sess = osce.create_session(owner, _case_id(conn))
        code = None
        try:
            osce.post_message(sess["session_id"], intruder, "مرحبا")
        except HTTPException as e:
            code = e.status_code
        check("other student's session -> 404", code == 404, code)


def test_groq_failure_503_no_save():
    fake = FakeGroq(fail=True)
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Groq Down")
        sess = osce.create_session(uid, _case_id(conn))
        before = len(_seqs(conn, sess["session_id"]))
        code = None
        try:
            osce.post_message(sess["session_id"], uid, "وين الوجع؟")
        except HTTPException as e:
            code = e.status_code
        after = len(_seqs(conn, sess["session_id"]))
        check("Groq failure -> 503", code == 503, code)
        check("no messages saved on failure (still just opening)",
              before == 1 and after == 1, (before, after))


def test_sequence_increments_three_turns():
    fake = FakeGroq(classifier={"fact_keys": [], "kind": "unknown"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Seq Count")
        sess = osce.create_session(uid, _case_id(conn))
        for i in range(3):
            osce.post_message(sess["session_id"], uid, f"سؤال {i}")
        rows = _seqs(conn, sess["session_id"])
        nums = [r["sequence_number"] for r in rows]
        speakers = [r["speaker"] for r in rows]
        check("sequence 1..7 contiguous", nums == [1, 2, 3, 4, 5, 6, 7], nums)
        check("speakers: opening patient then (student,patient)x3",
              speakers == ["patient", "student", "patient", "student",
                           "patient", "student", "patient"], speakers)


def _case_id(conn):
    seed_mod.seed_case(SEED_FILE)
    return conn.execute(
        "SELECT id FROM public.clinical_cases "
        "WHERE title='Chest pain – Anterior STEMI';").fetchone()["id"]


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach test DB '{TEST_DB}': {exc}")
        return

    test_unknown_key_dropped()
    test_unknown_question_fixed_reply()
    test_single_fact_is_verbatim_no_phrasing()
    test_two_facts_phrasing_no_secrets()
    test_greeting_fixed_reply()
    test_other_students_session_404()
    test_groq_failure_503_no_save()
    test_sequence_increments_three_turns()

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
