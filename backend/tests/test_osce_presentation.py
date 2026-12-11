"""اختبارات عرض المريض (avatar presentation) وتأثير العلاجات عليه.

قاعدة الاختبار المنفصلة فقط. شرط مسبق: migrations 005–007 محمّلة.
التشغيل:  .\\.venv\\Scripts\\python.exe tests\\test_osce_presentation.py
"""

import os
import sys
from contextlib import contextmanager

import psycopg
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import service as osce  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED
_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")


def _connect():
    return psycopg.connect(host=settings.db_host, port=settings.db_port,
        dbname=TEST_DB, user=settings.db_user,
        password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)


@contextmanager
def ctx():
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn
    s_o, o_o = seed_mod.get_connection, osce.get_connection
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    try:
        yield conn
    finally:
        seed_mod.get_connection = s_o
        osce.get_connection = o_o
        conn.rollback(); conn.close()


def _mk_student(conn, name):
    uid = conn.execute(
        "INSERT INTO public.users (full_name,email,password_hash,role) "
        "VALUES (%s,%s,'x','student') RETURNING id;",
        (name, f"{name}@test.local")).fetchone()["id"]
    conn.execute("INSERT INTO public.student_profiles (user_id,university,"
                 "study_year,preferred_language) VALUES (%s,'U','year_4','ar');", (uid,))
    return uid


def _case_id(conn):
    seed_mod.seed_case(SEED_FILE)
    return conn.execute("SELECT id FROM public.clinical_cases "
        "WHERE title='Chest pain – Anterior STEMI';").fetchone()["id"]


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}"); return

    with ctx() as conn:
        uid = _mk_student(conn, "pres")
        sess = osce.create_session(uid, _case_id(conn))
        p = sess["presentation"]
        check("create_session returns presentation", isinstance(p, dict) and p, p)
        check("base pain_level = 5", p.get("pain_level") == 5, p.get("pain_level"))
        check("base sweating/pallor/anxiety true",
              p.get("sweating") and p.get("pallor") and p.get("anxiety"), p)
        check("base respiratory_rate 20 + hand_on_chest",
              p.get("respiratory_rate") == 20 and p.get("hand_on_chest") is True, p)

        sid = sess["session_id"]
        g = osce.post_action(sid, uid, "intervention", "gtn_sublingual")
        check("GTN -> pain_level 4",
              g["presentation"].get("pain_level") == 4, g.get("presentation"))
        check("GTN keeps other signs (sweating still true)",
              g["presentation"].get("sweating") is True, g.get("presentation"))

        m = osce.post_action(sid, uid, "intervention", "morphine_iv_antiemetic")
        check("morphine -> pain_level 2 (latest wins)",
              m["presentation"].get("pain_level") == 2, m.get("presentation"))

        dup = osce.post_action(sid, uid, "intervention", "morphine_iv_antiemetic")
        check("already_given still returns current presentation (pain 2)",
              dup["status"] == "already_given"
              and dup["presentation"].get("pain_level") == 2, dup)

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
