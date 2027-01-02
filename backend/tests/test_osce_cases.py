"""اختبارات ملفات الحالات (seeds/*.json): الفحص الآلي + الزرع.

الجزء الأول نقيّ (بدون قاعدة بيانات): كل ملف حالة ينجح في validate_case،
والأخطاء المقصودة تُكتشف. الجزء الثاني على قاعدة الاختبار المنفصلة فقط
(med_companion_test) داخل معاملة تُلغى في النهاية: زرع الحالات الجديدة لا
يغيّر صفوف أبو أحمد.
التشغيل:  .\\.venv\\Scripts\\python.exe tests\\test_osce_cases.py
"""

import copy
import shutil
import subprocess
import glob
import json
from datetime import datetime, timedelta, timezone
import os
import sys
import tempfile
from contextlib import contextmanager

import psycopg
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import service as osce  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402
from fastapi import HTTPException  # noqa: E402

from app.osce import auscultation  # noqa: E402
from app.osce import treatments  # noqa: E402
from app.osce.scoring import evaluate, final_result, treatment_deductions  # noqa: E402
from seeds import validate_case as vc  # noqa: E402
from seeds.validate_case import (EVIDENCE_TYPES, SECTIONS,  # noqa: E402
                                 validate_case)

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEEDS_DIR = os.path.dirname(seed_mod.DEFAULT_SEED)
ABU_AHMAD = seed_mod.DEFAULT_SEED
NEW_FILES = ["abu_jihad_copd.json", "um_omar_ugib.json", "dana_anaphylaxis.json",
             "abu_salim_as.json", "um_jamil_af.json", "abu_yousef_cirrhosis.json",
             "saja_asthma.json", "um_yazan_pe.json", "qusai_pneumothorax.json",
             "abu_mahmoud_cap.json", "majd_dka.json",
             "nisreen_appendicitis.json", "um_rami_cholecystitis.json",
             "abu_nidal_sbo.json", "rana_sah.json"]
ALL_FILES = ["abu_ahmad_stemi.json"] + NEW_FILES
# الدفعة C (2026-12-17): مصادر على مستوى البند لكل حقيقة سريرية (validate_case strict_sources).
BATCH_C = ["nisreen_appendicitis.json", "um_rami_cholecystitis.json",
           "abu_nidal_sbo.json", "rana_sah.json"]
_results = []

# المتوقَّع لكل حالة: الأفاتار، العلامات الظاهرة، والبنود الحرجة.
EXPECTED = {
    "abu_ahmad_stemi.json": {
        "avatar": "male_mid",
        "signs": [("pallor", "moderate"), ("sweating", "moderate")],
    },
    "abu_jihad_copd.json": {
        "avatar": "male_mid",
        "signs": [("cyanosis", "mild")],
        "critical": {"sf_controlled_oxygen"},
    },
    "um_omar_ugib.json": {
        "avatar": "female_old",
        "signs": [("pallor", "severe"), ("sweating", "moderate")],
        "critical": {"sf_two_iv_lines", "sf_iv_fluids", "sf_glasgow_blatchford"},
    },
    "dana_anaphylaxis.json": {
        "avatar": "female_young",
        "signs": [("erythema", "moderate")],
        "critical": {"sf_adrenaline_im", "sf_adrenaline_before_investigations"},
    },
    "abu_salim_as.json": {
        "avatar": "male_old",
        "signs": [],
        "critical": {"sf_heart_team_referral", "sf_no_exercise_test"},
    },
    "um_jamil_af.json": {
        "avatar": "female_old",
        "signs": [],
        "critical": {"inv_ecg_12_lead", "sf_no_early_cardioversion",
                     "sf_anticoagulation"},
    },
    "abu_yousef_cirrhosis.json": {
        "avatar": "male_mid",
        "signs": [("jaundice", "moderate")],
        "critical": {"inv_ascitic_tap", "sf_sbp_antibiotics"},
    },
    "saja_asthma.json": {
        "avatar": "female_young",
        "signs": [],
        "critical": {"inv_peak_flow", "sf_salbutamol", "sf_steroids"},
    },
    "um_yazan_pe.json": {
        "avatar": "female_mid",
        "signs": [],
        "critical": {"sf_bleeding_before_anticoag"},
    },
    "qusai_pneumothorax.json": {
        "avatar": "male_young",
        "signs": [],
        "critical": {"sf_cxr_before_procedure"},
    },
    "abu_mahmoud_cap.json": {
        "avatar": "male_old",
        "signs": [("sweating", "mild")],
        "critical": {"sf_allergy_before_abx"},
    },
    "majd_dka.json": {
        "avatar": "male_young",
        "signs": [],
        "critical": {"sf_fluids_before_insulin", "sf_k_before_insulin"},
    },
    "nisreen_appendicitis.json": {
        "avatar": "female_young",
        "signs": [],
        "critical": {"sf_hcg_before_imaging"},
    },
    "um_rami_cholecystitis.json": {
        "avatar": "female_mid",
        "signs": [("sweating", "mild")],
        "critical": {"sf_allergy_before_abx", "sf_antibiotics_iv"},
    },
    "abu_nidal_sbo.json": {
        "avatar": "male_old",
        "signs": [],
        "critical": {"sf_ngt_decompression", "sf_iv_fluids", "sf_ct_before_surgery"},
    },
    "rana_sah.json": {
        "avatar": "female_mid",
        "signs": [],
        "critical": {"sf_ct_before_lp", "sf_neurosurgery_referral"},
    },
}


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")


def _load(name):
    with open(os.path.join(SEEDS_DIR, name), "r", encoding="utf-8") as f:
        return json.load(f)


def _rule(data, key):
    return next(r for r in data["rubric"] if r["criterion_key"] == key)


def _ideal_session(data):
    """session_data لطالب مثالي: كل الأسئلة، كل الفحوصات (طلبًا وفتحًا)، كل التدخّلات
    التي يطلبها التقييم ما عدا الممنوعة، تعقيم اليدين والسماعة، وإجابة تسليم مبنية من
    القواعد. الترتيب الزمني ترتيب طوبولوجي لقيود قواعد order (يُرجِع None إن وُجدت دورة)."""
    rub = data["rubric"]
    findings = {f["finding_key"]: f for f in data["findings"]}
    forbidden = {r["evidence_rule"]["intervention"] for r in rub
                 if r["evidence_type"] == "absence"}
    wanted = set()
    for r in rub:
        er = r["evidence_rule"]
        if r["evidence_type"] == "action":
            wanted |= set(er.get("interventions", []))
        elif r["evidence_type"] == "order":
            for ref in (er["first"], er["then"]):
                wanted |= set([ref["intervention"]] if "intervention" in ref
                              else ref.get("any_intervention", []))
    ivs = sorted(wanted - forbidden)
    exam_types = ("vital_sign", "physical_exam")
    exam_nodes = [f"finding:{k}" for k, f in findings.items()
                  if f["finding_type"] in exam_types] + ["ausc:all"]
    nodes = (["protocol:hand_hygiene"] + [f"fact:{f['fact_key']}" for f in data["facts"]]
             + [f"finding:{k}" for k in findings] + [f"viewed:{k}" for k in findings]
             + [f"iv:{k}" for k in ivs] + ["ausc:all"])
    edges = {(f"finding:{k}", f"viewed:{k}") for k in findings}

    def expand(ref):
        if "fact" in ref:
            return [f"fact:{ref['fact']}"]
        if "intervention" in ref:
            return [f"iv:{ref['intervention']}"] if ref["intervention"] in ivs else []
        if "any_intervention" in ref:
            return [f"iv:{k}" for k in ref["any_intervention"] if k in ivs]
        if "viewed" in ref:
            return [f"viewed:{ref['viewed']}"]
        if "finding" in ref:
            return [f"finding:{ref['finding']}"]
        if "any_finding" in ref:
            return [f"finding:{k}" for k in ref["any_finding"]]
        if "protocol" in ref:
            return [f"protocol:{ref['protocol']}"]
        if "first_exam" in ref:
            return exam_nodes
        return []

    for r in rub:
        if r["evidence_type"] == "order":
            for a in expand(r["evidence_rule"]["first"]):
                for b in expand(r["evidence_rule"]["then"]):
                    edges.add((a, b))
        elif r["evidence_type"] == "action" and "before" in r["evidence_rule"]:
            # «... قبل كذا»: الأفعال المطلوبة تسبق الحدث المرجعي
            er = r["evidence_rule"]
            mine = ([f"finding:{k}" for k in er.get("findings", [])]
                    + [f"iv:{k}" for k in er.get("interventions", []) if k in ivs])
            for a in mine:
                for b in expand(er["before"]):
                    edges.add((a, b))
    indeg = {n: 0 for n in nodes}
    for _, b in edges:
        indeg[b] += 1
    ready, order = [n for n in nodes if indeg[n] == 0], []
    while ready:
        n = ready.pop(0)
        order.append(n)
        for a, b in sorted(edges):
            if a == n:
                indeg[b] -= 1
                if indeg[b] == 0:
                    ready.append(b)
    if len(order) != len(nodes):
        return None  # دورة في القيود
    t0 = datetime(2026, 1, 1, 12, 0, tzinfo=timezone.utc)
    sd = {"started_at": t0, "now": t0 + timedelta(seconds=10 * (len(order) + 2)),
          "asked_facts": {}, "findings_requested": {}, "findings_viewed": {},
          "interventions": {}, "auscultated": {}, "protocol": {}, "first_exam": None,
          "submission": {}}
    for i, n in enumerate(order, 1):
        kind, _, key = n.partition(":")
        ev = {"action_id": i, "ts": t0 + timedelta(seconds=10 * i)}
        if kind == "fact":
            sd["asked_facts"][key] = {"message_id": i, "ts": ev["ts"]}
        elif kind == "finding":
            sd["findings_requested"][key] = ev
        elif kind == "viewed":
            sd["findings_viewed"][key] = ev
        elif kind == "iv":
            sd["interventions"][key] = ev
        elif kind == "protocol":
            sd["protocol"][key] = ev
        elif kind == "ausc":
            sd["auscultated"] = {site: ev for site in vc.AUSCULTATION_SITES}
        if sd["first_exam"] is None and n in exam_nodes:
            sd["first_exam"] = ev
    for r in rub:
        if r["evidence_type"] != "submission":
            continue
        er, words = r["evidence_rule"], []
        if "synonyms" in er:
            words.append(er["synonyms"][0])
        if "any" in er:
            words += [er["any"][0]] + er.get("and_any", [])[:1]
        if "groups" in er:
            words += [g[0] for g in er["groups"].values()]
        sd["submission"][er["field"]] = (sd["submission"].get(er["field"], "")
                                         + " ; " + " ; ".join(words))
    return sd


def _order_session(data, events):
    """جلسة صغيرة: events = [(نوع، مفتاح)] بترتيبها الزمني. للتحقق من بنود «أولًا/بعد/قبل»."""
    t0 = datetime(2026, 1, 1, 12, 0, tzinfo=timezone.utc)
    sd = {"started_at": t0, "now": t0 + timedelta(minutes=9),
          "asked_facts": {}, "findings_requested": {}, "findings_viewed": {},
          "interventions": {}, "auscultated": {}, "protocol": {}, "first_exam": None,
          "submission": {"proposed_diagnosis": "", "differential_diagnosis": "",
                         "diagnostic_reasoning": "", "management_plan": ""}}
    for n, (kind, key) in enumerate(events, 1):
        bucket = {"finding": "findings_requested", "iv": "interventions"}[kind]
        assert key in ({f["finding_key"] for f in data["findings"]} if kind == "finding"
                       else {i["intervention_key"] for i in data["interventions"]}), key
        sd[bucket].setdefault(key, {"action_id": n, "ts": t0 + timedelta(seconds=20 * n)})
    return sd


# I-655: البند الذي يقول اسمه «أولًا / بعد / قبل» يتحقق من هذا الترتيب.
# (ملف، بند، ترتيب صحيح، ترتيب خاطئ)
ORDER_IN_NAME = [
    ("abu_jihad_copd.json", "inv_abg_repeat",
     [("finding", "abg"), ("iv", "oxygen_controlled"), ("finding", "abg_repeat")],
     [("finding", "abg"), ("finding", "abg_repeat"), ("iv", "oxygen_controlled")]),
    ("rana_sah.json", "inv_ct_head",
     [("finding", "ct_head"), ("finding", "ecg"), ("finding", "fbc")],
     [("finding", "ecg"), ("finding", "lumbar_puncture"), ("finding", "fbc"), ("finding", "ct_head")]),
    ("um_rami_cholecystitis.json", "inv_ultrasound",
     [("finding", "fbc"), ("finding", "us_abdomen"), ("finding", "chest_xray")],
     [("finding", "chest_xray"), ("finding", "us_abdomen")]),
    ("nisreen_appendicitis.json", "inv_ultrasound",
     [("finding", "urine_hcg"), ("finding", "us_abdomen_pelvis"), ("finding", "ct_abdomen")],
     [("finding", "ct_abdomen"), ("finding", "us_abdomen_pelvis")]),
    ("um_yazan_pe.json", "inv_bloods",
     [("finding", "fbc"), ("finding", "u_and_e"), ("iv", "apixaban"), ("finding", "clotting")],
     [("finding", "fbc"), ("iv", "apixaban"), ("finding", "u_and_e"), ("finding", "clotting")]),
]


def run_order_in_name():
    for name, key, good, bad in ORDER_IN_NAME:
        data = _load(name)
        rule = [_rule(data, key)]
        st = evaluate(_order_session(data, good), rule)[0]["status"]
        check(f"{name}: '{key}' in the order its name says -> earned", st == "earned", st)
        st = evaluate(_order_session(data, bad), rule)[0]["status"]
        check(f"{name}: '{key}' in the other order -> lost", st == "lost", st)
    pe = _load("um_yazan_pe.json")
    st = evaluate(_order_session(pe, [("finding", "fbc"), ("finding", "clotting")]),
                  [_rule(pe, "inv_bloods")])[0]["status"]
    check("pe: bloods requested and no anticoagulant yet -> earned", st == "earned", st)
    st = evaluate(_order_session(pe, [("finding", "fbc")]), [_rule(pe, "inv_bloods")])[0]["status"]
    check("pe: one blood test only, no anticoagulant yet -> still pending", st == "pending", st)


def _unsafe_session(data):
    """طالب غير آمن: مثل المثالي لكنه يعكس كل قاعدة order حرجة (اللاحق قبل السابق)
    ويعطي كل تدخّل ممنوع (absence). كل بند حرج يجب أن يصبح lost أو (للـaction) pending."""
    sd = _ideal_session(data)
    if sd is None:
        return None
    sd = copy.deepcopy(sd)
    late = sd["now"] + timedelta(seconds=5)

    def _bucket(ref):
        if "fact" in ref:
            return "asked_facts", ref["fact"], "message_id"
        if "intervention" in ref:
            return "interventions", ref["intervention"], "action_id"
        if "any_intervention" in ref:
            return "interventions", ref["any_intervention"][0], "action_id"
        if "viewed" in ref:
            return "findings_viewed", ref["viewed"], "action_id"
        if "finding" in ref:
            return "findings_requested", ref["finding"], "action_id"
        if "any_finding" in ref:
            return "findings_requested", ref["any_finding"][0], "action_id"
        return None

    crit = [r for r in data["rubric"] if r["is_critical"]]
    for r in crit:  # أوّلاً: لا يعطي الإجراءات الحرجة
        er = r["evidence_rule"]
        if r["evidence_type"] == "action":
            for k in er.get("interventions", []):
                sd["interventions"].pop(k, None)
            for k in er.get("findings", []):
                sd["findings_requested"].pop(k, None)
    for r in data["rubric"]:  # يعطي كل الممنوعات (absence) في النهاية
        if r["evidence_type"] == "absence":
            sd["interventions"].setdefault(r["evidence_rule"]["intervention"],
                                           {"action_id": 9003, "ts": late})
    for r in crit:  # ثمّ يعكس كل قاعدة ترتيب حرجة: اللاحق (حتى الممنوع) أوّلاً، والسابق آخرًا
        er = r["evidence_rule"]
        if r["evidence_type"] == "order":
            first, then = _bucket(er["first"]), _bucket(er["then"])
            if first:
                sd[first[0]][first[1]] = {first[2]: 9000, "ts": late}
            if then:
                sd[then[0]][then[1]] = {then[2]: 9001, "ts": sd["started_at"] + timedelta(seconds=1)}
    return sd


def _weak_safe_session(data):
    """طالب ضعيف لكن آمن: تواصل، تعقيم اليدين، العلامات الحيوية، ومعلومتان، بلا تدخّلات
    ولا فحوصات ولا تسليم. لا يفقد أي بند حرج، لكنه تحت علامة النجاح."""
    t0 = datetime(2026, 1, 1, 12, 0, tzinfo=timezone.utc)
    sd = {"started_at": t0, "now": t0 + timedelta(minutes=9),
          "asked_facts": {}, "findings_requested": {}, "findings_viewed": {},
          "interventions": {}, "auscultated": {}, "protocol": {}, "first_exam": None,
          "submission": {"proposed_diagnosis": "", "differential_diagnosis": "",
                         "diagnostic_reasoning": "", "management_plan": ""}}
    sd["protocol"]["hand_hygiene"] = {"action_id": 1, "ts": t0 + timedelta(seconds=10)}
    for i, k in enumerate(("heart_rate", "blood_pressure", "respiratory_rate",
                           "oxygen_saturation", "temperature"), 2):
        ev = {"action_id": i, "ts": t0 + timedelta(seconds=10 * i)}
        sd["findings_requested"][k] = ev
        sd["findings_viewed"][k] = ev
        if sd["first_exam"] is None:
            sd["first_exam"] = ev
    for i, k in enumerate(("presenting_complaint", "drug_allergy"), 10):
        sd["asked_facts"][k] = {"message_id": i, "ts": t0 + timedelta(seconds=10 * i)}
    return sd


def _good_session(data):
    """طالب جيد: المثالي، لكنه ينسى سؤال تاريخ مرضي من كل أربعة (البند الرابع، الثامن...).
    سؤال تحتاجه قاعدة ترتيب (مثل الحساسية قبل المضاد) لا يُنسى."""
    sd = copy.deepcopy(_ideal_session(data))
    needed = set()
    for r in data["rubric"]:
        if r["evidence_type"] == "order":
            for ref in (r["evidence_rule"]["first"], r["evidence_rule"]["then"]):
                if "fact" in ref:
                    needed.add(ref["fact"])
    n = 0
    for r in data["rubric"]:
        if r["evidence_type"] != "question":
            continue
        n += 1
        facts = r["evidence_rule"].get("facts", [])
        if n % 4 == 0 and not any(f in needed for f in facts):
            for f in facts:
                sd["asked_facts"].pop(f, None)
    return sd


def _give_all(data, sd):
    """يعطي في آخر الجلسة كل علاج وتصعيد لم يُعطَ بعد، بترتيب القائمة."""
    t = max([sd["now"]] + [e["ts"] for e in sd["interventions"].values()])
    for n, it in enumerate(sorted(data["interventions"],
                                  key=lambda x: x.get("display_order", 0)), 9000):
        if it["intervention_key"] not in sd["interventions"]:
            t += timedelta(seconds=5)
            sd["interventions"][it["intervention_key"]] = {"action_id": n, "ts": t}
    sd["now"] = t + timedelta(seconds=5)
    return sd


def _everything_only_session(data):
    """يضغط «أعطِ» على كل علاج وتصعيد ولا يفعل شيئًا آخر."""
    t0 = datetime(2026, 1, 1, 12, 0, tzinfo=timezone.utc)
    return _give_all(data, {
        "started_at": t0, "now": t0 + timedelta(seconds=30),
        "asked_facts": {}, "findings_requested": {}, "findings_viewed": {},
        "interventions": {}, "auscultated": {}, "protocol": {}, "first_exam": None,
        "submission": {"proposed_diagnosis": "", "differential_diagnosis": "",
                       "diagnostic_reasoning": "", "management_plan": ""}})


MARKS = {"wrong": 2, "harmful": 3}


def _final(data, sd, critical_items=False):
    """النتيجة النهائية كما تُحسب عند التسليم: البنود ثم خصم العلاج الخاطئ."""
    items = evaluate(sd, data["rubric"])
    classes = treatments.from_case_data(data)
    given = sorted(sd["interventions"], key=lambda k: (sd["interventions"][k]["ts"],
                                                       sd["interventions"][k]["action_id"]))
    ded = treatment_deductions(data["rubric"], items, given, classes, MARKS)
    return final_result(items, data["version"]["pass_mark"],
                        critical_items=critical_items, deductions=ded), ded


def _score(res, data):
    pts = sum(r["points"] for r in res)
    lost_crit = sorted(r["key"] for r in res if r["is_critical"] and r["status"] == "lost")
    return pts, lost_crit


# --------------------------- الجزء النقيّ ---------------------------
def run_pure():
    files = sorted(os.path.basename(p)
                   for p in glob.glob(os.path.join(SEEDS_DIR, "*.json")))
    check("the four case files exist",
          set(EXPECTED) <= set(files), files)

    for name in files:
        data = _load(name)
        errors = validate_case(data)
        check(f"{name}: valid", not errors, errors[:5])
        file_errors = vc.validate_file(os.path.join(SEEDS_DIR, name))
        check(f"{name}: case_key equals the file name", not file_errors, file_errors[:3])
        shown = data["case"].get("display_title", "")
        check(f"{name}: display_title is the complaint at the start of the title",
              data["case"]["title"].startswith(shown + " – "), shown)
        types = {r["evidence_type"] for r in data["rubric"]}
        # قرار 2026-12-16: لا درجات على الوقت (timing)؛ الأوقات تُسجَّل للعرض فقط.
        check(f"{name}: all rule types except timing (no time-based scoring)",
              types == EVIDENCE_TYPES - {"timing"},
              types ^ (EVIDENCE_TYPES - {"timing"}))
        # ceil(60%) بحساب صحيح: (3t + 4) // 5، بلا floats.
        total = sum(r.get("max_score", 1) for r in data["rubric"])
        check(f"{name}: pass mark is ceil(60% of the total)",
              data["version"]["pass_mark"] == (3 * total + 4) // 5,
              (data["version"]["pass_mark"], total))
        sd = _ideal_session(data)
        check(f"{name}: ideal order of actions exists (no cycle in the order rules)",
              sd is not None)
        if sd is not None:
            res = evaluate(sd, data["rubric"])
            not_earned = [(r["key"], r["status"]) for r in res
                          if r["status"] != "earned"
                          and not (r["status"] == "deferred" and _rule(data, r["key"])["evidence_type"] == "llm")]
            check(f"{name}: an ideal student earns 100% of the non-LLM points",
                  not not_earned, not_earned)
            # النتيجة النهائية كما تُحسب بعد التسليم (البنود الآلية فقط).
            fin = final_result(evaluate(sd, data["rubric"]), data["version"]["pass_mark"])
            check(f"{name}: final result: ideal student passes on the automatic items",
                  fin["passed"] and fin["current_score"] == fin["total"], fin)
            # أول بند حرج من نوع action: نحذف كل تدخّلاته (البدائل أيضًا) => لم يتحقق => رسوب.
            crit = next((r for r in data["rubric"] if r["is_critical"]
                         and r["evidence_type"] == "action"
                         and r["evidence_rule"].get("interventions")), None)
            if crit:
                skip = copy.deepcopy(sd)
                for iv in crit["evidence_rule"]["interventions"]:
                    skip["interventions"].pop(iv, None)
                items = evaluate(skip, data["rubric"])
                fin = final_result(items, data["version"]["pass_mark"])
                check(f"{name}: final result: missing only '{crit['criterion_key']}' still passes "
                      "on the mark (no critical items)",
                      fin["passed"] and fin["critical_failed"] == []
                      and fin["current_score"] < fin["total"], fin)
                fin = final_result(items, data["version"]["pass_mark"], critical_items=True)
                check(f"{name}: final result: with critical items on, never doing "
                      f"'{crit['criterion_key']}' fails",
                      not fin["passed"] and crit["criterion_key"] in fin["critical_failed"],
                      fin["critical_failed"])
            # ثلاثة طلاب على كل حالة، بالقاعدتين معًا (بلا بنود حرجة + خصم العلاج الخاطئ).
            classes = treatments.from_case_data(data)
            bad = {k for k, c in classes.items() if c["class"] in ("wrong", "harmful")}
            good, good_ded = _final(data, _good_session(data))
            check(f"{name}: a good student passes, with no deduction",
                  good["passed"] and good_ded == [], (good["current_score"], good["pass_mark"]))
            only, only_ded = _final(data, _everything_only_session(data))
            check(f"{name}: giving everything and doing nothing else fails",
                  not only["passed"] and {d["key"] for d in only_ded} == bad,
                  (only["current_score"], only["pass_mark"]))
            both, both_ded = _final(data, _give_all(data, _good_session(data)))
            whole = sum(d["marks"] for d in both_ded)
            check(f"{name}: a good student who also gives everything loses 2 or 3 marks "
                  "for each wrong or harmful treatment, its own rubric item included",
                  {d["key"] for d in both_ded} == bad and bad
                  and all(d["marks"] == MARKS[d["treatment_class"]] for d in both_ded)
                  and all(d["deducted"] + d["item_marks"] == d["marks"] for d in both_ded)
                  and good["current_score"] - both["current_score"] == whole,
                  (good["current_score"], both["current_score"], whole))
        sections = {r["section"] for r in data["rubric"]}
        check(f"{name}: all seven sections", sections == SECTIONS,
              SECTIONS - sections)
        # كل خيار علاج أو تصعيد مصنَّف، والخاطئ والمؤذي لهما سبب قصير من ملف الحالة.
        ivs = data["interventions"]
        check(f"{name}: every treatment and escalation option has a class",
              all(i.get("treatment_class") in treatments.CLASSES for i in ivs),
              [i["intervention_key"] for i in ivs
               if i.get("treatment_class") not in treatments.CLASSES])
        check(f"{name}: every wrong or harmful option has a short reason",
              all((i.get("class_reason") or "").strip() for i in ivs
                  if i.get("treatment_class") in ("wrong", "harmful")))
        check(f"{name}: the classes the station uses are read from this file",
              treatments.classes_for(data["case"]["case_key"])
              == treatments.from_case_data(data))
        if name in BATCH_C:
            # مصادر على مستوى البند: كل حقيقة/فحص/تدخّل له source (اقتباس <= 15 كلمة) أو authored.
            strict = validate_case(data, strict_sources=True)
            check(f"{name}: item-level sources (strict)", not strict, strict[:5])
            rev = data.get("review") or {}
            check(f"{name}: review block with reasons at the top of the file",
                  list(data)[1] == "review" and rev.get("needs_review") is True
                  and len(rev.get("items", [])) >= 5, list(data)[:3])
            crit_types = {r["evidence_type"] for r in data["rubric"] if r["is_critical"]}
            check(f"{name}: criticals are order rules or safety actions only (no timing)",
                  crit_types <= {"order", "action", "absence"}
                  and all(r["section"] == "safety" for r in data["rubric"] if r["is_critical"]),
                  crit_types)
            colours = [s for s in data["version"]["avatar_settings"]["signs"]
                       if s["type"] in vc.COLOUR_SIGNS]
            check(f"{name}: at most one colour sign", len(colours) <= 1, colours)
            # محاكاة: طالب غير آمن يفقد كل البنود الحرجة؛ طالب ضعيف-آمن لا يفقد حرجًا لكنه يرسب.
            pass_mark = data["version"]["pass_mark"]
            crit_keys = sorted(r["criterion_key"] for r in data["rubric"] if r["is_critical"])
            crit_order_abs = sorted(r["criterion_key"] for r in data["rubric"]
                                    if r["is_critical"] and r["evidence_type"] in ("order", "absence"))
            if sd is not None:
                ideal_pts, ideal_lost = _score(evaluate(sd, data["rubric"]), data)
                check(f"{name}: ideal student passes with no critical lost",
                      ideal_pts >= pass_mark and not ideal_lost, (ideal_pts, pass_mark, ideal_lost))
                unsafe = evaluate(_unsafe_session(data), data["rubric"])
                u_lost = sorted(r["key"] for r in unsafe if r["is_critical"] and r["status"] == "lost")
                # إجراء حرج هو «اللاحق» في قاعدة ترتيب حرجة يُنفَّذ (مبكرًا) لكسر الترتيب، فيُستثنى.
                then_ivs = set()
                for r in data["rubric"]:
                    if r["is_critical"] and r["evidence_type"] == "order":
                        t = r["evidence_rule"]["then"]
                        then_ivs |= set([t["intervention"]] if "intervention" in t
                                        else t.get("any_intervention", []))
                expect_missed = sorted(
                    r["criterion_key"] for r in data["rubric"] if r["is_critical"]
                    and not (r["evidence_type"] == "action"
                             and set(r["evidence_rule"].get("interventions", [])) & then_ivs))
                u_missed = sorted(r["key"] for r in unsafe if r["is_critical"] and r["status"] != "earned")
                check(f"{name}: unsafe student loses every critical order/absence rule and earns no critical",
                      u_lost == crit_order_abs and u_missed == expect_missed, (u_lost, u_missed))
                weak = evaluate(_weak_safe_session(data), data["rubric"])
                w_pts, w_lost = _score(weak, data)
                check(f"{name}: weak-but-safe student fails without losing a critical",
                      w_pts < pass_mark and not w_lost, (w_pts, pass_mark, w_lost))
        exp = EXPECTED.get(name)
        if not exp:
            continue
        s = data["version"]["avatar_settings"]
        check(f"{name}: avatar {exp['avatar']}", s.get("avatar") == exp["avatar"],
              s.get("avatar"))
        got = [(x["type"], x["severity"]) for x in s.get("signs", [])]
        check(f"{name}: signs", got == exp["signs"], got)
        if "critical" in exp:
            crit = {r["criterion_key"] for r in data["rubric"] if r["is_critical"]}
            check(f"{name}: critical items", crit == exp["critical"], crit)

    # ---- السماعة: القوائم متطابقة بين الخادم والفحص الآلي، وكل حالة لها الحقل ----
    check("stethoscope sites match between server and validator",
          set(auscultation.SITES) == vc.AUSCULTATION_SITES
          and auscultation.HEART_SITES == vc.HEART_SITES
          and auscultation.LUNG_SITES == vc.LUNG_SITES)
    check("stethoscope sounds match between server and validator",
          set(auscultation.SOUNDS) == vc.AUSCULTATION_SOUNDS)
    # الربط المقصود لكل حالة، موقعًا موقعًا: أي تعديل يغيّر صوت موقع يُسقط الاختبار.
    def table(heart, lungs, **sites):
        t = {k: heart for k in auscultation.HEART_SITES}
        t.update({k: lungs for k in auscultation.LUNG_SITES})
        t.update(sites)
        return t
    want_sounds = {
        "abu_ahmad_stemi.json": table("normal", "vesicular", mitral="s41"),
        "abu_jihad_copd.json": table("normal", "wheeze"),
        "um_omar_ugib.json": table("normal", "vesicular"),
        "dana_anaphylaxis.json": table("normal", "wheeze"),
        # تضيّق الأبهر: نفخة as-early في مواقع القلب الأربعة (لا يوجد ملف لنفخة
        # متأخرة الذروة ولا موقع للسباتي)؛ الرجفان: لا يوجد ملف نظم غير منتظم.
        "abu_salim_as.json": table("as-early", "vesicular"),
        "um_jamil_af.json": table("normal", "vesicular"),
        "abu_yousef_cirrhosis.json": table("normal", "vesicular"),
        "saja_asthma.json": table("normal", "wheeze"),
        "um_yazan_pe.json": table("normal", "vesicular"),
        # استرواح الصدر: الرئة اليسرى صامتة (absent) في مواقعها الأربعة (None = صمت).
        "qusai_pneumothorax.json": table("normal", "vesicular", **{
            s: None for s in ("lung_front_upper_left", "lung_front_lower_left",
                              "lung_back_upper_left", "lung_back_lower_left")}),
        "abu_mahmoud_cap.json": table("normal", "vesicular",
                                      lung_front_lower_right="crackles",
                                      lung_back_lower_right="crackles"),
        "majd_dka.json": table("normal", "vesicular"),
        # الدفعة C: لا موقع بطن للسماعة، فأصوات الأمعاء نصّ فقط؛ الصدر طبيعي في الأربع.
        "nisreen_appendicitis.json": table("normal", "vesicular"),
        "um_rami_cholecystitis.json": table("normal", "vesicular"),
        "abu_nidal_sbo.json": table("normal", "vesicular"),
        "rana_sah.json": table("normal", "vesicular"),
    }
    check("every case file has an intended stethoscope table",
          set(want_sounds) == {os.path.basename(p) for p in ALL_FILES},
          sorted(want_sounds))
    station = os.path.join(os.path.dirname(os.path.dirname(SEEDS_DIR)),
                           "mobile", "web", "patient_station")
    for name, want in want_sounds.items():
        cfg = _load(name)["version"]["avatar_settings"]
        s = auscultation.site_sounds(cfg)
        diff = {k: (s.get(k), want[k]) for k in want if s.get(k) != want[k]}
        check(f"{name}: stethoscope sound at each of the 12 sites",
              s == want, diff)
        # الموقع الصامت (None) بلا ملف صوت أصلًا.
        missing = [n for n in sorted(v for v in set(s.values()) if v) if not os.path.isfile(
            os.path.join(station, "sounds", "auscultation", n + ".mp3"))]
        check(f"{name}: every mapped sound has its mp3 in the station",
              not missing, missing)
    check("Um Omar: all default (no overrides in the file)",
          want_sounds["um_omar_ugib.json"] == auscultation.site_sounds({}))
    # الشدّة في ملفات الحالات نفسها (site_sounds يُرجع اسم الصوت فقط).
    real_cap = auscultation.site_settings(_load("abu_mahmoud_cap.json")["version"]["avatar_settings"])
    check("Abu Mahmoud: right base crackles at gain 0.4, left base full vesicular",
          real_cap["lung_front_lower_right"] == {"sound": "crackles", "gain": 0.4}
          and real_cap["lung_back_lower_right"] == {"sound": "crackles", "gain": 0.4}
          and real_cap["lung_back_lower_left"] == {"sound": "vesicular", "gain": 1.0},
          real_cap)
    # المحطة تحسب الربط بنفسها (lib/auscultation.mjs): لازم تطلع نفس الجدول.
    node = shutil.which("node")
    if node:
        js = ("import {siteSounds} from 'file:///" + os.path.join(
                  station, "lib", "auscultation.mjs").replace(os.sep, "/") + "';"
              "import fs from 'fs';const o={};"
              "for(const f of process.argv.slice(1)){o[f]=siteSounds(JSON.parse("
              "fs.readFileSync(f,'utf8')).version.avatar_settings.auscultation);}"
              "console.log(JSON.stringify(o));")
        files = [os.path.join(SEEDS_DIR, n) for n in want_sounds]
        r = subprocess.run([node, "--input-type=module", "-e", js] + files,
                           capture_output=True, text=True, timeout=60)
        got = json.loads(r.stdout) if r.returncode == 0 else {}
        for name, f in zip(want_sounds, files):
            check(f"{name}: station maps the same sounds as the server",
                  got.get(f) == want_sounds[name], got.get(f) or r.stderr[-300:])
    else:
        print("SKIP station mapping check (node not found)")
    check("no auscultation field -> defaults (normal / vesicular)",
          auscultation.site_sounds({})["tricuspid"] == "normal"
          and auscultation.site_sounds(None)["lung_back_lower_left"] == "vesicular")

    # ---- السماعة بلا ملفات صوت جديدة: absent (صمت) و gain (شدّة أقل) ----
    # حالات وهمية (fixtures) بنفس شكل الحقل؛ ملفات الحالات الحقيقية لا تُلمس هنا.
    left = ("lung_front_upper_left", "lung_front_lower_left",
            "lung_back_upper_left", "lung_back_lower_left")
    fixtures = {
        "pneumothorax": {"auscultation": {
            "heart": "normal", "lungs": "vesicular",
            "sites": {s: {"absent": True} for s in left}}},
        "cap": {"auscultation": {
            "heart": "normal", "lungs": "vesicular",
            "sites": {"lung_front_lower_right": {"sound": "crackles", "gain": 0.4},
                      "lung_back_lower_right": {"sound": "crackles", "gain": 0.4}}}},
        "gain_only": {"auscultation": {
            "lungs": "wheeze", "sites": {"lung_back_upper_right": {"gain": 0.5},
                                         "mitral": "s41"}}},
    }
    ptx = auscultation.site_settings(fixtures["pneumothorax"])
    check("pneumothorax fixture: 4 left lung sites silent",
          all(ptx[s] == {"sound": None, "gain": 0.0} for s in left), ptx)
    check("pneumothorax fixture: right lung and heart unchanged",
          all(ptx[s] == {"sound": "vesicular", "gain": 1.0}
              for s in auscultation.LUNG_SITES if s not in left)
          and all(ptx[s] == {"sound": "normal", "gain": 1.0}
                  for s in auscultation.HEART_SITES), ptx)
    cap = auscultation.site_settings(fixtures["cap"])
    check("CAP fixture: right base crackles at gain 0.4",
          cap["lung_back_lower_right"] == {"sound": "crackles", "gain": 0.4}
          and cap["lung_back_lower_left"] == {"sound": "vesicular", "gain": 1.0},
          cap)
    gonly = auscultation.site_settings(fixtures["gain_only"])
    check("gain without sound keeps the lungs sound; string override still works",
          gonly["lung_back_upper_right"] == {"sound": "wheeze", "gain": 0.5}
          and gonly["mitral"] == {"sound": "s41", "gain": 1.0}, gonly)
    check("site_sounds: absent site -> None",
          auscultation.site_sounds(fixtures["pneumothorax"])["lung_back_upper_left"]
          is None)
    for name, settings in fixtures.items():
        errs = []
        vc._check_auscultation(settings["auscultation"], errs)
        check(f"validator accepts the {name} fixture", not errs, errs)
    if node:
        js = ("import {siteSettings} from 'file:///" + os.path.join(
                  station, "lib", "auscultation.mjs").replace(os.sep, "/") + "';"
              "const f=JSON.parse(process.argv[1]);const o={};"
              "for(const k in f)o[k]=siteSettings(f[k].auscultation);"
              "console.log(JSON.stringify(o));")
        r = subprocess.run([node, "--input-type=module", "-e", js,
                            json.dumps(fixtures)],
                           capture_output=True, text=True, timeout=60)
        got = json.loads(r.stdout) if r.returncode == 0 else {}
        for name, settings in fixtures.items():
            want = auscultation.site_settings(settings)
            check(f"{name} fixture: station sound+gain per site = server",
                  got.get(name) == want, got.get(name) or r.stderr[-300:])

    def ausc_errors(sites):
        errs = []
        vc._check_auscultation({"sites": sites}, errs)
        return errs

    for label, sites, needle in (
        ("gain above 1", {"mitral": {"gain": 1.5}}, "gain must be a number"),
        ("gain not a number", {"mitral": {"gain": "low"}}, "gain must be a number"),
        ("gain true", {"mitral": {"gain": True}}, "gain must be a number"),
        ("absent false", {"mitral": {"absent": False}}, "absent must be true"),
        ("absent with a sound",
         {"lung_back_lower_left": {"absent": True, "sound": "crackles"}},
         "absent site takes no sound or gain"),
        ("unknown site field", {"mitral": {"volume": 0.5}}, "unknown field 'volume'"),
        ("empty site object", {"mitral": {}}, "must be a sound name or an object"),
        ("unknown sound in object", {"mitral": {"sound": "beep"}},
         "unknown sound 'beep'"),
    ):
        errs = ausc_errors(sites)
        check(f"detects: auscultation site {label}",
              any(needle in e for e in errs), errs)
    errs = []
    vc._check_auscultation({"heart": "normal", "heart_rate": 110}, errs)
    check("detects: heart_rate written in the case (it comes from the finding)",
          any("unknown field 'heart_rate'" in e for e in errs), errs)

    # ---- نبض الحالة لصوت القلب: من نتيجة heart_rate ----
    for text, want in (("105, regular", 105), ("118, regular, weak", 118),
                       ("  96 regular", 96), ("irregularly irregular", None),
                       ("1050", None), ("", None), (None, None)):
        check(f"heart rate from {text!r} -> {want}",
              auscultation.heart_rate_from_text(text) == want,
              auscultation.heart_rate_from_text(text))
    base = {"pain_level": 3, "auscultation": {"heart": "normal"}}
    p = auscultation.with_heart_rate(base, "112, regular")
    check("with_heart_rate adds auscultation.heart_rate, keeps the rest",
          p == {"pain_level": 3,
                "auscultation": {"heart": "normal", "heart_rate": 112}}
          and base == {"pain_level": 3, "auscultation": {"heart": "normal"}}, p)
    check("with_heart_rate: no field yet -> creates it",
          auscultation.with_heart_rate({}, "96, regular")
          == {"auscultation": {"heart_rate": 96}})
    check("with_heart_rate: no usable heart rate -> presentation unchanged",
          auscultation.with_heart_rate(base, "irregular") is base)

    # ---- الأخطاء المقصودة تُكتشف ----
    base = _load("dana_anaphylaxis.json")

    def broken(label, change, needle):
        data = copy.deepcopy(base)
        change(data)
        errors = validate_case(data)
        check(f"detects: {label}", any(needle in e for e in errors), errors[:3])

    broken("question rule -> missing fact",
           lambda d: _rule(d, "hx_trigger")["evidence_rule"]["facts"].append("nope"),
           "fact 'nope'")
    broken("action rule -> missing finding",
           lambda d: _rule(d, "inv_ecg")["evidence_rule"].update(findings=["nope"]),
           "finding 'nope'")
    broken("action rule -> missing intervention",
           lambda d: _rule(d, "sf_oxygen")["evidence_rule"].update(
               interventions=["nope"]),
           "intervention 'nope'")
    broken("timing rule -> missing intervention",
           lambda d: d["rubric"].append(
               {"criterion_key": "t_test", "section": "safety", "criterion_text": "t",
                "max_score": 1, "is_critical": False, "evidence_type": "timing",
                "evidence_rule": {"type": "timing", "intervention": "nope",
                                  "within_seconds": 60}}),
           "intervention 'nope'")
    broken("order rule -> missing intervention in any_intervention",
           lambda d: _rule(d, "sf_antihistamine_not_first")["evidence_rule"].update(
               then={"any_intervention": ["antihistamine", "nope"]}),
           "intervention 'nope'")
    broken("order rule -> missing finding in any_finding",
           lambda d: _rule(d, "sf_adrenaline_before_investigations")
           ["evidence_rule"]["then"]["any_finding"].append("nope"),
           "finding 'nope'")
    broken("absence rule -> missing intervention",
           lambda d: _rule(d, "sf_no_iv_adrenaline_bolus")["evidence_rule"].update(
               intervention="nope"),
           "intervention 'nope'")
    broken("removed finding still used by a rule",
           lambda d: d["findings"].pop(
               next(i for i, f in enumerate(d["findings"])
                    if f["finding_key"] == "mast_cell_tryptase")),
           "finding 'mast_cell_tryptase'")
    broken("submission rule -> unknown field",
           lambda d: _rule(d, "cr_dx_anaphylaxis")["evidence_rule"].update(
               field="nope"),
           "unknown submission field")
    broken("rule type differs from evidence_type",
           lambda d: _rule(d, "sf_oxygen").update(evidence_type="question"),
           "differs from evidence_type")
    broken("unknown sign type",
           lambda d: d["version"]["avatar_settings"]["signs"].append(
               {"type": "purple", "severity": "mild"}),
           "unknown sign type")
    broken("unknown severity",
           lambda d: d["version"]["avatar_settings"]["signs"][0].update(
               severity="huge"),
           "unknown severity")
    broken("two colour signs",
           lambda d: d["version"]["avatar_settings"]["signs"].append(
               {"type": "pallor", "severity": "mild"}),
           "only one colour sign")
    broken("text auscultation finding in the Exam tab",
           lambda d: d["findings"].append(
               {"finding_key": "heart_auscultation",
                "finding_type": "physical_exam",
                "finding_name": "Heart auscultation",
                "result_text": "Normal S1 and S2"}),
           "no text auscultation findings")
    broken("stethoscope rule -> unknown site",
           lambda d: _rule(d, "pe_lung_auscultation")["evidence_rule"]
           ["auscultation"].append("left_knee"),
           "auscultation site 'left_knee'")
    broken("auscultation field -> unknown sound",
           lambda d: d["version"]["avatar_settings"]["auscultation"].update(
               lungs="snoring"),
           "unknown sound 'snoring'")
    broken("auscultation field -> unknown site",
           lambda d: d["version"]["avatar_settings"]["auscultation"].update(
               sites={"left_knee": "normal"}),
           "unknown site 'left_knee'")
    broken("dynamic_signs not a boolean",
           lambda d: d["version"]["avatar_settings"].update(dynamic_signs="yes"),
           "dynamic_signs must be")
    broken("avatar file missing",
           lambda d: d["version"]["avatar_settings"].update(avatar="nobody"),
           "nobody.glb")
    broken("missing opening line",
           lambda d: d["facts"].pop(
               next(i for i, f in enumerate(d["facts"])
                    if f["fact_key"] == "presenting_complaint")),
           "presenting_complaint")
    broken("fact category not allowed",
           lambda d: d["facts"][0].update(category="nope"),
           "category 'nope'")
    broken("duplicate key",
           lambda d: d["findings"].append(copy.deepcopy(d["findings"][0])),
           "duplicate finding_key")
    # العنوان المعروض قبل التسليم لا يكشف التشخيص، والمفتاح الثابت موجود.
    broken("display_title missing",
           lambda d: d["case"].pop("display_title"), "display_title is empty")
    broken("display_title gives the diagnosis away",
           lambda d: d["case"].update(display_title="Anaphylaxis"), "gives the diagnosis away")
    broken("display_title is the full title",
           lambda d: d["case"].update(display_title=d["case"]["title"]), "must not contain")
    broken("case_key missing", lambda d: d["case"].pop("case_key"), "case.case_key")
    broken("case_key not snake_case",
           lambda d: d["case"].update(case_key="Dana Anaphylaxis"), "case.case_key")
    # رابط درس OSCE Prep في التقرير: صيغة المعرّف، والدرس يرجع لنفس الحالة.
    broken("prep_lesson not a lesson id",
           lambda d: d["case"].update(prep_lesson="../etc/passwd"), "case.prep_lesson")
    errs = vc._check_prep_lesson_file("im.cvs.chest-pain", "abu_ahmad_stemi")
    check("prep_lesson file practises this case -> accepted", not errs, errs)
    errs = vc._check_prep_lesson_file("im.cvs.chest-pain", "dana_anaphylaxis")
    check("detects: prep_lesson practises another case",
          any("practises" in e for e in errs), errs)
    errs = vc._check_prep_lesson_file("im.cvs.no-such-lesson", "abu_ahmad_stemi")
    check("detects: prep_lesson file missing", any("no lesson file" in e for e in errs), errs)

    # ---- post_encounter (examiner questions after submit; optional block) ----
    base = _load("abu_ahmad_stemi.json")
    check("abu_ahmad has a valid post_encounter block",
          "post_encounter" in base and not validate_case(base), validate_case(base))
    with_block = [n for n in ALL_FILES if "post_encounter" in _load(n)]
    probe_cases = {"abu_ahmad_stemi.json", "abu_salim_as.json", "um_jamil_af.json",
                   "abu_jihad_copd.json", "saja_asthma.json", "abu_yousef_cirrhosis.json",
                   "um_omar_ugib.json"}
    check("these seven cases have the block", set(with_block) == probe_cases, with_block)
    for n in sorted(probe_cases):
        blk = _load(n)["post_encounter"]
        patient = _load(n)["version"]["avatar_settings"].get("avatar")
        check(f"{n}: examiner differs from the patient, 45 s, 3 questions, needs_review",
              blk["examiner_avatar"] != patient and blk["seconds_per_question"] == 45
              and len(blk["questions"]) == 3
              and all(q["needs_review"] is True for q in blk["questions"]))
        review_keys = {it["key"] for it in _load(n)["review"]["items"]}
        check(f"{n}: one review item per question",
              {q["question_key"] for q in blk["questions"]} <= review_keys)

    def pe(change, needle, label):
        bad = copy.deepcopy(base)
        change(bad["post_encounter"])
        errs = [e for e in validate_case(bad) if "post_encounter" in e]
        check(f"detects: {label}", any(needle in e for e in errs), errs)

    pe(lambda b: b["questions"].pop(), "exactly 3 questions", "two questions only")
    pe(lambda b: b["questions"][0]["key_points"][0]["synonyms"].append("mi"),
       "shorter than 3 letters", "a two-letter synonym")
    pe(lambda b: b["questions"][0]["key_points"][0]["synonyms"].append("U&E"),
       "shorter than 3 letters", "a synonym that is two letters after punctuation")
    pe(lambda b: b["questions"][1]["prompt"].update(
           ar="هل يجب عمل تخطيط القلب أولًا لهذا المريض؟"),
       "leading", "a leading question (its wording gives a key point)")
    pe(lambda b: b["questions"][2]["prompt"].update(en="Would you give aspirin?"),
       "leading", "a leading English wording")
    pe(lambda b: b["questions"][0]["source"][0].update(
           quote=" ".join(["word"] * 16)),
       "longer than 15 words", "a quote longer than 15 words")
    pe(lambda b: b["questions"][0].pop("source"), "needs a source", "a question without a source")
    pe(lambda b: b["questions"][0]["source"][0].update(quote=""),
       "source quote is empty", "an empty quote")
    pe(lambda b: b.update(examiner_avatar="male_mid"),
       "must differ from the patient's avatar", "examiner avatar = patient avatar")
    pe(lambda b: b.update(examiner_avatar="no_such_avatar"),
       "in the avatars folder", "examiner avatar without a .glb")
    pe(lambda b: b.update(seconds_per_question=5), "seconds_per_question", "5 seconds per question")
    pe(lambda b: b["questions"][2].update(domain="diagnosis"),
       "one diagnosis, one investigations", "no management or safety question")
    pe(lambda b: b["questions"][1].update(question_key="pep_dx_evidence"),
       "duplicate question_key", "a repeated question key")
    pe(lambda b: b["questions"][0].update(key_points=b["questions"][0]["key_points"][:1]),
       "2-6 key points", "one key point only")
    pe(lambda b: b["questions"][0]["key_points"][1].update(synonyms=["anterior"]),
       "exactly one of synonyms, any, groups", "two rule shapes in one key point")
    pe(lambda b: b["questions"][1]["key_points"][3].update(min_groups=9),
       "min_groups 9", "min_groups larger than the groups")
    pe(lambda b: b["questions"][0].pop("needs_review"), "needs_review", "missing needs_review")
    pe(lambda b: b["questions"][0].pop("model_answer"), "model_answer is empty",
       "missing model answer")
    pe(lambda b: b["questions"][0]["prompt"].pop("en"), "both ar and en", "prompt without English")


def run_prompt():
    """تعليمات المصنّف عامة: لا مفاتيح حالة بعينها إلا إذا كانت في الحالة."""
    seen = []
    real = osce._groq_chat

    def fake(messages, **kw):
        seen.append(messages[0]["content"])
        return '{"fact_keys": [], "kind": "unknown"}'
    osce._groq_chat = fake
    try:
        for name in sorted(EXPECTED):
            data = _load(name)
            keys = {f["fact_key"] for f in data["facts"]}
            osce.classify_question("وين الوجع؟",
                                   [(f["fact_key"], f["fact_value"])
                                    for f in data["facts"]])
            prompt = seen[-1]
            check(f"{name}: classifier prompt names only this case's keys",
                  ("pain_site" in prompt) == ("pain_site" in keys)
                  and "pain_onset" not in prompt)
    finally:
        osce._groq_chat = real


# --------------------------- جزء قاعدة الاختبار ---------------------------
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
    s_o, o_o = seed_mod.get_connection, osce.get_connection
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    try:
        yield conn
    finally:
        seed_mod.get_connection = s_o
        osce.get_connection = o_o
        conn.rollback(); conn.close()


def _mk_student(conn, name):
    uid = conn.execute(
        "INSERT INTO public.users (full_name,email,password_hash,role) "
        "VALUES (%s,%s,'x','student') RETURNING id;",
        (name, f"{name}@test.local")).fetchone()["id"]
    conn.execute("INSERT INTO public.student_profiles (user_id,university,"
                 "study_year,preferred_language) VALUES (%s,'U','year_4','ar');", (uid,))
    return uid


_TABLES = ("case_facts", "case_findings", "case_interventions", "rubric_items",
           "case_sources")


def _snapshot(conn, version_id):
    """كل صفوف نسخة حالة (كنص) للمقارنة قبل وبعد."""
    snap = {"version": str(conn.execute(
        "SELECT to_jsonb(v) AS j FROM public.case_versions AS v WHERE id=%s;",
        (version_id,)).fetchone()["j"])}
    for t in _TABLES:
        rows = conn.execute(
            f"SELECT to_jsonb(x) AS j FROM public.{t} AS x "
            f"WHERE case_version_id=%s ORDER BY id;", (version_id,)).fetchall()
        snap[t] = [str(r["j"]) for r in rows]
    return snap


def _counts(conn, version_id):
    # بنود التقييم المتقاعدة (retired_at، migration 014) لا تُحسب
    return {t: conn.execute(
        f"SELECT count(*) AS n FROM public.{t} WHERE case_version_id=%s"
        + (" AND retired_at IS NULL" if t == "rubric_items" else "") + ";",
        (version_id,)).fetchone()["n"] for t in _TABLES}


def run_db():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}"); return

    with ctx() as conn:
        ahmad_case, ahmad_ver = seed_mod.seed_case(ABU_AHMAD)
        before = _snapshot(conn, ahmad_ver)
        n_cases = conn.execute(
            "SELECT count(*) AS n FROM public.clinical_cases;").fetchone()["n"]
        have = {r["title"] for r in conn.execute(
            "SELECT title FROM public.clinical_cases;").fetchall()}
        n_new = len({_load(n)["case"]["title"] for n in NEW_FILES} - have)

        ids = {}
        for name in NEW_FILES:
            ids[name] = seed_mod.seed_case(os.path.join(SEEDS_DIR, name))

        check("Abu Ahmad rows unchanged after seeding the new cases",
              _snapshot(conn, ahmad_ver) == before)
        check("new cases got their own case ids",
              len({c for c, _ in ids.values()} | {ahmad_case})
              == len(NEW_FILES) + 1, ids)

        # القائمة: العنوان = display_title بلا تشخيص، وبلا case_key (اسم الملف يذكر
        # التشخيص). البحث بـ case_key يُرجع تلك الحالة وحدها ومعها المفتاح.
        full_list = osce.list_active_cases()
        check("library list carries no case_key",
              all(c.get("case_key") is None for c in full_list))
        listed = {}
        for name in ALL_FILES:
            key = _load(name)["case"]["case_key"]
            found = osce.list_active_cases(key)
            check(f"{name}: lookup by case_key returns exactly that case",
                  len(found) == 1 and found[0]["case_key"] == key, found)
            if found:
                listed[key] = found[0]
        check("lookup by an unknown case_key returns nothing",
              osce.list_active_cases("no_such_case") == [])
        by_id = {c["id"]: c for c in full_list}
        uid = _mk_student(conn, "cases")
        for name in ALL_FILES:
            data = _load(name)
            key = data["case"]["case_key"]
            item = by_id.get((listed.get(key) or {}).get("id")) or {}
            text = json.dumps(item, ensure_ascii=False, default=str).lower()
            full = data["case"]["title"]
            diagnosis = full.split(" – ", 1)[1].lower()
            check(f"{name}: list shows only the presenting complaint",
                  item.get("title") == data["case"]["display_title"]
                  and diagnosis not in text and full.lower() not in text
                  and data["version"]["expected_diagnosis"].lower() not in text,
                  item.get("title"))
        for name in NEW_FILES:
            data = _load(name)
            case_id, ver = ids[name]
            key = data["case"]["case_key"]
            check(f"{name}: listed by /osce/cases",
                  key in listed and listed[key]["id"] == case_id
                  and listed[key]["specialty"] == data["case"]["specialty"])
            check(f"{name}: list carries the patient name for the library card",
                  key in listed and listed[key].get("patient_name")
                  == data["version"]["patient_name"])
            want = {"case_facts": len(data["facts"]),
                    "case_findings": len(data["findings"]),
                    "case_interventions": len(data["interventions"]),
                    "rubric_items": len(data["rubric"]),
                    "case_sources": len(data["sources"])}
            got = _counts(conn, ver)
            check(f"{name}: row counts match the file", got == want, got)
            # التقرير: رابط الدرس ومصادر كل بند ("ليش مهم") محفوظة كما في الملف.
            lesson = conn.execute("SELECT prep_lesson_id FROM clinical_cases WHERE id=%s",
                                  (case_id,)).fetchone()["prep_lesson_id"]
            check(f"{name}: prep_lesson stored", lesson == data["case"].get("prep_lesson"),
                  lesson)
            stored = {r["criterion_key"]: r["item_sources"] for r in conn.execute(
                "SELECT criterion_key, item_sources FROM rubric_items"
                " WHERE case_version_id=%s", (ver,)).fetchall()}
            with_src = [r for r in data["rubric"] if r.get("source")]
            check(f"{name}: item sources stored",
                  all(stored.get(r["criterion_key"]) for r in with_src)
                  and all(stored.get(r["criterion_key"]) is None
                          for r in data["rubric"] if not r.get("source")),
                  len(with_src))

            sess = osce.create_session(uid, case_id)
            p = sess["presentation"]
            exp = EXPECTED[name]
            check(f"{name}: session presentation has avatar + signs",
                  p.get("avatar") == exp["avatar"]
                  and [(s["type"], s["severity"]) for s in p.get("signs", [])]
                  == exp["signs"], p)

        # الافتراضي: العلامات ثابتة، والعلاج لا يغيّرها (باقي الأثر يعمل)
        dana_case, dana_ver = ids["dana_anaphylaxis.json"]
        sess = osce.create_session(uid, dana_case)
        a = osce.post_action(sess["session_id"], uid, "intervention",
                             "adrenaline_im")
        check("Dana: signs stay fixed after adrenaline (default)",
              a["presentation"].get("signs")
              == [{"type": "erythema", "severity": "moderate"}],
              a.get("presentation"))
        check("Dana: the rest of the effect still applies (respiratory rate)",
              a["presentation"].get("respiratory_rate") == 22,
              a.get("presentation"))
        st = osce.get_session_state(sess["session_id"], uid) \
            if hasattr(osce, "get_session_state") else None
        if st is not None:
            check("Dana: state also keeps the fixed signs",
                  st["presentation"].get("signs")
                  == [{"type": "erythema", "severity": "moderate"}])
        jihad_case, jihad_ver = ids["abu_jihad_copd.json"]
        sess = osce.create_session(uid, jihad_case)
        a = osce.post_action(sess["session_id"], uid, "intervention",
                             "oxygen_controlled")
        check("Abu Jihad: cyanosis stays after oxygen (default)",
              a["presentation"].get("signs")
              == [{"type": "cyanosis", "severity": "mild"}], a.get("presentation"))

        # مع dynamic_signs = true (داخل المعاملة فقط): العلاج يغيّر العلامات
        conn.execute(
            "UPDATE public.case_versions SET avatar_settings = "
            "avatar_settings || '{\"dynamic_signs\": true}'::jsonb "
            "WHERE id IN (%s, %s);", (dana_ver, jihad_ver))
        sess = osce.create_session(uid, dana_case)
        a = osce.post_action(sess["session_id"], uid, "intervention",
                             "adrenaline_im")
        check("Dana + dynamic_signs: adrenaline -> erythema mild",
              a["presentation"].get("signs")
              == [{"type": "erythema", "severity": "mild"}], a.get("presentation"))
        sess = osce.create_session(uid, jihad_case)
        a = osce.post_action(sess["session_id"], uid, "intervention",
                             "oxygen_controlled")
        check("Abu Jihad + dynamic_signs: cyanosis clears",
              a["presentation"].get("signs") == [], a.get("presentation"))

        # السماعة: التسجيل + حساب بند الفحص بعتبة المواقع
        def lung_item(sid):
            live = osce.get_live_score(sid, uid)
            return next(i for s in live["sections"] for i in s["items"]
                        if i["key"] == "pe_lung_auscultation")

        sess = osce.create_session(uid, dana_case)
        sid = sess["session_id"]
        check("Dana: session presentation carries the auscultation field "
              "(+ heart rate from her heart_rate finding)",
              sess["presentation"].get("auscultation")
              == {"heart": "normal", "lungs": "wheeze", "heart_rate": 128},
              sess["presentation"])
        st = osce.get_session_state(sess["session_id"], uid)
        check("Dana: /state presentation has the same heart rate",
              st["presentation"]["auscultation"].get("heart_rate") == 128,
              st["presentation"].get("auscultation"))
        out = osce.post_auscultation(sid, uid, "lung_front_upper_right", 3.24)
        check("stethoscope use is logged (site + seconds)",
              out == {"status": "logged", "site": "lung_front_upper_right",
                      "seconds": 3.2}, out)
        for site in ("lung_front_upper_left", "lung_back_lower_right"):
            osce.post_auscultation(sid, uid, site, 4)
        osce.post_auscultation(sid, uid, "lung_back_lower_left", 0.8)   # قصيرة
        check("3 sites + one too short -> lung item still pending",
              lung_item(sid)["status"] == "pending", lung_item(sid))
        osce.post_auscultation(sid, uid, "lung_back_lower_left", 1.5)   # المجموع 2.3
        check("short listens add up -> 4 sites -> lung item earned",
              lung_item(sid)["status"] == "earned", lung_item(sid))
        row = conn.execute(
            "SELECT action_type, action_details, actor_student_id "
            "FROM public.session_actions WHERE session_id = %s "
            "AND action_details->>'kind' = 'auscultation' ORDER BY id LIMIT 1;",
            (sid,)).fetchone()
        check("stored as a session action with site and duration",
              row["action_type"] == "note_added" and row["actor_student_id"] == uid
              and row["action_details"]["site"] == "lung_front_upper_right"
              and row["action_details"]["seconds"] == 3.2, row)
        try:
            osce.post_auscultation(sid, uid, "left_knee", 3)
            code = None
        except HTTPException as exc:
            code = exc.status_code
        check("unknown stethoscope site -> 404", code == 404, code)

        # تعقيم اليدين: التسجيل + بند «قبل الفحص» (الوقت مضبوط ليكون الترتيب واضحًا)
        def hygiene_item(sid):
            live = osce.get_live_score(sid, uid)
            return next(i for s in live["sections"] for i in s["items"]
                        if i["key"] == "comm_hand_hygiene")

        real_now, clock = osce._now, [datetime.now(timezone.utc)]

        def tick():
            clock[0] += timedelta(seconds=5)
            return clock[0]
        osce._now = tick
        try:
            s1 = osce.create_session(uid, dana_case)["session_id"]
            check("hand hygiene item starts pending",
                  hygiene_item(s1)["status"] == "pending", hygiene_item(s1))
            out = osce.post_protocol_action(s1, uid, "hand_hygiene")
            check("hand hygiene is logged",
                  out == {"status": "logged", "action": "hand_hygiene"}, out)
            osce.post_action(s1, uid, "finding", "general_inspection")
            check("hand hygiene then examination -> earned",
                  hygiene_item(s1)["status"] == "earned", hygiene_item(s1))
            row = conn.execute(
                "SELECT action_type, action_details, actor_student_id "
                "FROM public.session_actions WHERE session_id = %s "
                "AND action_details->>'kind' = 'protocol';", (s1,)).fetchone()
            check("stored as a session action (protocol / hand_hygiene)",
                  row["action_type"] == "note_added"
                  and row["action_details"] == {"kind": "protocol",
                                                "action": "hand_hygiene"}
                  and row["actor_student_id"] == uid, row)

            s2 = osce.create_session(uid, dana_case)["session_id"]
            osce.post_action(s2, uid, "finding", "heart_rate")      # علامات حيوية = فحص
            check("examination before hand hygiene -> lost",
                  hygiene_item(s2)["status"] == "lost", hygiene_item(s2))
            osce.post_protocol_action(s2, uid, "hand_hygiene")
            check("late hand hygiene stays lost",
                  hygiene_item(s2)["status"] == "lost", hygiene_item(s2))

            s3 = osce.create_session(uid, dana_case)["session_id"]
            osce.post_action(s3, uid, "finding", "fbc")             # تحليل دم: ليس فحصًا
            osce.post_protocol_action(s3, uid, "hand_hygiene")
            osce.post_auscultation(s3, uid, "mitral", 1)
            check("blood test first is fine; hygiene before the stethoscope -> earned",
                  hygiene_item(s3)["status"] == "earned", hygiene_item(s3))

            s4 = osce.create_session(uid, dana_case)["session_id"]
            osce.post_auscultation(s4, uid, "mitral", 1)
            check("stethoscope before hand hygiene -> lost",
                  hygiene_item(s4)["status"] == "lost", hygiene_item(s4))
            try:
                osce.post_protocol_action(s4, uid, "dance")
                code = None
            except HTTPException as exc:
                code = exc.status_code
            check("unknown protocol action -> 404", code == 404, code)
        finally:
            osce._now = real_now

        for name in ALL_FILES:
            data = _load(name)
            it = [r for r in data["rubric"] if r["criterion_key"] == "comm_hand_hygiene"]
            check(f"{name}: has the hand hygiene item (communication, 1 point, not critical)",
                  len(it) == 1 and it[0]["section"] == "communication"
                  and it[0]["max_score"] == 1 and it[0]["is_critical"] is False, it)

        # ردّ «ما فهمت السؤال» الثابت محايد: نفس النصّ للمريض والمريضة (بدون شبكة:
        # المصنّف مستبدَل)
        real_classify = osce.classify_question
        osce.classify_question = lambda q, facts, **kw: ([], "unknown")
        neutral = osce.patient_reply.FIXED_REPLIES["unclear"]
        try:
            sess = osce.create_session(uid, dana_case)
            out = osce.post_message(sess["session_id"], uid, "شو رأيك بالطقس؟")
            check("Dana: fixed 'not understood' reply is the neutral text",
                  out["reply"] == neutral, out["reply"])
            sess = osce.create_session(uid, jihad_case)
            out = osce.post_message(sess["session_id"], uid, "شو رأيك بالطقس؟")
            check("Abu Jihad: fixed 'not understood' reply is the same neutral text",
                  out["reply"] == neutral, out["reply"])
        finally:
            osce.classify_question = real_classify

        # الزرع مرّة ثانية لا يكرّر شيئًا
        counts_1 = {n: _counts(conn, v) for n, (_, v) in ids.items()}
        for name in NEW_FILES:
            again = seed_mod.seed_case(os.path.join(SEEDS_DIR, name))
            check(f"{name}: re-seed keeps the same ids", again == ids[name], again)
        check("re-seed does not duplicate rows",
              {n: _counts(conn, v) for n, (_, v) in ids.items()} == counts_1)
        check("each new case file added exactly one case",
              conn.execute("SELECT count(*) AS n FROM public.clinical_cases;")
              .fetchone()["n"] == n_cases + n_new, n_new)
        check("Abu Ahmad rows still unchanged",
              _snapshot(conn, ahmad_ver) == before)

        # ملف فيه خطأ لا يُزرع
        bad = _load("dana_anaphylaxis.json")
        bad["case"]["title"] = "Broken case (test)"
        _rule(bad, "sf_adrenaline_im")["evidence_rule"]["interventions"] = ["nope"]
        fd, path = tempfile.mkstemp(suffix=".json")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(bad, f, ensure_ascii=False)
            try:
                seed_mod.seed_case(path)
                refused = False
            except ValueError:
                refused = True
        finally:
            os.remove(path)
        check("invalid file is refused", refused)
        check("invalid file wrote nothing", conn.execute(
            "SELECT count(*) AS n FROM public.clinical_cases WHERE title=%s;",
            (bad["case"]["title"],)).fetchone()["n"] == 0)


def _temp_case(data):
    fd, path = tempfile.mkstemp(suffix=".json")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False)
    return path


def run_retire_removed_rows():
    """إعادة الزرع تشيل المعلومات والعلاجات التي خرجت من ملف الحالة.
    الملف «الأصلي» هنا = ملف الحالة الحقيقي + معلومة وعلاجان للاختبار؛ والنسخة بعد
    الحذف = الملف الحقيقي نفسه."""
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}"); return
    import copy
    real = _load("saja_asthma.json")
    full = copy.deepcopy(real)
    fact = copy.deepcopy(full["facts"][0])
    fact.update(fact_key="zz_old_fact", fact_value="Test fact that later leaves the file",
                patient_answer="جواب للاختبار")
    full["facts"].append(fact)
    base_iv = next(i for i in full["interventions"] if i["category"] != "escalation")
    for key, effect in (("zz_old_unused", {}), ("zz_old_used", {"pain_level": 1})):
        iv = copy.deepcopy(base_iv)
        iv.update(intervention_key=key, label=f"Test treatment {key}",
                  response_text="Given (test).", effect=effect)
        iv.pop("treatment_class", None); iv.pop("class_reason", None)
        full["interventions"].append(iv)
    check("test file with the extra fact and treatments is a valid case",
          seed_mod.validate_case(full) == [], seed_mod.validate_case(full)[:3])
    full_path, real_path = _temp_case(full), _temp_case(real)
    try:
        with ctx() as conn:
            _, vid = seed_mod.seed_case(full_path)

            def iv_row(key):
                return conn.execute(
                    "SELECT id, effect FROM public.case_interventions "
                    "WHERE case_version_id=%s AND intervention_key=%s;",
                    (vid, key)).fetchone()

            def fact_row(key):
                return conn.execute(
                    "SELECT id FROM public.case_facts WHERE case_version_id=%s "
                    "AND fact_key=%s;", (vid, key)).fetchone()

            def panel_keys(sid, uid):
                return [i["key"] for t in osce.get_panel(sid, uid)["tabs"]
                        if t["kind"] == "intervention" for i in t["items"]]

            def status(fn, *a):
                try:
                    fn(*a)
                except HTTPException as e:
                    return e.status_code
                return 200

            check("the test rows are seeded", iv_row("zz_old_unused") and iv_row("zz_old_used")
                  and fact_row("zz_old_fact"))
            uid = _mk_student(conn, "retire-student")
            cid = conn.execute("SELECT case_id FROM public.case_versions WHERE id=%s;",
                               (vid,)).fetchone()["case_id"]
            # جلسة قديمة أُعطي فيها العلاج ثم سُلّمت، وجلسة ما زالت مفتوحة أُعطي فيها أيضًا
            done = osce.create_session(uid, cid)["session_id"]
            check("before: the treatment is in the panel and can be given",
                  "zz_old_used" in panel_keys(done, uid)
                  and status(osce.post_action, done, uid, "intervention", "zz_old_used") == 200)
            osce.submit_session(done, uid, {"proposed_diagnosis": "x",
                "differential_diagnosis": "x", "diagnostic_reasoning": "x",
                "management_plan": "x"})
            live = osce.create_session(uid, cid)["session_id"]
            osce.post_action(live, uid, "intervention", "zz_old_used")
            n_facts = _counts(conn, vid)["case_facts"]
            n_ivs = _counts(conn, vid)["case_interventions"]

            seed_mod.seed_case(real_path)           # المعلومة والعلاجان خرجوا من الملف
            check("a fact that left the file is deleted", fact_row("zz_old_fact") is None)
            check("an unreferenced treatment that left the file is deleted",
                  iv_row("zz_old_unused") is None)
            used = iv_row("zz_old_used")
            check("a treatment given in a session is kept and marked retired",
                  used is not None and used["effect"] == {"retired": True}, used)
            check("only those rows went: facts -1, treatments -1",
                  _counts(conn, vid)["case_facts"] == n_facts - 1
                  and _counts(conn, vid)["case_interventions"] == n_ivs - 1)
            check("rows still in the file are untouched",
                  len(real["facts"]) == _counts(conn, vid)["case_facts"]
                  and len(real["interventions"]) + 1 == _counts(conn, vid)["case_interventions"])
            fresh = osce.create_session(uid, cid)["session_id"]
            check("the retired treatment is not in the panel of a new session",
                  "zz_old_used" not in panel_keys(fresh, uid)
                  and "zz_old_unused" not in panel_keys(fresh, uid), panel_keys(fresh, uid))
            check("...nor in the panel of the session that gave it",
                  "zz_old_used" not in panel_keys(live, uid))
            check("the other treatments are all still in the panel",
                  sorted(panel_keys(fresh, uid))
                  == sorted(i["intervention_key"] for i in real["interventions"]))
            check("post_action on the retired treatment -> 404",
                  status(osce.post_action, fresh, uid, "intervention", "zz_old_used") == 404)
            check("post_action on the deleted treatment -> 404",
                  status(osce.post_action, fresh, uid, "intervention", "zz_old_unused") == 404)
            check("a treatment that is in the file can still be given",
                  status(osce.post_action, fresh, uid, "intervention",
                         base_iv["intervention_key"]) == 200)
            state = osce.get_session_state(live, uid)
            check("the retired mark never reaches the page's presentation",
                  "retired" not in state["presentation"], list(state["presentation"]))
            rep = osce.get_report(done, uid)
            names = [t["label"] for t in rep["timeline"] if t["key"] == "zz_old_used"]
            check("the old session's report still opens and names the treatment",
                  isinstance(rep.get("evaluation_id"), int)
                  and names == ["Test treatment zz_old_used"], names)
            check("the removed fact is no longer offered to the classifier", conn.execute(
                "SELECT count(*) AS n FROM public.case_facts WHERE case_version_id=%s "
                "AND fact_key='zz_old_fact';", (vid,)).fetchone()["n"] == 0)

            seed_mod.seed_case(real_path)           # زرع ثانٍ بنفس الملف: لا شيء يتغيّر
            check("seeding the same file again keeps the retired row as it is",
                  iv_row("zz_old_used")["id"] == used["id"]
                  and iv_row("zz_old_used")["effect"] == {"retired": True})

            seed_mod.seed_case(full_path)           # العلاج عاد إلى الملف
            back = iv_row("zz_old_used")
            check("seeding the original file again brings the treatment back (same row)",
                  back["id"] == used["id"] and back["effect"] == {"pain_level": 1}, back)
            check("...and it is in the panel again",
                  "zz_old_used" in panel_keys(fresh, uid)
                  and "zz_old_unused" in panel_keys(fresh, uid))
            check("...and can be given again",
                  status(osce.post_action, fresh, uid, "intervention", "zz_old_used") == 200)
            check("...and the fact is back", fact_row("zz_old_fact") is not None)
    finally:
        os.remove(full_path); os.remove(real_path)


# كلمات تسمّي التشخيص ولا يجوز أن تظهر في اسم علاج أو تصعيد: الطالب يرى هذه الأسماء
# في تبويبَي Treatment و Escalate قبل التسليم (مراجعة 2027-01-01، البند 4).
LABEL_GIVEAWAYS = {
    "abu_yousef_cirrhosis.json": ("cirrhosis", "sbp"),
    "majd_dka.json": ("dka",),
    "qusai_pneumothorax.json": ("pneumothorax",),
    "abu_mahmoud_cap.json": ("curb65", "curb-65", "curb 65"),
    "rana_sah.json": ("aneurysm",),
    "abu_salim_as.json": ("aortic",),
    "nisreen_appendicitis.json": ("appendicectomy",),
    "um_rami_cholecystitis.json": ("cholecystectomy",),
}
RELABELLED = {
    "abu_yousef_cirrhosis.json": ("paracetamol", "iv_antibiotic_sbp"),
    "majd_dka.json": ("senior_review",),
    "qusai_pneumothorax.json": ("needle_aspiration", "needle_decompression"),
    "abu_mahmoud_cap.json": ("senior_review",),
    "rana_sah.json": ("neurosurgery_referral", "bp_control"),
    "abu_salim_as.json": ("refer_heart_team",),
    "nisreen_appendicitis.json": ("surgical_referral",),
    "um_rami_cholecystitis.json": ("surgical_referral_elc",),
}


def run_treatment_labels():
    """أسماء العلاجات لا تكتب التشخيص (ملف فقط، بلا قاعدة بيانات)."""
    for name, words in LABEL_GIVEAWAYS.items():
        data = _load(name)
        hits = [(it["intervention_key"], w) for it in data["interventions"]
                for w in words if w in it["label"].lower()]
        check(f"{name}: no treatment label names the diagnosis {words}", hits == [], hits)
        check(f"{name}: every treatment still has a label",
              all(str(it.get("label") or "").strip() for it in data["interventions"]))
        review = {i["key"] for i in data["review"]["items"]}
        missing = [k for k in RELABELLED[name] if f"treatment_label.{k}" not in review]
        check(f"{name}: each reworded label is listed for the doctor (needs_review)",
              missing == [] and data["review"]["needs_review"] is True, missing)
        check(f"{name}: still a valid case file", vc.validate_case(data) == [],
              vc.validate_case(data)[:3])


def run():
    run_pure()
    run_treatment_labels()
    run_order_in_name()
    run_prompt()
    run_db()
    run_retire_removed_rows()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
