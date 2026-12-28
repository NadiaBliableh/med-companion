"""جلسات التركيز (POST /students/me/focus-sessions).

التطبيق يرسل الجلسة مرة واحدة عند انتهائها (ولو قبل موعدها):
* student_id من الجلسة فقط، و client_id (UUID) فريد لكل طالب ⇒ إعادة الإرسال
  (طابور عدم الاتصال) لا تُنشئ صفًا ثانيًا (200 بلا تغيير).
* تُحفَظ phase='study' و status='completed'، وهي القيم التي تقرؤها إحصائيات الملف
  الشخصي أصلًا، فيدخل وقتها فيها بلا أي حساب آخر.
* لا يُحتسب أكثر من الطول المخطَّط (مع الدقائق المضافة) ولا أكثر من الوقت الحقيقي.
* لا أثر على أي علامة. جلسات outside لا تُحتسب للـstreak (service._STUDY_DAYS_SQL).
"""

from datetime import timedelta

from fastapi import HTTPException

from app.database import get_connection
from app.students.journey_rules import unlocked_between
from app.students.service import total_study_seconds


# ساعة الجهاز قد تسبق الخادم قليلًا.
CLOCK_SKEW = timedelta(minutes=2)

# حدّ معقول لطابور بلا اتصال: أقدم من ذلك = ساعة جهاز خاطئة على الأغلب.
MAX_AGE = timedelta(days=30)

FOCUS_MESSAGES = {
    "focus_time_order": (
        422,
        "وقت نهاية الجلسة يجب أن يكون بعد وقت بدايتها.",
        "The session must end after it starts.",
    ),
    "focus_too_long": (
        422,
        "وقت الدراسة المُرسَل أطول من الوقت الفعلي للجلسة.",
        "The study time sent is longer than the session really lasted.",
    ),
    "focus_over_planned": (
        422,
        "وقت الدراسة المُرسَل أطول من مدة الجلسة.",
        "The study time sent is longer than the planned length.",
    ),
    "focus_future": (
        422,
        "وقت الجلسة في المستقبل. يُرجى التأكد من ساعة الجهاز.",
        "The session time is in the future. Please check the device clock.",
    ),
    "focus_too_old": (
        422,
        "الجلسة أقدم من أن تُحفَظ.",
        "The session is too old to be saved.",
    ),
    "focus_overlap": (
        409,
        "هذا الوقت يتداخل مع جلسة محفوظة من قبل.",
        "This time overlaps a session that is already saved.",
    ),
}


def student_error(messages, code, lang):
    """خطأ برسالة بلغة الطلب ورمز ثابت في X-Error-Code."""
    status, ar, en = messages[code]
    return HTTPException(
        status_code=status,
        detail=ar if lang == "ar" else en,
        headers={"X-Error-Code": code, "Cache-Control": "no-store"},
    )


def _check_times(session, now, lang):
    def fail(code):
        raise student_error(FOCUS_MESSAGES, code, lang)

    if session.ended_at <= session.started_at:
        fail("focus_time_order")
    if session.ended_at > now + CLOCK_SKEW:
        fail("focus_future")
    if session.started_at < now - MAX_AGE:
        fail("focus_too_old")
    elapsed = (session.ended_at - session.started_at).total_seconds()
    if session.active_seconds > elapsed:
        fail("focus_too_long")
    if session.active_seconds > session.planned_seconds:
        fail("focus_over_planned")


def save_focus_session(student_id, session, lang="en"):
    """يُرجع (created, response). created=False ⇒ نفس client_id محفوظ من قبل."""
    with get_connection() as connection:
        # جلستان متزامنتان لنفس الطالب (جهازان) لا تتجاوزان فحص التداخل.
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtext(%s));",
            ("focus:" + str(student_id),),
        )
        existing = connection.execute(
            """
            SELECT accumulated_active_seconds AS active_seconds
            FROM public.focus_sessions
            WHERE student_id = %s AND client_id = %s;
            """,
            (student_id, session.client_id),
        ).fetchone()

        if existing is not None:
            created, active = False, existing["active_seconds"]
        else:
            now = connection.execute(
                "SELECT clock_timestamp() AS now;").fetchone()["now"]
            _check_times(session, now, lang)
            overlap = connection.execute(
                """
                SELECT 1 FROM public.focus_sessions
                WHERE student_id = %s
                  AND status = 'completed'
                  AND started_at < %s
                  AND ended_at > %s
                LIMIT 1;
                """,
                (student_id, session.ended_at, session.started_at),
            ).fetchone()
            if overlap is not None:
                raise student_error(FOCUS_MESSAGES, "focus_overlap", lang)
            connection.execute(
                """
                INSERT INTO public.focus_sessions
                    (student_id, client_id, kind, activity, phase, status,
                     planned_seconds, accumulated_active_seconds,
                     started_at, ended_at)
                VALUES (%s, %s, %s, %s, 'study', 'completed', %s, %s, %s, %s);
                """,
                (student_id, session.client_id, session.kind, session.activity,
                 session.planned_seconds, session.active_seconds,
                 session.started_at, session.ended_at),
            )
            created, active = True, session.active_seconds

        total = total_study_seconds(connection, student_id)

    items, cities = unlocked_between(total - active, total)
    return created, {
        "status": "recorded" if created else "duplicate",
        "active_seconds": active,
        "total_study_seconds": total,
        "new_items": items,
        "new_cities": cities,
    }
