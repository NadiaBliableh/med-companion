"""scripts/set_lesson_suggested_year.py: lessons.suggested_year from the spiral curriculum.

Runs only on the separate test database (MED_TEST_DB, default "med_companion_test"),
inside one transaction that is rolled back at the end. Skips if it cannot connect.

    .\\.venv\\Scripts\\python.exe tests\\test_lesson_suggested_year.py
"""

import json
import os
import sys
from contextlib import contextmanager
from pathlib import Path

import psycopg
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from app.config import settings  # noqa: E402
from scripts import set_lesson_suggested_year as script  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SPIRAL = Path(__file__).resolve().parents[2] / "mobile" / "assets" / "curriculum" / "spiral.json"

_results = []


def check(name, fn):
    try:
        fn()
        _results.append((True, name))
        print(f"PASS {name}")
    except AssertionError as e:
        _results.append((False, name))
        print(f"FAIL {name}: {e}")


def _connect():
    return psycopg.connect(
        host=settings.db_host,
        port=settings.db_port,
        dbname=TEST_DB,
        user=settings.db_user,
        password=settings.db_password.get_secret_value(),
        autocommit=False,
        row_factory=dict_row,
    )


@contextmanager
def _script_on(conn):
    """The script sees the test transaction (nothing is committed)."""
    original = script.get_connection

    @contextmanager
    def _same():
        yield conn

    script.get_connection = _same
    try:
        yield
    finally:
        script.get_connection = original


def _spiral_lesson_years():
    data = json.loads(SPIRAL.read_text(encoding="utf-8"))
    years = {}
    for year in data["years"]:
        n = int(year["id"][1:])
        for subject in year["subjects"]:
            for link in subject.get("links", []):
                if link["kind"] == "lesson":
                    years.setdefault(link["lesson_key"], set()).add(n)
    return years


def test_mapping_matches_spiral():
    years = _spiral_lesson_years()
    assert years, "spiral.json links no server lesson"
    for key, ys in years.items():
        assert len(ys) == 1, f"{key} is linked from more than one year: {sorted(ys)}"
    assert {k: ys.pop() for k, ys in years.items()} == script.SUGGESTED_YEAR


def test_only_suggested_year_changes_and_idempotent():
    keys = {"zz_year_a": 2, "zz_year_b": 2, "zz_year_c": 3}
    conn = _connect()
    try:
        sid = conn.execute(
            "INSERT INTO public.subjects (name_ar, name_en) VALUES ('م', 'ZZ Year Subject') RETURNING id"
        ).fetchone()["id"]
        tid = conn.execute(
            "INSERT INTO public.topics (subject_id, name_ar, name_en, display_order) "
            "VALUES (%s, 'م', 'ZZ Year Topic', 1) RETURNING id",
            (sid,),
        ).fetchone()["id"]
        for i, (key, preset) in enumerate(
            [("zz_year_a", None), ("zz_year_b", 2), ("zz_year_c", 5), ("zz_year_other", None)], 1
        ):
            conn.execute(
                "INSERT INTO public.lessons (topic_id, title_ar, title_en, summary, display_order, "
                "status, lesson_key, suggested_year) VALUES (%s, 'د', %s, 's', %s, 'published', %s, %s)",
                (tid, f"ZZ {key}", i, key, preset),
            )
        before = {
            r["lesson_key"]: dict(r)
            for r in conn.execute("SELECT * FROM public.lessons WHERE topic_id = %s", (tid,)).fetchall()
        }

        with _script_on(conn):
            updated, unchanged, missing = script.set_suggested_years({**keys, "zz_not_here": 4})
            assert sorted(updated) == ["zz_year_a", "zz_year_c"], updated
            assert unchanged == ["zz_year_b"], unchanged
            assert missing == ["zz_not_here"], missing

            again = script.set_suggested_years(keys)
            assert again == ([], ["zz_year_a", "zz_year_b", "zz_year_c"], []), again

            # the real mapping runs cleanly on whatever the test database holds
            script.set_suggested_years()

        after = {
            r["lesson_key"]: dict(r)
            for r in conn.execute("SELECT * FROM public.lessons WHERE topic_id = %s", (tid,)).fetchall()
        }
        for key, row in after.items():
            expected = dict(before[key])
            if key in keys:
                expected["suggested_year"] = keys[key]
            assert row == expected, f"{key}: only suggested_year may change"
        assert after["zz_year_other"]["suggested_year"] is None
    finally:
        conn.rollback()
        conn.close()


def test_bad_year_rejected():
    for bad in (0, 7, "2", None):
        try:
            script.set_suggested_years({"zz": bad})
        except ValueError:
            continue
        raise AssertionError(f"{bad!r} accepted")


def run():
    check("mapping matches spiral.json", test_mapping_matches_spiral)
    check("bad year rejected", test_bad_year_rejected)
    try:
        _connect().close()
    except psycopg.OperationalError as e:
        print(f"SKIP database checks: cannot connect to {TEST_DB} ({e.__class__.__name__})")
    else:
        check("only suggested_year changes, idempotent", test_only_suggested_year_changes_and_idempotent)
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
