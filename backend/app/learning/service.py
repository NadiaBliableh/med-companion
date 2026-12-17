from fastapi import HTTPException

from app.database import get_connection


# ---------------------------------------------------------------------------
# قسم Learn: قائمة المواد، مخطط المادة، وتفاصيل الدرس (أقسامه المرتبة).
# كل الاستعلامات SELECT فقط (قراءة محضة): تنفيذ GET لا يُنشئ ولا يعدّل أي صف
# (لا lesson_progress تلقائيًا).
#
# العناوين تُعاد بالإنجليزية دائمًا (name_en / title_en)؛ لغة الواجهة مسؤولية
# الفرونت. النشر مُمثَّل على مستوى الدرس (lessons.status).
#
# إتاحة المحتوى منفصلة عن تقدّم الطالب وعن مجرّد وجود بلوكات:
#   - درس "متاح للدراسة" = منشور و is_content_ready = TRUE (قرار صريح).
#     مجرّد وجود بلوك (مثل قسم Overview) لا يجعله متاحًا.
#   - درس منشور غير جاهز = "Coming soon": يُعرَض عنوانًا فقط، ولا يُحتسب ضمن
#     الدروس المتاحة ولا في نسبة التقدّم، ولا يُفتح محتواه للطالب.
#
# student_id يأتي من الجلسة فقط ⇒ عزل تام. عدد الاستعلامات ثابت لكل نقطة.
# ---------------------------------------------------------------------------


def list_published_subjects():
    # استعلام واحد: ضمّ المواد بالمواضيع بالدروس المنشورة فقط، وتجميع.
    # available_lessons_count يَعُدّ الدروس الجاهزة (is_content_ready) فقط.
    # subjects بلا display_order ⇒ الترتيب بالـid.
    with get_connection() as connection:
        rows = connection.execute(
            """
            SELECT
                s.id,
                s.name_en,
                s.description,
                count(DISTINCT t.id) AS topics_count,
                count(DISTINCT l.id) AS lessons_count,
                count(DISTINCT l.id) FILTER (
                    WHERE l.is_content_ready
                ) AS available_lessons_count
            FROM public.subjects AS s
            JOIN public.topics AS t ON t.subject_id = s.id
            JOIN public.lessons AS l
              ON l.topic_id = t.id AND l.status = 'published'
            GROUP BY s.id, s.name_en, s.description
            ORDER BY s.id;
            """
        ).fetchall()

    return [
        {
            "id": row["id"],
            "title": row["name_en"],
            "description": row["description"],
            "thumbnail_url": None,
            "topics_count": row["topics_count"],
            "lessons_count": row["lessons_count"],
            "available_lessons_count": row["available_lessons_count"],
        }
        for row in rows
    ]


def get_subject_outline(subject_id, student_id):
    with get_connection() as connection:
        subject = connection.execute(
            """
            SELECT id, name_en, description
            FROM public.subjects
            WHERE id = %s;
            """,
            (subject_id,),
        ).fetchone()

        # استعلام واحد لكل المواضيع المنشورة ودروسها المنشورة + حالة الطالب
        # + جاهزية المحتوى (is_available = is_content_ready).
        rows = connection.execute(
            """
            SELECT
                t.id AS topic_id,
                t.name_en AS topic_title,
                t.description AS topic_description,
                t.display_order AS topic_order,
                l.id AS lesson_id,
                l.title_en AS lesson_title,
                l.lesson_key,
                l.summary,
                l.display_order AS lesson_order,
                lp.status AS progress_status,
                l.is_content_ready AS is_available,
                EXISTS (
                    SELECT 1 FROM public.lesson_blocks AS lb
                    WHERE lb.lesson_id = l.id
                ) AS can_open
            FROM public.topics AS t
            JOIN public.lessons AS l
              ON l.topic_id = t.id AND l.status = 'published'
            LEFT JOIN public.lesson_progress AS lp
              ON lp.lesson_id = l.id AND lp.student_id = %(sid)s
            WHERE t.subject_id = %(subject_id)s
            ORDER BY t.display_order, t.id, l.display_order, l.id;
            """,
            {"sid": student_id, "subject_id": subject_id},
        ).fetchall()

    # المادة غير موجودة، أو موجودة بلا أي درس منشور ⇒ تُعدّ "غير منشورة" ⇒ 404.
    if subject is None or not rows:
        raise HTTPException(
            status_code=404,
            detail="Published subject not found.",
        )

    topics = []
    current = None
    for row in rows:
        if current is None or current["id"] != row["topic_id"]:
            current = {
                "id": row["topic_id"],
                "title": row["topic_title"],
                "description": row["topic_description"],
                "display_order": row["topic_order"],
                "lessons_count": 0,
                "available_lessons_count": 0,
                "completed_lessons": 0,
                "progress_percentage": 0.0,
                "lessons": [],
            }
            topics.append(current)

        status = row["progress_status"] or "not_started"
        is_available = row["is_available"]
        current["lessons_count"] += 1
        if is_available:
            current["available_lessons_count"] += 1
            # المكتمل يُحتسب فقط إن كان الدرس متاحًا (جاهز المحتوى).
            if status == "completed":
                current["completed_lessons"] += 1
        current["lessons"].append(
            {
                "id": row["lesson_id"],
                "title": row["lesson_title"],
                "lesson_key": row["lesson_key"],
                "description": row["summary"],
                "display_order": row["lesson_order"],
                "status": status,
                "can_open": row["can_open"],
                "is_available": is_available,
                "thumbnail_url": None,
            }
        )

    for topic in topics:
        available = topic["available_lessons_count"]
        topic["progress_percentage"] = (
            round(topic["completed_lessons"] / available * 100, 2)
            if available > 0
            else 0.0
        )

    return {
        "id": subject["id"],
        "title": subject["name_en"],
        "description": subject["description"],
        "topics": topics,
    }


def get_lesson_detail(lesson_id, student_id):
    """تفاصيل درس وأقسامه المرتبة (قراءة فقط).

    يُعرَض محتوى الدرس المنشور **القابل للفتح** (له محتوى/بلوكات)، حتى لو لم
    يكتمل تجهيزه (is_content_ready=false) — دعمًا لعرض المحتوى تدريجيًا. أمّا:
      - الدرس غير المنشور ⇒ 404 (محجوب دائمًا).
      - الدرس المنشور بلا محتوى (غير قابل للفتح، "Coming soon") ⇒ 404.
    can_open في الاستجابة = منشور وله محتوى (true دائمًا هنا عند النجاح).
    is_available يبقى مرتبطًا بالجاهزية (is_content_ready) ولا يتأثّر بالفتح.
    """
    with get_connection() as connection:
        lesson = connection.execute(
            """
            SELECT
                l.id,
                l.title_en,
                l.lesson_key,
                l.summary,
                l.status,
                l.is_content_ready,
                lp.status AS progress_status,
                EXISTS (
                    SELECT 1 FROM public.lesson_blocks AS lb
                    WHERE lb.lesson_id = l.id
                ) AS has_content
            FROM public.lessons AS l
            LEFT JOIN public.lesson_progress AS lp
              ON lp.lesson_id = l.id AND lp.student_id = %(sid)s
            WHERE l.id = %(lid)s;
            """,
            {"sid": student_id, "lid": lesson_id},
        ).fetchone()

        if lesson is None or lesson["status"] != "published":
            raise HTTPException(status_code=404, detail="Lesson not found.")
        if not lesson["has_content"]:
            # منشور لكن بلا محتوى (غير قابل للفتح، "Coming soon") ⇒ لا شيء يُعرَض.
            raise HTTPException(status_code=404, detail="Lesson not found.")

        blocks = connection.execute(
            """
            SELECT
                COALESCE(section, 'general') AS section,
                display_order,
                block_type,
                content_type,
                block_key,
                title,
                text_content,
                resource_url,
                alternative_text,
                data
            FROM public.lesson_blocks
            WHERE lesson_id = %s
            ORDER BY display_order, id;
            """,
            (lesson_id,),
        ).fetchall()

        # مصادر الدرس (من الجدولين الموجودين)، مرتبطة على مستوى الدرس.
        source_rows = connection.execute(
            """
            SELECT sd.title, sd.source_url
            FROM public.lesson_sources AS ls
            JOIN public.source_documents AS sd
              ON sd.id = ls.source_document_id
            WHERE ls.lesson_id = %s
            ORDER BY ls.id;
            """,
            (lesson_id,),
        ).fetchall()

    # تجميع البلوكات في أقسام مرتبة. ترتيب القسم = أصغر display_order فيه
    # (أول ظهور لأن الصفوف مرتبة تصاعديًا). بلوكات المسرد (content_type=
    # 'glossary') تُرفَع إلى مستوى الدرس ولا تظهر ضمن الأقسام المرئية.
    sections = []
    index = {}
    terms = []
    for block in blocks:
        data = block["data"] or {}
        if block["content_type"] == "glossary":
            terms = data.get("terms", [])
            continue

        key = block["section"]
        if key not in index:
            index[key] = {
                "key": key,
                "display_order": block["display_order"],
                "blocks": [],
            }
            sections.append(index[key])
        index[key]["blocks"].append(
            {
                "block_type": block["block_type"],
                "content_type": block["content_type"] or "text",
                "block_key": block["block_key"],
                "display_order": block["display_order"],
                "title": block["title"],
                "text": block["text_content"],
                "segments": data.get("segments"),
                "structure_key": data.get("structure_key"),
                "abbreviation": data.get("abbreviation"),
                "key_point": data.get("key_point"),
                "comparison": data.get("comparison"),
                "think_reveal": data.get("think_reveal"),
                "resource_url": block["resource_url"],
                "alternative_text": block["alternative_text"],
            }
        )

    return {
        "id": lesson["id"],
        "title": lesson["title_en"],
        "lesson_key": lesson["lesson_key"],
        "description": lesson["summary"],
        "can_open": True,  # نجَح الفتح ⇒ منشور وله محتوى.
        "is_available": lesson["is_content_ready"],
        "status": lesson["progress_status"] or "not_started",
        "sections": sections,
        "terms": terms,
        "sources": [
            {"title": r["title"], "url": r["source_url"]}
            for r in source_rows
        ],
    }


def set_lesson_progress(lesson_id, student_id, status):
    """يضبط تقدّم الطالب في درس (in_progress/completed) — الكتابة الوحيدة هنا.

    - student_id من الجلسة فقط ⇒ عزل تام (طالب لا يكتب تقدّم طالب آخر).
    - upsert على القيد UNIQUE(student_id, lesson_id): صفّ واحد لكل (طالب، درس).
    - completed ⇒ completed_at = وقت أوّل إكمال (يُحفَظ عبر COALESCE ولا يتغيّر
      عند تكرار completed)؛ in_progress ⇒ completed_at = NULL. يحترم قيود الجدول.
    - **يتحقّق أن الدرس منشور** داخل العبارة نفسها: المصدر SELECT من lessons حيث
      status='published'، فلو كان غير منشور أو غير موجود لا يُدرَج أي صف
      (RETURNING فارغ) ⇒ 404 ولا تُكتب أي بيانات.
    عبارة واحدة (لا N+1). يُنفَّذ ضمن get_connection الذي يلتزم عند الخروج النظيف.
    """
    with get_connection() as connection:
        row = connection.execute(
            """
            INSERT INTO public.lesson_progress
                (student_id, lesson_id, status,
                 started_at, last_accessed_at, completed_at)
            SELECT
                %(sid)s, l.id, %(status)s::text,
                CURRENT_TIMESTAMP, CURRENT_TIMESTAMP,
                CASE WHEN %(status)s::text = 'completed'
                     THEN CURRENT_TIMESTAMP ELSE NULL END
            FROM public.lessons AS l
            WHERE l.id = %(lid)s AND l.status = 'published'
            ON CONFLICT (student_id, lesson_id) DO UPDATE SET
                status = EXCLUDED.status,
                last_accessed_at = CURRENT_TIMESTAMP,
                completed_at = CASE
                    WHEN EXCLUDED.status = 'completed'
                    THEN COALESCE(lesson_progress.completed_at,
                                  CURRENT_TIMESTAMP)
                    ELSE NULL END
            RETURNING lesson_id, status, started_at, last_accessed_at,
                      completed_at;
            """,
            {"sid": student_id, "lid": lesson_id, "status": status},
        ).fetchone()

    if row is None:
        # غير منشور أو غير موجود ⇒ لم يُدرَج/يُحدَّث أي صف.
        raise HTTPException(status_code=404, detail="Lesson not found.")

    return {
        "lesson_id": row["lesson_id"],
        "status": row["status"],
        "started_at": row["started_at"],
        "last_accessed_at": row["last_accessed_at"],
        "completed_at": row["completed_at"],
    }
