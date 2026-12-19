"""اختبارات التسليم والتقييم النهائي (OSCE phase 3, step C).

قاعدة الاختبار المنفصلة فقط. ساعة متحكَّم بها عبر osce._now. لا Groq.
التشغيل:  .\\.venv\\Scripts\\python.exe tests\\test_osce_submit.py
"""

import math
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
from app.osce.scoring import evaluate, final_result  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED
T0 = datetime(2026, 1, 1, 12, 0, 0, tzinfo=timezone.utc)
def ts(sec): return T0 + timedelta(seconds=sec)

QUESTION_FACTS = [
    "pain_site", "pain_onset", "pain_character", "pain_radiation",
    "nausea_vomiting_breathlessness", "sweating", "pain_time_course",
    "pain_exacerbating_relieving", "pain_severity", "previous_episodes",
    "past_medical_history", "current_medications", "family_history_cvd",
    "smoking", "alcohol_drugs", "back_pain_tearing",
    "pleuritic_pain_cough_fever", "leg_swelling_travel", "drug_allergy",
]
FINDINGS = [
    "heart_rate", "blood_pressure", "respiratory_rate", "oxygen_saturation",
    "temperature", "bp_both_arms", "general_inspection", "jvp", "ankle_oedema", "calves", "hs_troponin_0h",
    "hs_troponin_repeat", "fbc", "u_and_e", "blood_glucose", "lipid_profile",
    "chest_xray", "cardiac_monitoring", "ecg_12_lead",
]
GOOD_SUBMISSION = {
    "proposed_diagnosis": "Anterior STEMI",
    "diagnostic_reasoning": "ST elevation in V1-V4 (anterior). Culprit LAD.",
    "differential_diagnosis": "pericarditis, PE, aortic dissection",
    "management_plan": "aspirin, atorvastatin statin, bisoprolol beta blocker, "
                       "ramipril ACE, dual antiplatelet, stop smoking",
}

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
def ctx(now=T0):
    conn = _connect()
    @contextmanager
    def _shared():
        yield conn
    s_o, o_o, n_o = seed_mod.get_connection, osce.get_connection, osce._now
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._now = lambda: now() if callable(now) else now
    try:
        yield conn
    finally:
        seed_mod.get_connection = s_o
        osce.get_connection = o_o
        osce._now = n_o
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


def _good_run(conn, sid, cvid, aspirin_at=ts(200)):
    """يُدخل جلسة شبه مثالية: كل الأسئلة، كل الفحوصات، تدخّلات صحيحة بترتيب سليم."""
    conn.execute("UPDATE public.osce_sessions SET started_at=%s WHERE id=%s;",
                 (T0, sid))
    conn.execute("INSERT INTO public.session_messages (session_id,speaker,"
        "message_text,input_method,sequence_number,matched_fact_keys,created_at) "
        "VALUES (%s,'student','تاريخ كامل','text',2,%s,%s);",
        (sid, QUESTION_FACTS, ts(5)))
    for k in FINDINGS:
        fid = conn.execute("SELECT id FROM public.case_findings WHERE "
            "case_version_id=%s AND finding_key=%s;", (cvid, k)).fetchone()
        if fid:
            conn.execute("INSERT INTO public.session_actions (session_id,"
                "case_version_id,action_type,finding_id,action_details,created_at)"
                " VALUES (%s,%s,'finding_requested',%s,'{}',%s);",
                (sid, cvid, fid["id"], ts(10)))

    def iv(key, at, escalation=False):
        i = conn.execute("SELECT id FROM public.case_interventions WHERE "
            "case_version_id=%s AND intervention_key=%s;", (cvid, key)).fetchone()["id"]
        conn.execute("INSERT INTO public.session_actions (session_id,"
            "case_version_id,action_type,case_intervention_id,action_details,"
            "created_at) VALUES (%s,%s,%s,%s,'{}',%s);",
            (sid, cvid, "escalation" if escalation else "intervention_given",
             i, at))
    iv("call_cardiology_ppci", ts(50), escalation=True)
    iv("gtn_sublingual", ts(60))
    iv("second_antiplatelet", ts(60))
    if aspirin_at is not None:                    # None = الأسبرين لم يُعطَ أبدًا
        iv("aspirin_300", aspirin_at)


# ------------------------------ الاختبارات ------------------------------
def test_submit_completed_then_409():
    with ctx() as conn:
        uid = _mk_student(conn, "sub1")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        conn.execute("UPDATE public.osce_sessions SET started_at=%s WHERE id=%s;",
                     (T0, sid))  # نثبّت البداية لتتّسق مع الساعة الوهمية
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("submit returns a report with evaluation_id",
              isinstance(rep.get("evaluation_id"), int), rep.get("evaluation_id"))
        # الكشف بعد التسليم فقط: العنوان الكامل والتشخيص المتوقّع في التقرير.
        check("report reveals the full case title",
              rep.get("case_title") == "Chest pain – Anterior STEMI", rep.get("case_title"))
        check("report reveals the expected diagnosis",
              rep.get("expected_diagnosis") == "Anterior STEMI (LAD)",
              rep.get("expected_diagnosis"))
        again = osce.get_report(sid, uid)
        check("GET report carries the same reveal",
              again.get("case_title") == rep.get("case_title")
              and again.get("expected_diagnosis") == rep.get("expected_diagnosis"))
        st = conn.execute("SELECT status, ended_at FROM public.osce_sessions "
                          "WHERE id=%s;", (sid,)).fetchone()
        check("session completed + ended_at set",
              st["status"] == "completed" and st["ended_at"] is not None, st)
        ev = conn.execute("SELECT count(*) n FROM public.session_evaluations "
                          "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        ei = conn.execute("SELECT count(*) n FROM public.evaluation_items "
                          "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        check("one session_evaluations row", ev == 1, ev)
        check("evaluation_items = 45", ei == 45, ei)

        # بعد التسليم: /actions و/messages و/submit => 409
        for fn, args in [(osce.post_action, (sid, uid, "finding", "heart_rate")),
                         (osce.post_message, (sid, uid, "مرحبا")),
                         (osce.submit_session, (sid, uid, GOOD_SUBMISSION))]:
            code = None
            try:
                fn(*args)
            except HTTPException as e:
                code = e.status_code
            check(f"{fn.__name__} after submit -> 409", code == 409, code)


def test_report_is_readable():
    """عرض التقرير فقط: أسماء البنود بدل المفاتيح، دليل مقروء بدل msg#/act#، حالة
    نهائية، مجاميع الأقسام، والدرجة نفسها لا تتغيّر."""
    with ctx() as conn:
        uid = _mk_student(conn, "readable")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=ts(200))
        # البيانات كما يراها المحرّك قبل العرض: الدرجة يجب أن تبقى هي نفسها.
        rubric = [dict(r) for r in osce._load_rubric(conn, cvid)]
        engine = osce.evaluate(osce._build_session_data(conn, sid, submission=GOOD_SUBMISSION),
                               rubric)
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        items = [i for s in rep["sections"] for i in s["items"]]
        exm = rep["examiner_items"]
        texts = {r["criterion_key"]: r["criterion_text"] for r in conn.execute(
            "SELECT criterion_key, criterion_text FROM public.rubric_items "
            "WHERE case_version_id=%s;", (cvid,)).fetchall()}

        check("engine status/points kept for every item (sections + examiner list)",
              rep["current_score"] == sum(i["points"] for i in engine)
              and {i["key"]: (i["status"], i["points"]) for i in items + exm}
              == {i["key"]: (i["status"], i["points"]) for i in engine})
        check("every item has its human label from the case file",
              all(i["label"] == texts[i["key"]] and i["label"] != i["key"] for i in items + exm))
        check("final outcome only: done / not_done (no partial credit)",
              {i["outcome"] for i in items} <= {"done", "not_done"})
        llm_keys = {r["criterion_key"] for r in rubric if r["evidence_type"] == "llm"}
        check("examiner items = the llm items, outside the automatic sections",
              {i["key"] for i in exm} == llm_keys and llm_keys
              and all(i["outcome"] == "examiner" and i["points"] == 0 for i in exm)
              and not ({i["key"] for i in items} & llm_keys))
        full = sum(float(r["max_score"]) for r in rubric)
        auto = sum(float(r["max_score"]) for r in rubric if r["evidence_type"] != "llm")
        case_pm = conn.execute("SELECT pass_mark FROM public.case_versions WHERE id=%s;",
                               (cvid,)).fetchone()["pass_mark"]
        check("automatic total + pass mark exclude examiner items (same ratio as the case)",
              rep["total"] == auto and rep["full_total"] == full
              and rep["case_pass_mark"] == case_pm
              and rep["pass_mark"] == math.ceil(case_pm * auto / full - 1e-9),
              (rep["total"], rep["pass_mark"], rep["full_total"], case_pm))
        check("raw data kept: examiner items stored as deferred with 0 points",
              conn.execute("SELECT count(*) n FROM public.evaluation_items ei "
                           "JOIN public.rubric_items ri ON ri.id=ei.rubric_item_id "
                           "WHERE ei.evaluation_id=%s AND ri.evidence_type='llm' "
                           "AND ei.rationale='deferred' AND ei.awarded_score=0;",
                           (rep["evaluation_id"],)).fetchone()["n"] == len(llm_keys))
        check("pending at the end = not done",
              all(i["outcome"] == "not_done" for i in items if i["status"] == "pending"))
        q = [i for i in items if i.get("evidence_message_id")]
        check("question evidence = the student's words + time",
              q and all(i["evidence"]["kind"] == "message" and i["evidence"]["text"] == "تاريخ كامل"
                        and i["evidence"]["t_seconds"] == 5 for i in q))
        a = [i for i in items if i.get("evidence_action_id")]
        check("action evidence = the action name + time",
              a and all(i["evidence"]["text"] and i["evidence"]["kind"] != "message"
                        and i["evidence"]["t_seconds"] is not None for i in a),
              [i["evidence"] for i in a][:3])
        aspirin = next(i for i in items if i.get("evidence") and i["evidence"].get("key") == "aspirin_300")
        check("aspirin evidence shows the intervention label at 3:20",
              aspirin["evidence"]["kind"] == "intervention" and aspirin["evidence"]["t_seconds"] == 200,
              aspirin["evidence"])
        missed = [i for i in items if i["outcome"] == "not_done"]
        check("why: only on missed items, only from a source in the case file",
              all(i["why"] is None for i in items if i["outcome"] in ("done", "examiner"))
              and all(i["why"] is None or i["why"].get("quote") or i["why"].get("source")
                      for i in missed))
        check("domains add up to the score and the total",
              abs(sum(d["points"] for d in rep["domains"]) - rep["current_score"]) < 1e-9
              and abs(sum(d["max_score"] for d in rep["domains"]) - rep["total"]) < 1e-9
              and [d["section"] for d in rep["domains"]] == [s["section"] for s in rep["sections"]])
        check("examiner summary = count and max points of the examiner items",
              rep["examiner"]["count"] == len(exm)
              and rep["examiner"]["points"] == sum(i["max_score"] for i in exm))
        check("critical missed carry labels",
              all(c["label"] for c in rep["critical_missed"]))
        check("report links the OSCE Prep lesson of the case",
              rep["prep_lesson_id"] == "im.cvs.chest-pain", rep["prep_lesson_id"])
        again = osce.get_report(sid, uid)
        strip = lambda r: ([(i["key"], i["outcome"], i["label"], i["evidence"])
                            for s in r["sections"] for i in s["items"]],
                           [i["key"] for i in r["examiner_items"]],
                           (r["current_score"], r["total"], r["pass_mark"], r["passed"],
                            r["critical_failed"]))
        check("GET report = submit report (items, examiner list, score, pass)",
              strip(again) == strip(rep))

    # بند حرج فات: اسمه في critical_missed ويمنع النجاح
    with ctx() as conn:
        uid = _mk_student(conn, "readableB")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=ts(2))   # أسبرين قبل سؤال الحساسية
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("lost critical item listed by its label and blocks the pass",
              "sf_allergy_before_aspirin" in rep["critical_failed"]
              and [c["key"] for c in rep["critical_missed"]] == rep["critical_failed"]
              and all(c["label"] and c["label"] != c["key"] for c in rep["critical_missed"])
              and rep["passed"] is False, rep["critical_missed"])


def test_pass_needs_score_and_no_critical():
    # (أ) جلسة شبه مثالية بترتيب سليم => pass
    with ctx() as conn:
        uid = _mk_student(conn, "passA")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=ts(200))  # أسبرين بعد سؤال الحساسية
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("pass: no critical lost", rep["critical_failed"] == [],
              rep["critical_failed"])
        check("pass: score >= pass_mark",
              rep["current_score"] >= rep["pass_mark"],
              (rep["current_score"], rep["pass_mark"]))
        check("pass: passed is True", rep["passed"] is True, rep["passed"])

    # (ب) نفس الدرجة العالية لكن أسبرين قبل الحساسية => حرج مفقود => fail
    with ctx() as conn:
        uid = _mk_student(conn, "failB")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=ts(2))  # أسبرين قبل الحساسية
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("fail: allergy-before-aspirin critical lost",
              "sf_allergy_before_aspirin" in rep["critical_failed"],
              rep["critical_failed"])
        check("fail: high score but passed is False",
              rep["current_score"] >= rep["pass_mark"] and rep["passed"] is False,
              (rep["current_score"], rep["passed"]))


def test_pending_critical_blocks_pass():
    """إصلاح: بند حرج لم يتحقق حتى التسليم (pending، لا قاعدة مكسورة) يمنع النجاح."""
    with ctx() as conn:
        uid = _mk_student(conn, "noAspirin")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=None)    # كل شيء إلا الأسبرين
        st = {i["key"]: i["status"] for i in osce.evaluate(
            osce._build_session_data(conn, sid, submission=GOOD_SUBMISSION),
            [dict(r) for r in osce._load_rubric(conn, cvid)])}
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("no aspirin: the aspirin item is pending (never given), not lost",
              st.get("sf_aspirin_300") == "pending", st.get("sf_aspirin_300"))
        check("no aspirin: score is above the pass mark",
              rep["current_score"] >= rep["pass_mark"], (rep["current_score"], rep["pass_mark"]))
        check("no aspirin: pending critical is in critical_failed and blocks the pass",
              "sf_aspirin_300" in rep["critical_failed"] and rep["passed"] is False,
              (rep["critical_failed"], rep["passed"]))
        check("no aspirin: listed by label in critical_missed",
              any(c["key"] == "sf_aspirin_300" and c["label"] for c in rep["critical_missed"]))
        fb = conn.execute("SELECT overall_feedback FROM public.session_evaluations "
                          "WHERE session_id=%s;", (sid,)).fetchone()["overall_feedback"]
        check("stored feedback says FAIL and names the missed critical",
              "FAIL" in fb and "sf_aspirin_300" in fb, fb)


def test_final_result_pure():
    """final_result: البنود الآلية فقط، حدّ النجاح بنفس النسبة، وأي حرج غير مكتسب يمنع النجاح."""
    def it(key, st, mx, crit=False):
        return {"key": key, "status": st, "max_score": mx, "is_critical": crit,
                "points": mx if st == "earned" else 0.0}
    items = [it("a", "earned", 6), it("b", "earned", 2, True), it("c", "lost", 2),
             it("x", "deferred", 5)]                     # 15 كلها، 10 آلية
    r = final_result(items, 9)                           # 60% من 15
    check("pure: total = automatic items only", r["total"] == 10 and r["full_total"] == 15, r)
    check("pure: pass mark scaled to the automatic total (ceil 6.0 -> 6)", r["pass_mark"] == 6, r)
    check("pure: 8/10, no critical missed -> pass", r["current_score"] == 8 and r["passed"], r)
    check("pure: examiner items listed with max points",
          r["examiner_keys"] == ["x"] and r["examiner_points"] == 5, r)
    r = final_result(items[:1] + [it("b", "pending", 2, True)] + items[2:], 9)
    check("pure: pending critical -> fail even with enough points",
          r["critical_failed"] == ["b"] and not r["passed"], r)
    r = final_result(items, 10)                          # 10*10/15 = 6.67 -> 7
    check("pure: pass mark rounds up", r["pass_mark"] == 7, r)
    r = final_result(items, None)
    check("pure: no case pass mark -> no pass", r["pass_mark"] is None and not r["passed"], r)
    r = final_result([it("x", "deferred", 5, True)], 3)
    check("pure: examiner-only critical does not block (nothing automatic to decide)",
          r["critical_failed"] == [] and r["total"] == 0, r)


def test_submission_synonyms_hamza_diacritics():
    rule = {"type": "submission", "field": "proposed_diagnosis",
            "synonyms": ["anterior stemi", "جلطة أمامية"]}
    item = {"criterion_key": "k", "section": "s", "is_critical": True,
            "max_score": 2, "evidence_type": "submission", "evidence_rule": rule}
    for label, text in [
        ("english synonym", "The diagnosis is Anterior STEMI."),
        ("arabic exact", "جلطة أمامية"),
        ("arabic no hamza + ta marbuta", "جلطه اماميه"),
        ("arabic with diacritics", "جَلْطَة أَمَامِيَة"),
    ]:
        r = evaluate({"submission": {"proposed_diagnosis": text}}, [item])[0]
        check(f"synonym match: {label}", r["status"] == "earned", r["status"])
    # غير مطابق
    r = evaluate({"submission": {"proposed_diagnosis": "chest pain"}}, [item])[0]
    check("no match -> lost", r["status"] == "lost", r["status"])
    # لم يُسلَّم بعد => deferred
    r = evaluate({"submission": None}, [item])[0]
    check("not submitted -> deferred", r["status"] == "deferred", r["status"])


def test_timeout_autocloses_empty():
    # الآن = البداية + 11 دقيقة (الحدّ 10) => إغلاق تلقائي عند أول طلب.
    # الإغلاق التلقائي لوضع الاختبار فقط (التدريب بلا حدّ زمني: test_osce_modes).
    with ctx(now=T0 + timedelta(minutes=11)) as conn:
        uid = _mk_student(conn, "timeout")
        # أنشئ الجلسة بزمن بداية قديم
        osce._now = lambda: T0
        sess = osce.create_session(uid, _case_id(conn), "exam")
        sid = sess["session_id"]
        conn.execute("UPDATE public.osce_sessions SET started_at=%s WHERE id=%s;",
                     (T0, sid))
        osce._now = lambda: T0 + timedelta(minutes=11)
        code = None
        try:
            osce.post_action(sid, uid, "finding", "heart_rate")
        except HTTPException as e:
            code = e.status_code
        check("expired session -> 409 on next request", code == 409, code)
        st = conn.execute("SELECT status FROM public.osce_sessions WHERE id=%s;",
                          (sid,)).fetchone()["status"]
        check("auto-closed to completed", st == "completed", st)
        ev = conn.execute("SELECT count(*) n FROM public.session_evaluations "
                          "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        check("auto-evaluation stored (empty submission)", ev == 1, ev)
        # إجابات فارغة => بنود submission الحرجة مفقودة
        lost = conn.execute("SELECT ei.rationale FROM public.evaluation_items ei "
            "JOIN public.rubric_items ri ON ri.id=ei.rubric_item_id "
            "WHERE ei.session_id=%s AND ri.criterion_key='cr_dx_anterior_stemi';",
            (sid,)).fetchone()["rationale"]
        check("empty submission -> dx criterion lost", lost == "lost", lost)


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}"); return
    test_submit_completed_then_409()
    test_report_is_readable()
    test_pass_needs_score_and_no_critical()
    test_pending_critical_blocks_pass()
    test_final_result_pure()
    test_submission_synonyms_hamza_diacritics()
    test_timeout_autocloses_empty()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
