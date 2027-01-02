"""اختبارات محطة OSCE (migration 005 + seeds/seed_case.py).

تعمل على **قاعدة اختبار منفصلة فقط** (لا تلمس القاعدة الفعلية إطلاقًا):
اسمها من المتغيّر البيئي MED_TEST_DB، وافتراضيًا "med_companion_test".
إن تعذّر الاتصال بها تُتخطّى الاختبارات.

شرط مسبق لمرة واحدة: حمِّل المخطط ثم migration 005 على قاعدة الاختبار:
    sql/000_med_companion_full_schema.sql
    sql/002_focus_sessions_and_saved_lessons.sql
    sql/005_osce_station.sql

كل اختبار يزرع بياناته داخل معاملة واحدة تُتراجَع في النهاية (rollback)،
فلا يبقى أي أثر على القاعدة.

التشغيل (pytest غير مثبّت):
    $env:DB_NAME="med_companion_test"; .\\.venv\\Scripts\\python.exe tests\\test_osce_station.py
"""

import os
import sys
from contextlib import contextmanager

import psycopg
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from app.config import settings  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEED_FILE = seed_mod.DEFAULT_SEED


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
def seeded_tx():
    """معاملة على قاعدة الاختبار، يراها seed_case، وتتراجع في النهاية."""
    conn = _connect()
    original = seed_mod.get_connection

    @contextmanager
    def _shared():
        yield conn

    seed_mod.get_connection = _shared
    try:
        yield conn
    finally:
        seed_mod.get_connection = original
        conn.rollback()
        conn.close()


_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if extra else "")
    return bool(cond)


def _counts(conn, vid):
    def n(tbl, col="case_version_id"):
        # بنود التقييم المتقاعدة (retired_at، migration 014) لا تُحسب
        extra = " AND retired_at IS NULL" if tbl == "rubric_items" else ""
        return conn.execute(
            f"SELECT count(*) AS c FROM public.{tbl} WHERE {col}=%s{extra};", (vid,)
        ).fetchone()["c"]
    return {
        "facts": n("case_facts"),
        # البنود المسحوبة (finding_type='other') لا تُحسب: ليست من الملف.
        "findings": conn.execute(
            "SELECT count(*) AS c FROM public.case_findings "
            "WHERE case_version_id=%s AND finding_type <> 'other';",
            (vid,)).fetchone()["c"],
        "interventions": n("case_interventions"),
        "rubric": n("rubric_items"),
        "sources": n("case_sources"),
    }


# ------------------------------ الاختبارات ------------------------------


def test_seed_twice_no_duplicates():
    """(1) زرع الحالة مرّتين: الأعداد ثابتة وتطابق أطوال قوائم JSON."""
    import json
    with open(SEED_FILE, encoding="utf-8") as f:
        data = json.load(f)
    # الأعداد المتوقّعة لحالة أبو أحمد (STEMI) حسب المواصفة.
    expected = {"facts": 68, "findings": 22, "interventions": 7,
                "rubric": 45, "sources": 12}
    json_lengths = {k: len(data.get(k, [])) for k in expected}

    with seeded_tx() as conn:
        cid1, vid1 = seed_mod.seed_case(SEED_FILE)
        counts1 = _counts(conn, vid1)
        cid2, vid2 = seed_mod.seed_case(SEED_FILE)  # إعادة تشغيل
        counts2 = _counts(conn, vid2)

        cases = conn.execute(
            "SELECT count(*) AS c FROM public.clinical_cases WHERE title=%s;",
            (data["case"]["title"],)).fetchone()["c"]
        agg = conn.execute(
            "SELECT COALESCE(SUM(max_score),0) AS s, "
            "COUNT(*) FILTER (WHERE is_critical) AS crit "
            "FROM public.rubric_items WHERE case_version_id=%s "
            "AND retired_at IS NULL;",
            (vid1,)).fetchone()

        check("same case/version ids on re-run",
              cid1 == cid2 and vid1 == vid2, (cid1, vid1, cid2, vid2))
        check("exactly one clinical_cases row after two runs", cases == 1, cases)
        check("JSON list lengths equal expected", json_lengths == expected,
              (json_lengths, expected))
        check("seeded counts equal expected (68/22/7/45/12)",
              counts1 == expected, (counts1, expected))
        check("rubric sum(max_score) = 56", int(agg["s"]) == 56, agg["s"])
        check("rubric is_critical = 7", agg["crit"] == 7, agg["crit"])
        check("re-run does not duplicate any child rows", counts2 == counts1,
              (counts1, counts2))


def test_removed_findings_are_retired():
    """بند حُذف من الملف: يُحذف من القاعدة إن لم يُستعمل، ويُخفى إن استُعمل."""
    with seeded_tx() as conn:
        _, vid = seed_mod.seed_case(SEED_FILE)

        def add(key):
            return conn.execute(
                "INSERT INTO public.case_findings (case_version_id, "
                "finding_key, finding_type, finding_name, result_text) "
                "VALUES (%s,%s,'physical_exam',%s,'x') "
                "ON CONFLICT (case_version_id, finding_key) DO UPDATE SET "
                "finding_type='physical_exam' RETURNING id;",
                (vid, key, key)).fetchone()["id"]

        def row(fid):
            return conn.execute(
                "SELECT finding_type FROM public.case_findings WHERE id=%s;",
                (fid,)).fetchone()

        unused = add("zz_old_unused")
        used = add("zz_old_used")
        uid = conn.execute(
            "SELECT user_id AS id FROM public.student_profiles "
            "ORDER BY user_id LIMIT 1;").fetchone()
        sid = None
        if uid:
            sid = conn.execute(
                "INSERT INTO public.osce_sessions (student_id, "
                "case_version_id) VALUES (%s,%s) RETURNING id;",
                (uid["id"], vid)).fetchone()["id"]
            conn.execute(
                "INSERT INTO public.session_actions (session_id, "
                "case_version_id, action_type, finding_id) "
                "VALUES (%s,%s,'finding_requested',%s);", (sid, vid, used))
        seed_mod.seed_case(SEED_FILE)
        check("unused finding missing from the file is deleted",
              row(unused) is None, row(unused))
        if sid:
            r = row(used)
            check("used finding missing from the file is kept as 'other'",
                  r is not None and r["finding_type"] == "other", r)
        kept = conn.execute(
            "SELECT count(*) AS c FROM public.case_findings "
            "WHERE case_version_id=%s AND finding_key='general_inspection' "
            "AND finding_type='physical_exam';", (vid,)).fetchone()["c"]
        check("findings still in the file are untouched", kept == 1, kept)
        gone = conn.execute(
            "SELECT count(*) AS c FROM public.case_findings "
            "WHERE case_version_id=%s AND finding_type='physical_exam' "
            "AND finding_key IN ('heart_auscultation','lung_auscultation');",
            (vid,)).fetchone()["c"]
        check("no text auscultation findings left in the Exam tab",
              gone == 0, gone)


def test_removed_rubric_items_are_retired():
    """بند تقييم حُذف من الملف: يُحذف إن لم يُقيَّم به أحد، ويتقاعد (retired_at) إن
    أشار إليه تقييم قديم؛ وفي الحالتين لا يظهر في التقييم المباشر (migration 014)."""
    with seeded_tx() as conn:
        _, vid = seed_mod.seed_case(SEED_FILE)

        def add(key):
            return conn.execute(
                "INSERT INTO public.rubric_items (case_version_id, criterion_key, "
                "section, criterion_text, scoring_guidance, max_score, is_critical, "
                "evidence_type, evidence_rule) VALUES (%s,%s,'safety',%s,'x',1,false,"
                "'timing','{\"type\":\"timing\",\"finding\":\"ecg_12_lead\","
                "\"within_seconds\":60}') RETURNING id;", (vid, key, key)).fetchone()["id"]

        def row(rid):
            return conn.execute(
                "SELECT retired_at FROM public.rubric_items WHERE id=%s;",
                (rid,)).fetchone()

        unused = add("zz_old_timing_unused")
        used = add("zz_old_timing_used")
        uid = conn.execute(
            "SELECT user_id AS id FROM public.student_profiles "
            "ORDER BY user_id LIMIT 1;").fetchone()
        sid = None
        if uid:
            sid = conn.execute(
                "INSERT INTO public.osce_sessions (student_id, case_version_id) "
                "VALUES (%s,%s) RETURNING id;", (uid["id"], vid)).fetchone()["id"]
            ev = conn.execute(
                "INSERT INTO public.session_evaluations (session_id, case_version_id, "
                "evaluation_method, evaluator_version, overall_feedback) "
                "VALUES (%s,%s,'rules','test','x') RETURNING id;",
                (sid, vid)).fetchone()["id"]
            conn.execute(
                "INSERT INTO public.evaluation_items (evaluation_id, session_id, "
                "case_version_id, rubric_item_id, max_score, awarded_score, rationale) "
                "VALUES (%s,%s,%s,%s,1,0,'lost');", (ev, sid, vid, used))
        seed_mod.seed_case(SEED_FILE)
        check("unused rubric item missing from the file is deleted",
              row(unused) is None, row(unused))
        if sid:
            r = row(used)
            check("rubric item with old evaluations is retired, not deleted",
                  r is not None and r["retired_at"] is not None, r)
            from app.osce import service as osce  # noqa: PLC0415

            @contextmanager
            def _same_conn():  # التقييم المباشر على نفس معاملة الاختبار (test DB)
                yield conn
            orig = osce.get_connection
            osce.get_connection = _same_conn
            try:
                live = {i["key"] for s in osce.get_live_score(sid, uid["id"])["sections"]
                        for i in s["items"]}
            finally:
                osce.get_connection = orig
            check("retired item is not in the live score",
                  "zz_old_timing_used" not in live and "sf_aspirin_300" in live, live)
        active = conn.execute(
            "SELECT count(*) AS c FROM public.rubric_items WHERE case_version_id=%s "
            "AND retired_at IS NULL;", (vid,)).fetchone()["c"]
        check("active rubric items = the file (45)", active == 45, active)


def test_new_columns_seeded():
    """(2) الأعمدة الجديدة (005 + 006) تُزرع بالقيم الصحيحة."""
    with seeded_tx() as conn:
        _, vid = seed_mod.seed_case(SEED_FILE)
        r = conn.execute(
            "SELECT evidence_type, evidence_rule FROM public.rubric_items "
            "WHERE case_version_id=%s AND criterion_key='sf_aspirin_300';",
            (vid,)).fetchone()
        check("rubric_items.evidence_type seeded ('action')",
              r["evidence_type"] == "action", r["evidence_type"])
        check("rubric_items.evidence_rule is a JSON object",
              isinstance(r["evidence_rule"], dict), r["evidence_rule"])

        f = conn.execute(
            "SELECT result_delay_seconds FROM public.case_findings "
            "WHERE case_version_id=%s AND finding_key='hs_troponin_0h';",
            (vid,)).fetchone()
        # تأخير النتائج أُزيل قصدًا من الحالة (كل النتائج فورية)، وحلّت محلّه
        # قاعدة الترتيب sf_no_wait_troponin (طلب PPCI قبل فتح التروبونين المكرّر؛
        # قرار 2026-12-16: لا درجات على الوقت).
        check("case_findings.result_delay_seconds seeded (0, immediate)",
              f["result_delay_seconds"] == 0, f["result_delay_seconds"])
        delayed = conn.execute(
            "SELECT COUNT(*) AS n FROM public.case_findings "
            "WHERE case_version_id=%s AND result_delay_seconds <> 0;",
            (vid,)).fetchone()["n"]
        check("no finding in the case has a result delay", delayed == 0, delayed)
        t = conn.execute(
            "SELECT evidence_type, evidence_rule, is_critical "
            "FROM public.rubric_items WHERE case_version_id=%s "
            "AND criterion_key='sf_no_wait_troponin';", (vid,)).fetchone()
        rule = (t or {}).get("evidence_rule") or {}
        check("sf_no_wait_troponin is a critical order rule",
              t is not None and t["evidence_type"] == "order"
              and t["is_critical"], t)
        check("sf_no_wait_troponin: PPCI call before the repeat troponin is viewed",
              rule.get("first") == {"intervention": "call_cardiology_ppci"}
              and rule.get("then") == {"viewed": "hs_troponin_repeat"}
              and rule.get("then_optional") is True, rule)

        # 006: pass_mark و scoring_guidance الاختيارية
        v = conn.execute(
            "SELECT pass_mark FROM public.case_versions WHERE id=%s;",
            (vid,)).fetchone()
        check("case_versions.pass_mark seeded (34)", v["pass_mark"] == 34,
              v["pass_mark"])
        n_null = conn.execute(
            "SELECT COUNT(*) AS c FROM public.rubric_items "
            "WHERE case_version_id=%s AND scoring_guidance IS NULL;",
            (vid,)).fetchone()["c"]
        check("rubric scoring_guidance NULL allowed (42 rows)", n_null == 42,
              n_null)


def test_evidence_type_nullable():
    """(2b) evidence_type يقبل NULL (= لم يُضبَط بعد) مع بقاء CHECK على القيم."""
    with seeded_tx() as conn:
        _, vid = seed_mod.seed_case(SEED_FILE)

        # NULL مقبول
        rid = conn.execute(
            "INSERT INTO public.rubric_items (case_version_id, criterion_key, "
            "section, criterion_text, scoring_guidance, evidence_type) "
            "VALUES (%s,'unconfigured','history','نص','توجيه',NULL) "
            "RETURNING id;", (vid,)).fetchone()["id"]
        et = conn.execute(
            "SELECT evidence_type FROM public.rubric_items WHERE id=%s;",
            (rid,)).fetchone()["evidence_type"]
        check("evidence_type NULL allowed (not configured)", et is None, et)

        # قيمة غير مسموحة ما زالت مرفوضة
        raised = False
        try:
            with conn.transaction():
                conn.execute(
                    "INSERT INTO public.rubric_items (case_version_id, "
                    "criterion_key, section, criterion_text, scoring_guidance, "
                    "evidence_type) VALUES (%s,'bad','history','x','y','bogus');",
                    (vid,))
        except psycopg.errors.CheckViolation:
            raised = True
        check("invalid evidence_type still rejected", raised)


def test_submission_fields_match_columns():
    """(2c) كل حقل submission موجود كعمود في osce_sessions + توجيه كل معيار."""
    with seeded_tx() as conn:
        _, vid = seed_mod.seed_case(SEED_FILE)

        cols = {r["column_name"] for r in conn.execute(
            "SELECT column_name FROM information_schema.columns "
            "WHERE table_schema='public' AND table_name='osce_sessions';"
        ).fetchall()}

        rows = conn.execute(
            "SELECT criterion_key, evidence_rule FROM public.rubric_items "
            "WHERE case_version_id=%s AND evidence_type='submission';",
            (vid,)).fetchall()
        fields = {r["criterion_key"]: r["evidence_rule"]["field"] for r in rows}

        missing = {k: f for k, f in fields.items() if f not in cols}
        check("every submission field is an osce_sessions column",
              missing == {}, missing)

        expected = {
            "cr_dx_anterior_stemi": "proposed_diagnosis",
            "cr_ecg_anterior_ste": "diagnostic_reasoning",
            "cr_culprit_lad": "diagnostic_reasoning",
            "cr_ddx_life_threatening": "differential_diagnosis",
            "ot_secondary_prevention": "management_plan",
        }
        for key, col in expected.items():
            check(f"submission '{key}' reads {col}", fields.get(key) == col,
                  fields.get(key))


def test_action_type_and_coupling():
    """(3) قيم action_type الجديدة وقيد الاقتران مع case_intervention_id."""
    with seeded_tx() as conn:
        _, vid = seed_mod.seed_case(SEED_FILE)
        uid = conn.execute(
            "INSERT INTO public.users (full_name, email, password_hash, role) "
            "VALUES ('OSCE Student','osce.student@test.local','x','student') "
            "RETURNING id;").fetchone()["id"]
        conn.execute(
            "INSERT INTO public.student_profiles (user_id, university, "
            "study_year, preferred_language) VALUES (%s,'Test U','year_4','ar');",
            (uid,))
        sid = conn.execute(
            "INSERT INTO public.osce_sessions (student_id, case_version_id) "
            "VALUES (%s,%s) RETURNING id;", (uid, vid)).fetchone()["id"]
        med_iv = conn.execute(
            "SELECT id FROM public.case_interventions WHERE case_version_id=%s "
            "AND intervention_key='aspirin_300';", (vid,)).fetchone()["id"]
        esc_iv = conn.execute(
            "SELECT id FROM public.case_interventions WHERE case_version_id=%s "
            "AND intervention_key='call_cardiology_ppci';",
            (vid,)).fetchone()["id"]

        # intervention_given مع تدخّل صحيح: مقبول
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, case_intervention_id) VALUES (%s,%s,"
            "'intervention_given',%s);", (sid, vid, med_iv))
        check("intervention_given with intervention accepted", True)

        # escalation يشير إلى تدخّل فئته 'escalation': مقبول
        conn.execute(
            "INSERT INTO public.session_actions (session_id, case_version_id, "
            "action_type, case_intervention_id) VALUES (%s,%s,'escalation',%s);",
            (sid, vid, esc_iv))
        check("escalation with escalation-category intervention accepted", True)

        # escalation بدون أي تدخّل: مرفوض بقيد الاقتران (case_intervention_id NOT NULL)
        raised_esc_null = False
        try:
            with conn.transaction():
                conn.execute(
                    "INSERT INTO public.session_actions (session_id, "
                    "case_version_id, action_type) VALUES (%s,%s,'escalation');",
                    (sid, vid))
        except psycopg.errors.CheckViolation:
            raised_esc_null = True
        check("escalation without intervention rejected", raised_esc_null)

        # escalation يشير إلى تدخّل فئته ليست 'escalation': مرفوض بالـtrigger
        raised_esc_cat = False
        try:
            with conn.transaction():
                conn.execute(
                    "INSERT INTO public.session_actions (session_id, "
                    "case_version_id, action_type, case_intervention_id) "
                    "VALUES (%s,%s,'escalation',%s);", (sid, vid, med_iv))
        except psycopg.errors.CheckViolation:
            raised_esc_cat = True
        check("escalation pointing to non-escalation intervention rejected",
              raised_esc_cat)

        # intervention_given بدون تدخّل: مرفوض بقيد الاقتران
        raised = False
        try:
            with conn.transaction():
                conn.execute(
                    "INSERT INTO public.session_actions (session_id, "
                    "case_version_id, action_type) VALUES (%s,%s,"
                    "'intervention_given');", (sid, vid))
        except psycopg.errors.CheckViolation:
            raised = True
        check("intervention_given without intervention rejected", raised)

        # قيمة action_type غير معروفة: مرفوضة
        raised2 = False
        try:
            with conn.transaction():
                conn.execute(
                    "INSERT INTO public.session_actions (session_id, "
                    "case_version_id, action_type) VALUES (%s,%s,'bogus');",
                    (sid, vid))
        except psycopg.errors.CheckViolation:
            raised2 = True
        check("unknown action_type rejected", raised2)

        # session_messages.matched_fact_keys افتراضيًا مصفوفة فارغة
        mid = conn.execute(
            "INSERT INTO public.session_messages (session_id, speaker, "
            "message_text, sequence_number) VALUES (%s,'student','مرحبا',1) "
            "RETURNING id;", (sid,)).fetchone()["id"]
        mk = conn.execute(
            "SELECT matched_fact_keys FROM public.session_messages WHERE id=%s;",
            (mid,)).fetchone()["matched_fact_keys"]
        check("session_messages.matched_fact_keys defaults to empty array",
              mk == [], mk)


def test_live_score_is_not_a_route():
    """التقييم المباشر يكشف مفاتيح الـrubric (وفيها التشخيص) قبل التسليم: لا مسار له
    في الـAPI. الدالة نفسها تبقى (الاختبارات تناديها مباشرة)."""
    from app.main import app  # noqa: PLC0415
    from app.osce import router as osce_router  # noqa: PLC0415
    from app.osce import service as osce  # noqa: PLC0415

    # Paths from the OpenAPI document plus the router's own list: app.routes alone does
    # not show the routes of an included router in this FastAPI version.
    paths = list(app.openapi()["paths"]) + [
        getattr(r, "path", "") for r in osce_router.router.routes]
    leaked = [p for p in paths if p.rstrip("/").endswith("/live-score")]
    check("no route ends with /live-score", leaked == [], leaked)
    check("the OSCE routes are still there (submit, report)",
          any(p.endswith("/sessions/{session_id}/submit") for p in paths)
          and any(p.endswith("/sessions/{session_id}/report") for p in paths))
    check("the router no longer imports get_live_score",
          not hasattr(osce_router, "get_live_score")
          and not hasattr(osce_router, "read_live_score"))

    with seeded_tx() as conn:
        _, vid = seed_mod.seed_case(SEED_FILE)
        uid = conn.execute(
            "INSERT INTO public.users (full_name, email, password_hash, role) "
            "VALUES ('Live Score Student','live.score@test.local','x','student') "
            "RETURNING id;").fetchone()["id"]
        conn.execute(
            "INSERT INTO public.student_profiles (user_id, university, "
            "study_year, preferred_language) VALUES (%s,'Test U','year_4','ar');",
            (uid,))
        sid = conn.execute(
            "INSERT INTO public.osce_sessions (student_id, case_version_id) "
            "VALUES (%s,%s) RETURNING id;", (uid, vid)).fetchone()["id"]

        @contextmanager
        def _same_conn():
            yield conn
        orig = osce.get_connection
        osce.get_connection = _same_conn
        try:
            live = osce.get_live_score(sid, uid)
        finally:
            osce.get_connection = orig
        keys = {i["key"] for s in live["sections"] for i in s["items"]}
        check("service.get_live_score still returns sections for a live session",
              len(live["sections"]) > 0 and "sf_aspirin_300" in keys,
              len(live["sections"]))


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach test DB '{TEST_DB}': {exc}")
        print("Set MED_TEST_DB or create it from sql/000 + 005.")
        return

    test_seed_twice_no_duplicates()
    test_removed_findings_are_retired()
    test_removed_rubric_items_are_retired()
    test_new_columns_seeded()
    test_evidence_type_nullable()
    test_submission_fields_match_columns()
    test_action_type_and_coupling()
    test_live_score_is_not_a_route()

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
