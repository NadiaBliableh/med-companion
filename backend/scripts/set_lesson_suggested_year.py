"""Idempotently fill public.lessons.suggested_year for the existing Learn lessons.

The year comes from the spiral curriculum (mobile/assets/curriculum/spiral.json):
each lesson below is linked from a Year 2 subject there
(Anatomy (Thorax, Abdomen, Pelvis) and Physiology (1)). A backend test checks that
this table and spiral.json agree.

Only the suggested_year column is written, and only for rows whose value differs.
Lessons are matched by their stable lesson_key (migration 015), never by title or id.
No other lesson field, block, source or learner record is touched.

Run only against med_companion_test, or against the local development database
after a pg_dump backup:
    .\\.venv\\Scripts\\python.exe scripts\\set_lesson_suggested_year.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from app.database import get_connection  # noqa: E402


# lesson_key -> year (1..6), as linked in spiral.json
SUGGESTED_YEAR = {
    "cv_heart_chambers": 2,
    "cv_valves_great_vessels": 2,
    "cv_blood_flow": 2,
    "cv_cardiac_cycle": 2,
    "cv_conduction_system": 2,
}


def set_suggested_years(mapping=None):
    """Returns (updated, unchanged, missing) lesson_key lists."""
    mapping = SUGGESTED_YEAR if mapping is None else mapping
    for key, year in mapping.items():
        if not isinstance(year, int) or not 1 <= year <= 6:
            raise ValueError(f"{key}: suggested_year must be 1..6, got {year!r}")

    updated, unchanged, missing = [], [], []
    with get_connection() as conn:
        for key, year in mapping.items():
            row = conn.execute(
                "SELECT id FROM public.lessons WHERE lesson_key = %s", (key,)
            ).fetchone()
            if row is None:
                missing.append(key)
                continue
            changed = conn.execute(
                "UPDATE public.lessons SET suggested_year = %s "
                "WHERE lesson_key = %s AND suggested_year IS DISTINCT FROM %s "
                "RETURNING id",
                (year, key, year),
            ).fetchone()
            (updated if changed else unchanged).append(key)
    return updated, unchanged, missing


if __name__ == "__main__":
    updated, unchanged, missing = set_suggested_years()
    print(f"updated:   {len(updated)} {updated}")
    print(f"unchanged: {len(unchanged)} {unchanged}")
    if missing:
        print(f"missing (not in this database, skipped): {missing}")
