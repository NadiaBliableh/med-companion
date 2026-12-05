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
import os
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone
from math import ceil

from fastapi import HTTPException

from app.config import settings
from app.database import get_connection
from app.osce.scoring import evaluate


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
# ردّ عند عدم الفهم: "مش فاهم" (طلب توضيح) وليس "ما بعرف" (الذي يوحي أن المريض نسي).
UNKNOWN_REPLY = "مش فاهم عليك يا دكتور، شو قصدك؟"
GREETING_REPLY = "أهلين يا دكتور."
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


# خطّ الشبكة لتفريغ كلام الطالب (Groq Whisper). يُستبدَل في الاختبارات.
GROQ_STT_URL = "https://api.groq.com/openai/v1/audio/transcriptions"
# مفردات طبية عربية قصيرة لتحسين التعرّف.
STT_PROMPT = ("مفردات طبية عربية: ألم، صدر، حساسية، أسبرين، تخطيط، ضغط، سكري، "
              "دخان، غثيان، تعرّق، نفس، قلب، تروبونين.")


def _multipart_body(fields, file_field, filename, content_type, file_bytes):
    boundary = "----medco" + os.urandom(16).hex()
    bnd = boundary.encode()
    crlf = b"\r\n"
    buf = bytearray()
    for name, value in fields.items():
        buf += b"--" + bnd + crlf
        buf += ('Content-Disposition: form-data; name="%s"' % name).encode() + crlf + crlf
        buf += str(value).encode("utf-8") + crlf
    buf += b"--" + bnd + crlf
    buf += ('Content-Disposition: form-data; name="%s"; filename="%s"'
            % (file_field, filename)).encode() + crlf
    buf += ("Content-Type: %s" % (content_type or "application/octet-stream")).encode() + crlf + crlf
    buf += file_bytes + crlf
    buf += b"--" + bnd + b"--" + crlf
    return bytes(buf), boundary


def _groq_transcribe(audio_bytes, filename, content_type):
    """يفرّغ الصوت العربي إلى نص عبر Groq Whisper. يُرجِع النصّ (قد يكون فارغًا)."""
    key = settings.groq_api_key
    if key is None:
        raise GroqUnavailable("GROQ_API_KEY not configured")
    fields = {"model": settings.groq_stt_model, "language": "ar",
              "prompt": STT_PROMPT, "response_format": "json", "temperature": "0"}
    body, boundary = _multipart_body(
        fields, "file", filename or "audio.webm", content_type, audio_bytes)
    req = urllib.request.Request(
        GROQ_STT_URL, data=body, method="POST",
        headers={
            "Authorization": "Bearer " + key.get_secret_value(),
            "Content-Type": "multipart/form-data; boundary=" + boundary,
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
        })
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            out = json.loads(resp.read())
        return out.get("text", "")
    except (urllib.error.URLError, KeyError, ValueError) as exc:
        raise GroqUnavailable(str(exc)) from exc


def _groq_transcribe_words(audio_bytes, filename, content_type):
    """تفريغ مع أزمنة الكلمات (verbose_json). يُرجِع [{word,start,end}, ...].
    يُستعمل فقط عند تفعيل خيار المزامنة الدقيقة (مطفأ افتراضيًا). يُستبدَل بالاختبارات."""
    key = settings.groq_api_key
    if key is None:
        raise GroqUnavailable("GROQ_API_KEY not configured")
    fields = {"model": settings.groq_stt_model, "language": "ar",
              "response_format": "verbose_json",
              "timestamp_granularities[]": "word",
              "prompt": STT_PROMPT, "temperature": "0"}
    body, boundary = _multipart_body(
        fields, "file", filename or "audio.wav", content_type, audio_bytes)
    req = urllib.request.Request(
        GROQ_STT_URL, data=body, method="POST",
        headers={
            "Authorization": "Bearer " + key.get_secret_value(),
            "Content-Type": "multipart/form-data; boundary=" + boundary,
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
        })
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            out = json.loads(resp.read())
        return out.get("words", []) or []
    except (urllib.error.URLError, KeyError, ValueError) as exc:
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
        "kind: 'fact' when asking about one or more facts. 'greeting' ONLY for "
        "a pure hello with no real question (e.g. 'أهلين كيفك'). 'small_talk' "
        "for chit-chat, 'unknown' otherwise. A question that asks for a fact "
        "(name, age, symptom...) is 'fact', NOT 'greeting'.\n"
        "IMPORTANT: an OPEN opening question that does not name a specific "
        "symptom maps to ['presenting_complaint'] ONLY — never to pain_site, "
        "pain_onset or other specific facts.\n"
        "Examples:\n"
        '- "شو اسمك؟" -> {"fact_keys": ["identity_name"], "kind": "fact"}\n'
        '- "كم عمرك؟" -> {"fact_keys": ["identity_age"], "kind": "fact"}\n'
        '- "شو صار معك؟" -> {"fact_keys": ["presenting_complaint"], "kind": "fact"}\n'
        '- "كيف صارت معك؟" -> {"fact_keys": ["presenting_complaint"], "kind": "fact"}\n'
        '- "احكيلي شو بتشكي" -> {"fact_keys": ["presenting_complaint"], "kind": "fact"}\n'
        '- "شو اللي جابك عالطوارئ؟" -> {"fact_keys": ["presenting_complaint"], "kind": "fact"}\n'
        '- "وين الوجع؟" -> {"fact_keys": ["pain_site"], "kind": "fact"}\n'
        '- "أهلين كيفك؟" -> {"fact_keys": [], "kind": "greeting"}'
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


def phrase_reply(persona, answers):
    """يَدمج إجاباتٍ مخزّنة متعدّدة في ردٍّ واحد مع **الحفاظ على صياغتها الحرفية**.

    يُستعمل فقط عند مطابقة حقيقتين أو أكثر. لا يضيف أي معلومة جديدة.
    """
    answers_block = "\n".join(f"- {a}" for a in answers)
    system = (
        f"You role-play a virtual patient named {persona['patient_name']}. "
        "You are given two or more of the patient's OWN stored answers in "
        "spoken Levantine (Palestinian) Arabic. Join them into ONE natural "
        "reply, FIRST PERSON, keeping each answer's EXACT wording — only add "
        "a connector like 'و' if needed. Do NOT rephrase, translate, add, "
        "remove, or invent anything. Keep the same Levantine dialect. No "
        "medical terms, no questions."
    )
    user = "اجمع هذه الإجابات كما هي حرفيًا في ردّ واحد:\n" + answers_block
    return _groq_chat(
        [{"role": "system", "content": system},
         {"role": "user", "content": user}],
        temperature=0.2,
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
            SELECT c.id, c.title, c.specialty, c.difficulty,
                   v.chief_complaint, v.patient_age, v.patient_sex
            FROM public.clinical_cases AS c
            JOIN LATERAL (
                SELECT chief_complaint, patient_age, patient_sex
                FROM public.case_versions
                WHERE case_id = c.id AND status <> 'archived'
                ORDER BY version_number DESC
                LIMIT 1
            ) AS v ON TRUE
            ORDER BY c.id;
            """
        ).fetchall()
    return [dict(r) for r in rows]


def _latest_version(conn, case_id):
    return conn.execute(
        """
        SELECT id, student_instructions, patient_name, patient_age,
               patient_sex, chief_complaint, time_limit_minutes, avatar_settings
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
        "presentation": version["avatar_settings"] or {},
    }


def _effective_presentation(conn, session_id, cvid):
    """العرض الفعّال: avatar_settings الأساسي مدموجًا فوقه آثار التدخّلات المُعطاة
    (بترتيب التنفيذ، فالأحدث يغلب — مثلاً مورفين بعد GTN => pain_level 2)."""
    base = dict(conn.execute(
        "SELECT avatar_settings FROM public.case_versions WHERE id = %s;",
        (cvid,),
    ).fetchone()["avatar_settings"] or {})
    effects = conn.execute(
        """
        SELECT ci.effect FROM public.session_actions AS sa
        JOIN public.case_interventions AS ci
             ON ci.id = sa.case_intervention_id
        WHERE sa.session_id = %s
          AND sa.action_type IN ('intervention_given', 'escalation')
          AND ci.effect <> '{}'::jsonb
        ORDER BY sa.created_at, sa.id;
        """,
        (session_id,),
    ).fetchall()
    for row in effects:
        base.update(row["effect"] or {})
    return base


def _load_session_context(conn, session_id, student_id):
    sess = conn.execute(
        "SELECT id, student_id, case_version_id, status "
        "FROM public.osce_sessions WHERE id = %s;",
        (session_id,),
    ).fetchone()
    # غير موجودة أو ليست للطالب الحالي ⇒ 404 (لا نكشف وجودها).
    if sess is None or sess["student_id"] != student_id:
        raise HTTPException(status_code=404, detail="Session not found.")
    # قد يكون الحدّ الزمني انقضى ⇒ أغلقها تلقائيًا ثم ارفض الطلب (409).
    if _autoclose_if_expired(conn, session_id) != "in_progress":
        raise HTTPException(status_code=409, detail="Session is not active.")
    return sess


def post_message(session_id, student_id, text, input_method="text"):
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

    # أسقط أي مفتاح ليس من حقائق هذه الحالة أو بلا إجابة مخزّنة
    matched = [k for k in raw_keys if k in valid_keys and answer_by_key.get(k)]
    answers = [answer_by_key[k] for k in matched]

    # 3) استراتيجية الردّ
    if len(matched) == 1:
        # حقيقة واحدة: أعِد إجابتها المخزّنة حرفيًا، بلا مكالمة صياغة إطلاقًا.
        reply = answers[0]
    elif len(matched) >= 2:
        # حقيقتان فأكثر: صياغة تَدمج الإجابات مع الحفاظ على صياغتها الحرفية.
        try:
            reply = phrase_reply(dict(persona), answers)
        except GroqUnavailable:
            raise HTTPException(status_code=503, detail="Patient brain unavailable.")
        if not reply:
            reply = " ".join(answers)  # احتياط: ضمّها كما هي
    elif kind == "greeting":
        reply = GREETING_REPLY
    else:  # unknown / small_talk بلا مطابقة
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
            "VALUES (%s, 'student', %s, %s, %s, %s);",
            (session_id, text, input_method, base + 1, matched),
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


MIN_TRANSCRIPT_CHARS = 2


def transcribe_and_reply(session_id, student_id, audio_bytes, filename,
                         content_type):
    """يفرّغ كلام الطالب ثم يُجري نفس تدفّق /messages (بإعادة استخدام post_message).

    لا يُخزَّن الصوت الخام في أي مكان.
    """
    # افشل مبكرًا على جلسة غير صالحة قبل إنفاق التفريغ (404/409 + إغلاق تلقائي).
    with get_connection() as conn:
        _load_session_context(conn, session_id, student_id)

    try:
        transcript = _groq_transcribe(audio_bytes, filename, content_type)
    except GroqUnavailable:
        raise HTTPException(status_code=503, detail="Speech service unavailable.")

    transcript = (transcript or "").strip()
    if len(transcript) < MIN_TRANSCRIPT_CHARS:  # فارغ أو شبه فارغ ⇒ لا نحفظ شيئًا
        raise HTTPException(status_code=422, detail="ما سمعتك منيح، عيد كمان مرة")

    # نفس المنطق تمامًا، مع تمييز أنّ الإدخال صوتي.
    result = post_message(session_id, student_id, transcript,
                          input_method="speech")
    return {"transcript": transcript, **result}


def align_audio(session_id, student_id, audio_bytes, filename, content_type):
    """يُرجِع أزمنة كلمات صوت المريض (لمزامنة الشفاه العربية الدقيقة، خيار اختياري).

    لا يحفظ شيئًا. ملكية الجلسة فقط (404). لا يُخزَّن الصوت."""
    with get_connection() as conn:
        sess = conn.execute(
            "SELECT student_id FROM public.osce_sessions WHERE id = %s;",
            (session_id,),
        ).fetchone()
        if sess is None or sess["student_id"] != student_id:
            raise HTTPException(status_code=404, detail="Session not found.")
    try:
        words = _groq_transcribe_words(audio_bytes, filename, content_type)
    except GroqUnavailable:
        raise HTTPException(status_code=503, detail="Alignment unavailable.")
    return {"words": [
        {"word": w.get("word", ""), "start": float(w.get("start", 0.0)),
         "end": float(w.get("end", 0.0))}
        for w in words]}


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
        if _autoclose_if_expired(conn, session_id) != "in_progress":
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
        if existing is not None:  # إعطاء مكرّر: لا إدخال، لكن أعِد العرض الحالي
            return {"status": "already_given",
                    "presentation": _effective_presentation(conn, session_id, cvid)}
        action_type = "escalation" if iv["category"] == "escalation" \
            else "intervention_given"
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, case_intervention_id, action_details, created_at) "
            "VALUES (%s, %s, %s, %s, '{}', %s);",
            (session_id, cvid, action_type, iv["id"], _now()),
        )
        return {"status": "given", "action_type": action_type,
                "response_text": iv["response_text"],
                "presentation": _effective_presentation(conn, session_id, cvid)}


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


# ===========================================================================
# المرحلة 3: التقييم المباشر (قراءة فقط — لا يُحفَظ شيء في هذا الجزء)
# ===========================================================================
def _build_session_data(conn, session_id, submission=None):
    """يجمع بيانات الجلسة ويحسمها لمفاتيح+أوقات ليستهلكها محرّك التقييم النقيّ.

    submission=None أثناء الجلسة (بنود submission -> deferred)، أو dict بالحقول
    الأربعة بعد التسليم (تُقيَّم earned/lost)."""
    started = conn.execute(
        "SELECT started_at FROM public.osce_sessions WHERE id = %s;",
        (session_id,),
    ).fetchone()["started_at"]

    msgs = conn.execute(
        "SELECT id, matched_fact_keys, created_at FROM public.session_messages "
        "WHERE session_id = %s AND speaker = 'student' ORDER BY sequence_number;",
        (session_id,),
    ).fetchall()
    actions = conn.execute(
        """
        SELECT sa.id, sa.action_type, sa.created_at,
               cf.finding_key, ci.intervention_key
        FROM public.session_actions AS sa
        LEFT JOIN public.case_findings AS cf ON cf.id = sa.finding_id
        LEFT JOIN public.case_interventions AS ci
               ON ci.id = sa.case_intervention_id
        WHERE sa.session_id = %s
        ORDER BY sa.created_at, sa.id;
        """,
        (session_id,),
    ).fetchall()

    asked = {}
    for m in msgs:  # أول رسالة طابقت كل حقيقة (الأقدم)
        for k in (m["matched_fact_keys"] or []):
            asked.setdefault(k, {"message_id": m["id"], "ts": m["created_at"]})

    freq, fview, interv = {}, {}, {}
    for a in actions:  # أول حدوث لكل مفتاح (الأقدم)
        if a["action_type"] == "finding_requested" and a["finding_key"]:
            freq.setdefault(a["finding_key"],
                            {"action_id": a["id"], "ts": a["created_at"]})
        elif a["action_type"] == "finding_viewed" and a["finding_key"]:
            fview.setdefault(a["finding_key"],
                             {"action_id": a["id"], "ts": a["created_at"]})
        elif a["action_type"] in ("intervention_given", "escalation") \
                and a["intervention_key"]:
            interv.setdefault(a["intervention_key"],
                              {"action_id": a["id"], "ts": a["created_at"]})

    return {
        "started_at": started, "now": _now(), "asked_facts": asked,
        "findings_requested": freq, "findings_viewed": fview,
        "interventions": interv, "submission": submission,
    }


def _summarize(items):
    """يبني ملخّص الدرجات والأقسام من نتائج المحرّك."""
    total = sum(i["max_score"] for i in items)
    lost = sum(i["max_score"] for i in items if i["status"] == "lost")
    current = sum(i["points"] for i in items)
    critical_failed = [i["key"] for i in items
                       if i["status"] == "lost" and i["is_critical"]]
    sections, order = {}, []
    for i in items:
        if i["section"] not in sections:
            sections[i["section"]] = []
            order.append(i["section"])
        sections[i["section"]].append(i)
    return {
        "current_score": current,
        "max_possible": total - lost,
        "total": total,
        "critical_failed": critical_failed,
        "sections": [{"section": s, "items": sections[s]} for s in order],
    }


def _load_rubric(conn, cvid):
    return conn.execute(
        "SELECT id, criterion_key, section, is_critical, max_score, "
        "evidence_type, evidence_rule FROM public.rubric_items "
        "WHERE case_version_id = %s ORDER BY display_order, id;",
        (cvid,),
    ).fetchall()


def get_live_score(session_id, student_id):
    """التقييم المباشر للجلسة. قراءة فقط — لا يحفظ شيئًا."""
    with get_connection() as conn:
        _owned_session(conn, session_id, student_id)  # 404 إن لم تكن للطالب
        cvid = conn.execute(
            "SELECT case_version_id FROM public.osce_sessions WHERE id = %s;",
            (session_id,),
        ).fetchone()["case_version_id"]
        rubric = _load_rubric(conn, cvid)
        sd = _build_session_data(conn, session_id)  # submission=None
    items = evaluate(sd, [dict(r) for r in rubric])
    return _summarize(items)


EVALUATOR_VERSION = "osce-rules-v1"


def _evaluate_and_store(conn, session_id, cvid, submission):
    """يُقيّم الجلسة نهائيًا (مع بنود submission)، يحفظ session_evaluations +
    evaluation_items، ويُرجع التقرير النهائي. llm يبقى deferred."""
    rubric = _load_rubric(conn, cvid)
    id_by_key = {r["criterion_key"]: r["id"] for r in rubric}
    sd = _build_session_data(conn, session_id, submission=submission)
    items = evaluate(sd, [dict(r) for r in rubric])
    summary = _summarize(items)

    pass_mark = conn.execute(
        "SELECT pass_mark FROM public.case_versions WHERE id = %s;",
        (cvid,),
    ).fetchone()["pass_mark"]
    passed = (pass_mark is not None
              and summary["current_score"] >= pass_mark
              and not summary["critical_failed"])

    earned_keys = [i["key"] for i in items if i["status"] == "earned"]
    lost_keys = [i["key"] for i in items if i["status"] == "lost"]
    overall = (f"Rules-based evaluation: {summary['current_score']:g}/"
               f"{summary['total']:g}. "
               + ("PASS" if passed else "FAIL")
               + (f". Critical failed: {', '.join(summary['critical_failed'])}"
                  if summary["critical_failed"] else ""))

    eval_id = conn.execute(
        "INSERT INTO public.session_evaluations (session_id, case_version_id, "
        "evaluation_method, evaluator_version, overall_feedback, strengths, "
        "areas_for_improvement) VALUES (%s,%s,'rules',%s,%s,%s,%s) RETURNING id;",
        (session_id, cvid, EVALUATOR_VERSION, overall,
         ", ".join(earned_keys) or None, ", ".join(lost_keys) or None),
    ).fetchone()["id"]

    for i in items:
        conn.execute(
            "INSERT INTO public.evaluation_items (evaluation_id, session_id, "
            "case_version_id, rubric_item_id, max_score, awarded_score, "
            "rationale, evidence_message_id, evidence_action_id) "
            "VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s);",
            (eval_id, session_id, cvid, id_by_key[i["key"]], i["max_score"],
             i["points"], i["status"], i["evidence_message_id"],
             i["evidence_action_id"]),
        )

    return {**summary, "pass_mark": pass_mark, "passed": passed,
            "evaluation_id": eval_id}


def _autoclose_if_expired(conn, session_id):
    """يُغلق الجلسة تلقائيًا ويُقيّمها بإجابات فارغة إن تجاوزت الحدّ الزمني.
    يُرجع حالة الجلسة بعد الفحص."""
    row = conn.execute(
        "SELECT s.status, s.case_version_id, s.started_at, v.time_limit_minutes "
        "FROM public.osce_sessions AS s "
        "JOIN public.case_versions AS v ON v.id = s.case_version_id "
        "WHERE s.id = %s;",
        (session_id,),
    ).fetchone()
    if row["status"] != "in_progress":
        return row["status"]
    tl = row["time_limit_minutes"]
    if tl and _now() > row["started_at"] + timedelta(minutes=tl):
        conn.execute(
            "UPDATE public.osce_sessions SET status='completed', ended_at=%s "
            "WHERE id=%s;", (_now(), session_id))
        _evaluate_and_store(conn, session_id, row["case_version_id"], {})
        return "completed"
    return "in_progress"


def submit_session(session_id, student_id, fields):
    """يحفظ حقول التسليم الأربعة، يُنهي الجلسة، يُقيّمها، ويُرجع التقرير النهائي."""
    with get_connection() as conn:
        sess = conn.execute(
            "SELECT student_id, case_version_id, status "
            "FROM public.osce_sessions WHERE id = %s;",
            (session_id,),
        ).fetchone()
        if sess is None or sess["student_id"] != student_id:
            raise HTTPException(status_code=404, detail="Session not found.")
        # الحدّ الزمني قد يكون انقضى: أغلقها تلقائيًا (ثم 409)
        if _autoclose_if_expired(conn, session_id) != "in_progress":
            raise HTTPException(status_code=409,
                                detail="Session is already completed.")

        conn.execute(
            "UPDATE public.osce_sessions SET proposed_diagnosis=%s, "
            "differential_diagnosis=%s, diagnostic_reasoning=%s, "
            "management_plan=%s, status='completed', ended_at=%s WHERE id=%s;",
            (fields.get("proposed_diagnosis"),
             fields.get("differential_diagnosis"),
             fields.get("diagnostic_reasoning"),
             fields.get("management_plan"), _now(), session_id),
        )
        report = _evaluate_and_store(
            conn, session_id, sess["case_version_id"], fields)
    return report
