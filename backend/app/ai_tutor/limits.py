"""حدّ أسئلة المدرّس لكل طالب: TUTOR_MAX_PER_HOUR (30) خلال ساعة متحرّكة.

نفس أسلوب حدود الحسابات (auth/password_reset.py، auth/pairing.py): جدول
login_attempts، قفل advisory لكل طالب، عدّ داخل النافذة، ثم 429 مع Retry-After.

* identifier_hash = SHA-256 لـ"ai-tutor:<student_id>" (لا يُخزَّن رقم الطالب نصًّا).
* ip = العلامة الثابتة "ai-tutor" وليس عنوان الطالب: حدّ IP لمحاولات الدخول
  (LOGIN_MAX_FAILED_PER_IP) يعدّ الصفوف حسب ip، فهذه الصفوف لا تدخل في عدّه أبدًا.
* كل سؤال يُحتسَب (حتى المرفوض لأنه نصيحة شخصية). صفوف الطالب الأقدم من النافذة
  تُحذَف هنا، وكل الصفوف الأقدم من يوم تحذفها عملية الدخول أصلًا.
"""

import hashlib

from fastapi import HTTPException

from app.config import settings
from app.database import get_connection

TUTOR_ATTEMPT_IP = "ai-tutor"
WINDOW_SECONDS = 3600

MESSAGES = {
    "tutor_rate_limited": (
        "تم الوصول إلى الحدّ الأقصى لأسئلة المدرّس الذكي في هذه الساعة. يُرجى المحاولة بعد قليل.",
        "The AI tutor question limit for this hour has been reached. Please try again later."),
}


def tutor_attempt_key(student_id):
    return hashlib.sha256(f"ai-tutor:{student_id}".encode("utf-8")).hexdigest()


def reserve_tutor_request(student_id, lang="en"):
    """يسجّل السؤال أو يرمي 429 (مع Retry-After بالثواني) إن تجاوز الطالب الحدّ."""
    limit = settings.tutor_max_per_hour
    if not limit:
        return
    key = tutor_attempt_key(student_id)
    blocked_for = None
    with get_connection() as connection:
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtext(%s));", ("ai-tutor:" + str(student_id),))
        connection.execute(
            """
            DELETE FROM public.login_attempts
            WHERE identifier_hash = %s AND ip = %s
              AND attempted_at <= CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');
            """,
            (key, TUTOR_ATTEMPT_IP, WINDOW_SECONDS))
        seen = connection.execute(
            """
            SELECT COUNT(*) AS n,
                   EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - MIN(attempted_at)))::int AS oldest_age
            FROM public.login_attempts
            WHERE identifier_hash = %s AND ip = %s
              AND attempted_at > CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');
            """,
            (key, TUTOR_ATTEMPT_IP, WINDOW_SECONDS)).fetchone()
        if seen["n"] >= limit:
            blocked_for = WINDOW_SECONDS - (seen["oldest_age"] or 0)
        else:
            connection.execute(
                "INSERT INTO public.login_attempts (identifier_hash, ip) VALUES (%s, %s);",
                (key, TUTOR_ATTEMPT_IP))
    if blocked_for is not None:
        ar, en = MESSAGES["tutor_rate_limited"]
        raise HTTPException(
            status_code=429, detail=ar if lang == "ar" else en,
            headers={"X-Error-Code": "tutor_rate_limited", "Cache-Control": "no-store",
                     "Retry-After": str(max(1, int(blocked_for)))})
