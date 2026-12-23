"""List the Post-Encounter Probe key points students flagged "said it in other words".

Read only (the transaction is READ ONLY): for a later, by-hand review of new synonyms
in the case files. Prints no student names or emails, only the answer text.

Run (from backend/):
    .\\.venv\\Scripts\\python.exe -m scripts.list_probe_flags
    .\\.venv\\Scripts\\python.exe -m scripts.list_probe_flags --case abu_ahmad_stemi --json
Database: the one in backend .env (DB_NAME), or --db NAME.
"""

import argparse
import json
import sys

import psycopg
from psycopg.rows import dict_row

from app.config import settings

QUERY = """
SELECT c.case_key, q.question_key, f.value ->> 'key' AS key_point,
       (SELECT h ->> 'label' FROM jsonb_array_elements(a.hits) AS h
         WHERE h ->> 'key' = f.value ->> 'key' LIMIT 1) AS label,
       f.value ->> 'text' AS answer_text,
       f.value ->> 'flagged_at' AS flagged_at,
       a.session_id
FROM public.session_probe_answers AS a
JOIN public.case_probe_questions AS q ON q.id = a.question_id
JOIN public.case_versions AS v ON v.id = q.case_version_id
JOIN public.clinical_cases AS c ON c.id = v.case_id
CROSS JOIN LATERAL jsonb_array_elements(a.review_flags) AS f(value)
WHERE %(case)s::text IS NULL OR c.case_key = %(case)s::text
ORDER BY c.case_key, q.question_key, key_point, flagged_at;
"""


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--case", help="case_key (seed file name), e.g. abu_ahmad_stemi")
    ap.add_argument("--db", help="database name (default: DB_NAME from .env)")
    ap.add_argument("--json", action="store_true", help="print JSON lines")
    args = ap.parse_args(argv)
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:  # noqa: BLE001
        pass
    with psycopg.connect(host=settings.db_host, port=settings.db_port,
                         dbname=args.db or settings.db_name, user=settings.db_user,
                         password=settings.db_password.get_secret_value(),
                         row_factory=dict_row) as conn:
        conn.execute("SET TRANSACTION READ ONLY;")
        rows = conn.execute(QUERY, {"case": args.case}).fetchall()
    for r in rows:
        if args.json:
            print(json.dumps(r, ensure_ascii=False, default=str))
        else:
            print(f"{r['case_key']} | {r['question_key']} | {r['key_point']} "
                  f"({r['label'] or '-'}) | {r['flagged_at']} | session {r['session_id']}")
            print(f"    {r['answer_text']}")
    print(f"-- {len(rows)} flagged key point(s)", file=sys.stderr)


if __name__ == "__main__":
    main()
