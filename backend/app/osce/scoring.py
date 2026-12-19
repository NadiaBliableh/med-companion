"""محرّك التقييم المباشر لمحطة OSCE — دالة نقيّة (pure) بلا وصول لقاعدة البيانات.

evaluate(session_data, rubric) -> قائمة نتائج لكل بند:
    {key, section, is_critical, max_score, status, points,
     evidence_message_id, evidence_action_id}

status:
    earned   = تحقّق المعيار.
    pending  = لم يتحقّق بعد، ويمكن أن يتحقّق لاحقًا.
    lost     = لم يعُد ممكنًا كسبه (فات وقت التوقيت / حدث اللاحق قبل السابق /
               وقع الفعل الممنوع).
    deferred = يُقيَّم لاحقًا (submission, llm, أو evidence_type غير مضبوط=NULL).

session_data (يبنيه الطبقة الخدمية من القاعدة، وكل القيم محسومة لمفاتيح وأوقات):
    {
      "started_at": datetime,                 # بداية الجلسة
      "now": datetime,                        # ساعة الخادم (seam)
      "asked_facts": {fact_key: {"message_id": int, "ts": datetime}},
      "findings_requested": {finding_key: {"action_id": int, "ts": datetime}},
      "findings_viewed": {finding_key: {"action_id": int, "ts": datetime}},
      "interventions": {intervention_key: {"action_id": int, "ts": datetime}},
      "auscultated": {site: {"action_id": int, "ts": datetime}},  # السماعة
      "protocol": {action: {"action_id": int, "ts": datetime}},   # تعقيم اليدين...
      "first_exam": {"action_id": int, "ts": datetime} | None,    # أول فحص للمريض
    }
"""

import math

DEFERRED_TYPES = {"submission", "llm"}

# علامات التشكيل العربية + التطويل (تُحذف عند التطبيع).
_TASHKEEL = set(range(0x064B, 0x0656)) | {0x0670, 0x0640}


def _normalize(text):
    """تطبيع نصّ الإجابة: أحرف صغيرة، توحيد الألف (أ/إ/آ/ٱ->ا)، ة->ه،
    حذف التشكيل والتطويل، وتوحيد المسافات."""
    out = []
    for ch in (text or "").lower():
        if ord(ch) in _TASHKEEL:
            continue
        if ch in "أإآٱ":
            ch = "ا"
        elif ch == "ة":
            ch = "ه"
        out.append(ch)
    return " ".join("".join(out).split())


# --------------------------- مساعدات ---------------------------
def _threshold_met(done, keys, match, min_count):
    """done=dict، keys=list. يُرجِع (ok, present_keys)."""
    present = [k for k in keys if k in done]
    if min_count is not None:
        return len(present) >= min_count, present
    if match == "all":
        return (len(present) == len(keys) and len(keys) > 0), present
    return len(present) >= 1, present


def _ref_event(ref, sd):
    """يحلّ مرجع حدث (fact/intervention/viewed/finding) إلى (done, ts, kind, id)."""
    if "fact" in ref:
        e = sd["asked_facts"].get(ref["fact"])
        return (e is not None, e["ts"] if e else None,
                "message", e["message_id"] if e else None)
    if "intervention" in ref:
        e = sd["interventions"].get(ref["intervention"])
        return (e is not None, e["ts"] if e else None,
                "action", e["action_id"] if e else None)
    if "viewed" in ref:
        e = sd["findings_viewed"].get(ref["viewed"])
        return (e is not None, e["ts"] if e else None,
                "action", e["action_id"] if e else None)
    if "finding" in ref:
        e = sd["findings_requested"].get(ref["finding"])
        return (e is not None, e["ts"] if e else None,
                "action", e["action_id"] if e else None)
    if "protocol" in ref:  # فعل بروتوكول (مثل hand_hygiene)
        e = sd.get("protocol", {}).get(ref["protocol"])
        return (e is not None, e["ts"] if e else None,
                "action", e["action_id"] if e else None)
    if "first_exam" in ref:  # أول فحص للمريض (سريري/علامات حيوية/سماعة)
        e = sd.get("first_exam")
        return (e is not None, e["ts"] if e else None,
                "action", e["action_id"] if e else None)
    if "any_finding" in ref:
        # أوّل طلب لأيٍّ من الفحوصات المذكورة (مثل: «قبل أي فحوصات»).
        hits = [sd["findings_requested"][k] for k in ref["any_finding"]
                if k in sd["findings_requested"]]
        e = min(hits, key=lambda x: x["ts"]) if hits else None
        return (e is not None, e["ts"] if e else None,
                "action", e["action_id"] if e else None)
    if "any_intervention" in ref:
        # أوّل تدخّل من القائمة (مثل: «ECG قبل أي علاج»، «أشعة قبل أي إجراء»).
        hits = [sd["interventions"][k] for k in ref["any_intervention"]
                if k in sd["interventions"]]
        e = min(hits, key=lambda x: x["ts"]) if hits else None
        return (e is not None, e["ts"] if e else None,
                "action", e["action_id"] if e else None)
    return (False, None, None, None)


def _evidence(kind, _id):
    if kind == "message":
        return {"evidence_message_id": _id}
    if kind == "action":
        return {"evidence_action_id": _id}
    return {}


# --------------------------- أنواع الأدلّة ---------------------------
def _eval_question(rule, sd):
    keys = rule.get("facts", [])
    ok, present = _threshold_met(sd["asked_facts"], keys,
                                 rule.get("match", "any"), rule.get("min_count"))
    if ok:
        mid = sd["asked_facts"][present[0]]["message_id"] if present else None
        return "earned", {"evidence_message_id": mid}
    return "pending", {}  # السؤال يمكن طرحه لاحقًا — لا يُفقَد


def _eval_action(rule, sd):
    if "interventions" in rule:
        done, keys = sd["interventions"], rule["interventions"]
    elif "auscultation" in rule:  # مواقع فُحصت بالسماعة (مدة كافية)
        done, keys = sd.get("auscultated", {}), rule["auscultation"]
    else:
        done, keys = sd["findings_requested"], rule.get("findings", [])
    ok, present = _threshold_met(done, keys,
                                 rule.get("match", "any"), rule.get("min_count"))
    if ok:
        aid = done[present[0]]["action_id"] if present else None
        return "earned", {"evidence_action_id": aid}
    return "pending", {}  # الفعل يمكن تنفيذه لاحقًا — لا يُفقَد


def _eval_timing(rule, sd):
    # الصيغة الجديدة: فعل [action] خلال نافذة بعد حدث مرجعي [after]
    # (مثل: الاتصال بالقلبية خلال 120 ث بعد أوّل مشاهدة لنتيجة الـECG).
    if "after" in rule or "action" in rule:
        return _eval_timing_after(rule, sd)
    # الصيغة القديمة: طلب finding (أو إعطاء intervention) خلال نافذة من
    # بداية الجلسة.
    within = rule["within_seconds"]
    if "intervention" in rule:
        req = sd["interventions"].get(rule["intervention"])
    else:
        req = sd["findings_requested"].get(rule["finding"])
    start = sd["started_at"]
    if req is not None:
        if (req["ts"] - start).total_seconds() <= within:
            return "earned", {"evidence_action_id": req["action_id"]}
        return "lost", {}  # طُلب بعد فوات النافذة
    if (sd["now"] - start).total_seconds() <= within:
        return "pending", {}  # ما زال في الوقت متّسع
    return "lost", {}  # فاتت النافذة بلا فعل


def _eval_timing_after(rule, sd):
    """الفعل [action] خلال [within_seconds] من وقوع الحدث المرجعي [after].

    مثال: الاتصال (call_cardiology_ppci) خلال 120 ث بعد أوّل مشاهدة للـECG.
      - المرجع لم يقع بعد ⇒ النافذة لم تبدأ (pending، أو earned إن سبق الفعل).
      - الفعل خلال النافذة (أو قبل المرجع) ⇒ earned.
      - الفعل بعد الموعد النهائي ⇒ lost.
      - لا فعل والنافذة انتهت ⇒ lost؛ وإلا pending.
    """
    within = rule["within_seconds"]
    a_done, a_ts, a_kind, a_id = _ref_event(rule["action"], sd)
    r_done, r_ts, _, _ = _ref_event(rule["after"], sd)
    if not r_done:
        if a_done:
            return "earned", _evidence(a_kind, a_id)  # نُفّذ قبل بدء النافذة
        return "pending", {}
    if a_done:
        if (a_ts - r_ts).total_seconds() <= within:
            return "earned", _evidence(a_kind, a_id)
        return "lost", {}  # تأخّر عن النافذة
    if (sd["now"] - r_ts).total_seconds() <= within:
        return "pending", {}  # ما زال ضمن النافذة
    return "lost", {}  # انتهت النافذة بلا فعل


def _eval_order(rule, sd):
    f_done, f_ts, f_kind, f_id = _ref_event(rule["first"], sd)
    t_done, t_ts, _, _ = _ref_event(rule["then"], sd)
    optional = rule.get("then_optional", False)

    if t_done and (not f_done or t_ts < f_ts):
        return "lost", {}  # اللاحق وقع قبل السابق
    if f_done and (not t_done or f_ts <= t_ts):
        if t_done or optional:
            return "earned", _evidence(f_kind, f_id)
        return "pending", {}  # السابق تمّ، ننتظر اللاحق لإثبات الترتيب
    return "pending", {}


def _eval_absence(rule, sd):
    forb = sd["interventions"].get(rule["intervention"])
    if forb is not None:
        return "lost", {"evidence_action_id": forb["action_id"]}  # وقع الممنوع
    if rule.get("only_if_any_intervention"):
        if sd["interventions"]:
            return "earned", {}  # بدأ العلاج وتجنّب الممنوع
        return "pending", {}
    return "earned", {}


def _eval_submission(rule, sd):
    """يُقيَّم فقط بعد التسليم (sd['submission'] ليست None). يطابق نصًّا مطبَّعًا.

    أشكال القاعدة: synonyms (أيّ منها) | any + and_any | groups + min_groups.
    """
    sub = sd.get("submission")
    if sub is None:
        return "deferred", {}  # لم يُسلَّم بعد (التقييم المباشر)
    text = _normalize(sub.get(rule.get("field"), ""))

    def present(phrase):
        return _normalize(phrase) in text

    if "synonyms" in rule:
        ok = any(present(s) for s in rule["synonyms"])
    elif "any" in rule:
        ok = any(present(s) for s in rule["any"])
        if "and_any" in rule:
            ok = ok and any(present(s) for s in rule["and_any"])
    elif "groups" in rule:
        need = rule.get("min_groups", 1)
        ok = sum(1 for g in rule["groups"].values()
                 if any(present(p) for p in g)) >= need
    else:
        ok = False
    return ("earned" if ok else "lost"), {}


_EVALUATORS = {
    "question": _eval_question,
    "action": _eval_action,
    "timing": _eval_timing,
    "order": _eval_order,
    "absence": _eval_absence,
    "submission": _eval_submission,
}


# --------------------------- النتيجة النهائية بعد التسليم ---------------------------
def final_result(items, case_pass_mark):
    """النتيجة النهائية من بنود evaluate() بعد التسليم (دالة نقية).

    - بنود الممتحن = ما بقي deferred بعد التسليم (llm، أو evidence_type غير مضبوط):
      لا مصحّح لها بعد، فلا تدخل في المجموع الآلي ولا في حدّ النجاح الآلي. تبقى في
      evaluation_items كما هي (deferred، 0) ليضيفها مصحّح/ممتحن لاحقًا.
    - المجموع الآلي = مجموع max_score لباقي البنود؛ حدّ النجاح الآلي = حدّ نجاح الحالة
      بنفس النسبة من المجموع الآلي (ceil: لا ينزل تحت نسبة الحالة).
    - كل بند حرج آلي لم يُكتسب (lost أو pending لم يتحقق حتى التسليم) يمنع النجاح.
    """
    examiner = [i for i in items if i["status"] == "deferred"]
    auto = [i for i in items if i["status"] != "deferred"]
    full_total = sum(float(i["max_score"]) for i in items)
    auto_total = sum(float(i["max_score"]) for i in auto)
    score = sum(float(i["points"]) for i in auto)
    if case_pass_mark is None:
        auto_pass_mark = None
    elif full_total <= 0:
        auto_pass_mark = 0
    else:
        auto_pass_mark = math.ceil(case_pass_mark * auto_total / full_total - 1e-9)
    critical_failed = [i["key"] for i in auto if i["is_critical"] and i["status"] != "earned"]
    passed = (auto_pass_mark is not None and score >= auto_pass_mark
              and not critical_failed)
    return {
        "current_score": score,
        "total": auto_total,
        "pass_mark": auto_pass_mark,
        "max_possible": auto_total - sum(float(i["max_score"]) for i in auto
                                         if i["status"] != "earned"),
        "critical_failed": critical_failed,
        "passed": passed,
        "full_total": full_total,
        "case_pass_mark": case_pass_mark,
        "examiner_keys": [i["key"] for i in examiner],
        "examiner_points": sum(float(i["max_score"]) for i in examiner),
    }


# --------------------------- الدالة الرئيسية ---------------------------
def evaluate(session_data, rubric):
    results = []
    for item in rubric:
        et = item.get("evidence_type")
        rule = item.get("evidence_rule") or {}
        if et in _EVALUATORS:
            status, ev = _EVALUATORS[et](rule, session_data)
        else:
            # submission / llm / NULL غير مضبوط => يُقيَّم لاحقًا
            status, ev = "deferred", {}
        max_score = float(item["max_score"])
        results.append({
            "key": item["criterion_key"],
            "section": item["section"],
            "is_critical": bool(item["is_critical"]),
            "max_score": max_score,
            "status": status,
            "points": max_score if status == "earned" else 0.0,
            "evidence_message_id": ev.get("evidence_message_id"),
            "evidence_action_id": ev.get("evidence_action_id"),
        })
    return results
