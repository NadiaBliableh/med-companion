"""اختبارات محرّك التقييم المباشر (OSCE phase 3, step A).

جزءان:
  1) اختبارات نقيّة لمحرّك evaluate() — نوع دليل لكل من earned و lost.
  2) اختبار متكامل لـ get_live_score() على قاعدة الاختبار مع ساعة متحكَّم بها:
     هبوط max_possible وامتلاء critical_failed عند إعطاء الأسبرين قبل سؤال الحساسية.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_scoring.py
"""

import os
import sys
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

import psycopg
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import service as osce  # noqa: E402
from app.osce.scoring import evaluate  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED
T0 = datetime(2026, 1, 1, 12, 0, 0, tzinfo=timezone.utc)


def ts(sec):
    return T0 + timedelta(seconds=sec)


_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")
    return bool(cond)


# --------------------------- مساعدات للاختبارات النقيّة ---------------------------
def sd(**kw):
    base = {"started_at": T0, "now": T0, "asked_facts": {},
            "findings_requested": {}, "findings_viewed": {}, "interventions": {}}
    base.update(kw)
    return base


def one(et, rule, max_score=1, crit=False):
    item = {"criterion_key": "k", "section": "s", "is_critical": crit,
            "max_score": max_score, "evidence_type": et, "evidence_rule": rule}
    return evaluate(sd_current, [item])[0]


# تُضبط قبل كل استدعاء one() عبر set_sd
sd_current = sd()


def run_pure():
    global sd_current

    # ---- question ----
    sd_current = sd(asked_facts={"pain_site": {"message_id": 11, "ts": T0}})
    r = one("question", {"type": "question", "facts": ["pain_site"], "match": "any"})
    check("question earned", r["status"] == "earned"
          and r["evidence_message_id"] == 11, r["status"])
    sd_current = sd()
    r = one("question", {"type": "question", "facts": ["pain_site"], "match": "any"})
    check("question pending when not asked (never lost)",
          r["status"] == "pending", r["status"])

    # ---- action ----
    sd_current = sd(findings_requested={"heart_rate": {"action_id": 5, "ts": T0}})
    r = one("action", {"type": "action", "findings": ["heart_rate"], "match": "any"})
    check("action earned", r["status"] == "earned"
          and r["evidence_action_id"] == 5, r["status"])
    sd_current = sd(findings_requested={"heart_rate": {"action_id": 5, "ts": T0}})
    r = one("action", {"type": "action", "match": "all",
                       "findings": ["heart_rate", "blood_pressure"]})
    check("action pending when 'all' not met", r["status"] == "pending", r["status"])

    # ---- timing ----
    sd_current = sd(findings_requested={"ecg_12_lead":
                    {"action_id": 7, "ts": ts(100)}})
    r = one("timing", {"type": "timing", "finding": "ecg_12_lead",
                       "within_seconds": 180})
    check("timing earned (within window)", r["status"] == "earned", r["status"])
    sd_current = sd(findings_requested={"ecg_12_lead":
                    {"action_id": 7, "ts": ts(200)}})
    r = one("timing", {"type": "timing", "finding": "ecg_12_lead",
                       "within_seconds": 180})
    check("timing lost (requested too late)", r["status"] == "lost", r["status"])
    sd_current = sd(now=ts(200))  # لم يُطلب والنافذة فاتت
    r = one("timing", {"type": "timing", "finding": "ecg_12_lead",
                       "within_seconds": 180})
    check("timing lost (window passed, no action)", r["status"] == "lost", r["status"])

    # ---- timing (after ref event: action within window after a viewed result) ----
    AFTER_RULE = {"type": "timing",
                  "action": {"intervention": "call_cardiology_ppci"},
                  "after": {"viewed": "ecg_12_lead"},
                  "within_seconds": 120}
    # ECG viewed at 100s, escalation at 150s (50s later) => earned
    sd_current = sd(findings_viewed={"ecg_12_lead": {"action_id": 7, "ts": ts(100)}},
                    interventions={"call_cardiology_ppci": {"action_id": 8, "ts": ts(150)}})
    r = one("timing", AFTER_RULE)
    check("timing-after earned (call within 120s of ECG viewed)",
          r["status"] == "earned" and r["evidence_action_id"] == 8, r["status"])
    # ECG viewed at 100s, escalation at 300s (200s later) => lost
    sd_current = sd(findings_viewed={"ecg_12_lead": {"action_id": 7, "ts": ts(100)}},
                    interventions={"call_cardiology_ppci": {"action_id": 8, "ts": ts(300)}})
    r = one("timing", AFTER_RULE)
    check("timing-after lost (call too late)", r["status"] == "lost", r["status"])
    # ECG viewed at 100s, no call yet, now=150s (still inside window) => pending
    sd_current = sd(now=ts(150),
                    findings_viewed={"ecg_12_lead": {"action_id": 7, "ts": ts(100)}})
    r = one("timing", AFTER_RULE)
    check("timing-after pending (window still open)", r["status"] == "pending", r["status"])
    # ECG viewed at 100s, no call, now=300s (window passed) => lost
    sd_current = sd(now=ts(300),
                    findings_viewed={"ecg_12_lead": {"action_id": 7, "ts": ts(100)}})
    r = one("timing", AFTER_RULE)
    check("timing-after lost (window passed, no call)", r["status"] == "lost", r["status"])
    # ECG not viewed yet, but escalation already done => earned (acted promptly)
    sd_current = sd(interventions={"call_cardiology_ppci": {"action_id": 8, "ts": ts(50)}})
    r = one("timing", AFTER_RULE)
    check("timing-after earned (escalated before ECG viewed)",
          r["status"] == "earned", r["status"])
    # ECG not viewed, no call => pending (window has not started)
    sd_current = sd()
    r = one("timing", AFTER_RULE)
    check("timing-after pending (ECG not viewed, no call)",
          r["status"] == "pending", r["status"])

    # ---- order ----
    sd_current = sd(asked_facts={"drug_allergy": {"message_id": 3, "ts": ts(10)}},
                    interventions={"aspirin_300": {"action_id": 9, "ts": ts(20)}})
    r = one("order", {"type": "order", "first": {"fact": "drug_allergy"},
                      "then": {"intervention": "aspirin_300"}})
    check("order earned (first before then)", r["status"] == "earned", r["status"])
    sd_current = sd(asked_facts={"drug_allergy": {"message_id": 3, "ts": ts(20)}},
                    interventions={"aspirin_300": {"action_id": 9, "ts": ts(10)}})
    r = one("order", {"type": "order", "first": {"fact": "drug_allergy"},
                      "then": {"intervention": "aspirin_300"}})
    check("order lost (then before first)", r["status"] == "lost", r["status"])

    # ---- absence ----
    sd_current = sd(interventions={"aspirin_300": {"action_id": 9, "ts": T0}})
    r = one("absence", {"type": "absence", "intervention": "oxygen",
                        "only_if_any_intervention": True})
    check("absence earned (forbidden avoided)", r["status"] == "earned", r["status"])
    sd_current = sd(interventions={"oxygen": {"action_id": 4, "ts": T0}})
    r = one("absence", {"type": "absence", "intervention": "oxygen",
                        "only_if_any_intervention": True})
    check("absence lost (forbidden given)", r["status"] == "lost", r["status"])

    # ---- order مع any_finding (الفعل قبل أي فحص من القائمة) ----
    rule_any = {"type": "order", "first": {"intervention": "adrenaline_im"},
                "then": {"any_finding": ["ecg_12_lead", "fbc"]},
                "then_optional": True}
    sd_current = sd(interventions={"adrenaline_im": {"action_id": 3, "ts": ts(20)}})
    r = one("order", rule_any)
    check("order any_finding earned (no investigation yet)",
          r["status"] == "earned" and r["evidence_action_id"] == 3, r["status"])
    sd_current = sd(interventions={"adrenaline_im": {"action_id": 3, "ts": ts(20)}},
                    findings_requested={"fbc": {"action_id": 5, "ts": ts(60)}})
    r = one("order", rule_any)
    check("order any_finding earned (investigation after)",
          r["status"] == "earned", r["status"])
    sd_current = sd(interventions={"adrenaline_im": {"action_id": 3, "ts": ts(90)}},
                    findings_requested={"ecg_12_lead": {"action_id": 6, "ts": ts(100)},
                                        "fbc": {"action_id": 5, "ts": ts(30)}})
    r = one("order", rule_any)
    check("order any_finding lost (earliest investigation first)",
          r["status"] == "lost", r["status"])
    sd_current = sd(findings_requested={"fbc": {"action_id": 5, "ts": ts(30)}})
    r = one("order", rule_any)
    check("order any_finding lost (investigation, no action)",
          r["status"] == "lost", r["status"])
    sd_current = sd()
    r = one("order", rule_any)
    check("order any_finding pending (nothing yet)",
          r["status"] == "pending", r["status"])

    # ---- order مع any_intervention (الفحص قبل أي علاج من القائمة) ----
    rule_any_iv = {"type": "order", "first": {"finding": "ecg_12_lead"},
                   "then": {"any_intervention": ["aspirin_300", "oxygen"]},
                   "then_optional": True}
    sd_current = sd(findings_requested={"ecg_12_lead": {"action_id": 2, "ts": ts(20)}})
    r = one("order", rule_any_iv)
    check("order any_intervention earned (ECG requested, no treatment yet)",
          r["status"] == "earned" and r["evidence_action_id"] == 2, r["status"])
    sd_current = sd(findings_requested={"ecg_12_lead": {"action_id": 2, "ts": ts(20)}},
                    interventions={"oxygen": {"action_id": 5, "ts": ts(60)}})
    r = one("order", rule_any_iv)
    check("order any_intervention earned (treatment after the ECG)",
          r["status"] == "earned", r["status"])
    sd_current = sd(findings_requested={"ecg_12_lead": {"action_id": 2, "ts": ts(90)}},
                    interventions={"aspirin_300": {"action_id": 5, "ts": ts(30)},
                                   "oxygen": {"action_id": 6, "ts": ts(100)}})
    r = one("order", rule_any_iv)
    check("order any_intervention lost (earliest treatment before the ECG)",
          r["status"] == "lost", r["status"])
    sd_current = sd(interventions={"aspirin_300": {"action_id": 5, "ts": ts(30)}})
    r = one("order", rule_any_iv)
    check("order any_intervention lost (treatment, no ECG)",
          r["status"] == "lost", r["status"])
    sd_current = sd()
    r = one("order", rule_any_iv)
    check("order any_intervention pending (nothing yet)",
          r["status"] == "pending", r["status"])

    # ---- timing من بداية الجلسة لتدخّل (intervention) ----
    rule_ti = {"type": "timing", "intervention": "adrenaline_im",
               "within_seconds": 180}
    sd_current = sd(interventions={"adrenaline_im": {"action_id": 3, "ts": ts(100)}})
    r = one("timing", rule_ti)
    check("timing intervention earned (in window)",
          r["status"] == "earned" and r["evidence_action_id"] == 3, r["status"])
    sd_current = sd(interventions={"adrenaline_im": {"action_id": 3, "ts": ts(200)}})
    r = one("timing", rule_ti)
    check("timing intervention lost (late)", r["status"] == "lost", r["status"])
    sd_current = sd(now=ts(60))
    r = one("timing", rule_ti)
    check("timing intervention pending (window open)",
          r["status"] == "pending", r["status"])
    sd_current = sd(now=ts(300))
    r = one("timing", rule_ti)
    check("timing intervention lost (window passed)",
          r["status"] == "lost", r["status"])

    # ---- action بالسماعة (مواقع فُحصت) ----
    rule_au = {"type": "action",
               "auscultation": ["aortic", "pulmonary", "tricuspid", "mitral"],
               "match": "any", "min_count": 3}
    sd_current = sd(auscultated={"aortic": {"action_id": 11, "ts": ts(5)},
                                 "mitral": {"action_id": 12, "ts": ts(9)}})
    r = one("action", rule_au)
    check("auscultation action pending (2 of 3 sites)",
          r["status"] == "pending", r["status"])
    sd_current = sd(auscultated={"aortic": {"action_id": 11, "ts": ts(5)},
                                 "mitral": {"action_id": 12, "ts": ts(9)},
                                 "pulmonary": {"action_id": 13, "ts": ts(14)}})
    r = one("action", rule_au)
    check("auscultation action earned (3 sites)",
          r["status"] == "earned" and r["evidence_action_id"] == 11, r)
    sd_current = sd()          # session_data قديم بلا مفتاح auscultated
    sd_current.pop("auscultated", None)
    r = one("action", rule_au)
    check("auscultation action pending (no stethoscope data)",
          r["status"] == "pending", r["status"])

    # ---- hand hygiene before the first examination ----
    rule_hh = {"type": "order", "first": {"protocol": "hand_hygiene"},
               "then": {"first_exam": True}, "then_optional": True}
    sd_current = sd()
    r = one("order", rule_hh)
    check("hand hygiene: nothing done yet -> pending",
          r["status"] == "pending", r["status"])
    sd_current = sd(protocol={"hand_hygiene": {"action_id": 31, "ts": ts(10)}},
                    first_exam=None)
    r = one("order", rule_hh)
    check("hand hygiene done, no exam yet -> earned (evidence = the action)",
          r["status"] == "earned" and r["evidence_action_id"] == 31, r)
    sd_current = sd(protocol={"hand_hygiene": {"action_id": 31, "ts": ts(10)}},
                    first_exam={"action_id": 32, "ts": ts(40)})
    r = one("order", rule_hh)
    check("hand hygiene before the first exam -> earned",
          r["status"] == "earned", r["status"])
    sd_current = sd(protocol={"hand_hygiene": {"action_id": 33, "ts": ts(60)}},
                    first_exam={"action_id": 32, "ts": ts(40)})
    r = one("order", rule_hh)
    check("hand hygiene after the first exam -> lost",
          r["status"] == "lost", r["status"])
    sd_current = sd(first_exam={"action_id": 32, "ts": ts(40)})
    r = one("order", rule_hh)
    check("exam without hand hygiene -> lost", r["status"] == "lost", r["status"])

    # ---- deferred ----
    sd_current = sd()
    r = one("submission", {"type": "submission", "field": "x"})
    check("submission -> deferred", r["status"] == "deferred", r["status"])
    r = one("llm", {"type": "llm"})
    check("llm -> deferred", r["status"] == "deferred", r["status"])


# --------------------------- اختبار متكامل على القاعدة ---------------------------
def _connect():
    return psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)


@contextmanager
def ctx():
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn

    s_o, o_o, n_o = seed_mod.get_connection, osce.get_connection, osce._now
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._now = lambda: ts(100)
    try:
        yield conn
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
        (name, f"{name.replace(' ', '.').lower()}@test.local")).fetchone()["id"]
    conn.execute("INSERT INTO public.student_profiles (user_id, university, "
                 "study_year, preferred_language) VALUES (%s,'U','year_4','ar');", (uid,))
    return uid


def run_db():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP db test: cannot reach '{TEST_DB}': {exc}")
        return

    with ctx() as conn:
        seed_mod.seed_case(SEED_FILE)
        cid = conn.execute("SELECT id FROM public.clinical_cases "
                           "WHERE title='Chest pain – Anterior STEMI';").fetchone()["id"]
        uid = _mk_student(conn, "Scorer")
        sess = osce.create_session(uid, cid)
        sid = sess["session_id"]
        cvid = conn.execute("SELECT case_version_id FROM public.osce_sessions "
                            "WHERE id=%s;", (sid,)).fetchone()["case_version_id"]
        # ثبّت بداية الجلسة على T0 ليكون الزمن متّسقًا مع ما نُدخله
        conn.execute("UPDATE public.osce_sessions SET started_at=%s WHERE id=%s;",
                     (T0, sid))
        asp = conn.execute("SELECT id FROM public.case_interventions WHERE "
                           "case_version_id=%s AND intervention_key='aspirin_300';",
                           (cvid,)).fetchone()["id"]

        # سيناريو خطير: أُعطي الأسبرين (T0+10) قبل سؤال الحساسية (T0+70)
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, case_intervention_id, action_details, created_at) "
            "VALUES (%s,%s,'intervention_given',%s,'{}',%s);",
            (sid, cvid, asp, ts(10)))
        conn.execute(
            "INSERT INTO public.session_messages (session_id, speaker, "
            "message_text, input_method, sequence_number, matched_fact_keys, "
            "created_at) VALUES (%s,'student','عندك حساسية؟','text',2,%s,%s);",
            (sid, ["drug_allergy"], ts(70)))

        score = osce.get_live_score(sid, uid)
        # الإعداد مفعّل (OSCE_CRITICAL_ITEMS=true): القائمة كما في القاعدة السابقة.
        old = settings.osce_critical_items
        settings.osce_critical_items = True
        try:
            with_critical = osce.get_live_score(sid, uid)
        finally:
            settings.osce_critical_items = old

    check("total is 56", score["total"] == 56, score["total"])
    lost = {i["key"] for s in score["sections"] for i in s["items"] if i["status"] == "lost"}
    # الأسبرين قبل سؤال الحساسية وقبل طلب الـECG: البندان يخسران علامتيهما (1 + 2) فقط.
    check("no critical items by default: the two order items are lost, critical_failed is empty",
          {"sf_allergy_before_aspirin", "inv_ecg_before_treatment"} <= lost
          and score["critical_failed"] == [], (sorted(lost), score["critical_failed"]))
    check("setting on: critical_failed has allergy-before-aspirin",
          "sf_allergy_before_aspirin" in with_critical["critical_failed"],
          with_critical["critical_failed"])
    check("setting on: critical_failed has ECG-before-treatment (aspirin given before the ECG)",
          "inv_ecg_before_treatment" in with_critical["critical_failed"],
          with_critical["critical_failed"])
    check("max_possible dropped by the lost points (1 + 2)",
          score["max_possible"] == score["total"] - 3,
          (score["max_possible"], score["total"]))
    # current = aspirin action (2) + oxygen-absence earned (1) = 3
    check("current_score = 3 (aspirin 2 + avoided-oxygen 1)",
          score["current_score"] == 3, score["current_score"])
    # الأسبرين كفعل مكسوب
    flat = {it["key"]: it["status"] for s in score["sections"] for it in s["items"]}
    check("sf_aspirin_300 earned", flat.get("sf_aspirin_300") == "earned",
          flat.get("sf_aspirin_300"))
    check("sf_allergy_before_aspirin lost",
          flat.get("sf_allergy_before_aspirin") == "lost",
          flat.get("sf_allergy_before_aspirin"))


def run():
    run_pure()
    run_db()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
