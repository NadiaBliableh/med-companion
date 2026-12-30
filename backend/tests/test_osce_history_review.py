"""'What did I forget to ask?' in the station report: API tests.

Test database only (MED_TEST_DB, default med_companion_test); every test runs in one
transaction that is rolled back. No external service is called.

Run:  .\\.venv\\Scripts\\python.exe tests\\test_osce_history_review.py
"""

import glob
import json
import os
import sys
from contextlib import contextmanager

import psycopg
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import history_review  # noqa: E402
from app.osce import service as osce  # noqa: E402
from app.osce.schemas import FinalReportResponse  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEEDS_DIR = os.path.dirname(seed_mod.DEFAULT_SEED)
STEMI_FILE = os.path.join(SEEDS_DIR, "abu_ahmad_stemi.json")
ALL_IDS = [h[0] for h in history_review.HEADINGS]
_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")


def _connect():
    return psycopg.connect(host=settings.db_host, port=settings.db_port,
        dbname=TEST_DB, user=settings.db_user,
        password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)


@contextmanager
def ctx():
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn
    saved = (seed_mod.get_connection, osce.get_connection)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    try:
        yield conn
    finally:
        seed_mod.get_connection, osce.get_connection = saved
        conn.rollback(); conn.close()


def _mk_student(conn, name):
    uid = conn.execute("INSERT INTO public.users (full_name,email,password_hash,"
        "role) VALUES (%s,%s,'x','student') RETURNING id;",
        (name, f"{name}@test.local")).fetchone()["id"]
    conn.execute("INSERT INTO public.student_profiles (user_id,university,"
                 "study_year,preferred_language) VALUES (%s,'U','year_4','ar');", (uid,))
    return uid


def _ask(conn, sid, seq, keys, speaker="student"):
    conn.execute("INSERT INTO public.session_messages (session_id,speaker,"
        "message_text,input_method,sequence_number,matched_fact_keys) "
        "VALUES (%s,%s,'q','text',%s,%s);", (sid, speaker, seq, keys))


def _by_id(block):
    return {h["id"]: h["asked"] for h in block["headings"]}


SUBMIT = {"proposed_diagnosis": "Anterior STEMI"}


# ------------------------------ pure part ------------------------------
def test_pure_headings():
    facts = [("presenting_history", "pain_site"), ("social_history", "home_family"),
             ("social_history", "smoking"), ("other", "identity_name"),
             ("other", "ideas_concerns_expectations"), ("surgical_history", "previous_surgery")]
    got = history_review.headings_for(facts, {"smoking", "identity_name"})
    check("pure: only headings the case has facts for, in history order",
          [h["id"] for h in got] == ["presenting_complaint", "past_history", "lifestyle",
                                     "home_life", "ideas_concerns"], [h["id"] for h in got])
    d = {h["id"]: h["asked"] for h in got}
    check("pure: smoking counts for lifestyle, not for home life",
          d["lifestyle"] is True and d["home_life"] is False, d)
    check("pure: the patient's name is not a heading and does not mark one asked",
          d["ideas_concerns"] is False and d["presenting_complaint"] is False, d)
    check("pure: no facts -> no headings", history_review.headings_for([], {"x"}) == [])
    check("pure: heading ids are unique", len(set(ALL_IDS)) == len(ALL_IDS) == 9)


def test_every_case_file():
    """Every case gives at least the complaint, home life and concerns headings; every
    fact lands under at most one heading."""
    bad, n = [], 0
    for path in sorted(glob.glob(os.path.join(SEEDS_DIR, "*.json"))):
        case = json.load(open(path, encoding="utf-8"))
        facts = [(f["category"], f["fact_key"]) for f in case["facts"]]
        n += 1
        ids = [h["id"] for h in history_review.headings_for(facts, set())]
        if not {"presenting_complaint", "home_life", "ideas_concerns"} <= set(ids):
            bad.append((os.path.basename(path), ids))
        for c, k in facts:
            hits = [r[0] for r in history_review.HEADINGS if history_review._belongs(r, c, k)]
            if len(hits) > 1:
                bad.append((os.path.basename(path), k, hits))
    check(f"all {n} case files: complaint, home life and concerns are present; no fact under two headings",
          n >= 16 and not bad, bad)


# ------------------------------ with the database ------------------------------
def test_practice_after_submission():
    with ctx() as conn:
        a = _mk_student(conn, "hr_a")
        sid = osce.create_session(a, seed_mod.seed_case(STEMI_FILE)[0], "practice")["session_id"]
        _ask(conn, sid, 2, ["pain_site", "pain_onset"])
        _ask(conn, sid, 3, ["drug_allergy", "smoking"])
        _ask(conn, sid, 4, ["home_family"], speaker="patient")      # not a student message
        before = osce.get_live_score(sid, a)
        check("before submission: the live score carries nothing about it",
              "history_review" not in json.dumps(before, default=str))
        check("before submission: no block", history_review.report_block(conn, sid) is None)

        rep = osce.submit_session(sid, a, SUBMIT)
        FinalReportResponse(**rep)
        d = _by_id(rep["history_review"])
        check("STEMI case: eight headings (no surgical-only heading is invented)",
              list(d) == ["presenting_complaint", "associated_symptoms", "past_history",
                          "medications", "allergies", "family_history", "lifestyle",
                          "home_life", "ideas_concerns"], list(d))
        check("asked: complaint, allergies, lifestyle",
              d["presenting_complaint"] and d["allergies"] and d["lifestyle"], d)
        check("not asked: associated, past, medication, family, home, concerns",
              not any(d[k] for k in ("associated_symptoms", "past_history", "medications",
                                     "family_history", "home_life", "ideas_concerns")), d)
        check("a patient message never marks a heading asked", d["home_life"] is False)
        text = json.dumps(rep["history_review"], ensure_ascii=False)
        check("the block carries ids and flags only (no fact, answer or diagnosis)",
              all(set(h) == {"id", "asked"} for h in rep["history_review"]["headings"])
              and "أبو" not in text and "STEMI" not in text and "pain_site" not in text, text)
        check("stored report says the same",
              osce.get_report(sid, a)["history_review"] == rep["history_review"])


def test_no_change_to_marks():
    """Same session data with and without the questions that only this feature reads
    (home life, concerns): the score, pass mark, criticals and stored items are equal."""
    with ctx() as conn:
        a = _mk_student(conn, "hr_b")
        case_id = seed_mod.seed_case(STEMI_FILE)[0]

        def run(extra):
            sid = osce.create_session(a, case_id, "practice")["session_id"]
            _ask(conn, sid, 2, ["pain_site", "drug_allergy"])
            if extra:
                _ask(conn, sid, 3, ["home_family", "ideas_concerns_expectations"])
            rep = osce.submit_session(sid, a, SUBMIT)
            rows = conn.execute(
                "SELECT ri.criterion_key, ei.awarded_score, ei.rationale "
                "FROM public.evaluation_items ei JOIN public.rubric_items ri "
                "ON ri.id = ei.rubric_item_id WHERE ei.evaluation_id = %s "
                "ORDER BY ri.criterion_key;", (rep["evaluation_id"],)).fetchall()
            return rep, [(r["criterion_key"], float(r["awarded_score"]), r["rationale"]) for r in rows]

        r1, items1 = run(False)
        r2, items2 = run(True)
        same = all(r1[k] == r2[k] for k in ("current_score", "max_possible", "total",
                                            "pass_mark", "passed", "critical_failed", "domains"))
        check("score, pass mark, criticals and section totals are unchanged", same)
        check("stored evaluation items are unchanged", items1 == items2 and len(items1) > 20, len(items1))
        check("only the feedback differs",
              _by_id(r1["history_review"])["home_life"] is False
              and _by_id(r2["history_review"])["home_life"] is True
              and _by_id(r2["history_review"])["ideas_concerns"] is True)
        without = {k: v for k, v in r2.items() if k != "history_review"}
        check("the report without the block is still a valid report",
              FinalReportResponse(**without).history_review is None)


def test_exam_mode():
    with ctx() as conn:
        a = _mk_student(conn, "hr_c")
        sid = osce.create_session(a, seed_mod.seed_case(STEMI_FILE)[0], "exam")["session_id"]
        _ask(conn, sid, 2, ["pain_site"])
        check("exam, before submission: no block", history_review.report_block(conn, sid) is None)
        rep = osce.submit_session(sid, a, SUBMIT)
        check("exam report: no block", rep["history_review"] is None)
        check("stored exam report: no block", osce.get_report(sid, a)["history_review"] is None)


def test_shared_session():
    with ctx() as conn:
        a, b = _mk_student(conn, "hr_d"), _mk_student(conn, "hr_e")
        made = osce.create_session(a, seed_mod.seed_case(STEMI_FILE)[0], "practice")
        sid = made["session_id"]
        osce.join_session(b, made["join_code"])
        _ask(conn, sid, 2, ["family_history_cvd"])
        osce.submit_session(sid, a, SUBMIT)
        check("shared session: the member's report has the same headings",
              _by_id(osce.get_report(sid, b)["history_review"])["family_history"] is True)


def run():
    test_pure_headings()
    test_every_case_file()
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP database tests: cannot reach '{TEST_DB}': {exc}"); return
    test_practice_after_submission()
    test_no_change_to_marks()
    test_exam_mode()
    test_shared_session()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
