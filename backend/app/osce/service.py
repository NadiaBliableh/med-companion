"""خدمة محطة OSCE: المحادثة النصّية مع المريض الافتراضي (backend فقط).

خطّ الشبكة الوحيد مع Groq هو ‎_groq_chat‎؛ الاختبارات تستبدله (mock) فلا تُجرى
أي مكالمة حقيقية. تُبنى الرسائل (persona/history/answers) داخل الخدمة قبل
استدعائه، حتى يتمكّن الاختبار من فحص محتوى الـprompt.

قواعد أمان صارمة:
  - expected_diagnosis ومحتوى الـrubric لا تُرسَل إلى الـLLM إطلاقًا
    (لا نقرأ هذه الأعمدة أصلًا في مسار المحادثة).
  - المفتاح يأتي من الإعدادات/‎.env‎ فقط (settings.groq_api_key).
"""

import json
import urllib.error
import urllib.request
from datetime import datetime, timezone
from math import ceil

from fastapi import HTTPException

from app.config import settings
from app.database import get_connection


def _now():
    """ساعة الخادم (seam). الاختبارات تستبدلها للتحكّم بالوقت."""
    return datetime.now(timezone.utc)


# خرائط التبويبات: (مفتاح التبويب، التسمية، أنواع المصدر)
_FINDING_TABS = [
    ("vitals", "Vitals", "vital_sign"),
    ("exam", "Exam", "physical_exam"),
    ("bedside", "Bedside", "procedure"),
    ("bloods", "Bloods", "laboratory"),
    ("imaging", "Imaging", "imaging"),
]
_INTERVENTION_TABS = [
    ("treatment", "Treatment", ("medication", "oxygen")),
    ("escalate", "Escalate", ("escalation",)),
]

GROQ_URL = "https://api.groq.com/openai/v1/chat/completions"
GROQ_TTS_URL = "https://api.groq.com/openai/v1/audio/speech"
GROQ_TTS_MODEL = "canopylabs/orpheus-arabic-saudi"
# موديلات gpt-oss موديلات reasoning؛ Groq يقبل reasoning_effort لها (تحقّقنا منها).
GROQ_REASONING_EFFORT = "low"
# حدّ أمان لطول نص TTS. Groq لا يوثّق حدًّا صريحًا؛ وردود المريض جملة-جملتين
# فنادرًا ما يُفعَّل. يُقصّ النص عند هذا الحدّ قبل الإرسال.
TTS_MAX_CHARS = 280
UNKNOWN_REPLY = "والله ما بعرف يا دكتور."
_KINDS = {"fact", "greeting", "small_talk", "unknown"}
_HISTORY_LIMIT = 6


class GroqUnavailable(Exception):
    """تعذّر الوصول إلى Groq أو ردّ غير صالح — يُترجَم إلى 503 دون حفظ شيء."""


# علامات نهاية الجملة (تشمل الفاصلة والنقطة والاستفهام والتعجّب، عربي ولاتيني).
_SENTENCE_ENDS = (".", "؟", "?", "!", "،")


def _truncate_for_tts(text):
    """يقصّ النص إلى حدّ TTS_MAX_CHARS دون قطع كلمة في النص.

    الأفضلية: آخر نهاية جملة (. ؟ ! ،) قبل الحدّ، ثم آخر مسافة، وإلا قصّ صلب.
    """
    if len(text) <= TTS_MAX_CHARS:
        return text
    window = text[:TTS_MAX_CHARS]
    cut = max(window.rfind(p) for p in _SENTENCE_ENDS)
    if cut != -1:
        return window[:cut + 1].rstrip()
    space = window.rfind(" ")
    if space != -1:
        return window[:space].rstrip()
    return window  # كلمة واحدة أطول من الحدّ — قصّ صلب


# ---------------------------------------------------------------------------
# خطّ الشبكة الوحيد (يُستبدَل في الاختبارات)
# ---------------------------------------------------------------------------
def _groq_chat(messages, *, temperature, json_mode, model):
    key = settings.groq_api_key
    if key is None:
        raise GroqUnavailable("GROQ_API_KEY not configured")

    body = {
        "model": model,
        "messages": messages,
        "temperature": temperature,
        "max_tokens": 300,
        "reasoning_effort": GROQ_REASONING_EFFORT,
    }
    if json_mode:
        body["response_format"] = {"type": "json_object"}

    req = urllib.request.Request(
        GROQ_URL,
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Authorization": "Bearer " + key.get_secret_value(),
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            out = json.loads(resp.read())
        return out["choices"][0]["message"]["content"]
    except (urllib.error.URLError, KeyError, IndexError, ValueError) as exc:
        raise GroqUnavailable(str(exc)) from exc


def _groq_tts(text, *, voice):
    """يحوّل النص إلى صوت WAV عبر Groq Orpheus. يُرجِع bytes. (يُستبدَل في الاختبارات.)"""
    key = settings.groq_api_key
    if key is None:
        raise GroqUnavailable("GROQ_API_KEY not configured")

    body = {
        "model": GROQ_TTS_MODEL,
        "voice": voice,
        "input": _truncate_for_tts(text),  # حدّ أمان للطول دون قطع كلمة
        "response_format": "wav",
    }
    req = urllib.request.Request(
        GROQ_TTS_URL,
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Authorization": "Bearer " + key.get_secret_value(),
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.read()
    except (urllib.error.URLError, ValueError) as exc:
        raise GroqUnavailable(str(exc)) from exc


# ---------------------------------------------------------------------------
# مكالمتا الـLLM (تبنيان الرسائل ثم تناديان _groq_chat)
# ---------------------------------------------------------------------------
def classify_question(question, fact_pairs):
    """تُرجع (fact_keys, kind). fact_pairs = [(fact_key, fact_value), ...]."""
    facts_block = "\n".join(f"- {k}: {v}" for k, v in fact_pairs)
    system = (
        "You label a medical student's message in an OSCE history-taking "
        "station. You are given the available clinical facts as "
        "`fact_key: fact_value`. Decide which facts the student is asking "
        "about. Respond ONLY with JSON of the exact shape "
        '{"fact_keys": [..], "kind": "fact|greeting|small_talk|unknown"}. '
        "Use fact_key values exactly as given; use [] when none apply. "
        "kind: 'fact' when asking about one or more facts, 'greeting' for "
        "hellos, 'small_talk' for chit-chat, 'unknown' otherwise."
    )
    user = f"Available facts:\n{facts_block}\n\nStudent message:\n{question}"
    raw = _groq_chat(
        [{"role": "system", "content": system},
         {"role": "user", "content": user}],
        temperature=0,
        json_mode=True,
        model=settings.groq_classifier_model,
    )
    try:
        data = json.loads(raw)
    except (ValueError, TypeError) as exc:
        raise GroqUnavailable("classifier did not return JSON") from exc

    keys = data.get("fact_keys", [])
    if not isinstance(keys, list):
        keys = []
    keys = [k for k in keys if isinstance(k, str)]
    kind = data.get("kind")
    if kind not in _KINDS:
        kind = "unknown"
    return keys, kind


def phrase_reply(persona, history, answers):
    """يصوغ ردّ المريض من إجابات الحقائق المطابَقة فقط (لا يكشف غيرها)."""
    answers_block = "\n".join(f"- {a}" for a in answers)
    system = (
        f"You role-play a virtual patient named {persona['patient_name']}, "
        f"{persona['patient_age']} years old, {persona['patient_sex']}. "
        f"Chief complaint: {persona['chief_complaint']}. "
        "Reply in spoken Levantine (Palestinian) Arabic, 1-2 short sentences, "
        "in the first person. Use no medical terms. Never ask questions. "
        "Never volunteer information beyond what is given. Answer ONLY using "
        "the facts provided below; if none are provided, say you do not know."
    )
    convo = "\n".join(
        f"{'طبيب' if m['speaker'] == 'student' else 'مريض'}: {m['message_text']}"
        for m in history
    )
    user = (
        (f"آخر المحادثة:\n{convo}\n\n" if convo else "")
        + f"الحقائق التي يمكنك ذكرها الآن:\n{answers_block}"
    )
    return _groq_chat(
        [{"role": "system", "content": system},
         {"role": "user", "content": user}],
        temperature=0.4,
        json_mode=False,
        model=settings.groq_patient_model,
    ).strip()


# ---------------------------------------------------------------------------
# نقاط النهاية (منطق القاعدة)
# ---------------------------------------------------------------------------
def list_active_cases():
    """الحالات الفعّالة: لها نسخة واحدة على الأقل غير مؤرشفة."""
    with get_connection() as conn:
        rows = conn.execute(
            """
            SELECT c.id, c.title, c.specialty, c.difficulty
            FROM public.clinical_cases AS c
            WHERE EXISTS (
                SELECT 1 FROM public.case_versions AS v
                WHERE v.case_id = c.id AND v.status <> 'archived'
            )
            ORDER BY c.id;
            """
        ).fetchall()
    return [dict(r) for r in rows]


def _latest_version(conn, case_id):
    return conn.execute(
        """
        SELECT id, student_instructions, patient_name, patient_age,
               patient_sex, chief_complaint, time_limit_minutes
        FROM public.case_versions
        WHERE case_id = %s AND status <> 'archived'
        ORDER BY version_number DESC
        LIMIT 1;
        """,
        (case_id,),
    ).fetchone()


def create_session(student_id, case_id):
    with get_connection() as conn:
        version = _latest_version(conn, case_id)
        if version is None:
            raise HTTPException(status_code=404, detail="Case not found.")

        opening = conn.execute(
            "SELECT patient_answer FROM public.case_facts "
            "WHERE case_version_id = %s AND fact_key = 'presenting_complaint';",
            (version["id"],),
        ).fetchone()
        if opening is None or not opening["patient_answer"]:
            raise HTTPException(
                status_code=409,
                detail="Case has no opening line (presenting_complaint).",
            )

        session_id = conn.execute(
            "INSERT INTO public.osce_sessions (student_id, case_version_id) "
            "VALUES (%s, %s) RETURNING id;",
            (student_id, version["id"]),
        ).fetchone()["id"]

        conn.execute(
            "INSERT INTO public.session_messages "
            "(session_id, speaker, message_text, input_method, "
            "sequence_number) VALUES (%s, 'patient', %s, 'text', 1);",
            (session_id, opening["patient_answer"]),
        )

    return {
        "session_id": session_id,
        "student_instructions": version["student_instructions"],
        "patient_name": version["patient_name"],
        "patient_age": version["patient_age"],
        "time_limit_minutes": version["time_limit_minutes"],
        "opening_line": opening["patient_answer"],
    }


def _load_session_context(conn, session_id, student_id):
    sess = conn.execute(
        "SELECT id, student_id, case_version_id, status "
        "FROM public.osce_sessions WHERE id = %s;",
        (session_id,),
    ).fetchone()
    # غير موجودة أو ليست للطالب الحالي ⇒ 404 (لا نكشف وجودها).
    if sess is None or sess["student_id"] != student_id:
        raise HTTPException(status_code=404, detail="Session not found.")
    if sess["status"] != "in_progress":
        raise HTTPException(status_code=409, detail="Session is not active.")
    return sess


def post_message(session_id, student_id, text):
    # 1) قراءة السياق (ملكية + فعّالة + persona + facts + آخر 6 رسائل)
    with get_connection() as conn:
        sess = _load_session_context(conn, session_id, student_id)
        cvid = sess["case_version_id"]

        persona = conn.execute(
            "SELECT patient_name, patient_age, patient_sex, chief_complaint "
            "FROM public.case_versions WHERE id = %s;",
            (cvid,),
        ).fetchone()

        facts = conn.execute(
            "SELECT fact_key, fact_value, patient_answer "
            "FROM public.case_facts WHERE case_version_id = %s;",
            (cvid,),
        ).fetchall()

        history = conn.execute(
            "SELECT speaker, message_text FROM public.session_messages "
            "WHERE session_id = %s ORDER BY sequence_number DESC LIMIT %s;",
            (session_id, _HISTORY_LIMIT),
        ).fetchall()
        history = list(reversed(history))

    valid_keys = {f["fact_key"] for f in facts}
    answer_by_key = {f["fact_key"]: f["patient_answer"] for f in facts}

    # 2) المصنّف (شبكة) — خارج أي معاملة كتابة
    try:
        raw_keys, kind = classify_question(
            text, [(f["fact_key"], f["fact_value"]) for f in facts]
        )
    except GroqUnavailable:
        raise HTTPException(status_code=503, detail="Patient brain unavailable.")

    # أسقط أي مفتاح ليس من حقائق هذه الحالة
    matched = [k for k in raw_keys if k in valid_keys]

    # 3) تحديد الردّ
    if not matched and kind == "unknown":
        reply = UNKNOWN_REPLY  # ردّ ثابت، بلا مكالمة صياغة ثانية
    else:
        answers = [answer_by_key[k] for k in matched
                   if answer_by_key.get(k)]
        try:
            reply = phrase_reply(dict(persona), history, answers)
        except GroqUnavailable:
            raise HTTPException(
                status_code=503, detail="Patient brain unavailable."
            )
        if not reply:
            reply = UNKNOWN_REPLY

    # 4) حفظ رسالتَي الطالب والمريض في معاملة واحدة بأرقام تسلسل صحيحة
    with get_connection() as conn:
        base = conn.execute(
            "SELECT COALESCE(MAX(sequence_number), 0) AS m "
            "FROM public.session_messages WHERE session_id = %s;",
            (session_id,),
        ).fetchone()["m"]
        conn.execute(
            "INSERT INTO public.session_messages (session_id, speaker, "
            "message_text, input_method, sequence_number, matched_fact_keys) "
            "VALUES (%s, 'student', %s, 'text', %s, %s);",
            (session_id, text, base + 1, matched),
        )
        patient_message_id = conn.execute(
            "INSERT INTO public.session_messages (session_id, speaker, "
            "message_text, input_method, sequence_number) "
            "VALUES (%s, 'patient', %s, 'text', %s) RETURNING id;",
            (session_id, reply, base + 2),
        ).fetchone()["id"]

    return {
        "reply": reply,
        "matched_fact_keys": matched,
        "patient_message_id": patient_message_id,
    }


def synthesize_patient_audio(session_id, student_id, message_id):
    """يُرجِع (wav_bytes) لرسالة مريض يملكها الطالب. نفس فحوصات الملكية كـ/messages.

    - الجلسة يجب أن تخصّ الطالب الحالي (وإلا 404).
    - الرسالة يجب أن تكون ضمن الجلسة و speaker='patient' (وإلا 404).
    - لا نشترط حالة الجلسة (يُسمح بإعادة تشغيل الصوت بعد انتهائها).
    """
    with get_connection() as conn:
        sess = conn.execute(
            "SELECT student_id FROM public.osce_sessions WHERE id = %s;",
            (session_id,),
        ).fetchone()
        if sess is None or sess["student_id"] != student_id:
            raise HTTPException(status_code=404, detail="Session not found.")

        msg = conn.execute(
            "SELECT message_text FROM public.session_messages "
            "WHERE id = %s AND session_id = %s AND speaker = 'patient';",
            (message_id, session_id),
        ).fetchone()
        if msg is None:
            raise HTTPException(status_code=404, detail="Message not found.")

    try:
        audio = _groq_tts(msg["message_text"], voice=settings.groq_patient_voice)
    except GroqUnavailable:
        raise HTTPException(status_code=503, detail="Patient voice unavailable.")
    return audio


# ===========================================================================
# المرحلة 2: لوحة الفحوصات والإجراءات
# ===========================================================================
def _finding_state(delay, request_time, now):
    """يُرجِع (state, ready_in_seconds). request_time=None ⇒ لم يُطلَب."""
    if request_time is None:
        return "not_requested", None
    if delay and delay > 0:
        elapsed = (now - request_time).total_seconds()
        if elapsed < delay:
            return "pending", int(ceil(delay - elapsed))
    return "ready", None


def _owned_session(conn, session_id, student_id):
    sess = conn.execute(
        "SELECT student_id, case_version_id, status "
        "FROM public.osce_sessions WHERE id = %s;",
        (session_id,),
    ).fetchone()
    if sess is None or sess["student_id"] != student_id:
        raise HTTPException(status_code=404, detail="Session not found.")
    return sess


def get_panel(session_id, student_id):
    """أزرار الفحوصات/الإجراءات مجمّعة بتبويبات، مع حالة كلٍّ في هذه الجلسة.

    لا يُعيد أبدًا: result_text, unit, reference_range, resource_url,
    result_delay_seconds (تُستخدم result_delay_seconds داخليًا فقط لحساب الحالة).
    """
    with get_connection() as conn:
        sess = _owned_session(conn, session_id, student_id)
        cvid = sess["case_version_id"]

        findings = conn.execute(
            "SELECT id, finding_key, finding_type, finding_name, "
            "result_delay_seconds FROM public.case_findings "
            "WHERE case_version_id = %s ORDER BY display_order, id;",
            (cvid,),
        ).fetchall()
        interventions = conn.execute(
            "SELECT id, intervention_key, category, label "
            "FROM public.case_interventions "
            "WHERE case_version_id = %s ORDER BY display_order, id;",
            (cvid,),
        ).fetchall()
        actions = conn.execute(
            "SELECT action_type, finding_id, case_intervention_id, created_at "
            "FROM public.session_actions WHERE session_id = %s;",
            (session_id,),
        ).fetchall()

    now = _now()
    # أقدم وقت طلب لكل finding
    request_time = {}
    for a in actions:
        if a["action_type"] == "finding_requested" and a["finding_id"] is not None:
            fid, t = a["finding_id"], a["created_at"]
            if fid not in request_time or t < request_time[fid]:
                request_time[fid] = t
    given_ids = {
        a["case_intervention_id"] for a in actions
        if a["action_type"] in ("intervention_given", "escalation")
        and a["case_intervention_id"] is not None
    }

    tabs = []
    for tab_key, tab_label, ftype in _FINDING_TABS:
        items = []
        for f in findings:
            if f["finding_type"] != ftype:
                continue
            state, ready_in = _finding_state(
                f["result_delay_seconds"], request_time.get(f["id"]), now)
            items.append({"key": f["finding_key"], "label": f["finding_name"],
                          "state": state, "ready_in_seconds": ready_in})
        tabs.append({"key": tab_key, "label": tab_label,
                     "kind": "finding", "items": items})

    for tab_key, tab_label, cats in _INTERVENTION_TABS:
        items = []
        for iv in interventions:
            if iv["category"] not in cats:
                continue
            state = "given" if iv["id"] in given_ids else "not_requested"
            items.append({"key": iv["intervention_key"], "label": iv["label"],
                          "state": state, "ready_in_seconds": None})
        tabs.append({"key": tab_key, "label": tab_label,
                     "kind": "intervention", "items": items})

    return {"tabs": tabs}


def post_action(session_id, student_id, kind, key):
    """ينفّذ طلب فحص أو إجراء علاجي. الجلسة يجب أن تكون للطالب (404) وفعّالة (409)."""
    with get_connection() as conn:
        sess = _owned_session(conn, session_id, student_id)
        if sess["status"] != "in_progress":
            raise HTTPException(status_code=409, detail="Session is not active.")
        cvid = sess["case_version_id"]

        if kind == "finding":
            f = conn.execute(
                "SELECT id, result_delay_seconds FROM public.case_findings "
                "WHERE case_version_id = %s AND finding_key = %s;",
                (cvid, key),
            ).fetchone()
            if f is None:
                raise HTTPException(status_code=404, detail="Finding not found.")
            existing = conn.execute(
                "SELECT created_at FROM public.session_actions "
                "WHERE session_id = %s AND action_type = 'finding_requested' "
                "AND finding_id = %s ORDER BY created_at LIMIT 1;",
                (session_id, f["id"]),
            ).fetchone()
            if existing is not None:  # طلب مكرّر: أعِد الحالة الحالية بلا إدخال
                state, ready_in = _finding_state(
                    f["result_delay_seconds"], existing["created_at"], _now())
                return {"status": state, "ready_in_seconds": ready_in}
            conn.execute(
                "INSERT INTO public.session_actions (session_id, case_version_id, "
                "action_type, finding_id, action_details, created_at) "
                "VALUES (%s, %s, 'finding_requested', %s, '{}', %s);",
                (session_id, cvid, f["id"], _now()),
            )
            if f["result_delay_seconds"] and f["result_delay_seconds"] > 0:
                return {"status": "pending",
                        "ready_in_seconds": f["result_delay_seconds"]}
            return {"status": "ready", "ready_in_seconds": None}

        # kind == "intervention"
        iv = conn.execute(
            "SELECT id, category, response_text FROM public.case_interventions "
            "WHERE case_version_id = %s AND intervention_key = %s;",
            (cvid, key),
        ).fetchone()
        if iv is None:
            raise HTTPException(status_code=404, detail="Intervention not found.")
        existing = conn.execute(
            "SELECT 1 FROM public.session_actions WHERE session_id = %s "
            "AND case_intervention_id = %s "
            "AND action_type IN ('intervention_given', 'escalation') LIMIT 1;",
            (session_id, iv["id"]),
        ).fetchone()
        if existing is not None:  # إعطاء مكرّر: لا إدخال
            return {"status": "already_given"}
        action_type = "escalation" if iv["category"] == "escalation" \
            else "intervention_given"
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, case_intervention_id, action_details, created_at) "
            "VALUES (%s, %s, %s, %s, '{}', %s);",
            (session_id, cvid, action_type, iv["id"], _now()),
        )
        return {"status": "given", "action_type": action_type,
                "response_text": iv["response_text"]}


def get_result(session_id, student_id, finding_key):
    """يفتح نتيجة فحص. الوقت يُحسَب على الخادم من طوابع القاعدة عبر _now().

    لم يُطلَب ⇒ 409. ضمن مدة التأخير ⇒ pending. جاهز ⇒ يُعيد النتيجة ويسجّل
    finding_viewed (كل فتح يُسجَّل).
    """
    with get_connection() as conn:
        sess = _owned_session(conn, session_id, student_id)
        cvid = sess["case_version_id"]

        f = conn.execute(
            "SELECT id, result_text, unit, reference_range, resource_url, "
            "result_delay_seconds FROM public.case_findings "
            "WHERE case_version_id = %s AND finding_key = %s;",
            (cvid, finding_key),
        ).fetchone()
        if f is None:
            raise HTTPException(status_code=404, detail="Finding not found.")

        req = conn.execute(
            "SELECT created_at FROM public.session_actions "
            "WHERE session_id = %s AND action_type = 'finding_requested' "
            "AND finding_id = %s ORDER BY created_at LIMIT 1;",
            (session_id, f["id"]),
        ).fetchone()
        if req is None:
            raise HTTPException(status_code=409, detail="Finding not requested.")

        delay = f["result_delay_seconds"]
        if delay and delay > 0:
            elapsed = (_now() - req["created_at"]).total_seconds()
            if elapsed < delay:
                return {"status": "pending",
                        "ready_in_seconds": int(ceil(delay - elapsed))}

        # جاهز: سجّل finding_viewed ثم أعِد النتيجة
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, finding_id, action_details, created_at) "
            "VALUES (%s, %s, 'finding_viewed', %s, '{}', %s);",
            (session_id, cvid, f["id"], _now()),
        )
        return {"status": "ready", "result_text": f["result_text"],
                "unit": f["unit"], "reference_range": f["reference_range"],
                "resource_url": f["resource_url"]}
