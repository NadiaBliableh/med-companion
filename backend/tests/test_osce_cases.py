"""اختبارات ملفات الحالات (seeds/*.json): الفحص الآلي + الزرع.

الجزء الأول نقيّ (بدون قاعدة بيانات): كل ملف حالة ينجح في validate_case،
والأخطاء المقصودة تُكتشف. الجزء الثاني على قاعدة الاختبار المنفصلة فقط
(med_companion_test) داخل معاملة تُلغى في النهاية: زرع الحالات الجديدة لا
يغيّر صفوف أبو أحمد.
التشغيل:  .\\.venv\\Scripts\\python.exe tests\\test_osce_cases.py
"""

import copy
import glob
import json
import os
import sys
import tempfile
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
from seeds.validate_case import (EVIDENCE_TYPES, SECTIONS,  # noqa: E402
                                 validate_case)

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEEDS_DIR = os.path.dirname(seed_mod.DEFAULT_SEED)
ABU_AHMAD = seed_mod.DEFAULT_SEED
NEW_FILES = ["abu_jihad_copd.json", "um_omar_ugib.json", "dana_anaphylaxis.json"]
_results = []

# المتوقَّع لكل حالة: الأفاتار، العلامات الظاهرة، والبنود الحرجة.
EXPECTED = {
    "abu_ahmad_stemi.json": {
        "avatar": "male_mid",
        "signs": [("pallor", "moderate"), ("sweating", "moderate")],
    },
    "abu_jihad_copd.json": {
        "avatar": "male_mid",
        "signs": [("cyanosis", "mild")],
        "critical": {"sf_controlled_oxygen"},
    },
    "um_omar_ugib.json": {
        "avatar": "female_old",
        "signs": [("pallor", "severe"), ("sweating", "moderate")],
        "critical": {"sf_two_iv_lines", "sf_iv_fluids", "sf_glasgow_blatchford"},
    },
    "dana_anaphylaxis.json": {
        "avatar": "female_young",
        "signs": [("erythema", "moderate")],
        "critical": {"sf_adrenaline_im", "sf_adrenaline_immediate",
                     "sf_adrenaline_before_investigations"},
    },
}


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")


def _load(name):
    with open(os.path.join(SEEDS_DIR, name), "r", encoding="utf-8") as f:
        return json.load(f)


def _rule(data, key):
    return next(r for r in data["rubric"] if r["criterion_key"] == key)


# --------------------------- الجزء النقيّ ---------------------------
def run_pure():
    files = sorted(os.path.basename(p)
                   for p in glob.glob(os.path.join(SEEDS_DIR, "*.json")))
    check("the four case files exist",
          set(EXPECTED) <= set(files), files)

    for name in files:
        data = _load(name)
        errors = validate_case(data)
        check(f"{name}: valid", not errors, errors[:5])
        types = {r["evidence_type"] for r in data["rubric"]}
        check(f"{name}: all seven rule types", types == EVIDENCE_TYPES,
              EVIDENCE_TYPES - types)
        sections = {r["section"] for r in data["rubric"]}
        check(f"{name}: all seven sections", sections == SECTIONS,
              SECTIONS - sections)
        exp = EXPECTED.get(name)
        if not exp:
            continue
        s = data["version"]["avatar_settings"]
        check(f"{name}: avatar {exp['avatar']}", s.get("avatar") == exp["avatar"],
              s.get("avatar"))
        got = [(x["type"], x["severity"]) for x in s.get("signs", [])]
        check(f"{name}: signs", got == exp["signs"], got)
        if "critical" in exp:
            crit = {r["criterion_key"] for r in data["rubric"] if r["is_critical"]}
            check(f"{name}: critical items", crit == exp["critical"], crit)

    # ---- الأخطاء المقصودة تُكتشف ----
    base = _load("dana_anaphylaxis.json")

    def broken(label, change, needle):
        data = copy.deepcopy(base)
        change(data)
        errors = validate_case(data)
        check(f"detects: {label}", any(needle in e for e in errors), errors[:3])

    broken("question rule -> missing fact",
           lambda d: _rule(d, "hx_trigger")["evidence_rule"]["facts"].append("nope"),
           "fact 'nope'")
    broken("action rule -> missing finding",
           lambda d: _rule(d, "inv_ecg")["evidence_rule"].update(findings=["nope"]),
           "finding 'nope'")
    broken("action rule -> missing intervention",
           lambda d: _rule(d, "sf_oxygen")["evidence_rule"].update(
               interventions=["nope"]),
           "intervention 'nope'")
    broken("timing rule -> missing intervention",
           lambda d: _rule(d, "sf_adrenaline_immediate")["evidence_rule"].update(
               intervention="nope"),
           "intervention 'nope'")
    broken("order rule -> missing finding in any_finding",
           lambda d: _rule(d, "sf_adrenaline_before_investigations")
           ["evidence_rule"]["then"]["any_finding"].append("nope"),
           "finding 'nope'")
    broken("absence rule -> missing intervention",
           lambda d: _rule(d, "sf_no_iv_adrenaline_bolus")["evidence_rule"].update(
               intervention="nope"),
           "intervention 'nope'")
    broken("removed finding still used by a rule",
           lambda d: d["findings"].pop(
               next(i for i, f in enumerate(d["findings"])
                    if f["finding_key"] == "mast_cell_tryptase")),
           "finding 'mast_cell_tryptase'")
    broken("submission rule -> unknown field",
           lambda d: _rule(d, "cr_dx_anaphylaxis")["evidence_rule"].update(
               field="nope"),
           "unknown submission field")
    broken("rule type differs from evidence_type",
           lambda d: _rule(d, "sf_oxygen").update(evidence_type="question"),
           "differs from evidence_type")
    broken("unknown sign type",
           lambda d: d["version"]["avatar_settings"]["signs"].append(
               {"type": "purple", "severity": "mild"}),
           "unknown sign type")
    broken("unknown severity",
           lambda d: d["version"]["avatar_settings"]["signs"][0].update(
               severity="huge"),
           "unknown severity")
    broken("two colour signs",
           lambda d: d["version"]["avatar_settings"]["signs"].append(
               {"type": "pallor", "severity": "mild"}),
           "only one colour sign")
    broken("dynamic_signs not a boolean",
           lambda d: d["version"]["avatar_settings"].update(dynamic_signs="yes"),
           "dynamic_signs must be")
    broken("avatar file missing",
           lambda d: d["version"]["avatar_settings"].update(avatar="nobody"),
           "nobody.glb")
    broken("missing opening line",
           lambda d: d["facts"].pop(
               next(i for i, f in enumerate(d["facts"])
                    if f["fact_key"] == "presenting_complaint")),
           "presenting_complaint")
    broken("fact category not allowed",
           lambda d: d["facts"][0].update(category="nope"),
           "category 'nope'")
    broken("duplicate key",
           lambda d: d["findings"].append(copy.deepcopy(d["findings"][0])),
           "duplicate finding_key")


# --------------------------- جزء قاعدة الاختبار ---------------------------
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


_TABLES = ("case_facts", "case_findings", "case_interventions", "rubric_items",
           "case_sources")


def _snapshot(conn, version_id):
    """كل صفوف نسخة حالة (كنص) للمقارنة قبل وبعد."""
    snap = {"version": str(conn.execute(
        "SELECT to_jsonb(v) AS j FROM public.case_versions AS v WHERE id=%s;",
        (version_id,)).fetchone()["j"])}
    for t in _TABLES:
        rows = conn.execute(
            f"SELECT to_jsonb(x) AS j FROM public.{t} AS x "
            f"WHERE case_version_id=%s ORDER BY id;", (version_id,)).fetchall()
        snap[t] = [str(r["j"]) for r in rows]
    return snap


def _counts(conn, version_id):
    return {t: conn.execute(
        f"SELECT count(*) AS n FROM public.{t} WHERE case_version_id=%s;",
        (version_id,)).fetchone()["n"] for t in _TABLES}


def run_db():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach '{TEST_DB}': {exc}"); return

    with ctx() as conn:
        ahmad_case, ahmad_ver = seed_mod.seed_case(ABU_AHMAD)
        before = _snapshot(conn, ahmad_ver)
        n_cases = conn.execute(
            "SELECT count(*) AS n FROM public.clinical_cases;").fetchone()["n"]

        ids = {}
        for name in NEW_FILES:
            ids[name] = seed_mod.seed_case(os.path.join(SEEDS_DIR, name))

        check("Abu Ahmad rows unchanged after seeding the new cases",
              _snapshot(conn, ahmad_ver) == before)
        check("new cases got their own case ids",
              len({c for c, _ in ids.values()} | {ahmad_case}) == 4, ids)

        listed = {c["title"]: c for c in osce.list_active_cases()}
        uid = _mk_student(conn, "cases")
        for name in NEW_FILES:
            data = _load(name)
            case_id, ver = ids[name]
            title = data["case"]["title"]
            check(f"{name}: listed by /osce/cases",
                  title in listed and listed[title]["id"] == case_id
                  and listed[title]["specialty"] == data["case"]["specialty"])
            want = {"case_facts": len(data["facts"]),
                    "case_findings": len(data["findings"]),
                    "case_interventions": len(data["interventions"]),
                    "rubric_items": len(data["rubric"]),
                    "case_sources": len(data["sources"])}
            got = _counts(conn, ver)
            check(f"{name}: row counts match the file", got == want, got)

            sess = osce.create_session(uid, case_id)
            p = sess["presentation"]
            exp = EXPECTED[name]
            check(f"{name}: session presentation has avatar + signs",
                  p.get("avatar") == exp["avatar"]
                  and [(s["type"], s["severity"]) for s in p.get("signs", [])]
                  == exp["signs"], p)

        # الافتراضي: العلامات ثابتة، والعلاج لا يغيّرها (باقي الأثر يعمل)
        dana_case, dana_ver = ids["dana_anaphylaxis.json"]
        sess = osce.create_session(uid, dana_case)
        a = osce.post_action(sess["session_id"], uid, "intervention",
                             "adrenaline_im")
        check("Dana: signs stay fixed after adrenaline (default)",
              a["presentation"].get("signs")
              == [{"type": "erythema", "severity": "moderate"}],
              a.get("presentation"))
        check("Dana: the rest of the effect still applies (respiratory rate)",
              a["presentation"].get("respiratory_rate") == 22,
              a.get("presentation"))
        st = osce.get_session_state(sess["session_id"], uid) \
            if hasattr(osce, "get_session_state") else None
        if st is not None:
            check("Dana: state also keeps the fixed signs",
                  st["presentation"].get("signs")
                  == [{"type": "erythema", "severity": "moderate"}])
        jihad_case, jihad_ver = ids["abu_jihad_copd.json"]
        sess = osce.create_session(uid, jihad_case)
        a = osce.post_action(sess["session_id"], uid, "intervention",
                             "oxygen_controlled")
        check("Abu Jihad: cyanosis stays after oxygen (default)",
              a["presentation"].get("signs")
              == [{"type": "cyanosis", "severity": "mild"}], a.get("presentation"))

        # مع dynamic_signs = true (داخل المعاملة فقط): العلاج يغيّر العلامات
        conn.execute(
            "UPDATE public.case_versions SET avatar_settings = "
            "avatar_settings || '{\"dynamic_signs\": true}'::jsonb "
            "WHERE id IN (%s, %s);", (dana_ver, jihad_ver))
        sess = osce.create_session(uid, dana_case)
        a = osce.post_action(sess["session_id"], uid, "intervention",
                             "adrenaline_im")
        check("Dana + dynamic_signs: adrenaline -> erythema mild",
              a["presentation"].get("signs")
              == [{"type": "erythema", "severity": "mild"}], a.get("presentation"))
        sess = osce.create_session(uid, jihad_case)
        a = osce.post_action(sess["session_id"], uid, "intervention",
                             "oxygen_controlled")
        check("Abu Jihad + dynamic_signs: cyanosis clears",
              a["presentation"].get("signs") == [], a.get("presentation"))

        # الزرع مرّة ثانية لا يكرّر شيئًا
        counts_1 = {n: _counts(conn, v) for n, (_, v) in ids.items()}
        for name in NEW_FILES:
            again = seed_mod.seed_case(os.path.join(SEEDS_DIR, name))
            check(f"{name}: re-seed keeps the same ids", again == ids[name], again)
        check("re-seed does not duplicate rows",
              {n: _counts(conn, v) for n, (_, v) in ids.items()} == counts_1)
        check("exactly three cases were added",
              conn.execute("SELECT count(*) AS n FROM public.clinical_cases;")
              .fetchone()["n"] == n_cases + 3)
        check("Abu Ahmad rows still unchanged",
              _snapshot(conn, ahmad_ver) == before)

        # ملف فيه خطأ لا يُزرع
        bad = _load("dana_anaphylaxis.json")
        bad["case"]["title"] = "Broken case (test)"
        _rule(bad, "sf_adrenaline_im")["evidence_rule"]["interventions"] = ["nope"]
        fd, path = tempfile.mkstemp(suffix=".json")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(bad, f, ensure_ascii=False)
            try:
                seed_mod.seed_case(path)
                refused = False
            except ValueError:
                refused = True
        finally:
            os.remove(path)
        check("invalid file is refused", refused)
        check("invalid file wrote nothing", conn.execute(
            "SELECT count(*) AS n FROM public.clinical_cases WHERE title=%s;",
            (bad["case"]["title"],)).fetchone()["n"] == 0)


def run():
    run_pure()
    run_db()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
