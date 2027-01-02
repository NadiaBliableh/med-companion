"""اختبارات إدخال الطالب الصوتي (OSCE، STT). Groq (Whisper + chat) مُستبدَل.

قاعدة الاختبار المنفصلة فقط. التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_stt.py
"""

import asyncio
import json
import os
import sys
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException, Response
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import service as osce  # noqa: E402
from app.osce import router as osce_router  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED
_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")


def _connect():
    return psycopg.connect(host=settings.db_host, port=settings.db_port,
        dbname=TEST_DB, user=settings.db_user,
        password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)


class FakeChat:
    """بديل _groq_chat: JSON للمصنّف، نص للصياغة."""
    def __init__(self, classifier=None, phrasing="يا دكتور، بوجعني صدري."):
        self.classifier = classifier or {"fact_keys": ["pain_site"], "kind": "fact"}
        self.phrasing = phrasing
    def __call__(self, messages, *, temperature, json_mode, model=None):
        return json.dumps(self.classifier, ensure_ascii=False) if json_mode else self.phrasing


class FakeSTT:
    def __init__(self, text="وين الوجع؟", fail=False):
        self.text, self.fail = text, fail
        self.calls = 0
    def __call__(self, audio, filename, content_type):
        self.calls += 1
        if self.fail:
            raise osce.GroqUnavailable("mock stt failure")
        return self.text


class FakeUpload:
    def __init__(self, data, content_type="audio/webm", filename="a.webm"):
        self._data, self.content_type, self.filename = data, content_type, filename
    async def read(self):
        return self._data


@contextmanager
def ctx(stt, chat=None):
    conn = _connect()
    @contextmanager
    def _shared():
        yield conn
    saved = (seed_mod.get_connection, osce.get_connection,
             osce._groq_transcribe, osce._groq_chat)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._groq_transcribe = stt
    osce._groq_chat = chat or FakeChat()
    try:
        yield conn
    finally:
        (seed_mod.get_connection, osce.get_connection,
         osce._groq_transcribe, osce._groq_chat) = saved
        conn.rollback(); conn.close()


def _mk_student(conn, name):
    uid = conn.execute("INSERT INTO public.users (full_name,email,password_hash,"
        "role) VALUES (%s,%s,'x','student') RETURNING id;",
        (name, f"{name}@test.local")).fetchone()["id"]
    conn.execute("INSERT INTO public.student_profiles (user_id,university,"
                 "study_year,preferred_language) VALUES (%s,'U','year_4','ar');", (uid,))
    return uid


def _case_id(conn):
    seed_mod.seed_case(SEED_FILE)
    return conn.execute("SELECT id FROM public.clinical_cases "
        "WHERE title='Chest pain – Anterior STEMI';").fetchone()["id"]


def _msg_count(conn, sid):
    return conn.execute("SELECT count(*) n FROM public.session_messages "
                        "WHERE session_id=%s;", (sid,)).fetchone()["n"]


# ------------------------------ الاختبارات ------------------------------
def test_speech_saved_with_input_method():
    stt = FakeSTT(text="وين الوجع بالزبط؟")
    with ctx(stt) as conn:
        uid = _mk_student(conn, "sp1")
        sid = osce.create_session(uid, _case_id(conn))["session_id"]
        out = osce.transcribe_and_reply(sid, uid, b"xxxxx", "a.webm", "audio/webm")
        check("returns transcript", out["transcript"] == "وين الوجع بالزبط؟", out["transcript"])
        check("returns reply + patient_message_id",
              out["reply"] and isinstance(out["patient_message_id"], int), out)
        row = conn.execute("SELECT message_text, input_method FROM "
            "public.session_messages WHERE session_id=%s AND speaker='student';",
            (sid,)).fetchone()
        check("student message input_method='speech'", row["input_method"] == "speech",
              row["input_method"])
        check("student message text = transcript",
              row["message_text"] == "وين الوجع بالزبط؟", row["message_text"])


def test_empty_transcript_422_nothing_saved():
    stt = FakeSTT(text="   ")   # شبه فارغ
    with ctx(stt) as conn:
        uid = _mk_student(conn, "sp2")
        sid = osce.create_session(uid, _case_id(conn))["session_id"]
        before = _msg_count(conn, sid)
        code = None
        try:
            osce.transcribe_and_reply(sid, uid, b"x", "a.webm", "audio/webm")
        except HTTPException as e:
            code, detail = e.status_code, e.detail
        check("empty transcript -> 422", code == 422, code)
        check("422 arabic message", detail == "ما سمعتك منيح، عيد كمان مرة", detail)
        check("nothing saved on empty", _msg_count(conn, sid) == before, before)


def test_stt_failure_503_nothing_saved():
    stt = FakeSTT(fail=True)
    with ctx(stt) as conn:
        uid = _mk_student(conn, "sp3")
        sid = osce.create_session(uid, _case_id(conn))["session_id"]
        before = _msg_count(conn, sid)
        code = None
        try:
            osce.transcribe_and_reply(sid, uid, b"x", "a.webm", "audio/webm")
        except HTTPException as e:
            code = e.status_code
        check("STT failure -> 503", code == 503, code)
        check("nothing saved on STT failure", _msg_count(conn, sid) == before, before)


def test_other_student_404():
    stt = FakeSTT()
    with ctx(stt) as conn:
        owner = _mk_student(conn, "owner_s")
        intruder = _mk_student(conn, "intruder_s")
        sid = osce.create_session(owner, _case_id(conn))["session_id"]
        code = None
        try:
            osce.transcribe_and_reply(sid, intruder, b"x", "a.webm", "audio/webm")
        except HTTPException as e:
            code = e.status_code
        check("other student's session -> 404", code == 404, code)
        check("STT not called on 404", stt.calls == 0, stt.calls)


def test_router_413_too_large():
    stt = FakeSTT()
    with ctx(stt) as conn:
        uid = _mk_student(conn, "big")
        sid = osce.create_session(uid, _case_id(conn))["session_id"]
        big = FakeUpload(b"\0" * (25 * 1024 * 1024 + 1), "audio/webm")
        code = None
        try:
            asyncio.run(osce_router.post_audio(
                session_id=sid, response=Response(), file=big, session={"id": uid}))
        except HTTPException as e:
            code = e.status_code
        check("audio > 25MB -> 413", code == 413, code)
        check("STT not called on 413", stt.calls == 0, stt.calls)


def test_router_415_bad_type():
    stt = FakeSTT()
    with ctx(stt) as conn:
        uid = _mk_student(conn, "badtype")
        sid = osce.create_session(uid, _case_id(conn))["session_id"]
        bad = FakeUpload(b"x", "application/x-msdownload", "a.exe")
        code = None
        try:
            asyncio.run(osce_router.post_audio(
                session_id=sid, response=Response(), file=bad, session={"id": uid}))
        except HTTPException as e:
            code = e.status_code
        check("unsupported type -> 415", code == 415, code)


def test_align_path_is_removed():
    """مسار أزمنة الكلمات (/align) كان مطفأً في الصفحة وينادي Groq بلا حدّ: أُزيل
    بمساره ودالتيه ومخطّطيه. تفريغ كلام الطالب (/audio) باقٍ كما هو."""
    from app.main import app  # noqa: PLC0415
    from app.osce import schemas  # noqa: PLC0415
    paths = list(app.openapi()["paths"])
    check("no /align route", not [p for p in paths if p.rstrip("/").endswith("/align")],
          [p for p in paths if "align" in p])
    check("the speech route is still there",
          any(p.endswith("/sessions/{session_id}/audio") for p in paths))
    check("align_audio and _groq_transcribe_words are gone from the service",
          not hasattr(osce, "align_audio") and not hasattr(osce, "_groq_transcribe_words"))
    check("AlignResponse and WordTiming are gone from the schemas",
          not hasattr(schemas, "AlignResponse") and not hasattr(schemas, "WordTiming"))
    check("the unused GROQ_PATIENT_MODEL setting is gone",
          not hasattr(settings, "groq_patient_model")
          and hasattr(settings, "groq_classifier_model"))


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}"); return
    test_speech_saved_with_input_method()
    test_empty_transcript_422_nothing_saved()
    test_stt_failure_503_nothing_saved()
    test_other_student_404()
    test_router_413_too_large()
    test_router_415_bad_type()
    test_align_path_is_removed()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
