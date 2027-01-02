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
from app.osce.scoring import evaluate, final_result, treatment_deductions  # noqa: E402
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


@contextmanager
def marking(**values):
    """Marking settings for one block (OSCE_CRITICAL_ITEMS, deduction marks)."""
    old = {k: getattr(settings, k) for k in values}
    for k, v in values.items():
        setattr(settings, k, v)
    try:
        yield
    finally:
        for k, v in old.items():
            setattr(settings, k, v)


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


def _good_run(conn, sid, cvid, aspirin_at=ts(200), extra=()):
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
    for key in extra:                             # علاجات إضافية في آخر الجلسة
        iv(key, ts(300))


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
        check("no critical items by default: no star on any item, empty critical lists",
              rep["critical_items"] is False and rep["critical_missed"] == []
              and rep["critical_failed"] == []
              and not any(i["is_critical"] for i in items + exm))
        check("rules version is saved with the report", rep["rules_version"] == "osce-rules-v2",
              rep.get("rules_version"))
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

    # بند معلَّم حرجًا في ملف الحالة وفات: لا يمنع النجاح، ويظهر تحت «للتذكّر من أجل
    # سلامة المريض» باسمه، بلا أثر على النتيجة.
    with ctx() as conn:
        uid = _mk_student(conn, "readableB")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=ts(2))   # أسبرين قبل سؤال الحساسية
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        keys = [c["key"] for c in rep["safety_reminders"]]
        check("missed safety item: listed by its label under 'worth remembering', no effect",
              "sf_allergy_before_aspirin" in keys
              and all(c["label"] and c["label"] != c["key"] for c in rep["safety_reminders"])
              and rep["critical_missed"] == [] and rep["critical_failed"] == []
              and rep["earlier_rule_missed"] == [] and rep["passed"] is True,
              (keys, rep["passed"]))

    # الإعداد مفعّل (OSCE_CRITICAL_ITEMS=true): القاعدة السابقة كما كانت.
    with ctx() as conn, marking(osce_critical_items=True):
        uid = _mk_student(conn, "readableC")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=ts(2))
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("setting on: lost critical item listed by its label and blocks the pass",
              "sf_allergy_before_aspirin" in rep["critical_failed"]
              and [c["key"] for c in rep["critical_missed"]] == rep["critical_failed"]
              and all(c["label"] and c["label"] != c["key"] for c in rep["critical_missed"])
              and rep["passed"] is False and rep["critical_items"] is True
              and rep["safety_reminders"] == []
              and any(i["is_critical"] for s in rep["sections"] for i in s["items"]),
              rep["critical_missed"])


def test_pass_on_the_mark_alone():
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

    # (ب) نفس الدرجة العالية لكن أسبرين قبل الحساسية: البند يخسر علامته فقط، والنجاح
    # بالعلامة وحدها (لا بنود حرجة).
    with ctx() as conn:
        uid = _mk_student(conn, "failB")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=ts(2))  # أسبرين قبل الحساسية
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        lost = {i["key"] for s in rep["sections"] for i in s["items"] if i["status"] == "lost"}
        check("mark alone: the allergy-before-aspirin item keeps its text and loses its mark",
              "sf_allergy_before_aspirin" in lost and rep["critical_failed"] == [],
              rep["critical_failed"])
        check("mark alone: score over the pass mark passes, whatever item was missed",
              rep["current_score"] >= rep["pass_mark"] and rep["passed"] is True,
              (rep["current_score"], rep["passed"]))

    # (ج) الإعداد مفعّل: نفس الجلسة ترسب كما في القاعدة السابقة.
    with ctx() as conn, marking(osce_critical_items=True):
        uid = _mk_student(conn, "failC")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=ts(2))
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("setting on: allergy-before-aspirin critical lost",
              "sf_allergy_before_aspirin" in rep["critical_failed"],
              rep["critical_failed"])
        check("setting on: high score but passed is False",
              rep["current_score"] >= rep["pass_mark"] and rep["passed"] is False,
              (rep["current_score"], rep["passed"]))


def test_item_never_done_with_and_without_critical_items():
    """بند لم يتحقق حتى التسليم (pending): بلا بنود حرجة ينجح الطالب بعلامته؛ والإعداد
    مفعّلًا يمنع النجاح كما في القاعدة السابقة."""
    with ctx() as conn:
        uid = _mk_student(conn, "noAspirinOff")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        _good_run(conn, sid, cvid, aspirin_at=None)
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("no aspirin, no critical items: passes on the mark",
              rep["current_score"] >= rep["pass_mark"] and rep["passed"] is True
              and rep["critical_failed"] == [], (rep["current_score"], rep["passed"]))
        check("no aspirin: listed by label under 'worth remembering for patient safety'",
              any(c["key"] == "sf_aspirin_300" and c["label"] for c in rep["safety_reminders"]))
        fb = conn.execute("SELECT overall_feedback, evaluator_version "
                          "FROM public.session_evaluations WHERE session_id=%s;",
                          (sid,)).fetchone()
        check("stored feedback says PASS and names no critical item; rules v2 stored",
              "PASS" in fb["overall_feedback"] and "Critical" not in fb["overall_feedback"]
              and fb["evaluator_version"] == "osce-rules-v2", fb)

    with ctx() as conn, marking(osce_critical_items=True):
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
    pending = items[:1] + [it("b", "pending", 2, True)] + items[2:]
    r = final_result(pending, 9)
    check("pure: no critical items -> a missed item only loses its marks (6/10 passes)",
          r["critical_failed"] == [] and r["passed"] and r["critical_items"] is False, r)
    r = final_result(pending, 9, critical_items=True)
    check("pure: critical items on -> pending critical fails even with enough points",
          r["critical_failed"] == ["b"] and not r["passed"] and r["critical_items"] is True, r)
    r = final_result(items, 10)                          # 10*10/15 = 6.67 -> 7
    check("pure: pass mark rounds up", r["pass_mark"] == 7, r)
    r = final_result(items, None)
    check("pure: no case pass mark -> no pass", r["pass_mark"] is None and not r["passed"], r)
    r = final_result([it("x", "deferred", 5, True)], 3, critical_items=True)
    check("pure: examiner-only critical does not block (nothing automatic to decide)",
          r["critical_failed"] == [] and r["total"] == 0, r)


def test_treatment_deductions_pure():
    """خصم العلاج الخاطئ: wrong = 2، harmful = 3، مرة لكل علاج، بلا عقاب مرتين، ولا
    ينزل المجموع تحت الصفر."""
    marks = {"wrong": 2, "harmful": 3}
    rubric = [
        {"criterion_key": "no_x", "evidence_type": "absence", "max_score": 1,
         "evidence_rule": {"type": "absence", "intervention": "x"}},
        {"criterion_key": "no_big", "evidence_type": "absence", "max_score": 3,
         "evidence_rule": {"type": "absence", "intervention": "big"}},
        {"criterion_key": "do_good", "evidence_type": "action", "max_score": 2,
         "evidence_rule": {"type": "action", "interventions": ["good"]}},
    ]
    classes = {
        "x": {"class": "wrong", "reason": "not indicated", "label": "X", "opposes": ["do_good"]},
        "h": {"class": "harmful", "reason": "can hurt", "label": "H"},
        "big": {"class": "wrong", "reason": "r", "label": "Big"},
        "good": {"class": "right"}, "meh": {"class": "acceptable"},
    }

    def it(key, st, mx):
        return {"key": key, "status": st, "max_score": mx, "is_critical": False,
                "points": mx if st == "earned" else 0.0}
    items = [it("no_x", "lost", 1), it("no_big", "lost", 3), it("do_good", "earned", 2)]
    d = treatment_deductions(rubric, items, ["good", "meh", "x", "h", "x", "big"], classes, marks)
    by = {x["key"]: x for x in d}
    check("deductions: only wrong and harmful, once each even if given again",
          [x["key"] for x in d] == ["x", "h", "big"], [x["key"] for x in d])
    check("wrong with a 1-mark 'avoid' item already lost: whole loss 2 = item 1 + 1 off the total",
          by["x"]["marks"] == 2 and by["x"]["item_marks"] == 1 and by["x"]["deducted"] == 1
          and by["x"]["item_keys"] == ["no_x"], by["x"])
    check("harmful with no rubric item: 3 off the total",
          by["h"]["marks"] == 3 and by["h"]["item_marks"] == 0 and by["h"]["deducted"] == 3, by["h"])
    check("item already worth more than the class: nothing more is taken",
          by["big"]["deducted"] == 0 and by["big"]["marks"] == 3, by["big"])
    check("each line carries the treatment name, the class and the reason from the case file",
          by["x"]["label"] == "X" and by["x"]["treatment_class"] == "wrong"
          and by["x"]["reason"] == "not indicated", by["x"])
    check("a note for an earned item the treatment is the opposite of",
          by["x"]["opposes"] == ["do_good"], by["x"])
    r = final_result(items, 3, deductions=d)
    check("final: score = items 2 - deductions 4, never below zero; fails",
          r["items_score"] == 2 and r["deduction_total"] == 4 and r["current_score"] == 0
          and not r["passed"], r)
    earned = [it("no_x", "earned", 1), it("no_big", "earned", 3), it("do_good", "earned", 2)]
    d0 = treatment_deductions(rubric, earned, ["good", "meh"], classes, marks)
    check("right and acceptable treatments cost nothing", d0 == [], d0)
    d1 = treatment_deductions(rubric, items, ["x", "h"], classes, {"wrong": 0, "harmful": 0})
    check("marks set to 0 switch the deduction off", d1 == [], d1)


def _session(conn, name, mode="practice"):
    uid = _mk_student(conn, name)
    sess = osce.create_session(uid, _case_id(conn), mode)
    sid = sess["session_id"]
    cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                        "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
    return uid, sid, cvid


def test_wrong_treatment_costs_marks():
    """علاج خاطئ يخسر أكثر من علامة، في التدريب والاختبار، وسطره في التقرير بعد
    التسليم فقط."""
    for mode in ("practice", "exam"):
        with ctx() as conn:
            uid, sid, cvid = _session(conn, "base" + mode, mode)
            _good_run(conn, sid, cvid)
            base = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        with ctx() as conn:
            uid, sid, cvid = _session(conn, "oxy" + mode, mode)
            _good_run(conn, sid, cvid, extra=("oxygen",))   # SpO2 96%: oxygen is 'wrong'
            live = osce.get_live_score(sid, uid)
            panel = osce.get_panel(sid, uid)
            check(f"{mode}: before submission nothing says the option is wrong",
                  "deductions" not in live and "wrong" not in str(panel)
                  and "treatment_class" not in str(panel) and "class_reason" not in str(panel))
            rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
            d = rep["deductions"]
            check(f"{mode}: one deduction line for oxygen: name, 2 marks, reason from the file",
                  len(d) == 1 and d[0]["key"] == "oxygen" and d[0]["label"] == "Oxygen"
                  and d[0]["treatment_class"] == "wrong" and d[0]["marks"] == 2
                  and "SpO2 is 96%" in (d[0]["reason"] or ""), d)
            check(f"{mode}: not punished twice: 1 in the 'oxygen only if low' item + 1 off the total",
                  d[0]["item_marks"] == 1 and d[0]["deducted"] == 1
                  and d[0]["item_keys"] == ["sf_oxygen_only_if_low"]
                  and rep["deduction_total"] == 1, d)
            check(f"{mode}: the whole loss against the same run without oxygen is 2 marks",
                  base["current_score"] - rep["current_score"] == 2
                  and rep["current_score"] == rep["items_score"] - 1
                  and rep["total"] == base["total"] and rep["pass_mark"] == base["pass_mark"],
                  (base["current_score"], rep["current_score"], rep["items_score"]))
            again = osce.get_report(sid, uid)
            check(f"{mode}: the report opened again shows the same deduction and score",
                  again["deductions"] == d and again["current_score"] == rep["current_score"]
                  and again["passed"] == rep["passed"])
    # الإعدادان في مكان واحد: 0 يطفئ الخصم.
    with ctx() as conn, marking(osce_wrong_treatment_marks=0):
        uid, sid, cvid = _session(conn, "oxyOff")
        _good_run(conn, sid, cvid, extra=("oxygen",))
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        check("wrong marks = 0: no deduction, the 1-mark item is still lost",
              rep["deductions"] == [] and rep["deduction_total"] == 0
              and rep["current_score"] == rep["items_score"])


def test_finished_stations_stay_as_saved():
    """نتيجة محطة منتهية لا يُعاد حسابها عند فتح التقرير: تغيير الإعدادات بعد التسليم لا
    يغيّرها، والمحطة القديمة (osce-rules-v1) تبقى بقاعدتها السابقة."""
    # (أ) سُلّمت بلا بنود حرجة ثم فُعّل الإعداد وغُيّرت علامات الخصم: لا شيء يتغيّر.
    with ctx() as conn:
        uid, sid, cvid = _session(conn, "keepA")
        _good_run(conn, sid, cvid, aspirin_at=ts(2), extra=("oxygen",))
        rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        with marking(osce_critical_items=True, osce_wrong_treatment_marks=9):
            again = osce.get_report(sid, uid)
        same = lambda r: (r["current_score"], r["total"], r["pass_mark"], r["passed"],
                          r["critical_failed"], r["deduction_total"], r["critical_items"],
                          [(d["key"], d["marks"], d["deducted"]) for d in r["deductions"]])
        check("saved result: settings changed after submission change nothing",
              same(again) == same(rep) and again["passed"] is True, (same(rep), same(again)))

    # (ب) سُلّمت والإعداد مفعّل (رسوب ببند حرج) ثم أُطفئ: تبقى راسبة وبنجمتها.
    with ctx() as conn:
        with marking(osce_critical_items=True):
            uid, sid, cvid = _session(conn, "keepB")
            _good_run(conn, sid, cvid, aspirin_at=ts(2))
            rep = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        again = osce.get_report(sid, uid)
        check("saved result: a station failed with critical items on stays failed",
              rep["passed"] is False and again["passed"] is False
              and again["critical_items"] is True
              and "sf_allergy_before_aspirin" in again["critical_failed"]
              and [c["key"] for c in again["critical_missed"]] == again["critical_failed"])

    # (ج) محطة قديمة: تقييمها محفوظ بـ osce-rules-v1 وبلا سطر نتيجة. تبقى راسبة كما
    # كانت، بلا نجمة وبلا كلمة «حرج»: سطر واحد «صُحّحت بالقاعدة السابقة» مع أسماء البنود.
    with ctx() as conn:
        uid, sid, cvid = _session(conn, "oldV1")
        _good_run(conn, sid, cvid, aspirin_at=ts(2), extra=("oxygen",))
        new = osce.submit_session(sid, uid, GOOD_SUBMISSION)
        conn.execute("UPDATE public.session_evaluations SET evaluator_version=%s "
                     "WHERE session_id=%s;", (osce.LEGACY_EVALUATOR_VERSION, sid))
        conn.execute("DELETE FROM public.session_actions WHERE session_id=%s "
                     "AND action_type='note_added' AND action_details->>'kind'='marking';",
                     (sid,))
        old = osce.get_report(sid, uid)
        items = [i for s in old["sections"] for i in s["items"]]
        check("old station: still failed by the earlier rule, although the score is over the mark",
              old["passed"] is False and old["current_score"] >= old["pass_mark"]
              and old["rules_version"] == "osce-rules-v1", (old["passed"], old["current_score"]))
        check("old station: no treatment deduction (score = sum of its saved items)",
              old["deductions"] == [] and old["deduction_total"] == 0
              and old["current_score"] == sum(i["points"] for i in items)
              and old["current_score"] == new["items_score"])
        check("old station: no star and no critical list; one 'earlier rule' list with labels",
              old["critical_items"] is False and old["critical_missed"] == []
              and old["critical_failed"] == [] and old["safety_reminders"] == []
              and not any(i["is_critical"] for i in items)
              and "sf_allergy_before_aspirin" in [c["key"] for c in old["earlier_rule_missed"]]
              and all(c["label"] for c in old["earlier_rule_missed"]),
              old["earlier_rule_missed"])
        with marking(osce_critical_items=True):
            check("old station: the same whatever the setting says now",
                  osce.get_report(sid, uid)["passed"] is False)


def test_live_score_has_no_critical_items():
    with ctx() as conn:
        uid, sid, cvid = _session(conn, "liveOff")
        _good_run(conn, sid, cvid, aspirin_at=ts(2))
        live = osce.get_live_score(sid, uid)
        check("live score: no star and no critical list while critical items are off",
              live["critical_failed"] == []
              and not any(i["is_critical"] for s in live["sections"] for i in s["items"]))
        with marking(osce_critical_items=True):
            live = osce.get_live_score(sid, uid)
        check("live score: critical items back when the setting is on",
              "sf_allergy_before_aspirin" in live["critical_failed"]
              and any(i["is_critical"] for s in live["sections"] for i in s["items"]))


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


def _written(rule, dx="", ddx="", reasoning="", plan=""):
    item = {"criterion_key": "k", "section": "s", "is_critical": False,
            "max_score": 2, "evidence_type": "submission", "evidence_rule": rule}
    sub = {"proposed_diagnosis": dx, "differential_diagnosis": ddx,
           "diagnostic_reasoning": reasoning, "management_plan": plan}
    return evaluate({"submission": sub}, [item])[0]["status"]


def test_written_diagnosis_whole_words_accept_reject():
    """I-650, I-651: الاسم الشائع والاختصار يُحسبان؛ تشخيص آخر يشترك في كلمة لا يُحسب."""
    stemi = {"type": "submission", "field": "proposed_diagnosis",
             "accept": ["anterior st elevation mi", "جلطة قلبية أمامية"],
             "reject": ["nstemi", "inferior", "non st elevation"],
             "synonyms": ["anterior stemi", "stemi", "st elevation myocardial infarction"]}
    for text in ("Anterior ST-elevation MI", "anterior STEMI", "Anterior STEMI (LAD)",
                 "جلطة قلبية أمامية", "الجلطة القلبية الأمامية", "STEMI, not NSTEMI"):
        check(f"stemi: right name counts: {text}", _written(stemi, text) == "earned")
    for text in ("NSTEMI", "Inferior STEMI", "Non-ST-elevation MI", "not an anterior STEMI",
                 "chest pain", "systemic infection"):
        check(f"stemi: a different diagnosis does not count: {text}", _written(stemi, text) == "lost")

    af = {"type": "submission", "field": "proposed_diagnosis",
          "accept": ["af", "atrial fibrillation"],
          "reject": ["ventricular fibrillation", "vf", "رجفان بطيني"],
          "synonyms": ["atrial fibrillation", "fibrillation", "رجفان"]}
    for text in ("AF", "AF with rapid ventricular response", "Fast AF.", "الرجفان الأذيني"):
        check(f"af: right name counts: {text}", _written(af, text) == "earned")
    for text in ("Ventricular fibrillation", "VF", "الرجفان البطيني", "Atrial flutter", "AFB"):
        check(f"af: a different diagnosis does not count: {text}", _written(af, text) == "lost")

    pe = {"type": "submission", "field": "proposed_diagnosis", "accept": ["pe"], "reject": [],
          "synonyms": ["pulmonary embol", "انصمام رئوي"]}
    for text in ("PE", "Pulmonary embolism", "pulmonary emboli", "الانصمام الرئوي", "وانصمام رئوي",
                 "Not pneumonia, PE", "not pneumonia but PE"):
        check(f"pe: right name counts: {text}", _written(pe, text) == "earned")
    for text in ("Pericarditis", "peptic ulcer", "Pneumonia, not PE", "COPD"):
        check(f"pe: not found inside another word: {text}", _written(pe, text) == "lost")

    ptx = {"type": "submission", "field": "proposed_diagnosis", "accept": ["psp"],
           "reject": ["secondary", "tension"],
           "any": ["pneumothorax"], "and_any": ["spontaneous", "primary", "left"]}
    check("ptx: 'no tension' does not reject",
          _written(ptx, "Left primary pneumothorax, no tension") == "earned")
    check("ptx: 'Secondary pneumothorax (not primary)' is rejected",
          _written(ptx, "Secondary pneumothorax (not primary)") == "lost")
    check("ptx: tension pneumothorax is rejected", _written(ptx, "Left tension pneumothorax") == "lost")

    # الجذور تبقى (كلمة من 3 أحرف فأكثر تكمل)، والكلمة القصيرة كاملة فقط.
    plan = {"type": "submission", "field": "management_plan",
            "groups": {"fluids": ["fluid"], "ace": ["ace"], "tb": [" tb"], "ct": ["ct"]},
            "min_groups": 1}
    check("stem: 'fluid' finds 'fluids'", _written(plan, plan="IV fluids") == "earned")
    check("word start: 'ace' is not found inside 'replace' or 'pacemaker'",
          _written(plan, plan="replace the pacemaker") == "lost")
    check("short word: 'ct' is not found in 'ctpa' or 'ectopic'",
          _written(plan, plan="CTPA, ectopic") == "lost")
    check("short word: 'tb' found as a word", _written(plan, plan="rule out TB.") == "earned")
    ste = {"type": "submission", "field": "diagnostic_reasoning",
           "any": ["anterior", "v1"], "and_any": ["st"]}
    check("'st' is a word: not found inside 'chest' or 'stemi'",
          _written(ste, reasoning="anterior chest pain, STEMI") == "lost")
    check("'st' as a word is found", _written(ste, reasoning="ST-elevation in V1-V4") == "earned")
    grade = {"type": "submission", "field": "diagnostic_reasoning", "any": ["grade i", "grade 1"]}
    check("'grade i' is not found in 'grade iii'", _written(grade, reasoning="TG18 grade III") == "lost")
    check("'grade i' found", _written(grade, reasoning="TG18 grade I (mild)") == "earned")
    num = {"type": "submission", "field": "diagnostic_reasoning", "any": ["curb"],
           "and_any": ["3", "> 4", "45%", "٧٢ ساعة"]}
    check("numbers are whole: '3' is not found in '32'", _written(num, reasoning="CURB65, RR 32") == "lost")
    check("numbers and signs still match", _written(num, reasoning="CURB-65 = 3") == "earned"
          and _written(num, reasoning="curb, PEF 45%") == "earned"
          and _written(num, reasoning="curb خلال 72 ساعة") == "earned")


def test_written_items_read_all_four_boxes():
    """I-652: كل بند مكتوب يُقرأ من الصناديق الأربعة؛ بند التشخيص من صندوقه."""
    t2 = {"type": "submission", "field": "diagnostic_reasoning", "synonyms": ["type 2", "hypercapn"]}
    dx = "Infective exacerbation of COPD with type 2 respiratory failure"
    check("reasoning item found in the diagnosis box", _written(t2, dx=dx) == "earned")
    check("reasoning item found in the plan box", _written(t2, plan="NIV for hypercapnia") == "earned")
    check("reasoning item found in the differential box", _written(t2, ddx="type 2 RF") == "earned")
    check("nothing written anywhere -> lost", _written(t2) == "lost")
    ddx = {"type": "submission", "field": "differential_diagnosis",
           "groups": {"pe": ["pe", "pulmonary embol"], "peri": ["pericarditis"],
                      "dis": ["dissection"]}, "min_groups": 3}
    check("two differentials are two: 'pe' is not found inside 'pericarditis'",
          _written(ddx, dx="Anterior STEMI (LAD)", ddx="pericarditis, aortic dissection") == "lost")
    check("three differentials, one of them in the reasoning box",
          _written(ddx, ddx="pericarditis, aortic dissection", reasoning="PE less likely") == "earned")
    d = {"type": "submission", "field": "proposed_diagnosis", "accept": ["af"], "reject": ["vf"],
         "synonyms": ["atrial fibrillation"]}
    check("diagnosis item: never read from the differential box",
          _written(d, dx="SVT", ddx="atrial fibrillation, flutter") == "lost"
          and _written(d, ddx="AF") == "lost")
    check("diagnosis item: the diagnosis box decides when it is filled",
          _written(d, dx="SVT", reasoning="could be atrial fibrillation") == "lost")
    check("diagnosis item: empty diagnosis box -> read from reasoning and plan",
          _written(d, reasoning="irregularly irregular: atrial fibrillation") == "earned"
          and _written(d, plan="treat as AF") == "earned")
    check("diagnosis item: a rejected name in the box loses it whatever the other boxes say",
          _written(d, dx="VF", reasoning="atrial fibrillation") == "lost")
    check("not submitted yet -> deferred",
          evaluate({"submission": None}, [{"criterion_key": "k", "section": "s", "is_critical": False,
                                           "max_score": 1, "evidence_type": "submission",
                                           "evidence_rule": d}])[0]["status"] == "deferred")


def test_written_answers_on_the_case_files():
    """إجابات المراجعة (I-650، I-651، I-652) على ملفات الحالات كما هي الآن."""
    import json as _json
    seeds = os.path.dirname(os.path.abspath(SEED_FILE))

    def status(case, key, **boxes):
        with open(os.path.join(seeds, case + ".json"), encoding="utf-8") as f:
            data = _json.load(f)
        item = next(r for r in data["rubric"] if r["criterion_key"] == key)
        sub = {"proposed_diagnosis": "", "differential_diagnosis": "",
               "diagnostic_reasoning": "", "management_plan": ""}
        sub.update(boxes)
        return evaluate({"submission": sub}, [item])[0]["status"]

    right = [
        ("abu_ahmad_stemi", "cr_dx_anterior_stemi", "Anterior ST-elevation MI"),
        ("abu_ahmad_stemi", "cr_dx_anterior_stemi", "جلطة قلبية أمامية"),
        ("um_jamil_af", "cr_dx_af", "AF"),
        ("um_jamil_af", "cr_dx_af", "AF with rapid ventricular response"),
        ("abu_salim_as", "cr_dx_aortic_stenosis", "Severe AS"),
        ("abu_salim_as", "cr_dx_aortic_stenosis", "تضيق الصمام الأبهري"),
        ("um_yazan_pe", "cr_dx_pe", "PE"),
        ("um_yazan_pe", "cr_dx_pe", "الانصمام الرئوي"),
        ("um_omar_ugib", "cr_dx_upper_gi_bleed", "نزيف في الجهاز الهضمي العلوي"),
        ("um_omar_ugib", "cr_dx_upper_gi_bleed", "Upper GIT bleeding from a peptic ulcer"),
        ("rana_sah", "cr_dx_sah", "Sub-arachnoid haemorrhage"),
        ("majd_dka", "cr_dx_dka", "Diabetic keto acidosis"),
        ("abu_jihad_copd", "cr_dx_copd_exacerbation", "AECOPD"),
        ("abu_mahmoud_cap", "cr_dx_cap", "CAP, CURB65 3"),
        ("abu_nidal_sbo", "cr_dx_sbo", "Small-bowel obstruction from adhesions"),
        ("qusai_pneumothorax", "cr_dx_ptx", "Left spontaneous pneumothorax"),
        ("um_rami_cholecystitis", "cr_dx_cholecystitis", "Acute cholecystitis"),
        ("nisreen_appendicitis", "cr_dx_appendicitis", "Acute appendicitis"),
        ("dana_anaphylaxis", "cr_dx_anaphylaxis", "Anaphylactic reaction to nuts"),
        ("abu_yousef_cirrhosis", "cr_dx_cirrhosis_ascites", "Decompensated liver cirrhosis with SBP"),
        ("abu_yousef_cirrhosis", "cr_sbp", "Decompensated liver cirrhosis with SBP"),
        ("saja_asthma", "cr_dx_asthma", "Acute severe asthma"),
    ]
    for case, key, text in right:
        check(f"{case}: '{text}' counts", status(case, key, proposed_diagnosis=text) == "earned")
    wrong = [
        ("abu_ahmad_stemi", "cr_dx_anterior_stemi", "NSTEMI"),
        ("abu_ahmad_stemi", "cr_dx_anterior_stemi", "Inferior STEMI"),
        ("um_jamil_af", "cr_dx_af", "Ventricular fibrillation"),
        ("um_jamil_af", "cr_dx_af", "Atrial flutter"),
        ("abu_nidal_sbo", "cr_dx_sbo", "Large bowel obstruction"),
        ("abu_nidal_sbo", "cr_dx_sbo", "التهاب أمعاء"),
        ("rana_sah", "cr_dx_sah", "نزيف تحت الجافية"),
        ("rana_sah", "cr_dx_sah", "Aortic aneurysm"),
        ("qusai_pneumothorax", "cr_dx_ptx", "Secondary pneumothorax (not primary)"),
        ("qusai_pneumothorax", "cr_dx_ptx", "Tension pneumothorax"),
        ("um_omar_ugib", "cr_dx_upper_gi_bleed", "Lower GI bleed"),
        ("um_rami_cholecystitis", "cr_dx_cholecystitis", "Cystitis"),
        ("um_yazan_pe", "cr_dx_pe", "Pneumonia"),
        ("majd_dka", "cr_dx_dka", "Hyperosmolar hyperglycaemic state"),
        ("abu_salim_as", "cr_dx_aortic_stenosis", "Aortic regurgitation"),
        ("abu_yousef_cirrhosis", "cr_sbp", "Secondary bacterial peritonitis"),
    ]
    for case, key, text in wrong:
        check(f"{case}: '{text}' does not count", status(case, key, proposed_diagnosis=text) == "lost")
    check("stemi: two differentials do not count as three",
          status("abu_ahmad_stemi", "cr_ddx_life_threatening",
                 differential_diagnosis="pericarditis, aortic dissection") == "lost")
    check("cholecystitis: 'grade III' is not grade I",
          status("um_rami_cholecystitis", "cr_severity_grade",
                 proposed_diagnosis="Acute cholecystitis grade III") == "lost")
    # I-652: بنود أخرى كُتبت في صندوق التشخيص.
    boxes = [
        ("abu_jihad_copd", "cr_abg_type2_failure",
         "Infective exacerbation of COPD with type 2 respiratory failure"),
        ("abu_jihad_copd", "cr_infective_trigger",
         "Infective exacerbation of COPD with type 2 respiratory failure"),
        ("abu_mahmoud_cap", "cr_curb65", "Community-acquired pneumonia, CURB65 3"),
        ("dana_anaphylaxis", "cr_trigger", "Anaphylactic reaction to nuts"),
        ("abu_nidal_sbo", "cr_cause_adhesions", "Small-bowel obstruction from adhesions"),
        ("abu_ahmad_stemi", "cr_culprit_lad", "Anterior STEMI (LAD)"),
    ]
    for case, key, text in boxes:
        check(f"{case}: '{key}' is read from the diagnosis box too",
              status(case, key, proposed_diagnosis=text) == "earned")


def test_timeout_autocloses_empty():
    # وضع الاختبار فقط (التدريب بلا حدّ زمني: test_osce_modes). الحدّ 10 دقائق:
    #   بعده: الأسئلة والأفعال 409، والجلسة تبقى مفتوحة (التسليم مقبول، لا تقييم بعد).
    #   بعده بـ15 دقيقة بلا تسليم (جلسة متروكة): أول قراءة للحالة تُغلقها بإجابات فارغة.
    with ctx(now=T0 + timedelta(minutes=11)) as conn:
        uid = _mk_student(conn, "timeout")
        osce._now = lambda: T0
        sess = osce.create_session(uid, _case_id(conn), "exam")
        sid = sess["session_id"]
        osce.begin_session(sid, uid)              # «بدء المحطة»: الساعة من T0
        osce._now = lambda: T0 + timedelta(minutes=11)
        code = None
        try:
            osce.post_action(sid, uid, "finding", "heart_rate")
        except HTTPException as e:
            code = e.status_code
        check("time is up -> 409 on the next action", code == 409, code)
        st = conn.execute("SELECT status FROM public.osce_sessions WHERE id=%s;",
                          (sid,)).fetchone()["status"]
        check("time is up: the session stays open for the submission",
              st == "in_progress", st)
        ev = conn.execute("SELECT count(*) n FROM public.session_evaluations "
                          "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        check("time is up: nothing is evaluated yet", ev == 0, ev)

        osce._now = lambda: T0 + timedelta(minutes=10 + osce.EXAM_ABANDON_MINUTES,
                                           seconds=1)
        state = osce.get_session_state(sid, uid)["status"]
        check("abandoned session (limit + 15 min) is closed by a state read",
              state == "completed", state)
        st = conn.execute("SELECT status FROM public.osce_sessions WHERE id=%s;",
                          (sid,)).fetchone()["status"]
        check("auto-closed to completed", st == "completed", st)
        ev = conn.execute("SELECT count(*) n FROM public.session_evaluations "
                          "WHERE session_id=%s;", (sid,)).fetchone()["n"]
        check("auto-evaluation stored (empty submission)", ev == 1, ev)
        # إجابات فارغة => بنود submission مفقودة
        lost = conn.execute("SELECT ei.rationale FROM public.evaluation_items ei "
            "JOIN public.rubric_items ri ON ri.id=ei.rubric_item_id "
            "WHERE ei.session_id=%s AND ri.criterion_key='cr_dx_anterior_stemi';",
            (sid,)).fetchone()["rationale"]
        check("empty submission -> dx criterion lost", lost == "lost", lost)
        code = None
        try:
            osce.submit_session(sid, uid, GOOD_SUBMISSION)
        except HTTPException as e:
            code = e.status_code
        check("submit after the abandoned close -> 409", code == 409, code)


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}"); return
    test_submit_completed_then_409()
    test_report_is_readable()
    test_pass_on_the_mark_alone()
    test_item_never_done_with_and_without_critical_items()
    test_final_result_pure()
    test_treatment_deductions_pure()
    test_wrong_treatment_costs_marks()
    test_finished_stations_stay_as_saved()
    test_live_score_has_no_critical_items()
    test_submission_synonyms_hamza_diacritics()
    test_written_diagnosis_whole_words_accept_reject()
    test_written_items_read_all_four_boxes()
    test_written_answers_on_the_case_files()
    test_timeout_autocloses_empty()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
