# ---------------------------------------------------------------------------
# GET /students/me/weak-areas?days=30
#
# Evidence rows for the app's study plan (read-only, no migration):
#   * osce_rubric : rubric items NOT fully awarded (awarded_score < max_score) in a
#                   completed OSCE session the student owns or joined (same owner /
#                   participant rule as _STUDY_DAYS_SQL in service.py). A shared session
#                   has one evaluation, so every participant sees the same misses.
#                   Examiner items never graded (evaluation_items.rationale =
#                   'deferred', stored with 0 points) are not misses and are skipped.
#   * osce_probe  : post-encounter probe key points the student missed (hits[].hit =
#                   false) in their own answers. flagged = the student marked that key
#                   point "said it in other words" (020).
#
# Privacy: no free text from the student. answer_text, transcript_raw and the text
# inside review_flags are never selected; only case-file labels (criterion_text, the
# key-point label snapshot) and keys leave the database.
# The app maps case -> system with assets/study/topic_map.json and weighs the rows
# (rules in mobile/lib/study/local_weak_areas.dart). Nothing here is read by any score.
# student_id comes from the session only, and every query is bound to it.
# ---------------------------------------------------------------------------

from fastapi import HTTPException

from app.config import settings
from app.database import get_connection


WEAK_AREAS_DEFAULT_DAYS = 30
WEAK_AREAS_MAX_DAYS = 90
WEAK_AREAS_MAX_ROWS = 500

_WEAK_AREAS_SQL = """
    SELECT * FROM (
        SELECT 'osce_rubric' AS source,
               os.id AS session_id,
               cc.case_key,
               cc.prep_lesson_id,
               cc.specialty,
               ri.section,
               ri.criterion_key AS key,
               ri.criterion_text AS label,
               ri.is_critical AS critical,
               FALSE AS flagged,
               os.ended_at AS occurred_at
        FROM public.osce_sessions AS os
        JOIN public.session_evaluations AS se ON se.session_id = os.id
        JOIN public.evaluation_items AS ei ON ei.evaluation_id = se.id
        JOIN public.rubric_items AS ri ON ri.id = ei.rubric_item_id
        JOIN public.case_versions AS cv ON cv.id = os.case_version_id
        JOIN public.clinical_cases AS cc ON cc.id = cv.case_id
        WHERE os.status = 'completed'
          AND os.ended_at IS NOT NULL
          AND os.ended_at >= CURRENT_TIMESTAMP - make_interval(days => %(days)s)
          AND (os.student_id = %(sid)s
               OR os.id IN (SELECT p.session_id
                            FROM public.osce_session_participants AS p
                            WHERE p.student_id = %(sid)s))
          AND ei.awarded_score < ei.max_score
          AND ei.rationale <> 'deferred'
        UNION ALL
        SELECT 'osce_probe' AS source,
               os.id AS session_id,
               cc.case_key,
               cc.prep_lesson_id,
               cc.specialty,
               q.domain AS section,
               q.question_key || ':' || (h.value ->> 'key') AS key,
               h.value ->> 'label' AS label,
               FALSE AS critical,
               EXISTS (
                   SELECT 1
                   FROM jsonb_array_elements(
                            CASE WHEN jsonb_typeof(spa.review_flags) = 'array'
                                 THEN spa.review_flags ELSE '[]'::jsonb END) AS f
                   WHERE f ->> 'key' = h.value ->> 'key'
               ) AS flagged,
               spa.created_at AS occurred_at
        FROM public.session_probe_answers AS spa
        JOIN public.case_probe_questions AS q ON q.id = spa.question_id
        JOIN public.osce_sessions AS os ON os.id = spa.session_id
        JOIN public.case_versions AS cv ON cv.id = os.case_version_id
        JOIN public.clinical_cases AS cc ON cc.id = cv.case_id
        CROSS JOIN LATERAL jsonb_array_elements(
            CASE WHEN jsonb_typeof(spa.hits) = 'array'
                 THEN spa.hits ELSE '[]'::jsonb END) AS h
        WHERE spa.student_id = %(sid)s
          AND spa.created_at >= CURRENT_TIMESTAMP - make_interval(days => %(days)s)
          AND COALESCE((h.value ->> 'hit')::boolean, FALSE) = FALSE
          AND COALESCE(h.value ->> 'key', '') <> ''
    ) AS q
    ORDER BY occurred_at DESC, session_id, source, key
    LIMIT %(limit)s;
"""


def get_weak_areas(student_id, days=WEAK_AREAS_DEFAULT_DAYS):
    if not isinstance(days, int) or days < 1 or days > WEAK_AREAS_MAX_DAYS:
        raise HTTPException(
            status_code=422,
            detail=f"days must be between 1 and {WEAK_AREAS_MAX_DAYS}.",
        )
    with get_connection() as connection:
        rows = connection.execute(
            _WEAK_AREAS_SQL,
            {"sid": student_id, "days": days, "limit": WEAK_AREAS_MAX_ROWS + 1},
        ).fetchall()
    truncated = len(rows) > WEAK_AREAS_MAX_ROWS
    items = [
        {
            "source": r["source"],
            "session_id": r["session_id"],
            "case_key": r["case_key"],
            "prep_lesson_id": r["prep_lesson_id"],
            "specialty": r["specialty"],
            "section": r["section"],
            "key": r["key"],
            "label": r["label"],
            # False for every row while critical items are off (OSCE_CRITICAL_ITEMS).
            "critical": bool(r["critical"]) and settings.osce_critical_items,
            "flagged": bool(r["flagged"]),
            "occurred_at": r["occurred_at"],
        }
        for r in rows[:WEAK_AREAS_MAX_ROWS]
    ]
    return {"days": days, "items": items, "truncated": truncated}
