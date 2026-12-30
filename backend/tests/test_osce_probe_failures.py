"""Examiner questions: "I don't know" needs no AI, and a failed scoring names its reason.

Test database only (MED_TEST_DB, default med_companion_test); every test runs in one
transaction that is rolled back. The AI grader is a fake (FakeModel from
test_osce_ai_grader.py replaces the only network line): no real call is made.
Needs migrations 019, 020 and 021 on the test database.

Run:  .\\.venv\\Scripts\\python.exe tests\\test_osce_probe_failures.py
"""

import json
import logging
import os
import sys

import psycopg

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

import test_osce_ai_grader as g  # noqa: E402  (helpers only; its run() is not called)
from fastapi import HTTPException  # noqa: E402

from app.osce import ai_grader_service as grader  # noqa: E402
from app.osce import probe, probe_service  # noqa: E402
from app.osce import service as osce  # noqa: E402
from app.osce.schemas import FinalReportResponse, ProbeAnswerResponse  # noqa: E402

KEYS = g.PROBE_KEYS
SECRET_ANSWER = "Anterior STEMI zebra-marker-7731 in V1 to V4"
_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")


class LogCapture(logging.Handler):
    """Collects what probe_service and the AI grader write to the server log."""

    def __init__(self):
        super().__init__(level=logging.DEBUG)
        self.lines = []

    def emit(self, record):
        self.lines.append(record.getMessage())

    def __enter__(self):
        for lg in (probe_service.log, grader.log):
            lg.addHandler(self)
        return self

    def __exit__(self, *exc):
        for lg in (probe_service.log, grader.log):
            lg.removeHandler(self)

    @property
    def text(self):
        return "\n".join(self.lines)


def _fail(fn, *args):
    """(status, X-Error-Code, X-Probe-Reason, detail) of the HTTPException, or None."""
    try:
        fn(*args)
    except HTTPException as e:
        h = e.headers or {}
        return e.status_code, h.get("X-Error-Code"), h.get("X-Probe-Reason"), e.detail
    return None


# ------------------------------ pure ------------------------------
def test_dont_know_words():
    yes = ["لا أعلم", "لا أعلم.", "لا اعرف", "ما بعرف", "ما بعرف والله", "مش عارف",
           "مش عارفة", "لا أدري", "I don't know", "I don’t know", "i dont know!",
           "IDK", "No idea", "  ", "", "Sorry, I don't know", "بصراحة لا أعلم"]
    no = ["لا أعلم لكن أظن STEMI", "I don't know, maybe aspirin", "STEMI", "ECG",
          "لا يوجد ST elevation", "not sure but PCI", "aspirin 300 mg"]
    check("whole-answer 'I don't know' in Arabic and English is recognised",
          all(probe.is_dont_know(t) for t in yes), [t for t in yes if not probe.is_dont_know(t)])
    check("an answer with any content is not 'I don't know'",
          not any(probe.is_dont_know(t) for t in no), [t for t in no if probe.is_dont_know(t)])
    kps = [{"key": "kp_a", "label": "Know", "any": ["know"]},
           {"key": "kp_b", "label": "Idea", "any": ["idea"]}]
    out = probe.score_answer("I don't know, no idea", kps)
    check("an answer that only looks like it is still matched normally",
          out["points_hit"] == 2, out)
    out = probe.score_answer("I don't know", kps)
    check("'I don't know' is never matched, even if a rule word is inside it",
          out["points_hit"] == 0 and out["points_total"] == 2
          and [h["key"] for h in out["hits"]] == ["kp_a", "kp_b"], out)


# ------------------------------ "I don't know" ------------------------------
def test_dont_know_needs_no_ai():
    def must_not_run(payload):
        raise AssertionError("the model was called")
    model = g.FakeModel(must_not_run)
    with g.ctx(model) as conn:
        a = g._mk_user(conn, "pf dontknow")
        sid = g._session(conn, a)["session_id"]
        before = g._score(g._submit(sid, a))
        out = g._answer(sid, a, KEYS[0], "لا أعلم")
        ProbeAnswerResponse(**out)
        check("'لا أعلم' is stored and answered at once",
              out["created"] is True and out["dont_know"] is True)
        check("no key point is counted, all of them are listed",
              out["points_hit"] == 0 and out["points_total"] == len(out["hits"]) >= 3
              and all(h["label"] and not h["hit"] for h in out["hits"]), out["hits"])
        check("the model answer and its source come back",
              out["model_answer"].startswith("Anterior ST-elevation") and out["sources"])
        check("nothing went to the AI for this answer", len(model.calls) == 0)

        g._answer(sid, a, KEYS[1], "I don't know")
        g._answer(sid, a, KEYS[2], "")
        check("all three answered with 'I don't know': the review is made without a call",
              grader.run_probe(sid, a) == "ready" and len(model.calls) == 0)
        review = g._reviews(conn, sid, "probe")[0]
        rows = g._items(conn, review["id"])
        check("every key point is 'not met' by rule, with the reason in the row",
              rows and all(r["suggestion"] == "not_met" and r["model_verdict"] is None
                           and r["reason_code"] in ("dont_know", "no_student_text")
                           for r in rows)
              and {r["reason_code"] for r in rows} == {"dont_know", "no_student_text"},
              {r["reason_code"] for r in rows})
        final = osce.get_report(sid, a)
        FinalReportResponse(**final)
        check("report: three answers, each marked dont_know, 0 key points",
              [i["dont_know"] for i in final["probe"]["items"]] == [True, True, True]
              and final["probe"]["points_hit"] == 0)
        check("the official score is unchanged", g._score(final) == before)


def test_dont_know_is_kept_out_of_a_mixed_call():
    model = g.FakeModel(lambda p: [g._res(i["id"], "not_met")
                                   for a in p["answers"] for i in a["items"]])
    with g.ctx(model) as conn:
        a = g._mk_user(conn, "pf mixed")
        sid = g._session(conn, a)["session_id"]
        g._submit(sid, a)
        real = g._answer(sid, a, KEYS[0], SECRET_ANSWER)
        g._answer(sid, a, KEYS[1], "مش عارفة")
        g._answer(sid, a, KEYS[2], "ECG and aspirin")
        check("a real answer is not marked dont_know", real["dont_know"] is False)
        check("one call for the two real answers", grader.run_probe(sid, a) == "ready"
              and len(model.calls) == 1)
        sent = model.calls[0]["payload"]
        check("the 'I don't know' answer is not in what the model reads",
              len(sent["answers"]) == 2
              and "عارف" not in json.dumps(sent, ensure_ascii=False))


# ------------------------------ failures ------------------------------
def test_failed_grader_is_named_and_nothing_is_lost():
    """A fake scorer that fails: 503 with a code, a log line that names the reason and
    carries neither the answer nor the key, and the question stays open."""
    class FakeGraderDown:
        def __init__(self, exc):
            self.exc, self.calls = exc, 0

        def __call__(self, text, key_points):
            self.calls += 1
            raise self.exc

    with g.ctx() as conn:
        a = g._mk_user(conn, "pf down")
        sid = g._session(conn, a)["session_id"]
        g._submit(sid, a)
        real = probe.score_answer
        for exc, reason in ((TimeoutError("slow"), "timeout"),
                            (ValueError("Expecting value: line 1"), "scorer_error")):
            fake = FakeGraderDown(exc)
            probe.score_answer = fake
            try:
                with LogCapture() as logs:
                    got = _fail(g._answer, sid, a, KEYS[0], SECRET_ANSWER)
            finally:
                probe.score_answer = real
            check(f"{reason}: 503 probe_unavailable with the reason in a header",
                  fake.calls == 1 and got is not None
                  and got[:3] == (503, "probe_unavailable", reason), got)
            check(f"{reason}: the message says the text is kept and the question can be skipped",
                  got is not None and "تخطّي" in got[3] and "باقٍ" in got[3], got)
            check(f"{reason}: the log names the reason, the session and the question",
                  reason in logs.text and str(sid) in logs.text and KEYS[0] in logs.text,
                  logs.text)
            check(f"{reason}: the log has neither the answer nor the key",
                  "zebra-marker-7731" not in logs.text and "test-key-not-real" not in logs.text
                  and "STEMI" not in logs.text, logs.text)
        n = conn.execute("SELECT count(*) n FROM public.session_probe_answers "
                         "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        check("nothing was stored by the failed attempts", n == 0, n)
        qs = probe_service.get_probe(sid, a)["questions"]
        check("the question is still open, so it can be answered later",
              [q["answered"] for q in qs] == [False, False, False])
        out = g._answer(sid, a, KEYS[0], SECRET_ANSWER)
        check("the same text is accepted when the scorer works again",
              out["created"] is True and out["answer_text"] == SECRET_ANSWER
              and out["points_hit"] >= 1, out["points_hit"])


def test_missing_migration_is_named():
    """The cause found on the dev database: the code reads a column that a migration
    adds (020, review_flags). Reproduced here by asking for a column that does not
    exist; the request must end as 503 with reason schema_missing, and the log must
    name the column. Last statement of this transaction (it is aborted afterwards)."""
    with g.ctx() as conn:
        a = g._mk_user(conn, "pf schema")
        sid = g._session(conn, a)["session_id"]
        g._submit(sid, a)
        saved = probe.ANSWER_SELECT
        probe.ANSWER_SELECT = saved.replace("a.review_flags", "a.review_flags_not_migrated")
        try:
            with LogCapture() as logs:
                got = _fail(g._answer, sid, a, KEYS[0], SECRET_ANSWER)
        finally:
            probe.ANSWER_SELECT = saved
        check("missing column: 503 probe_unavailable, reason schema_missing",
              got is not None and got[:3] == (503, "probe_unavailable", "schema_missing"), got)
        check("the log names the missing column and points at the migrations",
              "schema_missing" in logs.text and "review_flags_not_migrated" in logs.text
              and "migration" in logs.text and "42703" in logs.text, logs.text)
        check("the log has neither the answer nor the key",
              "zebra-marker-7731" not in logs.text and "test-key-not-real" not in logs.text,
              logs.text)


def test_failure_reasons_pure():
    class Undefined(psycopg.errors.UndefinedTable):
        sqlstate = "42P01"
    r = probe_service.failure_reason
    check("missing table -> schema_missing", r(Undefined("x"))[0] == "schema_missing")
    check("lost connection -> database_unreachable",
          r(psycopg.OperationalError("secret-host refused"))[0] == "database_unreachable"
          and "secret-host" not in r(psycopg.OperationalError("secret-host refused"))[1])
    check("other database error -> database_error, without the database's text",
          r(psycopg.DataError("value zebra too long"))[0] == "database_error"
          and "zebra" not in r(psycopg.DataError("value zebra too long"))[1])
    check("timeout -> timeout", r(TimeoutError())[0] == "timeout")
    check("anything else -> scorer_error with the class name only",
          r(KeyError("zebra")) == ("scorer_error", "KeyError"))


def test_ai_grader_failures_are_named():
    """The AI suggestion runs after the response and never fails an answer; its own
    failures are logged by name: rate limit, timeout, bad JSON, missing key."""
    import io
    import urllib.error

    def raising(exc):
        def _raise(payload):
            raise exc
        return g.FakeModel(_raise)
    cases = [
        ("rate limit", raising(urllib.error.HTTPError("u", 429, "x", {}, io.BytesIO(b""))),
         "rate_limited"),
        ("timeout", raising(TimeoutError("slow")), "timeout"),
        ("bad JSON", g.FakeModel(raw="Sure! All points are met."), "bad_output"),
    ]
    for name, model, code in cases:
        with g.ctx(model) as conn:
            a = g._mk_user(conn, "pf ai " + code)
            sid = g._session(conn, a)["session_id"]
            g._submit(sid, a)
            outs = [g._answer(sid, a, k, SECRET_ANSWER) for k in KEYS]
            with LogCapture() as logs:
                state = grader.run_probe(sid, a)
            check(f"AI {name}: the answers were scored and stored all the same",
                  all(o["created"] for o in outs) and state == "failed")
            check(f"AI {name}: the log names '{code}' without the answer or the key",
                  code in logs.text and "zebra-marker-7731" not in logs.text
                  and "test-key-not-real" not in logs.text, logs.text)
            check(f"AI {name}: the report says 'unavailable' and keeps the answers",
                  osce.get_report(sid, a)["ai_review"]["probe"]["status"] == "unavailable"
                  and len(osce.get_report(sid, a)["probe"]["items"]) == 3)
    with g.ctx() as conn:
        a = g._mk_user(conn, "pf ai nokey")
        sid = g._session(conn, a)["session_id"]
        g._submit(sid, a)
        outs = [g._answer(sid, a, k, SECRET_ANSWER) for k in KEYS]
        g.settings.groq_api_key = None
        with LogCapture() as logs:
            state = grader.run_probe(sid, a)
        check("AI missing key: answers stored, no call, the log says the key is not set",
              all(o["created"] for o in outs) and state is None
              and "GROQ_API_KEY is not set" in logs.text, logs.text)


def run():
    try:
        g._connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{g.TEST_DB}': {exc}"); return
    test_dont_know_words()
    test_failure_reasons_pure()
    test_dont_know_needs_no_ai()
    test_dont_know_is_kept_out_of_a_mixed_call()
    test_failed_grader_is_named_and_nothing_is_lost()
    test_missing_migration_is_named()
    test_ai_grader_failures_are_named()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
