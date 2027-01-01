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
    # "before": بند اسمه «... قبل كذا» (مثل: فحوصات الدم قبل مضاد التخثر). متى وقع
    # الحدث المرجعي تُحسب فقط الأفعال التي سبقته، وما لم يتحقق قبله يُفقَد.
    closed = False
    if rule.get("before") is not None:
        b_done, b_ts, _, _ = _ref_event(rule["before"], sd)
        if b_done:
            closed = True
            done = {k: e for k, e in done.items() if e["ts"] <= b_ts}
    ok, present = _threshold_met(done, keys,
                                 rule.get("match", "any"), rule.get("min_count"))
    if ok:
        aid = done[present[0]]["action_id"] if present else None
        return "earned", {"evidence_action_id": aid}
    if closed:
        return "lost", {}   # الحدث المرجعي وقع قبل اكتمال المطلوب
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

    مطابقة جزء من النص في صندوق واحد. باقية كما هي لأسئلة الفاحص (probe.py) فقط؛
    بنود الإجابة المكتوبة في المحطة تُقيَّم بـ _eval_written أدناه.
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


# --------------------------- الإجابة المكتوبة في المحطة ---------------------------
# الصناديق الأربعة في نموذج التسليم، بترتيبها.
WRITTEN_FIELDS = ("proposed_diagnosis", "differential_diagnosis",
                  "diagnostic_reasoning", "management_plan")
DIAGNOSIS_FIELD = "proposed_diagnosis"
# كلمة أقصر من هذا (حروف وأرقام) تُطابَق كاملة فقط: "pe" لا تُحسب داخل "pericarditis"
# ولا في أول "peptic". الكلمة الأطول يجوز أن تكمل (جذر: "embol" => embolism،
# "fluid" => fluids) لكنها تبدأ دائمًا من أول الكلمة ("stemi" لا تُحسب داخل "nstemi").
STEM_MIN_CHARS = 3
# نفي قبل الاسم في الجملة نفسها (حتى ثلاث كلمات): "not an anterior STEMI"، "no tension".
# لبند التشخيص فقط. الفاصلة والنقطة و"but" تبدأ جملة جديدة: "not pneumonia, PE".
NEGATION_WORDS = frozenset({"no", "not", "non", "without", "لا", "ليس", "ليست",
                            "بدون", "غير", "مش", "مو"})
NEGATION_REACH = 3
_CLAUSE_BREAKS = ".,;:()[]\n،؛"
_CLAUSE_WORDS = frozenset({"but", "لكن", "بل"})
_ARABIC_DIGITS = {ord(a): str(i) for i, a in enumerate("٠١٢٣٤٥٦٧٨٩")}
_ARABIC_DIGITS.update({ord(a): str(i) for i, a in enumerate("۰۱۲۳۴۵۶۷۸۹")})
_DASHES = {ord(c): " " for c in "-‐‑‒–—_"}
# أداة التعريف وما يتصل بها: «الانصمام الرئوي» = «انصمام رئوي»، «بالرئة» = «رئة».
_ARTICLES = ("وال", "بال", "كال", "فال", "لل", "ال")
_PROCLITICS = "وبل"          # «وربو»، «بربو»، «لربو»: حرف واحد قبل الكلمة


def _is_arabic(ch):
    return "\u0621" <= ch <= "\u064a"


def _strip_article(word):
    for a in _ARTICLES:
        rest = word[len(a):]
        if word.startswith(a) and len(rest) >= 3 and all(_is_arabic(c) for c in rest):
            return rest
    return word


def _words_text(text):
    """نص جاهز لمطابقة الكلمات: _normalize، أرقام لاتينية، الشرطة مسافة، وأداة
    التعريف العربية محذوفة من أول كل كلمة. يُطبَّق على الإجابة وعلى كلمات القاعدة."""
    out = _normalize(str(text or "")).translate(_ARABIC_DIGITS).translate(_DASHES)
    words = []
    for w in out.split():
        i = 0
        while i < len(w) and not w[i].isalnum():   # أقواس وعلامات ملتصقة بأول الكلمة
            i += 1
        words.append(w[:i] + _strip_article(w[i:]))
    return " ".join(words)


def _word_hits(phrase, text, *, exact=False):
    """مواضع بداية phrase في text (كلاهما من _words_text) على حدود الكلمات.

    البداية دائمًا أول كلمة (أو بعد حرف عطف/جر عربي واحد). النهاية آخر الكلمة؛ وإن لم
    يكن exact وكانت آخر كلمة في العبارة STEM_MIN_CHARS أحرف أو أكثر جاز أن تكمل الكلمة.
    """
    if not phrase:
        return []
    last = phrase.split()[-1]
    stem = (not exact) and sum(c.isalnum() for c in last) >= STEM_MIN_CHARS
    hits, at = [], text.find(phrase)
    while at != -1:
        end = at + len(phrase)
        before = text[at - 1] if at else " "
        start_ok = (not phrase[0].isalnum()) or (not before.isalnum()) or (
            _is_arabic(phrase[0]) and before in _PROCLITICS
            and (at < 2 or not text[at - 2].isalnum()))
        end_ok = (not phrase[-1].isalnum()) or end == len(text) \
            or (not text[end].isalnum()) or stem
        if start_ok and end_ok:
            hits.append(at)
        at = text.find(phrase, at + 1)
    return hits


def _negated(text, at):
    """هل تسبق الموضع كلمة نفي في الجملة نفسها (آخر NEGATION_REACH كلمات)؟"""
    clause = text[:at]
    cut = max(clause.rfind(c) for c in _CLAUSE_BREAKS)
    words = "".join(c if c.isalnum() else " " for c in clause[cut + 1:]).split()
    for i in range(len(words) - 1, -1, -1):
        if words[i] in _CLAUSE_WORDS:
            words = words[i + 1:]
            break
    return any(w in NEGATION_WORDS for w in words[-NEGATION_REACH:])


def written_text(rule, sub):
    """النص الذي يُقرأ منه بند مكتوب.

    كل بند يُقرأ من الصناديق الأربعة معًا (الطالب لا يعرف أي صندوق يُقرأ لأي بند).
    الاستثناء بند التشخيص نفسه (field = proposed_diagnosis): يُقرأ من صندوق التشخيص؛
    وإن كان فارغًا فمن صندوقَي التعليل والخطة. لا يُقرأ أبدًا من صندوق التشخيص
    التفريقي، فهذا الصندوق يسمّي تشخيصات أخرى عن قصد.
    """
    get = lambda f: str((sub or {}).get(f) or "")
    if rule.get("field") == DIAGNOSIS_FIELD:
        own = get(DIAGNOSIS_FIELD)
        if own.strip():
            return own
        return " ; ".join(get(f) for f in ("diagnostic_reasoning", "management_plan"))
    return " ; ".join(get(f) for f in WRITTEN_FIELDS)


def _eval_written(rule, sd):
    """بند إجابة مكتوبة (evidence_type = submission). يُقيَّم فقط بعد التسليم.

    أشكال القاعدة كما هي: synonyms | any + and_any | groups + min_groups، بمطابقة
    تبدأ من أول الكلمة. لبند التشخيص قائمتان إضافيتان في ملف الحالة، بكلمات كاملة:
        accept = أسماء واختصارات شائعة تكفي وحدها ("af"، "pe"، "severe as")
        reject = تشخيص آخر يشترك في كلمة ("nstemi"، "ventricular fibrillation"):
                 وجوده يُسقط البند مهما كُتب غيره.
    وفي بند التشخيص الاسم المنفي لا يُحسب ("not anterior STEMI") ولا يُسقط ("no tension").
    """
    sub = sd.get("submission")
    if sub is None:
        return "deferred", {}  # لم يُسلَّم بعد (التقييم المباشر)
    text = _words_text(written_text(rule, sub))
    diagnosis = rule.get("field") == DIAGNOSIS_FIELD

    def present(phrase, exact=False):
        hits = _word_hits(_words_text(phrase), text, exact=exact)
        if diagnosis:
            hits = [h for h in hits if not _negated(text, h)]
        return bool(hits)

    if diagnosis and any(present(s, exact=True) for s in rule.get("reject", ())):
        return "lost", {}
    if diagnosis and any(present(s, exact=True) for s in rule.get("accept", ())):
        return "earned", {}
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
    "submission": _eval_written,
}


# --------------------------- النتيجة النهائية بعد التسليم ---------------------------
DEDUCTED_CLASSES = ("wrong", "harmful")   # treatment_class الذي يخصم من المجموع


def treatment_deductions(rubric, items, given, classes, marks):
    """خصم العلاج الخاطئ بعد التسليم (دالة نقية).

    rubric  = بنود الحالة (criterion_key, evidence_type, evidence_rule, max_score).
    items   = نتائج evaluate() لنفس البنود.
    given   = مفاتيح العلاجات/التصعيدات التي أُعطيت (كل مفتاح مرة واحدة مهما تكرّر).
    classes = {intervention_key: {"class", "reason", "source", "label"}} من ملف الحالة.
    marks   = {"wrong": 2, "harmful": 3} (من الإعدادات).

    لا عقاب مرتين: إن كان في الحالة بند «تجنّب هذا العلاج» (absence) وخسره الطالب،
    فالخسارة الكلية لهذا العلاج هي علامة الصنف، والبند محسوب منها. فيُخصم من المجموع
    الفرق فقط (deducted)، ولا يقلّ عن صفر.
    """
    status = {i["key"]: i["status"] for i in items}
    out, seen = [], set()
    for key in given:
        info = classes.get(key) or {}
        full = float(marks.get(info.get("class")) or 0)
        if key in seen or info.get("class") not in DEDUCTED_CLASSES or full <= 0:
            continue
        seen.add(key)
        covered = [r for r in rubric
                   if r.get("evidence_type") == "absence"
                   and (r.get("evidence_rule") or {}).get("intervention") == key
                   and status.get(r["criterion_key"]) == "lost"]
        item_marks = sum(float(r["max_score"]) for r in covered)
        out.append({
            "key": key,
            "label": info.get("label"),
            "treatment_class": info["class"],
            "marks": max(full, item_marks),          # الخسارة الكلية لهذا العلاج
            "item_marks": item_marks,                # منها ما خسره في بند من البنود
            "item_keys": [r["criterion_key"] for r in covered],
            "deducted": max(0.0, full - item_marks),  # ما يُخصم من المجموع فوق ذلك
            "reason": info.get("reason"),
            "source": info.get("source"),
            # بنود يعاكسها هذا العلاج وقد تحققت: تنبيه تحتها في التقرير (عرض فقط).
            "opposes": [k for k in (info.get("opposes") or [])
                        if status.get(k) == "earned"],
        })
    return out


def final_result(items, case_pass_mark, *, critical_items=False, deductions=()):
    """النتيجة النهائية من بنود evaluate() بعد التسليم (دالة نقية).

    - بنود الممتحن = ما بقي deferred بعد التسليم (llm، أو evidence_type غير مضبوط):
      لا مصحّح لها بعد، فلا تدخل في المجموع الآلي ولا في حدّ النجاح الآلي. تبقى في
      evaluation_items كما هي (deferred، 0) ليضيفها مصحّح/ممتحن لاحقًا.
    - المجموع الآلي = مجموع max_score لباقي البنود؛ حدّ النجاح الآلي = حدّ نجاح الحالة
      بنفس النسبة من المجموع الآلي (ceil: لا ينزل تحت نسبة الحالة).
    - deductions = خصومات العلاج الخاطئ (treatment_deductions): تُطرح من مجموع البنود،
      والناتج لا ينزل تحت الصفر.
    - النجاح بالعلامة وحدها. critical_items=True (الإعداد OSCE_CRITICAL_ITEMS، أو محطة
      قديمة صُحّحت بالقاعدة السابقة) يعيد القاعدة السابقة: كل بند حرج آلي لم يُكتسب
      (lost أو pending لم يتحقق حتى التسليم) يمنع النجاح.
    """
    examiner = [i for i in items if i["status"] == "deferred"]
    auto = [i for i in items if i["status"] != "deferred"]
    full_total = sum(float(i["max_score"]) for i in items)
    auto_total = sum(float(i["max_score"]) for i in auto)
    items_score = sum(float(i["points"]) for i in auto)
    deduction_total = sum(float(d["deducted"]) for d in deductions)
    score = max(0.0, items_score - deduction_total)
    if case_pass_mark is None:
        auto_pass_mark = None
    elif full_total <= 0:
        auto_pass_mark = 0
    else:
        auto_pass_mark = math.ceil(case_pass_mark * auto_total / full_total - 1e-9)
    critical_failed = ([i["key"] for i in auto
                        if i["is_critical"] and i["status"] != "earned"]
                       if critical_items else [])
    passed = (auto_pass_mark is not None and score >= auto_pass_mark
              and not critical_failed)
    return {
        "current_score": score,
        "items_score": items_score,
        "deduction_total": deduction_total,
        "total": auto_total,
        "pass_mark": auto_pass_mark,
        "max_possible": max(0.0, auto_total - deduction_total
                            - sum(float(i["max_score"]) for i in auto
                                  if i["status"] != "earned")),
        "critical_items": bool(critical_items),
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
