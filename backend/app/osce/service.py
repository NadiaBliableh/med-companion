"""خدمة محطة OSCE: المحادثة النصّية مع المريض الافتراضي (backend فقط).

خطّ الشبكة الوحيد مع Groq هو ‎_groq_chat‎؛ الاختبارات تستبدله (mock) فلا تُجرى
أي مكالمة حقيقية. تُبنى الرسائل (persona/history/answers) داخل الخدمة قبل
استدعائه، حتى يتمكّن الاختبار من فحص محتوى الـprompt.

قواعد أمان صارمة:
  - expected_diagnosis ومحتوى الـrubric لا تُرسَل إلى الـLLM إطلاقًا
    (لا نقرأ هذه الأعمدة أصلًا في مسار المحادثة).
  - المفتاح يأتي من الإعدادات/‎.env‎ فقط (settings.groq_api_key).
"""

import http.client
import json
import logging
import os
import secrets
import threading
import time
import urllib.error
import urllib.request
from collections import OrderedDict
from concurrent.futures import Future
from datetime import datetime, timedelta, timezone
from math import ceil

from fastapi import HTTPException

from app.config import settings
from app.database import get_connection
from psycopg.types.json import Json

from app.osce import (ai_grader, auscultation, history_review, patient_reply,
                      probe, protocol, recorded_voice, treatments, voices)
from app.osce.scoring import evaluate, final_result, treatment_deductions

# تحت uvicorn.error حتى يظهر في سجلات الخادم (docker compose logs api) بمستوى
# INFO. لا يُسجَّل هنا أي مفتاح ولا نصّ محادثة — مدد وأحجام وأكواد حالة فقط.
log = logging.getLogger("uvicorn.error").getChild("osce")


def _now():
    """ساعة الخادم (seam). الاختبارات تستبدلها للتحكّم بالوقت."""
    return datetime.now(timezone.utc)


# ---------------------------------------------------------------------------
# الجلسة المشتركة: كود الانضمام + صلاحية الدخول
# ---------------------------------------------------------------------------
# بلا أحرف/أرقام ملتبسة (I, L, O, 0, 1) حتى يُملى الكود شفهيًا بلا أخطاء.
_JOIN_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
_JOIN_CODE_LEN = 6
MAX_PARTICIPANTS = 4  # صاحب الجلسة + 3 زملاء

# وضع المحطة (migration 012). التقييم لا يتغيّر بالوضع.
MODES = ("practice", "exam")
DEFAULT_EXAM_MINUTES = 8   # إن لم تحدّد الحالة exam_minutes
EXAM_GRACE_MINUTES = 2     # بعد انتهاء العدّاد: وقت لكتابة الإجابة وتسليمها
# بعد انتهاء الوقت (العدّاد + المهلة) تتوقف الأسئلة والأفعال فقط؛ التسليم يبقى مقبولًا.
# جلسة تُركت بلا تسليم هذه المدة بعد انتهاء وقتها تُغلق تلقائيًا بإجابات فارغة.
EXAM_ABANDON_MINUTES = 15


def _exam_minutes(value):
    return int(value) if value else DEFAULT_EXAM_MINUTES


def _new_join_code(conn):
    for _ in range(8):
        code = "".join(secrets.choice(_JOIN_ALPHABET)
                       for _ in range(_JOIN_CODE_LEN))
        taken = conn.execute(
            "SELECT 1 FROM public.osce_sessions WHERE join_code = %s;",
            (code,),
        ).fetchone()
        if taken is None:
            return code
    raise HTTPException(status_code=503, detail="Could not allocate a join code.")


def _can_access(conn, session_id, owner_id, student_id):
    """صاحب الجلسة أو مشارك منضمّ إليها بالكود."""
    if owner_id == student_id:
        return True
    return conn.execute(
        "SELECT 1 FROM public.osce_session_participants "
        "WHERE session_id = %s AND student_id = %s;",
        (session_id, student_id),
    ).fetchone() is not None


def _lock_session(conn, session_id):
    """قفل صفّ الجلسة حتى نهاية المعاملة: يمنع تصادم طالبين يكتبان بنفس اللحظة
    (أرقام تسلسل الرسائل، وتكرار نفس الفعل)."""
    conn.execute(
        "SELECT 1 FROM public.osce_sessions WHERE id = %s FOR UPDATE;",
        (session_id,),
    )


# علاج حُذف من ملف الحالة لكن جلسة قديمة تشير إليه: seeds/seed_case.py يُبقي صفّه
# ويضع effect = {"retired": true}. اللوحة لا تعرضه و post_action يرفضه (404).

# خرائط التبويبات: (مفتاح التبويب، التسمية، أنواع المصدر)
_FINDING_TABS = [
    ("vitals", "Vitals", "vital_sign"),
    ("exam", "Exam", "physical_exam"),
    ("bedside", "Bedside", "procedure"),
    ("bloods", "Bloods", "laboratory"),
    ("imaging", "Imaging", "imaging"),
]
_INTERVENTION_TABS = [
    ("treatment", "Treatment", ("medication", "oxygen", "procedure")),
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
# الردود الثابتة وتسميات رسالة الطالب في app/osce/patient_reply.py.
_HISTORY_LIMIT = 6
# نوع ملاحظة session_actions التي تحفظ تسمية كل رسالة طالب (بلا تغيير في المخطط).
REPLY_NOTE = "patient_reply"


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
    except (OSError, http.client.HTTPException, KeyError, IndexError, TypeError,
            ValueError) as exc:
        # OSError يشمل URLError والمهلة وانقطاع الاتصال أثناء قراءة الردّ (كانت
        # المهلة أثناء القراءة تفلت كخطأ 500 بدل 503).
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
    chars = len(body["input"])
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            audio = resp.read()
        log.info("groq tts ok: %d ms, %d bytes, %d chars",
                 (time.monotonic() - t0) * 1000, len(audio), chars)
        return audio
    except urllib.error.HTTPError as exc:
        # 429 = حدّ المعدّل. لا إعادة محاولة تلقائية هنا: الفشل يعود 503 والعميل يقرّر.
        log.warning("groq tts HTTP %s after %d ms (retry-after=%s, %d chars)",
                    exc.code, (time.monotonic() - t0) * 1000,
                    exc.headers.get("retry-after") if exc.headers else None, chars)
        raise GroqUnavailable(str(exc)) from exc
    except (OSError, http.client.HTTPException, ValueError) as exc:
        # OSError يشمل URLError والمهلة وانقطاع الاتصال أثناء قراءة الردّ
        # (الأخير كان يفلت سابقًا كخطأ 500 بدل 503).
        log.warning("groq tts failed after %d ms: %s (%d chars)",
                    (time.monotonic() - t0) * 1000, type(exc).__name__, chars)
        raise GroqUnavailable(str(exc)) from exc


# خطّ الشبكة لتفريغ كلام الطالب (Groq Whisper). يُستبدَل في الاختبارات.
GROQ_STT_URL = "https://api.groq.com/openai/v1/audio/transcriptions"
# مفردات طبية عربية قصيرة لتحسين التعرّف.
# عامة لكل الحالات (قلب، صدرية، هضمي، تحسس)، لا لحالة بعينها.
STT_PROMPT = ("مفردات طبية عربية: ألم، صدر، حساسية، أسبرين، تخطيط، ضغط، سكري، "
              "دخان، غثيان، تعرّق، نفس، قلب، تروبونين، سعال، بلغم، بخاخ، أكسجين، "
              "استفراغ، دم، براز، معدة، مسكنات، طفح، حكة، تورم، أدرينالين.")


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


def _groq_transcribe(audio_bytes, filename, content_type, prompt=None):
    """يفرّغ الصوت العربي إلى نص عبر Groq Whisper. يُرجِع النصّ (قد يكون فارغًا).
    prompt: تلميح إملائي اختياري (أسئلة الفاحص)؛ بدونه STT_PROMPT كما كان."""
    key = settings.groq_api_key
    if key is None:
        raise GroqUnavailable("GROQ_API_KEY not configured")
    fields = {"model": settings.groq_stt_model, "language": "ar",
              "prompt": prompt or STT_PROMPT, "response_format": "json", "temperature": "0"}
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
    except (OSError, http.client.HTTPException, AttributeError, KeyError,
            ValueError) as exc:  # OSError: المهلة أثناء القراءة أيضًا ⇒ 503 لا 500
        raise GroqUnavailable(str(exc)) from exc


# ---------------------------------------------------------------------------
# مكالمة الـLLM الوحيدة في المحادثة: المصنّف (يختار ولا يكتب ردّ المريض)
# ---------------------------------------------------------------------------
def classify_question(question, fact_pairs, previous=None, patient_name=None):
    """تُرجع (fact_keys, label). fact_pairs = [(fact_key, fact_value), ...].

    previous = (آخر رسالة طالب أو None، آخر ردّ مريض): سياق فقط لفهم سؤال متابعة
    قصير. نص التعليمات والتسميات في app/osce/patient_reply.py. المفاتيح تعود
    بترتيبها وبلا تكرار."""
    raw = _groq_chat(
        patient_reply.build_messages(question, fact_pairs, previous, patient_name),
        temperature=0,
        json_mode=True,
        model=settings.groq_classifier_model,
    )
    try:
        return patient_reply.parse(raw)
    except (ValueError, TypeError) as exc:
        raise GroqUnavailable("classifier did not return JSON") from exc


# ---------------------------------------------------------------------------
# نقاط النهاية (منطق القاعدة)
# ---------------------------------------------------------------------------
def list_active_cases(case_key=None):
    """الحالات الفعّالة: لها نسخة واحدة على الأقل غير مؤرشفة.
    title هنا = display_title (الشكوى فقط): العنوان الكامل يذكر التشخيص فلا يُرسَل
    قبل التسليم (يظهر في التقرير النهائي). صفّ بلا display_title ⇒ عنوان محايد.
    case_key (اسم ملف الحالة) قد يذكر التشخيص (majd_dka)، فلا يُرسَل في القائمة؛
    مع case_key=... تُرجَع تلك الحالة وحدها ومعها المفتاح الذي أرسله الطالب نفسه."""
    with get_connection() as conn:
        rows = conn.execute(
            """
            SELECT c.id,
                   COALESCE(NULLIF(TRIM(c.display_title), ''), 'OSCE case ' || c.id)
                       AS title,
                   CASE WHEN %(key)s::text IS NOT NULL THEN c.case_key END AS case_key,
                   c.specialty, c.difficulty,
                   v.chief_complaint, v.patient_name, v.patient_age,
                   v.patient_sex
            FROM public.clinical_cases AS c
            JOIN LATERAL (
                SELECT chief_complaint, patient_name, patient_age, patient_sex
                FROM public.case_versions
                WHERE case_id = c.id AND status <> 'archived'
                ORDER BY version_number DESC
                LIMIT 1
            ) AS v ON TRUE
            WHERE %(key)s::text IS NULL OR c.case_key = %(key)s::text
            ORDER BY c.id;
            """,
            {"key": case_key},
        ).fetchall()
    return [dict(r) for r in rows]


def _latest_version(conn, case_id):
    return conn.execute(
        """
        SELECT id, student_instructions, patient_name, patient_age,
               patient_sex, chief_complaint, time_limit_minutes, avatar_settings,
               exam_minutes
        FROM public.case_versions
        WHERE case_id = %s AND status <> 'archived'
        ORDER BY version_number DESC
        LIMIT 1;
        """,
        (case_id,),
    ).fetchone()


def create_session(student_id, case_id, mode="practice"):
    """ينشئ جلسة للحالة. mode يختاره صاحب الجلسة ويسري على كل المشاركين."""
    if mode not in MODES:
        raise HTTPException(status_code=422, detail="Unknown mode.")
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

        join_code = _new_join_code(conn)
        session_id = conn.execute(
            "INSERT INTO public.osce_sessions "
            "(student_id, case_version_id, join_code, mode) "
            "VALUES (%s, %s, %s, %s) RETURNING id;",
            (student_id, version["id"], join_code, mode),
        ).fetchone()["id"]
        conn.execute(
            "INSERT INTO public.osce_session_participants "
            "(session_id, student_id, role) VALUES (%s, %s, 'host');",
            (session_id, student_id),
        )

        conn.execute(
            "INSERT INTO public.session_messages "
            "(session_id, speaker, message_text, input_method, "
            "sequence_number) VALUES (%s, 'patient', %s, 'text', 1);",
            (session_id, opening["patient_answer"]),
        )
        presentation = _with_heart_rate(
            conn, version["id"], version["avatar_settings"] or {})

    return {
        "session_id": session_id,
        "join_code": join_code,
        "student_instructions": version["student_instructions"],
        "patient_name": version["patient_name"],
        "patient_age": version["patient_age"],
        "time_limit_minutes": version["time_limit_minutes"],
        "opening_line": opening["patient_answer"],
        "presentation": presentation,
        "mode": mode,
        "exam_minutes": _exam_minutes(version["exam_minutes"]),
        # بطاقة تعليمات المرشّح تُعرض أولًا؛ الساعة تبدأ عند زر البدء (begin_session).
        "begun": False,
    }


BEGIN_NOTE = "begin"
# تسليم بعد انقضاء وقت الاختبار: ملاحظة {"kind": "late_submit", "seconds": N}
# (note_added، بلا تغيير في المخطط). معلومة في التقرير فقط؛ التقييم يتجاهلها.
LATE_NOTE = "late_submit"


def _session_begun(conn, session_id):
    """هل بدأت المحطة؟ نعم إن ضُغط زر البدء (ملاحظة begin)، أو إن كان في الجلسة أي
    نشاط للطالب (جلسة أقدم من بطاقة التعليمات، أو عميل لا يعرف الزر)."""
    return conn.execute(
        "SELECT EXISTS (SELECT 1 FROM public.session_actions WHERE session_id = %(s)s) "
        "OR EXISTS (SELECT 1 FROM public.session_messages "
        "           WHERE session_id = %(s)s AND speaker = 'student') AS begun;",
        {"s": session_id},
    ).fetchone()["begun"]


def begin_session(session_id, student_id):
    """زر «بدء المحطة» على بطاقة تعليمات المرشّح: ساعة المحطة تبدأ الآن.

    مرة واحدة فقط، وقبل أي سؤال أو فعل: يُضبط started_at على الآن وتُسجَّل ملاحظة
    {"kind": "begin"} (note_added، بلا تغيير في المخطط). بعدها، أو في جلسة فيها نشاط،
    لا يتغيّر شيء ويُعاد الوقت المنقضي كما هو (فلا يمكن تصفير الساعة أثناء المحطة)."""
    with get_connection() as conn:
        sess = _owned_session(conn, session_id, student_id)
        _lock_session(conn, session_id)
        started = False
        if sess["status"] == "in_progress" and not _session_begun(conn, session_id):
            now = _now()
            conn.execute("UPDATE public.osce_sessions SET started_at = %s WHERE id = %s;",
                         (now, session_id))
            conn.execute(
                "INSERT INTO public.session_actions (session_id, case_version_id, "
                "action_type, action_details, created_at, actor_student_id) "
                "VALUES (%s, %s, 'note_added', %s, %s, %s);",
                (session_id, sess["case_version_id"], Json({"kind": BEGIN_NOTE}),
                 now, student_id),
            )
            started = True
        elif _autoclose_if_expired(conn, session_id) != "in_progress":
            raise HTTPException(status_code=409, detail="Session is not active.")
        row = conn.execute("SELECT started_at FROM public.osce_sessions WHERE id = %s;",
                           (session_id,)).fetchone()
        elapsed = max(0, int((_now() - row["started_at"]).total_seconds()))
    return {"begun": True, "started": started, "elapsed_seconds": elapsed}


def _session_state(conn, session_id, student_id):
    """الحالة الكاملة للجلسة لمن يدخل عليها (منضمّ جديد أو إعادة اتصال):
    بيانات الحالة + الوقت المنقضي + المحادثة حتى الآن + المشاركون."""
    row = conn.execute(
        "SELECT s.id, s.status, s.join_code, s.started_at, s.case_version_id, "
        "s.mode, v.student_instructions, v.patient_name, v.patient_age, "
        "v.time_limit_minutes, v.exam_minutes "
        "FROM public.osce_sessions AS s "
        "JOIN public.case_versions AS v ON v.id = s.case_version_id "
        "WHERE s.id = %s;",
        (session_id,),
    ).fetchone()
    messages = conn.execute(
        "SELECT id, speaker, message_text, actor_student_id "
        "FROM public.session_messages WHERE session_id = %s "
        "ORDER BY sequence_number;",
        (session_id,),
    ).fetchall()
    participants = conn.execute(
        "SELECT p.student_id, u.full_name, p.role "
        "FROM public.osce_session_participants AS p "
        "JOIN public.users AS u ON u.id = p.student_id "
        "WHERE p.session_id = %s ORDER BY p.joined_at, p.student_id;",
        (session_id,),
    ).fetchall()
    elapsed = max(0, int((_now() - row["started_at"]).total_seconds()))
    return {
        "session_id": row["id"],
        "status": row["status"],
        "join_code": row["join_code"],
        "you": student_id,
        "student_instructions": row["student_instructions"],
        "patient_name": row["patient_name"],
        "patient_age": row["patient_age"],
        "time_limit_minutes": row["time_limit_minutes"],
        "elapsed_seconds": elapsed,
        "presentation": _effective_presentation(
            conn, session_id, row["case_version_id"]),
        "mode": row["mode"],
        "exam_minutes": _exam_minutes(row["exam_minutes"]),
        "begun": _session_begun(conn, session_id),
        "messages": [
            {"id": m["id"], "speaker": m["speaker"], "text": m["message_text"],
             "actor_student_id": m["actor_student_id"]}
            for m in messages],
        "participants": [dict(p) for p in participants],
    }


def join_session(student_id, code):
    """ينضمّ الطالب إلى جلسة فعّالة عبر كودها، ويُرجع حالتها الكاملة.

    كود غير موجود أو جلسة منتهية ⇒ 404 (نفس الردّ، فلا نكشف أيّهما).
    الجلسة ممتلئة ⇒ 409. الانضمام مرّة ثانية لنفس الطالب لا يكرّر شيئًا."""
    code = (code or "").strip().upper()
    with get_connection() as conn:
        sess = conn.execute(
            "SELECT id, student_id FROM public.osce_sessions "
            "WHERE join_code = %s;",
            (code,),
        ).fetchone()
        if sess is None:
            raise HTTPException(status_code=404, detail="Session not found.")
        session_id = sess["id"]
        _lock_session(conn, session_id)  # عدّ المشاركين ثم الإدخال بلا سباق
        if _autoclose_if_expired(conn, session_id) != "in_progress":
            raise HTTPException(status_code=404, detail="Session not found.")

        if not _can_access(conn, session_id, sess["student_id"], student_id):
            count = conn.execute(
                "SELECT COUNT(*) AS n FROM public.osce_session_participants "
                "WHERE session_id = %s;",
                (session_id,),
            ).fetchone()["n"]
            if count >= MAX_PARTICIPANTS:
                raise HTTPException(status_code=409, detail="Session is full.")
            conn.execute(
                "INSERT INTO public.osce_session_participants "
                "(session_id, student_id, role) VALUES (%s, %s, 'member');",
                (session_id, student_id),
            )
        return _session_state(conn, session_id, student_id)


def get_session_state(session_id, student_id):
    """حالة الجلسة لمشارك فيها (قراءة فقط). ليست له ⇒ 404."""
    with get_connection() as conn:
        _owned_session(conn, session_id, student_id)
        _autoclose_if_expired(conn, session_id)
        return _session_state(conn, session_id, student_id)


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
    # العلامات الظاهرة ثابتة من بداية المحطة لآخرها افتراضيًا. تغيّرها مع العلاج
    # (effect["signs"]) يعمل فقط إذا avatar_settings.dynamic_signs = true
    # (سيُفعَّل لاحقًا في وضع التدريب).
    dynamic_signs = base.get("dynamic_signs") is True
    for row in effects:
        effect = dict(row["effect"] or {})
        effect.pop("retired", None)   # علامة الزرع لعلاج محذوف: ليست من العرض
        if not dynamic_signs:
            effect.pop("signs", None)
        base.update(effect)
    return _with_heart_rate(conn, cvid, base)


def _with_heart_rate(conn, cvid, presentation):
    """السماعة: نبض الحالة (أول رقم في نتيجة heart_rate) يُضاف إلى
    presentation.auscultation.heart_rate، فتضبط المحطة سرعة صوت القلب عليه.
    مصدر واحد للرقم: نتيجة الفحص نفسها، لا حقل ثانٍ في ملف الحالة."""
    row = conn.execute(
        "SELECT result_text FROM public.case_findings "
        "WHERE case_version_id = %s AND finding_key = 'heart_rate';",
        (cvid,),
    ).fetchone()
    return auscultation.with_heart_rate(
        presentation, row["result_text"] if row else None)


def _load_session_context(conn, session_id, student_id):
    sess = conn.execute(
        "SELECT id, student_id, case_version_id, status "
        "FROM public.osce_sessions WHERE id = %s;",
        (session_id,),
    ).fetchone()
    # غير موجودة أو الطالب ليس صاحبها ولا مشاركًا فيها ⇒ 404 (لا نكشف وجودها).
    if sess is None or not _can_access(
            conn, session_id, sess["student_id"], student_id):
        raise HTTPException(status_code=404, detail="Session not found.")
    # منتهية، أو انقضى وقت الاختبار ⇒ 409. لا إغلاق هنا: التسليم ما زال مقبولًا.
    if not _accepts_actions(conn, session_id):
        raise HTTPException(status_code=409, detail="Session is not active.")
    return sess


def _previous_exchange(history):
    """آخر سؤال طالب وردّ المريض عليه (أو سطر الافتتاح وحده): سياق للمصنّف فقط."""
    if not history or history[-1]["speaker"] != "patient":
        return None
    student = (history[-2]["message_text"]
               if len(history) >= 2 and history[-2]["speaker"] == "student" else None)
    return (student, history[-1]["message_text"])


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

        # ORDER BY id: نفس ترتيب ملف الحالة، فنصّ تعليمات المصنّف ثابت بين طلب وآخر.
        facts = conn.execute(
            "SELECT fact_key, category, fact_value, patient_answer "
            "FROM public.case_facts WHERE case_version_id = %s ORDER BY id;",
            (cvid,),
        ).fetchall()

        history = conn.execute(
            "SELECT speaker, message_text FROM public.session_messages "
            "WHERE session_id = %s ORDER BY sequence_number DESC LIMIT %s;",
            (session_id, _HISTORY_LIMIT),
        ).fetchall()
        history = list(reversed(history))

    # 2) المصنّف (شبكة) — خارج أي معاملة كتابة. المكالمة الوحيدة للموديل: يختار
    #    الحقائق والتسمية، ولا يكتب ردّ المريض.
    try:
        raw_keys, model_label = classify_question(
            text, [(f["fact_key"], f["fact_value"]) for f in facts],
            previous=_previous_exchange(history),
            patient_name=persona["patient_name"],
        )
    except GroqUnavailable:
        raise HTTPException(status_code=503, detail="Patient brain unavailable.")

    # 3) الردّ: إجابات مخزّنة تُضمّ حرفيًا (أو ردّ ثابت للتسمية). المفاتيح المحفوظة
    #    هي التي أُجيب عنها فعلًا، لا غير. المنطق كله في patient_reply.decide.
    decision = patient_reply.decide(text, raw_keys, model_label,
                                    [dict(f) for f in facts])
    reply, matched = decision.reply, decision.matched

    # 4) حفظ رسالتَي الطالب والمريض في معاملة واحدة بأرقام تسلسل صحيحة
    with get_connection() as conn:
        _lock_session(conn, session_id)  # طالبان قد يسألان بنفس اللحظة
        # المصنّف أخذ وقتًا خارج أي معاملة: زميل قد سلّم في الأثناء. سؤال وجواب بعد
        # نهاية الجلسة لا يُحفظان (وإلا تغيّر «ماذا فاتني أن أسأل» بعد التسليم).
        still = conn.execute(
            "SELECT status FROM public.osce_sessions WHERE id = %s;",
            (session_id,),
        ).fetchone()
        if still is None or still["status"] != "in_progress":
            raise HTTPException(status_code=409, detail="Session is not active.")
        base = conn.execute(
            "SELECT COALESCE(MAX(sequence_number), 0) AS m "
            "FROM public.session_messages WHERE session_id = %s;",
            (session_id,),
        ).fetchone()["m"]
        student_message_id = conn.execute(
            "INSERT INTO public.session_messages (session_id, speaker, "
            "message_text, input_method, sequence_number, matched_fact_keys, "
            "actor_student_id) VALUES (%s, 'student', %s, %s, %s, %s, %s) "
            "RETURNING id;",
            (session_id, text, input_method, base + 1, matched, student_id),
        ).fetchone()["id"]
        patient_message_id = conn.execute(
            "INSERT INTO public.session_messages (session_id, speaker, "
            "message_text, input_method, sequence_number) "
            "VALUES (%s, 'patient', %s, 'text', %s) RETURNING id;",
            (session_id, reply, base + 2),
        ).fetchone()["id"]
        # التسمية تُحفَظ كملاحظة (note_added) بلا تغيير في المخطط، ليُستخرج لاحقًا
        # كل سؤال طبي معقول بلا إجابة مخزّنة (label = medical_no_answer). التقييم
        # والتقرير يتجاهلان هذا النوع من الملاحظات.
        note = {"kind": REPLY_NOTE, "label": decision.label,
                "message_id": student_message_id}
        if decision.model_label != decision.label:
            note["model_label"] = decision.model_label
        if decision.allergy_net:
            note["allergy_net"] = True
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, action_details, created_at, actor_student_id) "
            "VALUES (%s, %s, 'note_added', %s, %s, %s);",
            (session_id, cvid, Json(note), _now(), student_id),
        )
    # بلا نصّ المحادثة: تسمية وأعداد فقط.
    log.info("patient reply: session=%s label=%s model_label=%s facts=%d net=%s",
             session_id, decision.label, decision.model_label, len(matched),
             decision.allergy_net)

    return {
        "reply": reply,
        "matched_fact_keys": matched,
        "patient_message_id": patient_message_id,
        "label": decision.label,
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


# ---------------------------------------------------------------------------
# صوت المريض: يُولَّد مرّة واحدة لكل رسالة ويُحفَظ في الذاكرة
# ---------------------------------------------------------------------------
# في الجلسة المشتركة كل المشاركين يطلبون صوت الردّ نفسه بنفس اللحظة. بدون هذا:
# نداء Groq لكل مشارك (كلفة + حدّ المعدّل + أصوات قد تختلف بين الأجهزة).
#   - cache: message_id -> WAV (نصّ الرسالة لا يتغيّر بعد حفظها). محدود الحجم.
#   - single-flight: أول طلب يولّد، والطلبات المتزامنة لنفس الرسالة تنتظر نتيجته.
#   - الفشل لا يُخزَّن: الطلب التالي يحاول من جديد.
# في ذاكرة العملية — يفترض عامل uvicorn واحدًا (مثل غرف WebSocket).
TTS_CACHE_MAX_BYTES = 48 * 1024 * 1024
TTS_WAIT_SECONDS = 40
_tts_cache = OrderedDict()      # message_id -> bytes (الأحدث استعمالًا في الآخر)
_tts_cache_bytes = 0
_tts_inflight = {}              # message_id -> Future
_tts_guard = threading.Lock()


def _patient_audio_once(message_id, text, voice=None):
    global _tts_cache_bytes
    with _tts_guard:
        audio = _tts_cache.get(message_id)
        if audio is not None:
            _tts_cache.move_to_end(message_id)
            return audio
        fut = _tts_inflight.get(message_id)
        leader = fut is None
        if leader:
            fut = _tts_inflight[message_id] = Future()

    if not leader:  # طلب متزامن لنفس الرسالة: انتظر التوليد الجاري
        try:
            return fut.result(timeout=TTS_WAIT_SECONDS)
        except GroqUnavailable:
            raise
        except Exception as exc:  # noqa: BLE001 — مهلة الانتظار
            raise GroqUnavailable("tts wait: " + type(exc).__name__) from exc

    try:
        audio = _groq_tts(text, voice=voice or settings.groq_patient_voice)
    except BaseException as exc:
        with _tts_guard:
            _tts_inflight.pop(message_id, None)
        fut.set_exception(exc if isinstance(exc, GroqUnavailable)
                          else GroqUnavailable(type(exc).__name__))
        raise
    with _tts_guard:
        _tts_cache[message_id] = audio
        _tts_cache_bytes += len(audio)
        while _tts_cache_bytes > TTS_CACHE_MAX_BYTES and len(_tts_cache) > 1:
            _, old = _tts_cache.popitem(last=False)
            _tts_cache_bytes -= len(old)
        _tts_inflight.pop(message_id, None)
    fut.set_result(audio)
    return audio


def synthesize_patient_audio(session_id, student_id, message_id):
    """يُرجِع (wav_bytes) لرسالة مريض يملكها الطالب. نفس فحوصات الملكية كـ/messages.

    - الجلسة يجب أن تخصّ الطالب الحالي (وإلا 404).
    - الرسالة يجب أن تكون ضمن الجلسة و speaker='patient' (وإلا 404).
    - لا نشترط حالة الجلسة (يُسمح بإعادة تشغيل الصوت بعد انتهائها).
    """
    with get_connection() as conn:
        sess = conn.execute(
            "SELECT s.student_id, v.avatar_settings "
            "FROM public.osce_sessions AS s "
            "JOIN public.case_versions AS v ON v.id = s.case_version_id "
            "WHERE s.id = %s;",
            (session_id,),
        ).fetchone()
        if sess is None or not _can_access(
                conn, session_id, sess["student_id"], student_id):
            raise HTTPException(status_code=404, detail="Session not found.")

        msg = conn.execute(
            "SELECT message_text FROM public.session_messages "
            "WHERE id = %s AND session_id = %s AND speaker = 'patient';",
            (message_id, session_id),
        ).fetchone()
        if msg is None:
            raise HTTPException(status_code=404, detail="Message not found.")

    # الصوت من أفاتار الحالة (avatars.json)، وإلا GROQ_PATIENT_VOICE.
    voice = voices.voice_for(sess["avatar_settings"])
    try:
        audio = _patient_audio_once(message_id, msg["message_text"], voice)
    except GroqUnavailable:
        raise HTTPException(status_code=503, detail="Patient voice unavailable.")
    return audio


# ---------------------------------------------------------------------------
# الصوت المسجَّل للمريض (app/osce/recorded_voice.py): ملفات جاهزة، لا توليد
# ---------------------------------------------------------------------------
def _recorded_plan(session_id, student_id, message_id):
    """خطّة الصوت المسجَّل لرسالة مريض (قائمة ملفات بالترتيب) أو None.
    نفس فحوصات الملكية كـ synthesize_patient_audio (404)."""
    with get_connection() as conn:
        sess = conn.execute(
            "SELECT s.student_id, c.case_key "
            "FROM public.osce_sessions AS s "
            "JOIN public.case_versions AS v ON v.id = s.case_version_id "
            "JOIN public.clinical_cases AS c ON c.id = v.case_id "
            "WHERE s.id = %s;",
            (session_id,),
        ).fetchone()
        if sess is None or not _can_access(
                conn, session_id, sess["student_id"], student_id):
            raise HTTPException(status_code=404, detail="Session not found.")
        msg = conn.execute(
            "SELECT message_text, sequence_number FROM public.session_messages "
            "WHERE id = %s AND session_id = %s AND speaker = 'patient';",
            (message_id, session_id),
        ).fetchone()
        if msg is None:
            raise HTTPException(status_code=404, detail="Message not found.")
    # سطر الافتتاح (أول رسالة في الجلسة): إن لم يكن نصّه مسجَّلًا يُستعمل تسجيل
    # presenting_complaint.
    return recorded_voice.plan(sess["case_key"], msg["message_text"],
                               opening=msg["sequence_number"] == 1)


def get_patient_voice(session_id, student_id, message_id):
    """كيف يُنطَق ردّ المريض: "recorded" مع أجزائه بالترتيب (كل جزء ملف مسجَّل نصّه
    هو النصّ المخزَّن حرفيًا)، أو "generated" (الصوت المولَّد للردّ كله كما كان).
    لا خلط بين الصوتين في ردّ واحد: جزء واحد بلا ملف ⇒ الردّ كله مولَّد."""
    plan = _recorded_plan(session_id, student_id, message_id)
    if not plan:
        return {"source": "generated", "gap_ms": 0, "parts": []}
    return {"source": "recorded", "gap_ms": recorded_voice.GAP_MS,
            "parts": [{"text": p["text"], "timing": p.get("timing")} for p in plan]}


def get_patient_voice_part(session_id, student_id, message_id, part):
    """بايتات الجزء رقم `part` (من صفر) من الصوت المسجَّل لرسالة مريض (MP3)."""
    plan = _recorded_plan(session_id, student_id, message_id)
    if not plan or not 0 <= part < len(plan):
        raise HTTPException(status_code=404, detail="No recorded voice for this part.")
    try:
        return recorded_voice.read(plan[part])
    except OSError:
        raise HTTPException(status_code=404, detail="No recorded voice for this part.")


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
    if sess is None or not _can_access(
            conn, session_id, sess["student_id"], student_id):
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
        # علاج حُذف من ملف الحالة وبقي صفّه لجلسات قديمة (effect.retired، يضعه
        # seeds/seed_case.py): لا يظهر في اللوحة.
        interventions = conn.execute(
            "SELECT id, intervention_key, category, label "
            "FROM public.case_interventions "
            "WHERE case_version_id = %s "
            "AND NOT (effect @> '{\"retired\": true}'::jsonb) "
            "ORDER BY display_order, id;",
            (cvid,),
        ).fetchall()
        actions = conn.execute(
            "SELECT action_type, finding_id, case_intervention_id, created_at, "
            "actor_student_id FROM public.session_actions "
            "WHERE session_id = %s ORDER BY created_at, id;",
            (session_id,),
        ).fetchall()

    now = _now()
    # أقدم وقت طلب لكل finding (ومن طلبه)
    request_time, requested_by, given_by = {}, {}, {}
    for a in actions:
        if a["action_type"] == "finding_requested" and a["finding_id"] is not None:
            fid, t = a["finding_id"], a["created_at"]
            if fid not in request_time or t < request_time[fid]:
                request_time[fid] = t
                requested_by[fid] = a["actor_student_id"]
        elif a["action_type"] in ("intervention_given", "escalation") \
                and a["case_intervention_id"] is not None:
            given_by.setdefault(a["case_intervention_id"], a["actor_student_id"])
    given_ids = set(given_by)

    tabs = []
    for tab_key, tab_label, ftype in _FINDING_TABS:
        items = []
        for f in findings:
            if f["finding_type"] != ftype:
                continue
            state, ready_in = _finding_state(
                f["result_delay_seconds"], request_time.get(f["id"]), now)
            items.append({"key": f["finding_key"], "label": f["finding_name"],
                          "state": state, "ready_in_seconds": ready_in,
                          "by": requested_by.get(f["id"])})
        tabs.append({"key": tab_key, "label": tab_label,
                     "kind": "finding", "items": items})

    for tab_key, tab_label, cats in _INTERVENTION_TABS:
        items = []
        for iv in interventions:
            if iv["category"] not in cats:
                continue
            state = "given" if iv["id"] in given_ids else "not_requested"
            items.append({"key": iv["intervention_key"], "label": iv["label"],
                          "state": state, "ready_in_seconds": None,
                          "by": given_by.get(iv["id"])})
        tabs.append({"key": tab_key, "label": tab_label,
                     "kind": "intervention", "items": items})

    return {"tabs": tabs}


def post_action(session_id, student_id, kind, key):
    """ينفّذ طلب فحص أو إجراء علاجي. الجلسة يجب أن تكون للطالب (404) وفعّالة (409)."""
    with get_connection() as conn:
        sess = _owned_session(conn, session_id, student_id)
        _lock_session(conn, session_id)  # طالبان قد ينفّذان نفس الفعل معًا
        if not _accepts_actions(conn, session_id):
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
                "action_type, finding_id, action_details, created_at, "
                "actor_student_id) "
                "VALUES (%s, %s, 'finding_requested', %s, '{}', %s, %s);",
                (session_id, cvid, f["id"], _now(), student_id),
            )
            if f["result_delay_seconds"] and f["result_delay_seconds"] > 0:
                return {"status": "pending",
                        "ready_in_seconds": f["result_delay_seconds"]}
            return {"status": "ready", "ready_in_seconds": None}

        # kind == "intervention"
        iv = conn.execute(
            "SELECT id, category, response_text, effect "
            "FROM public.case_interventions "
            "WHERE case_version_id = %s AND intervention_key = %s;",
            (cvid, key),
        ).fetchone()
        # محذوف من ملف الحالة (retired) = غير موجود: لا يُعطى.
        if iv is None or (iv["effect"] or {}).get("retired") is True:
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
            "action_type, case_intervention_id, action_details, created_at, "
            "actor_student_id) VALUES (%s, %s, %s, %s, '{}', %s, %s);",
            (session_id, cvid, action_type, iv["id"], _now(), student_id),
        )
        return {"status": "given", "action_type": action_type,
                "response_text": iv["response_text"],
                "presentation": _effective_presentation(conn, session_id, cvid)}


def post_auscultation(session_id, student_id, site, seconds):
    """يسجّل استخدامًا واحدًا للسماعة: الموقع ومدة الاستماع (ثوانٍ).

    يُحفظ في session_actions كـ note_added وتفاصيله
    {"kind": "auscultation", "site": ..., "seconds": ...} — بلا تغيير في مخطط
    القاعدة. الجلسة يجب أن تكون للطالب (404) وفعّالة (409)."""
    if site not in auscultation.SITES:
        raise HTTPException(status_code=404, detail="Auscultation site not found.")
    seconds = round(min(float(seconds), auscultation.MAX_SECONDS), 1)
    with get_connection() as conn:
        sess = _owned_session(conn, session_id, student_id)
        _lock_session(conn, session_id)
        if not _accepts_actions(conn, session_id):
            raise HTTPException(status_code=409, detail="Session is not active.")
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, action_details, created_at, actor_student_id) "
            "VALUES (%s, %s, 'note_added', %s, %s, %s);",
            (session_id, sess["case_version_id"],
             Json({"kind": "auscultation", "site": site, "seconds": seconds}),
             _now(), student_id),
        )
    return {"status": "logged", "site": site, "seconds": seconds}


def post_protocol_action(session_id, student_id, action):
    """يسجّل فعل بروتوكول (مثل تعقيم اليدين) في أحداث الجلسة.

    يُحفظ كـ note_added وتفاصيله {"kind": "protocol", "action": ...}. الفعل غير
    المعروف 404، والجلسة غير الفعّالة 409. التكرار مسموح (أول مرة هي المعتبرة)."""
    if action not in protocol.ACTIONS:
        raise HTTPException(status_code=404, detail="Protocol action not found.")
    with get_connection() as conn:
        sess = _owned_session(conn, session_id, student_id)
        _lock_session(conn, session_id)
        if not _accepts_actions(conn, session_id):
            raise HTTPException(status_code=409, detail="Session is not active.")
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, action_details, created_at, actor_student_id) "
            "VALUES (%s, %s, 'note_added', %s, %s, %s);",
            (session_id, sess["case_version_id"],
             Json({"kind": "protocol", "action": action}), _now(), student_id),
        )
    return {"status": "logged", "action": action}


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
            "action_type, finding_id, action_details, created_at, "
            "actor_student_id) VALUES (%s, %s, 'finding_viewed', %s, '{}', %s, %s);",
            (session_id, cvid, f["id"], _now(), student_id),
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
        SELECT sa.id, sa.action_type, sa.created_at, sa.action_details,
               cf.finding_key, cf.finding_type, ci.intervention_key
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
    ausc, ausc_seconds = {}, {}  # السماعة: الموقع يُحسب عند بلوغ أقل مدة استماع
    proto = {}                   # أفعال البروتوكول (تعقيم اليدين...)
    first_exam = None            # أول فحص للمريض: فحص سريري/علامات حيوية/سماعة
    for a in actions:  # أول حدوث لكل مفتاح (الأقدم)
        if a["action_type"] == "finding_requested" and a["finding_key"]:
            freq.setdefault(a["finding_key"],
                            {"action_id": a["id"], "ts": a["created_at"]})
            if first_exam is None \
                    and a["finding_type"] in protocol.EXAM_FINDING_TYPES:
                first_exam = {"action_id": a["id"], "ts": a["created_at"]}
        elif a["action_type"] == "finding_viewed" and a["finding_key"]:
            fview.setdefault(a["finding_key"],
                             {"action_id": a["id"], "ts": a["created_at"]})
        elif a["action_type"] in ("intervention_given", "escalation") \
                and a["intervention_key"]:
            interv.setdefault(a["intervention_key"],
                              {"action_id": a["id"], "ts": a["created_at"]})
        elif a["action_type"] == "note_added":
            d = a["action_details"] or {}
            if d.get("kind") == "protocol":
                if d.get("action") in protocol.ACTIONS:
                    proto.setdefault(d["action"], {"action_id": a["id"],
                                                   "ts": a["created_at"]})
                continue
            site = d.get("site")
            if d.get("kind") != "auscultation" or site not in auscultation.SITES:
                continue
            if first_exam is None:
                first_exam = {"action_id": a["id"], "ts": a["created_at"]}
            try:
                total = ausc_seconds.get(site, 0.0) + float(d.get("seconds") or 0)
            except (TypeError, ValueError):
                continue
            ausc_seconds[site] = total
            if total >= auscultation.MIN_SECONDS:
                ausc.setdefault(site, {"action_id": a["id"], "ts": a["created_at"]})

    return {
        "started_at": started, "now": _now(), "asked_facts": asked,
        "findings_requested": freq, "findings_viewed": fview,
        "interventions": interv, "auscultated": ausc,
        "protocol": proto, "first_exam": first_exam,
        "submission": submission,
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


def _final_summary(conn, cvid, items, *, critical_items=False, deductions=()):
    """ملخّص التقرير النهائي: الأقسام من _summarize، والدرجة/حدّ النجاح/النجاح من
    final_result (البنود الآلية فقط، ناقص خصومات العلاج الخاطئ). النجاح بالعلامة
    وحدها؛ critical_items=True يعيد القاعدة السابقة (بند حرج لم يتحقق يمنع النجاح)."""
    pass_mark = conn.execute(
        "SELECT pass_mark FROM public.case_versions WHERE id = %s;", (cvid,),
    ).fetchone()["pass_mark"]
    return {**_summarize(items),
            **final_result(items, pass_mark, critical_items=critical_items,
                           deductions=deductions),
            "deductions": list(deductions)}


def _load_rubric(conn, cvid):
    return conn.execute(
        "SELECT id, criterion_key, section, is_critical, max_score, "
        "evidence_type, evidence_rule FROM public.rubric_items "
        "WHERE case_version_id = %s AND retired_at IS NULL "
        "ORDER BY display_order, id;",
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
    summary = _summarize(items)
    if not settings.osce_critical_items:
        # بلا بنود حرجة: لا نجمة ولا قائمة «حرج مفقود» في التقييم المباشر.
        summary["critical_failed"] = []
        for i in items:
            i["is_critical"] = False
    return summary


# نسخة قواعد التصحيح، تُحفَظ مع كل تقييم (session_evaluations.evaluator_version).
#   osce-rules-v1 = القاعدة السابقة: بند حرج لم يتحقق يمنع النجاح، ولا خصم للعلاج.
#                   المحطات المحفوظة بها تبقى تُحسب بها عند فتح تقريرها.
#   osce-rules-v2 = النجاح بالعلامة وحدها (إلا إذا OSCE_CRITICAL_ITEMS=true وقت
#                   التسليم) + خصم العلاج الخاطئ. النتيجة والخصومات تُحفَظان وقت
#                   التسليم (سطر marking في سجل الجلسة) ولا يُعاد حسابهما.
LEGACY_EVALUATOR_VERSION = "osce-rules-v1"
EVALUATOR_VERSION = "osce-rules-v2"
MARKING_NOTE = "marking"       # action_details.kind لسطر النتيجة المحفوظة
_MARKING_FIELDS = ("current_score", "items_score", "deduction_total", "total",
                   "pass_mark", "max_possible", "critical_items", "critical_failed",
                   "passed", "full_total", "case_pass_mark", "examiner_keys",
                   "examiner_points", "deductions")


def _treatment_deductions(conn, cvid, rubric, sd, items):
    """خصومات العلاج الخاطئ لهذه الجلسة: الصنف من ملف الحالة، والعلامات من الإعدادات."""
    case = conn.execute(
        "SELECT c.case_key FROM public.case_versions AS v "
        "JOIN public.clinical_cases AS c ON c.id = v.case_id WHERE v.id = %s;",
        (cvid,)).fetchone()
    classes = treatments.classes_for(case["case_key"] if case else None)
    if not classes:
        return []
    labels = {r["intervention_key"]: r["label"] for r in conn.execute(
        "SELECT intervention_key, label FROM public.case_interventions "
        "WHERE case_version_id = %s;", (cvid,)).fetchall()}
    for key, info in classes.items():
        info["label"] = labels.get(key)
    given = sorted(sd["interventions"], key=lambda k: (sd["interventions"][k]["ts"],
                                                       sd["interventions"][k]["action_id"]))
    return treatment_deductions(
        rubric, items, given, classes,
        {"wrong": settings.osce_wrong_treatment_marks,
         "harmful": settings.osce_harmful_treatment_marks})


def _saved_marking(conn, session_id):
    """النتيجة المحفوظة وقت التسليم (osce-rules-v2)، أو None."""
    row = conn.execute(
        "SELECT action_details FROM public.session_actions "
        "WHERE session_id = %s AND action_type = 'note_added' "
        "AND action_details->>'kind' = %s ORDER BY id DESC LIMIT 1;",
        (session_id, MARKING_NOTE)).fetchone()
    d = row["action_details"] if row else None
    if not isinstance(d, dict) or any(k not in d for k in ("current_score", "passed")):
        return None
    return {k: d[k] for k in _MARKING_FIELDS if k in d}


def _evaluate_and_store(conn, session_id, cvid, submission):
    """يُقيّم الجلسة نهائيًا (مع بنود submission)، يحفظ session_evaluations +
    evaluation_items، ويُرجع التقرير النهائي. llm يبقى deferred."""
    rubric = [dict(r) for r in _load_rubric(conn, cvid)]
    id_by_key = {r["criterion_key"]: r["id"] for r in rubric}
    sd = _build_session_data(conn, session_id, submission=submission)
    items = evaluate(sd, rubric)
    deductions = _treatment_deductions(conn, cvid, rubric, sd, items)
    summary = _final_summary(conn, cvid, items,
                             critical_items=settings.osce_critical_items,
                             deductions=deductions)
    summary["rules_version"] = EVALUATOR_VERSION
    passed = summary["passed"]

    earned_keys = [i["key"] for i in items if i["status"] == "earned"]
    lost_keys = [i["key"] for i in items if i["status"] == "lost"]
    overall = (f"Rules-based evaluation (automatic items only): "
               f"{summary['current_score']:g}/{summary['total']:g}, pass mark "
               f"{summary['pass_mark']}. "
               + ("PASS" if passed else "FAIL")
               + (f". Treatment deductions: -{summary['deduction_total']:g} ("
                  + ", ".join(d["key"] for d in deductions) + ")"
                  if deductions else "")
               + (f". Critical not achieved: {', '.join(summary['critical_failed'])}"
                  if summary["critical_failed"] else "")
               + (f". Examiner items not graded: {len(summary['examiner_keys'])}"
                  f" ({summary['examiner_points']:g} points)"
                  if summary["examiner_keys"] else ""))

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

    # النتيجة كما حُسبت الآن تُحفَظ مع الجلسة، والتقرير يقرؤها كما هي في كل فتح:
    # تغيير الإعدادات أو صنف علاج لاحقًا لا يغيّر محطة منتهية.
    conn.execute(
        "INSERT INTO public.session_actions (session_id, case_version_id, "
        "action_type, action_details, created_at) "
        "VALUES (%s, %s, 'note_added', %s, %s);",
        (session_id, cvid,
         Json({"kind": MARKING_NOTE, "rules": EVALUATOR_VERSION,
               **{k: summary[k] for k in _MARKING_FIELDS}}), _now()),
    )

    return _present_report(conn, session_id, {
        **summary,
        "evaluation_id": eval_id,
        "contributions": _contributions(conn, session_id, items),
        **_report_info(conn, session_id)})


def _contributions(conn, session_id, items):
    """مساهمة كل مشارك: عدّ ما فعله + نقاط البنود المكتسبة التي دليلها منه.
    التقييم يبقى جماعيًا — هذا عرض فقط ولا يغيّر الدرجة."""
    people = conn.execute(
        "SELECT p.student_id, u.full_name, p.role "
        "FROM public.osce_session_participants AS p "
        "JOIN public.users AS u ON u.id = p.student_id "
        "WHERE p.session_id = %s ORDER BY p.joined_at, p.student_id;",
        (session_id,),
    ).fetchall()
    if not people:  # جلسة قديمة قبل 008: صاحبها فقط
        people = conn.execute(
            "SELECT s.student_id, u.full_name, 'host' AS role "
            "FROM public.osce_sessions AS s "
            "JOIN public.users AS u ON u.id = s.student_id WHERE s.id = %s;",
            (session_id,),
        ).fetchall()
    out = {p["student_id"]: {
        "student_id": p["student_id"], "full_name": p["full_name"],
        "role": p["role"], "questions": 0, "findings_requested": 0,
        "results_opened": 0, "interventions": 0, "points_from_evidence": 0.0,
    } for p in people}

    msg_actor = {}
    for m in conn.execute(
            "SELECT id, actor_student_id FROM public.session_messages "
            "WHERE session_id = %s AND speaker = 'student';",
            (session_id,)).fetchall():
        msg_actor[m["id"]] = m["actor_student_id"]
        if m["actor_student_id"] in out:
            out[m["actor_student_id"]]["questions"] += 1

    act_actor, opened = {}, set()
    field = {"finding_requested": "findings_requested",
             "intervention_given": "interventions", "escalation": "interventions"}
    for a in conn.execute(
            "SELECT id, action_type, finding_id, actor_student_id "
            "FROM public.session_actions WHERE session_id = %s ORDER BY id;",
            (session_id,)).fetchall():
        who = a["actor_student_id"]
        act_actor[a["id"]] = who
        if who not in out:
            continue
        if a["action_type"] == "finding_viewed":
            # كل فتح يُسجَّل في القاعدة؛ هنا نعدّ النتائج المختلفة التي فتحها.
            if (who, a["finding_id"]) not in opened:
                opened.add((who, a["finding_id"]))
                out[who]["results_opened"] += 1
        elif a["action_type"] in field:
            out[who][field[a["action_type"]]] += 1

    for i in items:
        if i["status"] != "earned":
            continue
        who = (msg_actor.get(i.get("evidence_message_id"))
               if i.get("evidence_message_id") is not None
               else act_actor.get(i.get("evidence_action_id")))
        if who in out:
            out[who]["points_from_evidence"] += float(i["points"])
    return list(out.values())


def _report_info(conn, session_id):
    """معلومات التقرير التي لا تدخل في الدرجة: الوضع، مدة الجلسة، وتوقيت الأفعال
    المهمة من بداية الجلسة (أول طلب لكل فحص، كل علاج/تصعيد، أول فعل بروتوكول،
    وأول استماع لكل موقع بالسماعة)."""
    sess = conn.execute(
        "SELECT started_at, ended_at, mode FROM public.osce_sessions WHERE id = %s;",
        (session_id,),
    ).fetchone()
    started = sess["started_at"]
    rows = conn.execute(
        """
        SELECT sa.action_type, sa.action_details, sa.created_at,
               sa.actor_student_id, cf.finding_key, cf.finding_name,
               ci.intervention_key, ci.label AS intervention_label
        FROM public.session_actions AS sa
        LEFT JOIN public.case_findings AS cf ON cf.id = sa.finding_id
        LEFT JOIN public.case_interventions AS ci
               ON ci.id = sa.case_intervention_id
        WHERE sa.session_id = %s
        ORDER BY sa.created_at, sa.id;
        """,
        (session_id,),
    ).fetchall()

    timeline, seen = [], set()
    late_seconds = None

    def add(kind, key, label, row):
        if (kind, key) in seen:
            return
        seen.add((kind, key))
        t = max(0, int((row["created_at"] - started).total_seconds()))
        timeline.append({"t_seconds": t, "kind": kind, "key": key,
                         "label": label, "by": row["actor_student_id"]})

    for r in rows:
        at = r["action_type"]
        if at == "finding_requested" and r["finding_key"]:
            add("finding", r["finding_key"], r["finding_name"], r)
        elif at in ("intervention_given", "escalation") and r["intervention_key"]:
            kind = "escalation" if at == "escalation" else "intervention"
            add(kind, r["intervention_key"], r["intervention_label"], r)
        elif at == "note_added":
            d = r["action_details"] or {}
            if d.get("kind") == "protocol" and d.get("action") in protocol.ACTIONS:
                add("protocol", d["action"], d["action"], r)
            elif d.get("kind") == "auscultation" \
                    and d.get("site") in auscultation.SITES:
                add("auscultation", d["site"], d["site"], r)
            elif d.get("kind") == LATE_NOTE:
                try:
                    late_seconds = max(0, int(d.get("seconds") or 0))
                except (TypeError, ValueError):
                    late_seconds = 0

    duration = (max(0, int((sess["ended_at"] - started).total_seconds()))
                if sess["ended_at"] else None)
    # الكشف بعد التسليم: التقرير لا يُبنى إلا لجلسة منتهية (تسليم أو انتهاء الوقت).
    reveal = conn.execute(
        "SELECT c.title, v.expected_diagnosis "
        "FROM public.osce_sessions AS s "
        "JOIN public.case_versions AS v ON v.id = s.case_version_id "
        "JOIN public.clinical_cases AS c ON c.id = v.case_id "
        "WHERE s.id = %s;",
        (session_id,),
    ).fetchone()
    return {"mode": sess["mode"], "duration_seconds": duration,
            "timeline": timeline, "late_seconds": late_seconds,
            "case_title": reveal["title"] if reveal else None,
            "expected_diagnosis": reveal["expected_diagnosis"] if reveal else None}


def get_report(session_id, student_id):
    """التقرير النهائي المحفوظ لجلسة منتهية، لأي مشارك فيها (قراءة فقط).
    للمشارك الذي لم يكن متصلًا لحظة التسليم أو أعاد فتح الصفحة.
    ليست له ⇒ 404. لم تنتهِ بعد ⇒ 409."""
    with get_connection() as conn:
        sess = _owned_session(conn, session_id, student_id)
        if _autoclose_if_expired(conn, session_id) == "in_progress":
            raise HTTPException(status_code=409, detail="Session is still active.")
        ev = conn.execute(
            "SELECT id, evaluator_version FROM public.session_evaluations "
            "WHERE session_id = %s;",
            (session_id,),
        ).fetchone()
        if ev is None:
            raise HTTPException(status_code=404, detail="Report not found.")
        rows = conn.execute(
            """
            SELECT ri.criterion_key AS key, ri.section, ri.is_critical,
                   ei.max_score, ei.rationale AS status,
                   ei.awarded_score AS points,
                   ei.evidence_message_id, ei.evidence_action_id
            FROM public.evaluation_items AS ei
            JOIN public.rubric_items AS ri ON ri.id = ei.rubric_item_id
            WHERE ei.evaluation_id = %s
            ORDER BY ri.display_order, ri.id;
            """,
            (ev["id"],),
        ).fetchall()
        items = [{**dict(r), "max_score": float(r["max_score"]),
                  "points": float(r["points"])} for r in rows]
        saved = (_saved_marking(conn, session_id)
                 if ev["evaluator_version"] != LEGACY_EVALUATOR_VERSION else None)
        if saved is not None:
            # osce-rules-v2: النتيجة والخصومات كما حُفظت وقت التسليم (لا إعادة حساب).
            summary = {**_summarize(items), **saved,
                       "rules_version": ev["evaluator_version"]}
        else:
            # محطة قديمة (osce-rules-v1): تبقى بقاعدتها، بند حرج لم يتحقق يمنع النجاح،
            # ولا خصم للعلاج. (وأي تقييم بلا نتيجة محفوظة يُحسب بنفس الطريقة.)
            summary = {**_final_summary(conn, sess["case_version_id"], items,
                                        critical_items=True),
                       "rules_version": LEGACY_EVALUATOR_VERSION}
        report = _present_report(conn, session_id, {
            **summary,
            "evaluation_id": ev["id"],
            "contributions": _contributions(conn, session_id, items),
            **_report_info(conn, session_id)})
        report["probe"] = probe.report_block(conn, session_id, student_id)
        report["ai_review"] = ai_grader.report_block(conn, session_id, student_id)
        return report


# ---------------------------------------------------------------------------
# عرض التقرير النهائي (قراءة فقط — لا يغيّر الدرجة ولا ما يُحفَظ)
# ---------------------------------------------------------------------------
EVIDENCE_QUOTE_MAX = 90       # أقصى طول لاقتباس كلام الطالب في التقرير


def _final_outcome(item):
    """حالة نهائية مفهومة لبند بعد التسليم (عرض فقط). لا درجات جزئية في المحرّك:
    done = كل النقاط، examiner = بقي deferred (لا مصحّح آليًا له بعد)،
    not_done = غير ذلك (lost، أو pending لم يتحقق قبل نهاية الجلسة)."""
    if item["status"] == "deferred":
        return "examiner"
    points, max_score = float(item["points"]), float(item["max_score"])
    if max_score > 0 and points >= max_score:
        return "done"
    return "not_done"


def _short_quote(text):
    text = " ".join(str(text or "").split())
    return text if len(text) <= EVIDENCE_QUOTE_MAX else text[:EVIDENCE_QUOTE_MAX - 1].rstrip() + "…"


def _evidence_views(conn, session_id, started, items):
    """دليل كل بند بصيغة مقروءة بدل msg#/act#: ما قاله الطالب (اقتباس قصير) أو اسم
    الفعل، مع الوقت من بداية الجلسة."""
    msg_ids = sorted({i["evidence_message_id"] for i in items if i.get("evidence_message_id")})
    act_ids = sorted({i["evidence_action_id"] for i in items if i.get("evidence_action_id")})
    msgs, acts = {}, {}
    if msg_ids:
        for r in conn.execute(
                "SELECT id, message_text, created_at FROM public.session_messages "
                "WHERE session_id = %s AND id = ANY(%s);", (session_id, msg_ids)).fetchall():
            msgs[r["id"]] = r
    if act_ids:
        for r in conn.execute(
                """
                SELECT sa.id, sa.action_type, sa.action_details, sa.created_at,
                       cf.finding_key, cf.finding_name,
                       ci.intervention_key, ci.label AS intervention_label
                FROM public.session_actions AS sa
                LEFT JOIN public.case_findings AS cf ON cf.id = sa.finding_id
                LEFT JOIN public.case_interventions AS ci ON ci.id = sa.case_intervention_id
                WHERE sa.session_id = %s AND sa.id = ANY(%s);
                """, (session_id, act_ids)).fetchall():
            acts[r["id"]] = r

    def t(row):
        return max(0, int((row["created_at"] - started).total_seconds())) if started else None

    def view(item):
        m = msgs.get(item.get("evidence_message_id"))
        if m is not None:
            return {"kind": "message", "key": None, "text": _short_quote(m["message_text"]),
                    "t_seconds": t(m)}
        a = acts.get(item.get("evidence_action_id"))
        if a is None:
            return None
        at, d = a["action_type"], (a["action_details"] or {})
        if at == "finding_requested" and a["finding_key"]:
            return {"kind": "finding", "key": a["finding_key"], "text": a["finding_name"],
                    "t_seconds": t(a)}
        if at == "finding_viewed" and a["finding_key"]:
            return {"kind": "viewed", "key": a["finding_key"], "text": a["finding_name"],
                    "t_seconds": t(a)}
        if at in ("intervention_given", "escalation") and a["intervention_key"]:
            return {"kind": "escalation" if at == "escalation" else "intervention",
                    "key": a["intervention_key"], "text": a["intervention_label"],
                    "t_seconds": t(a)}
        if at == "note_added" and d.get("kind") in ("protocol", "auscultation"):
            key = d.get("action") if d.get("kind") == "protocol" else d.get("site")
            return {"kind": d["kind"], "key": key, "text": key, "t_seconds": t(a)}
        return None
    return view


def _why(sources):
    """«لماذا يهم» = أول مصدر للبند كما في ملف الحالة (اقتباس + عنوان). بلا مصدر ⇒ None."""
    for src in sources or []:
        if isinstance(src, dict) and (src.get("quote") or src.get("title")):
            return {"quote": src.get("quote"), "source": src.get("title"), "url": src.get("url")}
    return None


def _present_report(conn, session_id, report):
    """يضيف للتقرير ما يحتاجه الطالب ليقرأه:
    لكل بند: label (criterion_text من ملف الحالة)، outcome نهائي، evidence مقروء،
    why (لبند لم يتحقق، من مصدره). الأقسام فيها البنود الآلية فقط؛ بنود الممتحن
    (deferred) في examiner_items بعلامتها القصوى، خارج المجموع الآلي.
    وللتقرير: domains (مجموع كل قسم آلي)، critical_missed (كل بند حرج لم يتحقق؛
    كلٌّ منها يمنع النجاح)، examiner، وprep_lesson_id (درس OSCE Prep للحالة)."""
    head = conn.execute(
        "SELECT s.started_at, s.case_version_id, c.prep_lesson_id "
        "FROM public.osce_sessions AS s "
        "JOIN public.case_versions AS v ON v.id = s.case_version_id "
        "JOIN public.clinical_cases AS c ON c.id = v.case_id WHERE s.id = %s;",
        (session_id,)).fetchone()
    rubric = {r["criterion_key"]: r for r in conn.execute(
        "SELECT criterion_key, criterion_text, evidence_type, item_sources "
        "FROM public.rubric_items WHERE case_version_id = %s;",
        (head["case_version_id"],)).fetchall()}
    all_items = [i for sec in report["sections"] for i in sec["items"]]
    view = _evidence_views(conn, session_id, head["started_at"], all_items)
    report.pop("examiner_keys", None)
    report.pop("examiner_points", None)

    # البنود الحرجة في التقرير:
    #   show_critical = محطة سُلّمت والإعداد OSCE_CRITICAL_ITEMS مفعّل: نجمة وقائمة
    #                   «بنود حرجة لم تتحقق» كما في القاعدة السابقة.
    #   محطة قديمة (osce-rules-v1) = نتيجتها كما كانت، بلا نجمة: سطر واحد يقول إنها
    #                   صُحّحت بالقاعدة السابقة، مع أسماء البنود (earlier_rule_missed).
    #   غير ذلك       = البند المعلَّم حرجًا في ملف الحالة ولم يتحقق يظهر تحت
    #                   «للتذكّر من أجل سلامة المريض» (safety_reminders)، بلا أثر.
    legacy = report.get("rules_version") == LEGACY_EVALUATOR_VERSION
    show_critical = bool(report.get("critical_items")) and not legacy
    report["critical_items"] = show_critical
    if not show_critical:
        report["critical_failed"] = []
    report.setdefault("deductions", [])
    report.setdefault("deduction_total", 0.0)
    report.setdefault("items_score", report["current_score"])

    sections, domains, critical_missed, examiner_items = [], [], [], []
    for sec in report["sections"]:
        auto = []
        for item in sec["items"]:
            r = rubric.get(item["key"]) or {}
            outcome = _final_outcome(item)
            item["label"] = r.get("criterion_text") or None
            item["evidence_type"] = r.get("evidence_type")
            item["outcome"] = outcome
            item["evidence"] = view(item)
            item["why"] = _why(r.get("item_sources")) if outcome == "not_done" else None
            if outcome == "examiner":
                if not show_critical:
                    item["is_critical"] = False
                examiner_items.append(item)
                continue
            auto.append(item)
            if item["is_critical"] and outcome == "not_done":
                critical_missed.append({"key": item["key"], "label": item["label"]})
            if not show_critical:
                item["is_critical"] = False
        if auto:
            sections.append({"section": sec["section"], "items": auto})
            domains.append({"section": sec["section"],
                            "points": sum(float(i["points"]) for i in auto),
                            "max_score": sum(float(i["max_score"]) for i in auto)})
    report["sections"] = sections
    report["domains"] = domains
    report["critical_missed"] = critical_missed if show_critical else []
    report["earlier_rule_missed"] = critical_missed if legacy else []
    report["safety_reminders"] = (critical_missed
                                  if not show_critical and not legacy else [])
    report["examiner_items"] = examiner_items
    report["examiner"] = {"count": len(examiner_items),
                          "points": sum(float(i["max_score"]) for i in examiner_items)}
    report["prep_lesson_id"] = head["prep_lesson_id"]
    # أسئلة الفاحص: تدريبية وخارج الدرجة. الإجابات تُضاف في get_report لصاحب الطلب.
    report["probe_available"] = probe.available(conn, session_id)
    report["probe"] = None
    # "Inside the patient": the report says only that a view exists (practice, submitted).
    from app.osce import inside_patient          # late import: that module imports this one
    report["inside_patient_available"] = inside_patient.available(conn, session_id)
    # "What did I forget to ask?": feedback only, practice and submitted (else None).
    report["history_review"] = history_review.report_block(conn, session_id)
    # اقتراح الذكاء الاصطناعي لبنود الممتحن: قسم مستقل خارج الدرجة (None والخاصية
    # مطفأة). جزء إجابات أسئلة الفاحص يُضاف في get_report لصاحب الطلب.
    report["ai_review"] = ai_grader.report_block(conn, session_id)
    return report


def _exam_clock(conn, session_id):
    """حالة الجلسة ووقت الاختبار: (status, case_version_id, limit). limit = اللحظة التي
    ينتهي عندها وقت المحطة (العدّاد + مهلة الكتابة)، أو None حين لا وقت يُحسب: جلسة
    منتهية، وضع التدريب (بلا حدّ)، أو محطة لم تبدأ بعد (لم يُضغط «بدء» ولا نشاط فيها:
    وقت قراءة بطاقة التعليمات وانتظار الزملاء لا يُحسب)."""
    row = conn.execute(
        "SELECT s.status, s.case_version_id, s.started_at, s.mode, "
        "v.time_limit_minutes, v.exam_minutes "
        "FROM public.osce_sessions AS s "
        "JOIN public.case_versions AS v ON v.id = s.case_version_id "
        "WHERE s.id = %s;",
        (session_id,),
    ).fetchone()
    limit = None
    if row["status"] == "in_progress" and row["mode"] == "exam" \
            and _session_begun(conn, session_id):
        # time_limit_minutes كما كان، لكن ليس قبل انتهاء عدّاد الاختبار + مهلة الكتابة.
        minutes = max(row["time_limit_minutes"] or 0,
                      _exam_minutes(row["exam_minutes"]) + EXAM_GRACE_MINUTES)
        limit = row["started_at"] + timedelta(minutes=minutes)
    return row["status"], row["case_version_id"], limit


def _time_is_up(conn, session_id):
    """هل انقضى وقت محطة اختبار بدأت وما زالت مفتوحة؟ لا يُغلق شيئًا."""
    _, _, limit = _exam_clock(conn, session_id)
    return limit is not None and _now() > limit


def _accepts_actions(conn, session_id):
    """هل تقبل الجلسة أسئلة وأفعالًا الآن؟ لا إن انتهت أو انقضى وقت الاختبار.
    لا يُغلق شيئًا: بعد الوقت يبقى التسليم مقبولًا."""
    status, _, limit = _exam_clock(conn, session_id)
    return status == "in_progress" and not (limit is not None and _now() > limit)


def _abandoned(limit):
    return limit is not None \
        and _now() > limit + timedelta(minutes=EXAM_ABANDON_MINUTES)


def _autoclose_if_expired(conn, session_id):
    """يُغلق جلسة اختبار متروكة ويُقيّمها بإجابات فارغة: بدأت، وانقضى وقتها، ومرّت
    بعده EXAM_ABANDON_MINUTES بلا تسليم. محطة لم تبدأ لا تُغلق أبدًا.
    يُرجع حالة الجلسة بعد الفحص."""
    status, _, limit = _exam_clock(conn, session_id)
    if status != "in_progress" or not _abandoned(limit):
        return status
    # طلبان بنفس اللحظة: القفل ثم إعادة القراءة، فيُغلق ويُقيّم واحد فقط والآخر يرى
    # النتيجة (بلا القفل يصطدم الثاني بقيد UNIQUE على session_evaluations ⇒ 503).
    _lock_session(conn, session_id)
    status, cvid, limit = _exam_clock(conn, session_id)
    if status != "in_progress" or not _abandoned(limit):
        return status
    conn.execute(
        "UPDATE public.osce_sessions SET status='completed', ended_at=%s "
        "WHERE id=%s;", (_now(), session_id))
    _evaluate_and_store(conn, session_id, cvid, {})
    return "completed"


def submit_session(session_id, student_id, fields):
    """يحفظ حقول التسليم الأربعة، يُنهي الجلسة، يُقيّمها، ويُرجع التقرير النهائي."""
    with get_connection() as conn:
        sess = conn.execute(
            "SELECT student_id, case_version_id, status "
            "FROM public.osce_sessions WHERE id = %s;",
            (session_id,),
        ).fetchone()
        if sess is None or not _can_access(
                conn, session_id, sess["student_id"], student_id):
            raise HTTPException(status_code=404, detail="Session not found.")
        _lock_session(conn, session_id)  # تسليم واحد فقط حتى لو ضغط اثنان معًا
        # بعد القفل: تسليم زميل أو إغلاق الجلسة المتروكة سبقنا ⇒ 409. غير ذلك التسليم
        # مقبول مهما كان الوقت: انقضاء وقت الاختبار يوقف الأسئلة والأفعال، ولا يرمي
        # الإجابة المكتوبة. التأخّر يُسجَّل كمعلومة فقط (لا أثر على الدرجة).
        status, _, limit = _exam_clock(conn, session_id)
        if status != "in_progress":
            raise HTTPException(status_code=409,
                                detail="Session is already completed.")
        if limit is not None and _now() > limit:
            conn.execute(
                "INSERT INTO public.session_actions (session_id, case_version_id, "
                "action_type, action_details, created_at, actor_student_id) "
                "VALUES (%s, %s, 'note_added', %s, %s, %s);",
                (session_id, sess["case_version_id"],
                 Json({"kind": LATE_NOTE,
                       "seconds": int((_now() - limit).total_seconds())}),
                 _now(), student_id),
            )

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
