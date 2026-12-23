"""Post-Encounter Probe: API tests (examiner's questions after submit).

Test database only (MED_TEST_DB, default med_companion_test); every test runs in one
transaction that is rolled back. Groq (speech-to-text, text-to-speech) is replaced.
Needs migrations 019 and 020 on the test database.

Run:  .\\.venv\\Scripts\\python.exe tests\\test_osce_probe.py
"""

import asyncio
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
from app.osce import probe, probe_service  # noqa: E402
from app.osce import router as osce_router  # noqa: E402
from app.osce import service as osce  # noqa: E402
from app.osce.schemas import (FinalReportResponse, ProbeAnswerRequest,  # noqa: E402
                              ProbeAnswerResponse, ProbeFlagRequest, ProbeFlagResponse,
                              ProbeResponse)
from pydantic import ValidationError  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEEDS_DIR = os.path.dirname(seed_mod.DEFAULT_SEED)
SEED_FILE = seed_mod.DEFAULT_SEED
NO_PROBE_FILE = os.path.join(SEEDS_DIR, "dana_anaphylaxis.json")   # a case without the block
WAV = b"RIFF\x00\x00\x00\x00WAVEfake-audio"
KEYS = ["pep_dx_evidence", "pep_inv_priority", "pep_mx_immediate"]
GOOD_DX = "Anterior STEMI: ST elevation in V1-V4, reciprocal changes, LAD territory"
_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")


def _connect():
    return psycopg.connect(host=settings.db_host, port=settings.db_port,
        dbname=TEST_DB, user=settings.db_user,
        password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)


class FakeTTS:
    def __init__(self, fail=False):
        self.calls, self.fail = [], fail

    def __call__(self, text, *, voice):
        self.calls.append({"text": text, "voice": voice})
        if self.fail:
            raise osce.GroqUnavailable("mock tts failure")
        return WAV


class FakeSTT:
    def __init__(self, text="احتشاء أمامي", fail=False):
        self.text, self.fail, self.calls, self.prompts = text, fail, 0, []

    def __call__(self, audio, filename, content_type, prompt=None):
        self.calls += 1
        self.prompts.append(prompt)
        if self.fail:
            raise osce.GroqUnavailable("mock stt failure")
        return self.text


class FakeUpload:
    def __init__(self, data, content_type="audio/webm", filename="a.webm"):
        self._data, self.content_type, self.filename = data, content_type, filename

    async def read(self):
        return self._data


@contextmanager
def ctx(stt=None, tts=None, limit=None):
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn
    saved = (seed_mod.get_connection, osce.get_connection, osce._groq_transcribe,
             osce._groq_tts, settings.probe_transcribe_max_per_hour)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._groq_transcribe = stt or FakeSTT()
    osce._groq_tts = tts or FakeTTS()
    if limit is not None:
        settings.probe_transcribe_max_per_hour = limit
    try:
        yield conn
    finally:
        (seed_mod.get_connection, osce.get_connection, osce._groq_transcribe,
         osce._groq_tts, settings.probe_transcribe_max_per_hour) = saved
        conn.rollback(); conn.close()


def _mk_student(conn, name):
    uid = conn.execute("INSERT INTO public.users (full_name,email,password_hash,"
        "role) VALUES (%s,%s,'x','student') RETURNING id;",
        (name, f"{name}@test.local")).fetchone()["id"]
    conn.execute("INSERT INTO public.student_profiles (user_id,university,"
                 "study_year,preferred_language) VALUES (%s,'U','year_4','ar');", (uid,))
    return uid


def _case_id(conn, path=SEED_FILE):
    return seed_mod.seed_case(path)[0]


def _submitted(conn, uid, mode="practice", path=SEED_FILE):
    """A submitted session of the STEMI case. Returns (session_id, submit report)."""
    sid = osce.create_session(uid, _case_id(conn, path), mode)["session_id"]
    rep = osce.submit_session(sid, uid, {"proposed_diagnosis": "Anterior STEMI"})
    return sid, rep


def _code(fn, *args, **kw):
    try:
        fn(*args, **kw)
    except HTTPException as e:
        return e.status_code, (e.headers or {}).get("X-Error-Code")
    return None, None


def _answer(sid, uid, key, text, **extra):
    return probe_service.submit_answer(sid, uid, {
        "question_key": key, "answer_text": text, "input_method": "text", **extra})


# ------------------------------ tests ------------------------------
def test_guards():
    with ctx() as conn:
        a, b = _mk_student(conn, "pg_a"), _mk_student(conn, "pg_b")
        cid = _case_id(conn)
        live = osce.create_session(a, cid)["session_id"]
        check("session still in progress -> 409",
              _code(probe_service.get_probe, live, a)[0] == 409)
        check("answer while in progress -> 409",
              _code(_answer, live, a, KEYS[0], "x")[0] == 409)
        n = conn.execute("SELECT count(*) n FROM public.session_probe_answers "
                         "WHERE session_id=%s;", (live,)).fetchone()["n"]
        check("nothing stored for an active session", n == 0, n)

        sid, _ = _submitted(conn, a)
        check("not a participant -> 404", _code(probe_service.get_probe, sid, b)[0] == 404)
        check("not a participant cannot answer -> 404",
              _code(_answer, sid, b, KEYS[0], "x")[0] == 404)
        check("not a participant gets no audio -> 404",
              _code(probe_service.question_audio, sid, b, KEYS[0])[0] == 404)
        check("unknown question -> 404", _code(_answer, sid, a, "pep_nope", "x")[0] == 404)
        check("unknown session -> 404", _code(probe_service.get_probe, 0, a)[0] == 404)

        exam, rep = _submitted(conn, a, mode="exam")
        check("exam mode -> 409 probe_practice_only",
              _code(probe_service.get_probe, exam, a) == (409, "probe_practice_only"))
        check("exam report: probe not available", rep["probe_available"] is False)
        check("exam mode cannot answer -> 409",
              _code(_answer, exam, a, KEYS[0], "x")[0] == 409)

        other, rep2 = _submitted(conn, a, path=NO_PROBE_FILE)
        check("case without questions -> 404",
              _code(probe_service.get_probe, other, a)[0] == 404)
        check("case without questions: report says not available",
              rep2["probe_available"] is False and rep2["probe"] is None)


def test_questions_hide_answers():
    with ctx() as conn:
        a = _mk_student(conn, "pq_a")
        sid, rep = _submitted(conn, a)
        check("submit report: probe available, no answers yet",
              rep["probe_available"] is True and rep["probe"] is None)
        out = probe_service.get_probe(sid, a)
        ProbeResponse(**out)
        check("three questions in file order", [q["key"] for q in out["questions"]] == KEYS,
              [q["key"] for q in out["questions"]])
        check("examiner avatar = female_mid (not the patient's male_mid)",
              out["examiner_avatar"] == "female_mid", out["examiner_avatar"])
        check("45 seconds per question", out["seconds_per_question"] == 45)
        check("questions carry prompts and nothing else", all(
            set(q) == {"key", "order", "domain", "prompt_ar", "prompt_en", "answered"}
            and q["prompt_ar"] and not q["answered"] for q in out["questions"]))
        blob = str(out).lower()
        check("no key points or model answer before answering",
              "key_points" not in blob and "model_answer" not in blob
              and "left anterior descending" not in blob and "aspirin" not in blob)


def test_answer_scored_and_idempotent():
    with ctx() as conn:
        a = _mk_student(conn, "pa_a")
        sid, rep = _submitted(conn, a)
        before = (rep["current_score"], rep["total"], rep["pass_mark"], rep["passed"],
                  rep["critical_failed"])
        ev_rows = conn.execute("SELECT count(*) n FROM public.evaluation_items "
                               "WHERE session_id=%s;", (sid,)).fetchone()["n"]

        out = _answer(sid, a, KEYS[0], GOOD_DX, answer_seconds=20,
                      client_answer_id="11111111-2222-3333-4444-555555555555")
        ProbeAnswerResponse(**out)
        check("first answer is created", out["created"] is True)
        check("4 of 4 key points", (out["points_hit"], out["points_total"]) == (4, 4), out["hits"])
        check("hits carry key, label and hit",
              all(set(h) == {"key", "label", "hit"} and h["label"] for h in out["hits"]))
        check("model answer and sources returned after answering",
              out["model_answer"].startswith("Anterior ST-elevation")
              and out["sources"] and out["sources"][0]["url"].startswith("https://litfl.com/"))

        again = _answer(sid, a, KEYS[0], "completely different answer")
        check("second answer to the same question is not stored",
              again["created"] is False and again["answer_text"] == GOOD_DX
              and again["points_hit"] == 4, again)
        n = conn.execute("SELECT count(*) n FROM public.session_probe_answers "
                         "WHERE session_id=%s AND student_id=%s;", (sid, a)).fetchone()["n"]
        check("one row per question", n == 1, n)

        late = _answer(sid, a, KEYS[1], "", timed_out=True)
        check("empty timed-out answer: stored with 0 hits",
              late["created"] and late["points_hit"] == 0 and late["points_total"] == 4
              and late["timed_out"] is True, late)

        spoken = probe_service.submit_answer(sid, a, {
            "question_key": KEYS[2], "answer_text": "أسبرين وقسطرة فورية",
            "input_method": "speech", "transcript_raw": "اسبرين و قصطرة فورية"})
        row = conn.execute(
            "SELECT a.input_method, a.transcript_raw, a.answer_text "
            "FROM public.session_probe_answers a JOIN public.case_probe_questions q "
            "ON q.id=a.question_id WHERE a.session_id=%s AND q.question_key=%s;",
            (sid, KEYS[2])).fetchone()
        check("speech answer keeps the raw transcript beside the edited text",
              row["input_method"] == "speech" and row["transcript_raw"] == "اسبرين و قصطرة فورية"
              and row["answer_text"] == "أسبرين وقسطرة فورية" and spoken["points_hit"] == 2, row)

        check("questions now marked answered",
              all(q["answered"] for q in probe_service.get_probe(sid, a)["questions"]))

        final = osce.get_report(sid, a)
        FinalReportResponse(**final)
        after = (final["current_score"], final["total"], final["pass_mark"],
                 final["passed"], final["critical_failed"])
        check("automatic score, pass mark and result unchanged by the probe",
              before == after, (before, after))
        ev_after = conn.execute("SELECT count(*) n FROM public.evaluation_items "
                                "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        ev_count = conn.execute("SELECT count(*) n FROM public.session_evaluations "
                                "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        check("evaluation rows untouched", ev_rows == ev_after and ev_count == 1,
              (ev_rows, ev_after, ev_count))
        p = final["probe"]
        check("report has the probe section: 6 of 13",
              p and (p["points_hit"], p["points_total"]) == (6, 13)
              and [i["question_key"] for i in p["items"]] == KEYS, p and p["points_hit"])
        check("report items carry answer, hits, model answer and source",
              p["items"][0]["answer_text"] == GOOD_DX and p["items"][0]["model_answer"]
              and p["items"][0]["sources"] and len(p["items"][0]["hits"]) == 4)


def test_old_answer_survives_content_edit():
    with ctx() as conn:
        a = _mk_student(conn, "pe_a")
        sid, _ = _submitted(conn, a)
        _answer(sid, a, KEYS[0], GOOD_DX)
        conn.execute("UPDATE public.case_probe_questions SET key_points='[]'::jsonb "
                     "WHERE question_key=%s;", (KEYS[0],))
        p = osce.get_report(sid, a)["probe"]
        check("stored hits are a snapshot (later content edits do not change them)",
              p["items"][0]["points_hit"] == 4 and len(p["items"][0]["hits"]) == 4)


def test_shared_session_each_alone():
    with ctx() as conn:
        a, b = _mk_student(conn, "ps_a"), _mk_student(conn, "ps_b")
        made = osce.create_session(a, _case_id(conn))
        sid = made["session_id"]
        osce.join_session(b, made["join_code"])
        osce.submit_session(sid, a, {})
        _answer(sid, a, KEYS[0], GOOD_DX)
        check("teammate's report has no probe answers yet",
              osce.get_report(sid, b)["probe"] is None)
        check("teammate still sees the question as unanswered",
              not probe_service.get_probe(sid, b)["questions"][0]["answered"])
        mine = _answer(sid, b, KEYS[0], "لا أعرف")
        check("teammate answers the same question alone",
              mine["created"] and mine["points_hit"] == 0)
        pa, pb = osce.get_report(sid, a)["probe"], osce.get_report(sid, b)["probe"]
        check("each report shows its owner's answers only",
              pa["items"][0]["answer_text"] == GOOD_DX and pa["points_hit"] == 4
              and pb["items"][0]["answer_text"] == "لا أعرف" and pb["points_hit"] == 0)


def test_examiner_voice():
    tts = FakeTTS()
    with ctx(tts=tts) as conn:
        a = _mk_student(conn, "pv_a")
        sid, _ = _submitted(conn, a)
        audio = probe_service.question_audio(sid, a, KEYS[0])
        prompt = conn.execute("SELECT prompt_ar FROM public.case_probe_questions "
                              "WHERE question_key=%s ORDER BY id DESC LIMIT 1;",
                              (KEYS[0],)).fetchone()["prompt_ar"]
        check("examiner audio is WAV", audio == WAV)
        check("speaks the question in the examiner avatar's voice (female_mid -> lulwa)",
              tts.calls == [{"text": prompt, "voice": "lulwa"}], tts.calls)
        probe_service.question_audio(sid, a, KEYS[0])
        check("generated once per question (cached)", len(tts.calls) == 1, len(tts.calls))
        resp = osce_router.read_probe_audio(sid, KEYS[0], session={"id": a})
        check("router returns audio/wav, no-store",
              resp.media_type == "audio/wav" and resp.headers["cache-control"] == "no-store")
        check("unknown question audio -> 404",
              _code(probe_service.question_audio, sid, a, "pep_nope")[0] == 404)
    bad = FakeTTS(fail=True)
    with ctx(tts=bad) as conn:
        a = _mk_student(conn, "pv_b")
        sid, _ = _submitted(conn, a)
        check("voice service down -> 503",
              _code(probe_service.question_audio, sid, a, KEYS[1])[0] == 503)


def test_transcribe():
    stt = FakeSTT(text="  احتشاء أمامي والشريان LAD  ")
    with ctx(stt=stt, limit=2) as conn:
        a = _mk_student(conn, "pt_a")
        sid, _ = _submitted(conn, a)
        msgs = conn.execute("SELECT count(*) n FROM public.session_messages "
                            "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        out = probe_service.transcribe(sid, a, b"xxxxx", "a.webm", "audio/webm")
        check("returns the trimmed transcript only",
              out == {"transcript": "احتشاء أمامي والشريان LAD"}, out)
        after = conn.execute("SELECT count(*) n FROM public.session_messages "
                             "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        answers = conn.execute("SELECT count(*) n FROM public.session_probe_answers "
                               "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        check("transcription stores nothing (no message, no answer)",
              msgs == after and answers == 0, (msgs, after, answers))
        probe_service.transcribe(sid, a, b"xxxxx", "a.webm", "audio/webm")
        code, err = _code(probe_service.transcribe, sid, a, b"xxxxx", "a.webm", "audio/webm")
        check("third recording in the hour -> 429 probe_rate_limited",
              (code, err) == (429, "probe_rate_limited"), (code, err))
        check("speech service not called once limited", stt.calls == 2, stt.calls)

    with ctx(stt=FakeSTT(text=" ")) as conn:
        a = _mk_student(conn, "pt_b")
        sid, _ = _submitted(conn, a)
        check("empty transcript -> 422",
              _code(probe_service.transcribe, sid, a, b"x", "a.webm", "audio/webm")[0] == 422)
    with ctx(stt=FakeSTT(fail=True)) as conn:
        a = _mk_student(conn, "pt_c")
        sid, _ = _submitted(conn, a)
        check("speech service down -> 503",
              _code(probe_service.transcribe, sid, a, b"x", "a.webm", "audio/webm")[0] == 503)

    stt2 = FakeSTT()
    with ctx(stt=stt2) as conn:
        a = _mk_student(conn, "pt_d")
        live = osce.create_session(a, _case_id(conn))["session_id"]
        check("transcribe on an active session -> 409, speech service not called",
              _code(probe_service.transcribe, live, a, b"x", "a.webm", "audio/webm")[0] == 409
              and stt2.calls == 0)
        sid, _ = _submitted(conn, a)

        def route(upload):
            try:
                asyncio.run(osce_router.post_probe_transcribe(
                    session_id=sid, response=Response(), file=upload, session={"id": a}))
            except HTTPException as e:
                return e.status_code
            return 200
        check("router: audio > 25 MB -> 413",
              route(FakeUpload(b"\0" * (25 * 1024 * 1024 + 1))) == 413)
        check("router: unsupported type -> 415",
              route(FakeUpload(b"x", "application/pdf")) == 415)
        check("router: good upload -> 200", route(FakeUpload(b"xxxx")) == 200)

    stt3 = FakeSTT(text="ستيمي")
    with ctx(stt=stt3) as conn:
        a = _mk_student(conn, "pt_e")
        sid, _ = _submitted(conn, a)
        probe_service.transcribe(sid, a, b"xxxx", "a.webm", "audio/webm")
        probe_service.transcribe(sid, a, b"xxxx", "a.webm", "audio/webm", "pep_mx_immediate")
        check("no question key: Whisper keeps the default prompt (None passed)",
              stt3.prompts[0] is None, stt3.prompts[0])
        p = stt3.prompts[1] or ""
        check("question key: Whisper prompt has that question's English terms",
              p.startswith(probe.STT_PROMPT_LEAD)
              and all(t in p for t in ("aspirin", "PCI", "GTN", "morphine")), p)
        check("Whisper prompt holds no key or token",
              not any(x in p for x in ("gsk_", "Bearer", "api_key")))
        code = _code(probe_service.transcribe, sid, a, b"x", "a.webm", "audio/webm", "nope")[0]
        check("unknown question key -> 404, speech service not called",
              code == 404 and stt3.calls == 2, (code, stt3.calls))

        def route_q(qk):
            try:
                asyncio.run(osce_router.post_probe_transcribe(
                    session_id=sid, response=Response(), file=FakeUpload(b"xxxx"),
                    question_key=qk, session={"id": a}))
            except HTTPException as e:
                return e.status_code
            return 200
        check("router passes the question key on to Whisper",
              route_q("pep_dx_evidence") == 200 and "STEMI" in (stt3.prompts[-1] or ""),
              stt3.prompts[-1])


def test_flag_said_otherwise():
    with ctx() as conn:
        a = _mk_student(conn, "pf_a")
        b = _mk_student(conn, "pf_b")
        sid, rep = _submitted(conn, a)
        out = _answer(sid, a, KEYS[0], "STEMI with LAD involvement")
        missed = [h["key"] for h in out["hits"] if not h["hit"]]
        got = [h["key"] for h in out["hits"] if h["hit"]]
        check("setup: some key points missed", missed and got, out["hits"])
        check("fresh answer has no flags", out["flagged_keys"] == [])
        before = (out["points_hit"], out["hits"])

        f = probe_service.flag_key_point(sid, a, KEYS[0], missed[0])
        ProbeFlagResponse(**f)
        check("flag stored (created, listed)",
              f["created"] is True and f["flagged_keys"] == [missed[0]], f)
        row = conn.execute(
            "SELECT a.review_flags, a.points_hit, a.hits FROM public.session_probe_answers a "
            "JOIN public.case_probe_questions q ON q.id=a.question_id "
            "WHERE a.session_id=%s AND a.student_id=%s AND q.question_key=%s;",
            (sid, a, KEYS[0])).fetchone()
        flag = row["review_flags"][0]
        check("flag row holds key point key + the student's text + time",
              flag["key"] == missed[0] and flag["text"] == "STEMI with LAD involvement"
              and flag["flagged_at"].endswith("Z") and len(row["review_flags"]) == 1, flag)
        check("no score change on the answer (points and hits unchanged)",
              (row["points_hit"], row["hits"]) == before)

        again = probe_service.flag_key_point(sid, a, KEYS[0], missed[0])
        n = len(conn.execute(
            "SELECT a.review_flags FROM public.session_probe_answers a WHERE a.session_id=%s "
            "AND a.student_id=%s AND jsonb_array_length(a.review_flags) > 0;",
            (sid, a)).fetchone()["review_flags"])
        check("idempotent: second flag of the same point -> created False, one entry",
              again["created"] is False and again["flagged_keys"] == [missed[0]] and n == 1,
              (again, n))
        if len(missed) > 1:
            two = probe_service.flag_key_point(sid, a, KEYS[0], missed[1])
            check("a second missed point is added beside the first",
                  two["created"] and two["flagged_keys"] == missed[:2], two)

        check("flag on a counted (✓) key point -> 409",
              _code(probe_service.flag_key_point, sid, a, KEYS[0], got[0])[0] == 409)
        check("unknown key point -> 404",
              _code(probe_service.flag_key_point, sid, a, KEYS[0], "kp_nope")[0] == 404)
        check("question not answered yet -> 404",
              _code(probe_service.flag_key_point, sid, a, KEYS[1], "kp_ecg_first")[0] == 404)
        check("owner only: another student -> 404",
              _code(probe_service.flag_key_point, sid, b, KEYS[0], missed[0])[0] == 404)

        final = osce.get_report(sid, a)
        FinalReportResponse(**final)
        check("report shows the flag on the item",
              final["probe"]["items"][0]["flagged_keys"][0] == missed[0])
        check("automatic score unchanged by flags",
              (final["current_score"], final["passed"], final["pass_mark"])
              == (rep["current_score"], rep["passed"], rep["pass_mark"]))
        resubmit = _answer(sid, a, KEYS[0], "other")
        check("answer view after flagging still carries the flags",
              resubmit["created"] is False and resubmit["flagged_keys"][0] == missed[0])

        r = Response()
        via = osce_router.post_probe_flag(
            session_id=sid, question_key=KEYS[0],
            body=ProbeFlagRequest(key_point=missed[0]), response=r, session={"id": a})
        check("router: flag endpoint works, no-store",
              via["created"] is False and r.headers.get("Cache-Control") == "no-store")

    with ctx() as conn:
        a = _mk_student(conn, "pf_c")
        live = osce.create_session(a, _case_id(conn))["session_id"]
        check("flag on an active (not submitted) session -> 409",
              _code(probe_service.flag_key_point, live, a, KEYS[0], "kp_mi")[0] == 409)

    def bad(**kw):
        try:
            ProbeFlagRequest(**kw)
        except ValidationError:
            return True
        return False
    check("flag request: bad key point rejected",
          bad(key_point="KP-MI!") and bad(key_point="") and bad(key_point="kp_mi", extra=1))
    check("flag request: good key point accepted", not bad(key_point="kp_mi"))


def test_request_schema():
    def bad(**kw):
        try:
            ProbeAnswerRequest(**{"question_key": "pep_dx_evidence", **kw})
        except ValidationError:
            return True
        return False
    check("answer longer than 1500 characters is rejected", bad(answer_text="x" * 1501))
    check("unknown input method is rejected", bad(input_method="telepathy"))
    check("unknown field is rejected", bad(points_hit=4))
    check("bad client_answer_id is rejected", bad(client_answer_id="not-a-uuid"))
    check("plain typed answer is accepted", not bad(answer_text="STEMI"))


def test_reseed_retires_answered_question():
    import copy
    import json
    import tempfile
    with ctx() as conn:
        a = _mk_student(conn, "pr_a")
        sid, _ = _submitted(conn, a)
        _answer(sid, a, KEYS[0], GOOD_DX)
        with open(SEED_FILE, "r", encoding="utf-8") as f:
            data = json.load(f)
        vid = conn.execute("SELECT case_version_id v FROM public.osce_sessions "
                           "WHERE id=%s;", (sid,)).fetchone()["v"]

        def seed(d):
            fd, path = tempfile.mkstemp(suffix=".json")
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(d, f, ensure_ascii=False)
            try:
                seed_mod.seed_case(path)
            finally:
                os.remove(path)

        def rows():
            return {r["question_key"]: r["retired_at"] for r in conn.execute(
                "SELECT question_key, retired_at FROM public.case_probe_questions "
                "WHERE case_version_id=%s;", (vid,)).fetchall()}

        seed(data)
        check("reseeding the same file changes nothing (3 active questions)",
              sorted(rows()) == sorted(KEYS) and not any(rows().values()), rows())

        gone = copy.deepcopy(data)
        del gone["post_encounter"]
        seed(gone)
        r = rows()
        check("block removed: answered question retired, unanswered ones deleted",
              list(r) == [KEYS[0]] and r[KEYS[0]] is not None, r)
        ps = conn.execute("SELECT probe_settings p FROM public.case_versions WHERE id=%s;",
                          (vid,)).fetchone()["p"]
        check("block removed: probe_settings cleared", ps is None, ps)
        check("old report still shows the answered question",
              osce.get_report(sid, a)["probe"]["items"][0]["question_key"] == KEYS[0])
        check("no active questions: probe no longer offered -> 404",
              _code(probe_service.get_probe, sid, a)[0] == 404
              and osce.get_report(sid, a)["probe_available"] is False)

        seed(data)
        r = rows()
        check("block back: three active questions again, the old one un-retired",
              sorted(r) == sorted(KEYS) and not any(r.values()), r)


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}"); return
    test_guards()
    test_questions_hide_answers()
    test_answer_scored_and_idempotent()
    test_old_answer_survives_content_edit()
    test_shared_session_each_alone()
    test_examiner_voice()
    test_transcribe()
    test_flag_said_otherwise()
    test_request_schema()
    test_reseed_retires_answered_question()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
