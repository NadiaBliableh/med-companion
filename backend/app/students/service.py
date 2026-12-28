from datetime import timedelta

from fastapi import HTTPException
from psycopg import sql

from app.config import settings
from app.database import get_connection


# نحدّد اليوم حسب توقيت فلسطين لحساب الـstreak والنشاط الأسبوعي.
LOCAL_TZ = "Asia/Hebron"

# حدّ اعتبار اليوم "يوم دراسة" في الـstreak: جلسة دراسة مكتملة >= 5 دقائق.
STREAK_MIN_STUDY_SECONDS = 300


# الأعمدة المسموح تحديثها في student_profiles، كقائمة ثابتة.
# لا تُبنى أسماء الأعمدة من مفاتيح الطلب مباشرة.
PROFILE_COLUMNS = ("university", "study_year", "preferred_language")


def _fetch_profile(connection, user_id):
    return connection.execute(
        """
        SELECT
            u.id,
            u.full_name,
            u.email,
            sp.university,
            sp.study_year,
            sp.preferred_language
        FROM public.users AS u
        JOIN public.student_profiles AS sp ON sp.user_id = u.id
        WHERE u.id = %s;
        """,
        (user_id,),
    ).fetchone()


def get_student_profile(user_id):
    with get_connection() as connection:
        profile = _fetch_profile(connection, user_id)

    if profile is None:
        raise HTTPException(
            status_code=404,
            detail="Student profile not found.",
        )

    return profile


def update_student_profile(user_id, changes):
    # التحديثان داخل معاملة واحدة: يُثبَّتان معًا، ويتراجعان معًا عند الفشل.
    with get_connection() as connection:
        exists = connection.execute(
            "SELECT 1 FROM public.student_profiles WHERE user_id = %s;",
            (user_id,),
        ).fetchone()

        if exists is None:
            # رفع الاستثناء هنا يُنهي المعاملة بالتراجع دون أي تعديل.
            raise HTTPException(
                status_code=404,
                detail="Student profile not found.",
            )

        if "full_name" in changes:
            connection.execute(
                "UPDATE public.users SET full_name = %s WHERE id = %s;",
                (changes["full_name"], user_id),
            )

        profile_updates = [
            (column, changes[column])
            for column in PROFILE_COLUMNS
            if column in changes
        ]

        if profile_updates:
            assignments = sql.SQL(", ").join(
                sql.SQL("{} = %s").format(sql.Identifier(column))
                for column, _ in profile_updates
            )
            query = sql.SQL(
                "UPDATE public.student_profiles SET {} WHERE user_id = %s;"
            ).format(assignments)
            params = [value for _, value in profile_updates]
            params.append(user_id)
            connection.execute(query, params)

        profile = _fetch_profile(connection, user_id)

    return profile


# ---------------------------------------------------------------------------
# GET /students/me/profile-overview
#
# يحسب كل القيم لحظيًا من الجداول (لا تخزين في student_profiles).
# عدد الاستعلامات ثابت ولا يعتمد على حجم البيانات (لا N+1):
#   1) الملف  2) إحصائيات مجمّعة + اليوم المحلي  3) أيام الـstreak
#   4) النشاط الأسبوعي  5) اختيار درس المتابعة  6) إثراء بيانات الدرس.
# student_id يأتي من الجلسة فقط، وكل استعلام مقيَّد به ⇒ عزل تام بين الطلاب.
# ---------------------------------------------------------------------------


def _title_for_language(ar_value, en_value, language):
    return ar_value if language == "ar" else en_value


def _compute_streak(study_days, today):
    # study_days: مجموعة تواريخ محلية اعتُبرت "أيام دراسة".
    # اليوم لا يكسر الـstreak إن لم يُدرَس بعد (نبدأ من أمس عندها).
    if today in study_days:
        cursor = today
    elif (today - timedelta(days=1)) in study_days:
        cursor = today - timedelta(days=1)
    else:
        return 0

    streak = 0
    while cursor in study_days:
        streak += 1
        cursor -= timedelta(days=1)
    return streak


# مجموع وقت الدراسة: مصدر واحد لـ«وقت الدراسة» في الملف الشخصي ولساعات المدينة
# (app/students/journey.py)، فالرقمان متساويان دائمًا.
_TOTAL_STUDY_SECONDS_SQL = """
    COALESCE((
        SELECT SUM(fs.accumulated_active_seconds)
        FROM public.focus_sessions AS fs
        WHERE fs.student_id = %(sid)s
          AND fs.status = 'completed'
          AND fs.phase = 'study'
    ), 0)
"""


def total_study_seconds(connection, student_id):
    row = connection.execute(
        "SELECT " + _TOTAL_STUDY_SECONDS_SQL + " AS total;",
        {"sid": student_id},
    ).fetchone()
    return int(row["total"])


# يوم دراسة (تاريخ محلي Asia/Hebron) = أيّ واحد من:
#   1) جلسة تركيز study مكتملة >= 300 ثانية (يوم started_at)، داخل التطبيق فقط:
#      kind='outside' (دراسة خارج التطبيق) لا تُحتسب، و kind الفارغ (صفوف أقدم من
#      migration 022) يُحتسب كما كان.
#   2) درس أكمله الطالب (يوم completed_at).
#   3) جلسة محطة OSCE مسلَّمة (status='completed') هو صاحبها أو مشارك فيها،
#      بيوم ended_at (وقت التسليم). جلسة اختبار انتهى وقتها تُغلَق تلقائيًا عند
#      أول طلب بعده، فقد يكون ended_at بعد أيام: إن تجاوز يومًا بعد البدء
#      يُحتسب يوم البدء (يوم النشاط الفعلي) لا يوم الإغلاق.
#   4) أيّ حدث في student_activity_events (ECG، ABG، OSCE Prep...) بيوم occurred_at.
_STUDY_DAYS_SQL = """
    SELECT DISTINCT day FROM (
        SELECT (fs.started_at AT TIME ZONE %(tz)s)::date AS day
        FROM public.focus_sessions AS fs
        WHERE fs.student_id = %(sid)s
          AND fs.status = 'completed'
          AND fs.phase = 'study'
          AND fs.accumulated_active_seconds >= %(min_sec)s
          AND fs.kind IS DISTINCT FROM 'outside'
        UNION
        SELECT (lp.completed_at AT TIME ZONE %(tz)s)::date AS day
        FROM public.lesson_progress AS lp
        WHERE lp.student_id = %(sid)s
          AND lp.status = 'completed'
          AND lp.completed_at IS NOT NULL
        UNION
        SELECT ((CASE WHEN os.ended_at <= os.started_at + INTERVAL '1 day'
                      THEN os.ended_at ELSE os.started_at END)
                AT TIME ZONE %(tz)s)::date AS day
        FROM public.osce_sessions AS os
        WHERE os.status = 'completed'
          AND os.ended_at IS NOT NULL
          AND (os.student_id = %(sid)s
               OR os.id IN (SELECT p.session_id
                            FROM public.osce_session_participants AS p
                            WHERE p.student_id = %(sid)s))
        UNION
        SELECT (ev.occurred_at AT TIME ZONE %(tz)s)::date AS day
        FROM public.student_activity_events AS ev
        WHERE ev.student_id = %(sid)s
    ) AS q;
"""


def _study_days(connection, student_id):
    rows = connection.execute(
        _STUDY_DAYS_SQL,
        {
            "tz": LOCAL_TZ,
            "sid": student_id,
            "min_sec": STREAK_MIN_STUDY_SECONDS,
        },
    ).fetchall()
    return {r["day"] for r in rows}


# ---------------------------------------------------------------------------
# POST /students/me/activity
#
# التطبيق يرسل حدثًا عند انتهاء نشاط ليس له سجلّ على الخادم (ECG/ABG/OSCE Prep).
# * student_id من الجلسة فقط.
# * client_event_id (UUID) فريد لكل طالب ⇒ إعادة الإرسال (طابور عدم الاتصال)
#   لا تُنشئ صفًا ثانيًا (200 بلا تغيير).
# * occurred_at يُحصَر في [الآن - يومين، الآن]؛ غيابه = الآن.
# * حدّ ACTIVITY_MAX_PER_HOUR حدثًا جديدًا لكل طالب في ساعة متحرّكة (429).
#   العدّ من الجدول نفسه (created_at) بقفل advisory لكل طالب، بنفس أسلوب
#   ai_tutor/limits.py، فلا صفوف إضافية في login_attempts.
# ---------------------------------------------------------------------------

ACTIVITY_MAX_AGE = timedelta(days=2)
ACTIVITY_WINDOW_SECONDS = 3600

ACTIVITY_MESSAGES = {
    "activity_rate_limited": (
        "تم إرسال نشاطات كثيرة في هذه الساعة. يُرجى المحاولة بعد قليل.",
        "Too many activities were sent this hour. Please try again later.",
    ),
}


def record_activity(student_id, kind, ref, client_event_id, occurred_at=None,
                    lang="en"):
    """يُرجع (created, occurred_at). created=False ⇒ نفس client_event_id موجود."""
    limit = settings.activity_max_per_hour
    blocked_for = None
    with get_connection() as connection:
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtext(%s));",
            ("activity:" + str(student_id),),
        )
        existing = connection.execute(
            """
            SELECT occurred_at FROM public.student_activity_events
            WHERE student_id = %s AND client_event_id = %s;
            """,
            (student_id, client_event_id),
        ).fetchone()
        if existing is not None:
            return False, existing["occurred_at"]

        if limit:
            seen = connection.execute(
                """
                SELECT COUNT(*) AS n,
                       EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP
                                           - MIN(created_at)))::int
                           AS oldest_age
                FROM public.student_activity_events
                WHERE student_id = %s
                  AND created_at > CURRENT_TIMESTAMP
                                   - (%s * INTERVAL '1 second');
                """,
                (student_id, ACTIVITY_WINDOW_SECONDS),
            ).fetchone()
            if seen["n"] >= limit:
                blocked_for = ACTIVITY_WINDOW_SECONDS - (seen["oldest_age"] or 0)

        if blocked_for is None:
            # الحصر في القاعدة (نفس ساعة CURRENT_TIMESTAMP المستعملة في العدّ).
            row = connection.execute(
                """
                INSERT INTO public.student_activity_events
                    (student_id, kind, ref, occurred_at, client_event_id)
                VALUES (
                    %(sid)s, %(kind)s, %(ref)s,
                    GREATEST(
                        LEAST(COALESCE(%(at)s::timestamptz, CURRENT_TIMESTAMP),
                              CURRENT_TIMESTAMP),
                        CURRENT_TIMESTAMP - %(max_age)s
                    ),
                    %(ceid)s
                )
                ON CONFLICT (student_id, client_event_id) DO NOTHING
                RETURNING occurred_at;
                """,
                {
                    "sid": student_id,
                    "kind": kind,
                    "ref": ref,
                    "at": occurred_at,
                    "max_age": ACTIVITY_MAX_AGE,
                    "ceid": client_event_id,
                },
            ).fetchone()
            if row is not None:
                return True, row["occurred_at"]
            # سباق نادر رغم القفل (لا يحدث عمليًا): الصفّ موجود ⇒ بلا تغيير.
            again = connection.execute(
                "SELECT occurred_at FROM public.student_activity_events "
                "WHERE student_id = %s AND client_event_id = %s;",
                (student_id, client_event_id),
            ).fetchone()
            return False, again["occurred_at"]

    ar, en = ACTIVITY_MESSAGES["activity_rate_limited"]
    raise HTTPException(
        status_code=429,
        detail=ar if lang == "ar" else en,
        headers={
            "X-Error-Code": "activity_rate_limited",
            "Cache-Control": "no-store",
            "Retry-After": str(max(1, int(blocked_for))),
        },
    )


def _select_continue_lesson_id(connection, student_id):
    # يُختار درس المتابعة من الدروس "المتاحة" فقط: منشور وجاهز محتواه
    # (is_content_ready = TRUE). الدرس غير الجاهز ("Coming soon") لا يُختار
    # إطلاقًا، حتى لو كان له محتوى (بلوكات) أو سجلّ تقدّم سابق.
    #
    # (أ) آخر درس متاح بدأه ولم يُكمله (الأحدث حسب last_accessed_at).
    row = connection.execute(
        """
        SELECT lp.lesson_id
        FROM public.lesson_progress AS lp
        JOIN public.lessons AS l
          ON l.id = lp.lesson_id AND l.status = 'published'
        WHERE lp.student_id = %s
          AND lp.status = 'in_progress'
          AND l.is_content_ready
        ORDER BY lp.last_accessed_at DESC, lp.lesson_id DESC
        LIMIT 1;
        """,
        (student_id,),
    ).fetchone()
    if row is not None:
        return row["lesson_id"]

    # (ب) أول درس متاح لم يُكمله الطالب، بترتيب موضوعي ثابت.
    row = connection.execute(
        """
        SELECT l.id
        FROM public.lessons AS l
        JOIN public.topics AS t ON t.id = l.topic_id
        JOIN public.subjects AS s ON s.id = t.subject_id
        WHERE l.status = 'published'
          AND l.is_content_ready
          AND NOT EXISTS (
              SELECT 1 FROM public.lesson_progress AS lp
              WHERE lp.student_id = %s
                AND lp.lesson_id = l.id
                AND lp.status = 'completed'
          )
        ORDER BY s.id, t.display_order, l.display_order, l.id
        LIMIT 1;
        """,
        (student_id,),
    ).fetchone()
    # (ج) لا درس متاح غير مكتمل ⇒ None (continue_learning = null).
    return row["id"] if row is not None else None


def _build_continue_learning(connection, student_id, language):
    lesson_id = _select_continue_lesson_id(connection, student_id)
    if lesson_id is None:
        return None

    row = connection.execute(
        """
        WITH ranked AS (
            SELECT
                l.id AS lesson_id,
                ROW_NUMBER() OVER (
                    PARTITION BY l.topic_id
                    ORDER BY l.display_order, l.id
                ) AS lesson_order,
                COUNT(*) OVER (PARTITION BY l.topic_id) AS lessons_count
            FROM public.lessons AS l
            WHERE l.status = 'published'
              AND l.is_content_ready
        )
        SELECT
            s.id AS subject_id, s.name_ar AS subject_ar, s.name_en AS subject_en,
            t.id AS topic_id,   t.name_ar AS topic_ar,   t.name_en AS topic_en,
            l.id AS lesson_id,  l.title_ar AS lesson_ar, l.title_en AS lesson_en,
            r.lesson_order, r.lessons_count,
            lp.status AS lesson_status,
            (
                SELECT count(*)
                FROM public.lesson_progress AS lp2
                JOIN public.lessons AS l2 ON l2.id = lp2.lesson_id
                WHERE lp2.student_id = %(sid)s
                  AND lp2.status = 'completed'
                  AND l2.status = 'published'
                  AND l2.topic_id = l.topic_id
                  AND l2.is_content_ready
            ) AS completed_in_topic
        FROM ranked AS r
        JOIN public.lessons AS l ON l.id = r.lesson_id
        JOIN public.topics AS t ON t.id = l.topic_id
        JOIN public.subjects AS s ON s.id = t.subject_id
        LEFT JOIN public.lesson_progress AS lp
          ON lp.lesson_id = l.id AND lp.student_id = %(sid)s
        WHERE r.lesson_id = %(lid)s;
        """,
        {"sid": student_id, "lid": lesson_id},
    ).fetchone()

    lessons_count = row["lessons_count"]
    completed_in_topic = row["completed_in_topic"]
    topic_progress = (
        round(completed_in_topic / lessons_count * 100, 2)
        if lessons_count > 0
        else 0.0
    )

    return {
        "subject_id": row["subject_id"],
        "subject_title": _title_for_language(
            row["subject_ar"], row["subject_en"], language
        ),
        "topic_id": row["topic_id"],
        "topic_title": _title_for_language(
            row["topic_ar"], row["topic_en"], language
        ),
        "lesson_id": row["lesson_id"],
        "lesson_title": _title_for_language(
            row["lesson_ar"], row["lesson_en"], language
        ),
        "lesson_order": row["lesson_order"],
        "lessons_count": lessons_count,
        "status": (
            "in_progress"
            if row["lesson_status"] == "in_progress"
            else "not_started"
        ),
        "completed_lessons_in_topic": completed_in_topic,
        "topic_progress_percentage": topic_progress,
        "thumbnail_url": None,
    }


def get_profile_overview(user_id):
    with get_connection() as connection:
        # 1) الملف + اللغة المفضّلة (تحدّد لغة العناوين).
        profile = connection.execute(
            """
            SELECT
                u.full_name,
                sp.study_year,
                sp.preferred_language
            FROM public.users AS u
            JOIN public.student_profiles AS sp ON sp.user_id = u.id
            WHERE u.id = %s;
            """,
            (user_id,),
        ).fetchone()

        if profile is None:
            raise HTTPException(
                status_code=404,
                detail="Student profile not found.",
            )

        language = profile["preferred_language"]

        # 2) إحصائيات مجمّعة + اليوم المحلي في استعلام واحد.
        stats = connection.execute(
            """
            SELECT
                (CURRENT_TIMESTAMP AT TIME ZONE %(tz)s)::date AS today,
                """ + _TOTAL_STUDY_SECONDS_SQL + """ AS total_study_seconds,
                (
                    SELECT count(*)
                    FROM public.lesson_progress AS lp
                    JOIN public.lessons AS l ON l.id = lp.lesson_id
                    WHERE lp.student_id = %(sid)s
                      AND lp.status = 'completed'
                      AND l.status = 'published'
                      AND l.is_content_ready
                ) AS completed_lessons,
                (
                    SELECT count(*)
                    FROM public.lessons AS l
                    WHERE l.status = 'published'
                      AND l.is_content_ready
                ) AS published_lessons,
                (
                    SELECT count(*)
                    FROM public.saved_lessons AS sl
                    WHERE sl.student_id = %(sid)s
                ) AS saved_lessons_count;
            """,
            {"tz": LOCAL_TZ, "sid": user_id},
        ).fetchone()

        published = stats["published_lessons"]
        overall = (
            round(stats["completed_lessons"] / published * 100, 2)
            if published > 0
            else 0.0
        )

        # 3) أيام الدراسة المؤهِّلة للـstreak (تواريخ محلية مميّزة).
        study_days = _study_days(connection, user_id)
        streak = _compute_streak(study_days, stats["today"])

        # 4) النشاط الأسبوعي: آخر 7 أيام محلية، بأصفار للأيام بلا نشاط.
        weekly = connection.execute(
            """
            WITH days AS (
                SELECT d::date AS day
                FROM generate_series(
                    (CURRENT_TIMESTAMP AT TIME ZONE %(tz)s)::date
                        - INTERVAL '6 day',
                    (CURRENT_TIMESTAMP AT TIME ZONE %(tz)s)::date,
                    INTERVAL '1 day'
                ) AS d
            ),
            sess AS (
                SELECT
                    (fs.started_at AT TIME ZONE %(tz)s)::date AS day,
                    SUM(fs.accumulated_active_seconds) AS secs
                FROM public.focus_sessions AS fs
                WHERE fs.student_id = %(sid)s
                  AND fs.status = 'completed'
                  AND fs.phase = 'study'
                  AND (fs.started_at AT TIME ZONE %(tz)s)::date
                      >= (CURRENT_TIMESTAMP AT TIME ZONE %(tz)s)::date
                          - INTERVAL '6 day'
                GROUP BY 1
            )
            SELECT days.day AS date,
                   COALESCE(sess.secs, 0)::bigint AS study_seconds
            FROM days
            LEFT JOIN sess ON sess.day = days.day
            ORDER BY days.day;
            """,
            {"tz": LOCAL_TZ, "sid": user_id},
        ).fetchall()

        # 5) + 6) درس المتابعة (قد يكون None).
        continue_learning = _build_continue_learning(
            connection, user_id, language
        )

    return {
        "profile": {
            "full_name": profile["full_name"],
            "avatar_url": None,
            "study_year": profile["study_year"],
            "preferred_language": language,
        },
        "stats": {
            "current_streak_days": streak,
            "total_study_seconds": int(stats["total_study_seconds"]),
            "overall_progress_percentage": overall,
        },
        "continue_learning": continue_learning,
        # studied: نفس تعريف يوم الدراسة في الـstreak (أي نشاط)،
        # study_seconds يبقى وقت جلسات التركيز فقط كما كان.
        "weekly_activity": [
            {
                "date": r["date"],
                "study_seconds": int(r["study_seconds"]),
                "studied": r["date"] in study_days,
            }
            for r in weekly
        ],
        "saved_lessons_count": stats["saved_lessons_count"],
    }
