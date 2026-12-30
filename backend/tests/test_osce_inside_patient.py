"""Inside-the-patient view: API tests.

Test database only (MED_TEST_DB, default med_companion_test); every test runs in one
transaction that is rolled back. No external service is called.

Run:  .\\.venv\\Scripts\\python.exe tests\\test_osce_inside_patient.py
"""

import json
import os
import sys
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException, Response
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import inside_patient  # noqa: E402
from app.osce import router as osce_router  # noqa: E402
from app.osce import service as osce  # noqa: E402
from app.osce.schemas import FinalReportResponse  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEEDS_DIR = os.path.dirname(seed_mod.DEFAULT_SEED)
STEMI_FILE = os.path.join(SEEDS_DIR, "abu_ahmad_stemi.json")
NO_VIEW_FILE = os.path.join(SEEDS_DIR, "dana_anaphylaxis.json")     # a case without a view
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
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
    saved = (seed_mod.get_connection, osce.get_connection)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    try:
        yield conn
    finally:
        seed_mod.get_connection, osce.get_connection = saved
        conn.rollback(); conn.close()


def _mk_student(conn, name):
    uid = conn.execute("INSERT INTO public.users (full_name,email,password_hash,"
        "role) VALUES (%s,%s,'x','student') RETURNING id;",
        (name, f"{name}@test.local")).fetchone()["id"]
    conn.execute("INSERT INTO public.student_profiles (user_id,university,"
                 "study_year,preferred_language) VALUES (%s,'U','year_4','ar');", (uid,))
    return uid


def _case_id(path):
    return seed_mod.seed_case(path)[0]


def _err(fn, *args):
    """(status, detail, headers) of the HTTPException, or (None, result, None)."""
    try:
        return None, fn(*args), None
    except HTTPException as e:
        return e.status_code, e.detail, (e.headers or {})


# ------------------------------ tests ------------------------------
def test_before_submission():
    with ctx() as conn:
        a = _mk_student(conn, "ip_a")
        live = osce.create_session(a, _case_id(STEMI_FILE))["session_id"]
        v = _err(inside_patient.get_view, live, a)
        m = _err(inside_patient.get_model, live, a)
        check("before submission: view -> 403", v[0] == 403, v[0])
        check("before submission: model -> 403", m[0] == 403, m[0])
        check("403 has one fixed message with no hint",
              v[1] == m[1] == "Not available." and "stemi" not in str(v).lower())
        check("403 is not cacheable", "no-store" in v[2].get("Cache-Control", ""))

        # a case with no view answers the same before submission: no hint either way
        live2 = osce.create_session(a, _case_id(NO_VIEW_FILE))["session_id"]
        v2 = _err(inside_patient.get_view, live2, a)
        check("before submission, case without a view: also 403 with the same body",
              (v2[0], v2[1]) == (v[0], v[1]), v2[:2])

        state = osce.get_session_state(live, a)
        check("session state before submission does not mention the view",
              "inside" not in json.dumps(state, default=str).lower())


def test_after_submission_practice():
    with ctx() as conn:
        a = _mk_student(conn, "ip_b")
        sid = osce.create_session(a, _case_id(STEMI_FILE), "practice")["session_id"]
        rep = osce.submit_session(sid, a, {"proposed_diagnosis": "Anterior STEMI"})
        FinalReportResponse(**rep)
        check("submit report says a view exists", rep["inside_patient_available"] is True)
        check("the report carries only the flag, not the view",
              "steps" not in rep and "inside_patient" not in rep
              and "The LAD is blocked" not in json.dumps(rep, default=str))
        check("stored report says the same", osce.get_report(sid, a)["inside_patient_available"] is True)

        out = inside_patient.get_view(sid, a)
        case = out["case"]
        check("view: this case, five steps", case["case_key"] == "abu_ahmad_stemi" and len(case["steps"]) == 5,
              len(case["steps"]))
        check("view: every step has structures, a text and a colour",
              all(isinstance(s[0], list) and s[0] and isinstance(s[1], str) and s[1]
                  and str(s[2]).startswith("#") for s in case["steps"]))
        check("view: marked needs_review", case.get("needs_review") is True)
        check("view: title in Arabic and English", case["title"]["ar"] and case["title"]["en"])
        check("view says a model exists", out["has_model"] is True)

        check("view: step 3 follows this patient (neck and jaw)",
              "neck and jaw" in case["steps"][2][1] and "arm" not in case["steps"][2][1], case["steps"][2][1])

        glb = inside_patient.get_model(sid, a)
        check("model: a binary glTF file", glb[:4] == b"glTF" and len(glb) > 100000, len(glb))
        names = {n.get("name") for n in json.loads(glb[20:20 + int.from_bytes(glb[12:16], "little")])["nodes"]}
        check("model: part names are neutral (nothing about the diagnosis)",
              {"organ", "part", "bones", "around", "area", "mark"} <= names
              and not names & {"heart", "lad", "lungs", "zone", "blockage"}, sorted(n for n in names if n))

        # through the router: private cache headers
        r = Response()
        osce_router.read_inside_patient(sid, r, session={"id": a})
        check("view response: private, no-store", r.headers.get("cache-control") == "private, no-store",
              r.headers.get("cache-control"))
        r2 = osce_router.read_inside_patient_model(sid, session={"id": a})
        check("model response: private, no-store, gltf type",
              r2.headers.get("cache-control") == "private, no-store"
              and r2.media_type == "model/gltf-binary" and r2.body[:4] == b"glTF")


def test_exam_mode():
    with ctx() as conn:
        a = _mk_student(conn, "ip_c")
        sid = osce.create_session(a, _case_id(STEMI_FILE), "exam")["session_id"]
        check("exam, before submission -> 403", _err(inside_patient.get_view, sid, a)[0] == 403)
        rep = osce.submit_session(sid, a, {"proposed_diagnosis": "Anterior STEMI"})
        check("exam report never offers the view", rep["inside_patient_available"] is False)
        check("exam, after submission: view -> 403", _err(inside_patient.get_view, sid, a)[0] == 403)
        check("exam, after submission: model -> 403", _err(inside_patient.get_model, sid, a)[0] == 403)
        check("stored exam report: not offered", osce.get_report(sid, a)["inside_patient_available"] is False)


def test_other_user_and_member():
    with ctx() as conn:
        a, b, c = (_mk_student(conn, n) for n in ("ip_d", "ip_e", "ip_f"))
        made = osce.create_session(a, _case_id(STEMI_FILE), "practice")
        sid = made["session_id"]
        osce.join_session(b, made["join_code"])
        check("member, before submission -> 403", _err(inside_patient.get_view, sid, b)[0] == 403)
        check("another user, before submission -> 404", _err(inside_patient.get_view, sid, c)[0] == 404)
        osce.submit_session(sid, a, {"proposed_diagnosis": "Anterior STEMI"})
        check("owner sees the view", len(inside_patient.get_view(sid, a)["case"]["steps"]) == 5)
        check("shared member sees the view", len(inside_patient.get_view(sid, b)["case"]["steps"]) == 5)
        check("shared member gets the model", inside_patient.get_model(sid, b)[:4] == b"glTF")
        check("member's report says a view exists", osce.get_report(sid, b)["inside_patient_available"] is True)
        check("another user: view -> 404", _err(inside_patient.get_view, sid, c)[0] == 404)
        check("another user: model -> 404", _err(inside_patient.get_model, sid, c)[0] == 404)
        check("unknown session -> 404", _err(inside_patient.get_view, 0, a)[0] == 404)


def test_case_without_view():
    with ctx() as conn:
        a = _mk_student(conn, "ip_g")
        sid = osce.create_session(a, _case_id(NO_VIEW_FILE), "practice")["session_id"]
        rep = osce.submit_session(sid, a, {"proposed_diagnosis": "Anaphylaxis"})
        check("case without a view: report says none", rep["inside_patient_available"] is False)
        check("case without a view: view -> 404", _err(inside_patient.get_view, sid, a)[0] == 404)
        check("case without a view: model -> 404", _err(inside_patient.get_model, sid, a)[0] == 404)


def test_files_are_private():
    """The view and the model must not be reachable from any static path."""
    web = os.path.join(REPO, "mobile", "web")
    leaked = []
    for root, _dirs, files in os.walk(web):
        for f in files:
            low = f.lower()
            if low.endswith(".inside.glb") or low.endswith(".view.json") or "inside_patient" in low.replace("-", "_") and low.endswith((".glb", ".json")):
                leaked.append(os.path.relpath(os.path.join(root, f), REPO))
    check("no view or model file under mobile/web (all of it is static)", not leaked, leaked)

    views = os.path.realpath(inside_patient.VIEWS_DIR)
    check("private folder is inside the backend package", views.startswith(os.path.realpath(os.path.join(REPO, "backend", "app"))), views)
    main_src = open(os.path.join(REPO, "backend", "app", "main.py"), encoding="utf-8").read()
    check("main.py mounts no static folder on the private folder", "inside_patient" not in main_src)
    docker = open(os.path.join(REPO, "backend", "Dockerfile"), encoding="utf-8").read()
    static_copies = [ln for ln in docker.splitlines() if ln.startswith("COPY") and "mobile/web" in ln]
    check("Dockerfile static copies come only from mobile/web", len(static_copies) >= 1
          and all("backend/app" not in ln for ln in static_copies))

    public = json.load(open(os.path.join(web, "body_explorer", "cases.json"), encoding="utf-8"))
    check("public cases.json stays empty", public.get("cases") == [], public.get("cases"))
    for name in ("body-explorer.js", "index.html"):
        src = open(os.path.join(web, "body_explorer", name), encoding="utf-8", errors="replace").read()
        check(f"public viewer file {name} does not contain the case texts",
              "The LAD is blocked" not in src and "abu_ahmad" not in src)
    station = open(os.path.join(web, "patient_station", "index.html"), encoding="utf-8").read()
    check("station page does not contain the case texts", "The LAD is blocked" not in station and "abu_ahmad_stemi" not in station)

    check("a key cannot leave the folder", inside_patient._path("../service", ".py") is None
          and inside_patient._path("..\\x", ".view.json") is None
          and inside_patient._path("", ".view.json") is None
          and inside_patient._path("ABU", ".view.json") is None)
    check("the STEMI files are in the private folder",
          inside_patient.has_view("abu_ahmad_stemi") and inside_patient.has_model("abu_ahmad_stemi"))


def run():
    test_files_are_private()
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP database tests: cannot reach '{TEST_DB}': {exc}"); return
    test_before_submission()
    test_after_submission_practice()
    test_exam_mode()
    test_other_user_and_member()
    test_case_without_view()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
