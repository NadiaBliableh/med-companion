"""اختبارات صوت المريض (OSCE TTS, step 2). Groq مُستبدَل (mock) — لا مكالمات حقيقية.

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB، افتراضيًا med_companion_test). كل
اختبار يزرع داخل معاملة واحدة تُتراجَع في النهاية.

شرط مسبق: المخطط + migrations 005 و006 محمّلة على قاعدة الاختبار.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_tts.py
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
WAV = b"RIFF\x00\x00\x00\x00WAVEfake-audio"


def _connect():
    return psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row,
    )


class FakeTTS:
    """بديل _groq_tts: يسجّل (text, voice) ويُرجِع WAV معلّب، أو يفشل."""

    def __init__(self, fail=False):
        self.calls = []
        self.fail = fail

    def __call__(self, text, *, voice):
        self.calls.append({"text": text, "voice": voice})
        if self.fail:
            raise osce.GroqUnavailable("mock tts failure")
        return WAV


@contextmanager
def ctx(tts):
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn

    s_orig, o_orig, t_orig = (seed_mod.get_connection,
                              osce.get_connection, osce._groq_tts)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._groq_tts = tts
    try:
        yield conn
    finally:
        seed_mod.get_connection = s_orig
        osce.get_connection = o_orig
        osce._groq_tts = t_orig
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
        "preferred_language) VALUES (%s, 'Test U', 4, 'ar');", (uid,))
    return uid


def _case_id(conn):
    seed_mod.seed_case(SEED_FILE)
    return conn.execute(
        "SELECT id FROM public.clinical_cases "
        "WHERE title='Chest pain – Anterior STEMI';").fetchone()["id"]


def _opening_patient_msg(conn, session_id):
    return conn.execute(
        "SELECT id, message_text FROM public.session_messages "
        "WHERE session_id=%s AND speaker='patient' ORDER BY sequence_number "
        "LIMIT 1;", (session_id,)).fetchone()


_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if extra else "")
    return bool(cond)


# ------------------------------ الاختبارات ------------------------------


def test_audio_returns_wav_with_voice():
    tts = FakeTTS()
    with ctx(tts) as conn:
        uid = _mk_student(conn, "Voice OK")
        sess = osce.create_session(uid, _case_id(conn))
        msg = _opening_patient_msg(conn, sess["session_id"])
        audio = osce.synthesize_patient_audio(sess["session_id"], uid, msg["id"])
        check("returns WAV bytes", audio == WAV, len(audio))
        check("TTS called once", len(tts.calls) == 1, len(tts.calls))
        check("voice from settings (fahad default)",
              tts.calls[0]["voice"] == settings.groq_patient_voice,
              tts.calls[0]["voice"])
        check("TTS text = patient message text",
              tts.calls[0]["text"] == msg["message_text"], "")


def test_other_students_session_404():
    tts = FakeTTS()
    with ctx(tts) as conn:
        owner = _mk_student(conn, "Owner A2")
        intruder = _mk_student(conn, "Intruder B2")
        sess = osce.create_session(owner, _case_id(conn))
        msg = _opening_patient_msg(conn, sess["session_id"])
        code = None
        try:
            osce.synthesize_patient_audio(sess["session_id"], intruder, msg["id"])
        except HTTPException as e:
            code = e.status_code
        check("intruder -> 404", code == 404, code)
        check("no TTS call on 404", tts.calls == [], len(tts.calls))


def test_student_message_id_404():
    tts = FakeTTS()
    with ctx(tts) as conn:
        uid = _mk_student(conn, "Not Patient")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        # أدخِل رسالة طالب (speaker='student') ثم اطلب صوتها
        stud_id = conn.execute(
            "INSERT INTO public.session_messages (session_id, speaker, "
            "message_text, input_method, sequence_number) "
            "VALUES (%s, 'student', 'سؤال', 'text', 2) RETURNING id;",
            (sid,)).fetchone()["id"]
        code = None
        try:
            osce.synthesize_patient_audio(sid, uid, stud_id)
        except HTTPException as e:
            code = e.status_code
        check("student message -> 404 (patient only)", code == 404, code)


def test_message_from_other_session_404():
    tts = FakeTTS()
    with ctx(tts) as conn:
        uid = _mk_student(conn, "Two Sessions")
        cid = _case_id(conn)
        s1 = osce.create_session(uid, cid)
        s2 = osce.create_session(uid, cid)
        msg2 = _opening_patient_msg(conn, s2["session_id"])
        code = None
        try:  # رسالة من الجلسة 2 عبر مسار الجلسة 1
            osce.synthesize_patient_audio(s1["session_id"], uid, msg2["id"])
        except HTTPException as e:
            code = e.status_code
        check("message from other session -> 404", code == 404, code)


def test_groq_failure_503():
    tts = FakeTTS(fail=True)
    with ctx(tts) as conn:
        uid = _mk_student(conn, "TTS Down")
        sess = osce.create_session(uid, _case_id(conn))
        msg = _opening_patient_msg(conn, sess["session_id"])
        code = None
        try:
            osce.synthesize_patient_audio(sess["session_id"], uid, msg["id"])
        except HTTPException as e:
            code = e.status_code
        check("TTS failure -> 503", code == 503, code)


def _capture_tts_input(text):
    """يستدعي _groq_tts الحقيقي مع urlopen مُستبدَل، ويُرجِع (input, body)."""
    captured = {}

    class _Resp:
        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

        def read(self):
            return WAV

    def fake_urlopen(req, timeout=None):
        captured["body"] = json.loads(req.data.decode("utf-8"))
        return _Resp()

    orig = osce.urllib.request.urlopen
    osce.urllib.request.urlopen = fake_urlopen
    try:
        osce._groq_tts(text, voice="fahad")
    finally:
        osce.urllib.request.urlopen = orig
    body = captured.get("body", {})
    return body.get("input", ""), body


def test_tts_body_shape_short_text():
    """نص قصير يمرّ كما هو، والجسم صحيح."""
    sent = osce._truncate_for_tts  # تأكيد وجود الدالة
    inp, body = _capture_tts_input("صدري بوجعني.")
    check("short text unchanged", inp == "صدري بوجعني.", inp)
    check("model is orpheus-arabic-saudi",
          body.get("model") == "canopylabs/orpheus-arabic-saudi",
          body.get("model"))
    check("response_format wav", body.get("response_format") == "wav",
          body.get("response_format"))
    check("voice passed through", body.get("voice") == "fahad",
          body.get("voice"))


def test_tts_cuts_at_sentence_end_not_midword():
    """نص طويل فيه نقاط: يُقصّ عند آخر نهاية جملة قبل 280، بلا قطع كلمة."""
    unit = "المريض عنده وجع بصدره وبيضيق نفسه لما يتحرّك. "  # ~44 حرف
    long_text = unit * 12  # ~528 حرف، فيه نقاط كثيرة
    inp, _ = _capture_tts_input(long_text)
    check("length within 280", len(inp) <= 280, len(inp))
    check("ends at sentence end '.'", inp.endswith("."), inp[-12:])
    check("is a clean prefix (no mid-word cut)",
          long_text.startswith(inp), "")


def test_tts_cuts_at_space_when_no_punct():
    """نص طويل بلا علامات ترقيم: يُقصّ عند آخر مسافة، بلا قطع كلمة."""
    long_text = "ألم " * 120  # ~480 حرف، مسافات فقط بلا ترقيم
    inp, _ = _capture_tts_input(long_text)
    check("length within 280 (space cut)", len(inp) <= 280, len(inp))
    check("no trailing space", inp == inp.rstrip(), repr(inp[-5:]))
    # قطع نظيف: النص المُرسَل بادئة للأصل، والحرف التالي مسافة (حدّ كلمة)
    clean = long_text.startswith(inp) and (
        len(inp) == len(long_text) or long_text[len(inp)] == " ")
    check("cut on word boundary (not mid-word)", clean, "")


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach test DB '{TEST_DB}': {exc}")
        return

    test_audio_returns_wav_with_voice()
    test_other_students_session_404()
    test_student_message_id_404()
    test_message_from_other_session_404()
    test_groq_failure_503()
    test_tts_body_shape_short_text()
    test_tts_cuts_at_sentence_end_not_midword()
    test_tts_cuts_at_space_when_no_punct()

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
