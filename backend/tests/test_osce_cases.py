"""اختبارات ملفات الحالات (seeds/*.json): الفحص الآلي + الزرع.

الجزء الأول نقيّ (بدون قاعدة بيانات): كل ملف حالة ينجح في validate_case،
والأخطاء المقصودة تُكتشف. الجزء الثاني على قاعدة الاختبار المنفصلة فقط
(med_companion_test) داخل معاملة تُلغى في النهاية: زرع الحالات الجديدة لا
يغيّر صفوف أبو أحمد.
التشغيل:  .\\.venv\\Scripts\\python.exe tests\\test_osce_cases.py
"""

import copy
import shutil
import subprocess
import glob
import json
from datetime import datetime, timedelta, timezone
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
from fastapi import HTTPException  # noqa: E402

from app.osce import auscultation  # noqa: E402
from seeds import validate_case as vc  # noqa: E402
from seeds.validate_case import (EVIDENCE_TYPES, SECTIONS,  # noqa: E402
                                 validate_case)

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
SEEDS_DIR = os.path.dirname(seed_mod.DEFAULT_SEED)
ABU_AHMAD = seed_mod.DEFAULT_SEED
NEW_FILES = ["abu_jihad_copd.json", "um_omar_ugib.json", "dana_anaphylaxis.json"]
ALL_FILES = ["abu_ahmad_stemi.json"] + NEW_FILES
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

    # ---- السماعة: القوائم متطابقة بين الخادم والفحص الآلي، وكل حالة لها الحقل ----
    check("stethoscope sites match between server and validator",
          set(auscultation.SITES) == vc.AUSCULTATION_SITES
          and auscultation.HEART_SITES == vc.HEART_SITES
          and auscultation.LUNG_SITES == vc.LUNG_SITES)
    check("stethoscope sounds match between server and validator",
          set(auscultation.SOUNDS) == vc.AUSCULTATION_SOUNDS)
    # الربط المقصود لكل حالة، موقعًا موقعًا: أي تعديل يغيّر صوت موقع يُسقط الاختبار.
    def table(heart, lungs, **sites):
        t = {k: heart for k in auscultation.HEART_SITES}
        t.update({k: lungs for k in auscultation.LUNG_SITES})
        t.update(sites)
        return t
    want_sounds = {
        "abu_ahmad_stemi.json": table("normal", "vesicular", mitral="s41"),
        "abu_jihad_copd.json": table("normal", "wheeze"),
        "um_omar_ugib.json": table("normal", "vesicular"),
        "dana_anaphylaxis.json": table("normal", "wheeze"),
    }
    check("every case file has an intended stethoscope table",
          set(want_sounds) == {os.path.basename(p) for p in ALL_FILES},
          sorted(want_sounds))
    station = os.path.join(os.path.dirname(os.path.dirname(SEEDS_DIR)),
                           "mobile", "web", "patient_station")
    for name, want in want_sounds.items():
        cfg = _load(name)["version"]["avatar_settings"]
        s = auscultation.site_sounds(cfg)
        diff = {k: (s.get(k), want[k]) for k in want if s.get(k) != want[k]}
        check(f"{name}: stethoscope sound at each of the 12 sites",
              s == want, diff)
        missing = [n for n in sorted(set(s.values())) if not os.path.isfile(
            os.path.join(station, "sounds", "auscultation", n + ".mp3"))]
        check(f"{name}: every mapped sound has its mp3 in the station",
              not missing, missing)
    check("Um Omar: all default (no overrides in the file)",
          want_sounds["um_omar_ugib.json"] == auscultation.site_sounds({}))
    # المحطة تحسب الربط بنفسها (lib/auscultation.mjs): لازم تطلع نفس الجدول.
    node = shutil.which("node")
    if node:
        js = ("import {siteSounds} from 'file:///" + os.path.join(
                  station, "lib", "auscultation.mjs").replace(os.sep, "/") + "';"
              "import fs from 'fs';const o={};"
              "for(const f of process.argv.slice(1)){o[f]=siteSounds(JSON.parse("
              "fs.readFileSync(f,'utf8')).version.avatar_settings.auscultation);}"
              "console.log(JSON.stringify(o));")
        files = [os.path.join(SEEDS_DIR, n) for n in want_sounds]
        r = subprocess.run([node, "--input-type=module", "-e", js] + files,
                           capture_output=True, text=True, timeout=60)
        got = json.loads(r.stdout) if r.returncode == 0 else {}
        for name, f in zip(want_sounds, files):
            check(f"{name}: station maps the same sounds as the server",
                  got.get(f) == want_sounds[name], got.get(f) or r.stderr[-300:])
    else:
        print("SKIP station mapping check (node not found)")
    check("no auscultation field -> defaults (normal / vesicular)",
          auscultation.site_sounds({})["tricuspid"] == "normal"
          and auscultation.site_sounds(None)["lung_back_lower_left"] == "vesicular")

    # ---- السماعة بلا ملفات صوت جديدة: absent (صمت) و gain (شدّة أقل) ----
    # حالات وهمية (fixtures) بنفس شكل الحقل؛ ملفات الحالات الحقيقية لا تُلمس هنا.
    left = ("lung_front_upper_left", "lung_front_lower_left",
            "lung_back_upper_left", "lung_back_lower_left")
    fixtures = {
        "pneumothorax": {"auscultation": {
            "heart": "normal", "lungs": "vesicular",
            "sites": {s: {"absent": True} for s in left}}},
        "cap": {"auscultation": {
            "heart": "normal", "lungs": "vesicular",
            "sites": {"lung_front_lower_right": {"sound": "crackles", "gain": 0.4},
                      "lung_back_lower_right": {"sound": "crackles", "gain": 0.4}}}},
        "gain_only": {"auscultation": {
            "lungs": "wheeze", "sites": {"lung_back_upper_right": {"gain": 0.5},
                                         "mitral": "s41"}}},
    }
    ptx = auscultation.site_settings(fixtures["pneumothorax"])
    check("pneumothorax fixture: 4 left lung sites silent",
          all(ptx[s] == {"sound": None, "gain": 0.0} for s in left), ptx)
    check("pneumothorax fixture: right lung and heart unchanged",
          all(ptx[s] == {"sound": "vesicular", "gain": 1.0}
              for s in auscultation.LUNG_SITES if s not in left)
          and all(ptx[s] == {"sound": "normal", "gain": 1.0}
                  for s in auscultation.HEART_SITES), ptx)
    cap = auscultation.site_settings(fixtures["cap"])
    check("CAP fixture: right base crackles at gain 0.4",
          cap["lung_back_lower_right"] == {"sound": "crackles", "gain": 0.4}
          and cap["lung_back_lower_left"] == {"sound": "vesicular", "gain": 1.0},
          cap)
    gonly = auscultation.site_settings(fixtures["gain_only"])
    check("gain without sound keeps the lungs sound; string override still works",
          gonly["lung_back_upper_right"] == {"sound": "wheeze", "gain": 0.5}
          and gonly["mitral"] == {"sound": "s41", "gain": 1.0}, gonly)
    check("site_sounds: absent site -> None",
          auscultation.site_sounds(fixtures["pneumothorax"])["lung_back_upper_left"]
          is None)
    for name, settings in fixtures.items():
        errs = []
        vc._check_auscultation(settings["auscultation"], errs)
        check(f"validator accepts the {name} fixture", not errs, errs)
    if node:
        js = ("import {siteSettings} from 'file:///" + os.path.join(
                  station, "lib", "auscultation.mjs").replace(os.sep, "/") + "';"
              "const f=JSON.parse(process.argv[1]);const o={};"
              "for(const k in f)o[k]=siteSettings(f[k].auscultation);"
              "console.log(JSON.stringify(o));")
        r = subprocess.run([node, "--input-type=module", "-e", js,
                            json.dumps(fixtures)],
                           capture_output=True, text=True, timeout=60)
        got = json.loads(r.stdout) if r.returncode == 0 else {}
        for name, settings in fixtures.items():
            want = auscultation.site_settings(settings)
            check(f"{name} fixture: station sound+gain per site = server",
                  got.get(name) == want, got.get(name) or r.stderr[-300:])

    def ausc_errors(sites):
        errs = []
        vc._check_auscultation({"sites": sites}, errs)
        return errs

    for label, sites, needle in (
        ("gain above 1", {"mitral": {"gain": 1.5}}, "gain must be a number"),
        ("gain not a number", {"mitral": {"gain": "low"}}, "gain must be a number"),
        ("gain true", {"mitral": {"gain": True}}, "gain must be a number"),
        ("absent false", {"mitral": {"absent": False}}, "absent must be true"),
        ("absent with a sound",
         {"lung_back_lower_left": {"absent": True, "sound": "crackles"}},
         "absent site takes no sound or gain"),
        ("unknown site field", {"mitral": {"volume": 0.5}}, "unknown field 'volume'"),
        ("empty site object", {"mitral": {}}, "must be a sound name or an object"),
        ("unknown sound in object", {"mitral": {"sound": "beep"}},
         "unknown sound 'beep'"),
    ):
        errs = ausc_errors(sites)
        check(f"detects: auscultation site {label}",
              any(needle in e for e in errs), errs)
    errs = []
    vc._check_auscultation({"heart": "normal", "heart_rate": 110}, errs)
    check("detects: heart_rate written in the case (it comes from the finding)",
          any("unknown field 'heart_rate'" in e for e in errs), errs)

    # ---- نبض الحالة لصوت القلب: من نتيجة heart_rate ----
    for text, want in (("105, regular", 105), ("118, regular, weak", 118),
                       ("  96 regular", 96), ("irregularly irregular", None),
                       ("1050", None), ("", None), (None, None)):
        check(f"heart rate from {text!r} -> {want}",
              auscultation.heart_rate_from_text(text) == want,
              auscultation.heart_rate_from_text(text))
    base = {"pain_level": 3, "auscultation": {"heart": "normal"}}
    p = auscultation.with_heart_rate(base, "112, regular")
    check("with_heart_rate adds auscultation.heart_rate, keeps the rest",
          p == {"pain_level": 3,
                "auscultation": {"heart": "normal", "heart_rate": 112}}
          and base == {"pain_level": 3, "auscultation": {"heart": "normal"}}, p)
    check("with_heart_rate: no field yet -> creates it",
          auscultation.with_heart_rate({}, "96, regular")
          == {"auscultation": {"heart_rate": 96}})
    check("with_heart_rate: no usable heart rate -> presentation unchanged",
          auscultation.with_heart_rate(base, "irregular") is base)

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
    broken("text auscultation finding in the Exam tab",
           lambda d: d["findings"].append(
               {"finding_key": "heart_auscultation",
                "finding_type": "physical_exam",
                "finding_name": "Heart auscultation",
                "result_text": "Normal S1 and S2"}),
           "no text auscultation findings")
    broken("stethoscope rule -> unknown site",
           lambda d: _rule(d, "pe_lung_auscultation")["evidence_rule"]
           ["auscultation"].append("left_knee"),
           "auscultation site 'left_knee'")
    broken("auscultation field -> unknown sound",
           lambda d: d["version"]["avatar_settings"]["auscultation"].update(
               lungs="snoring"),
           "unknown sound 'snoring'")
    broken("auscultation field -> unknown site",
           lambda d: d["version"]["avatar_settings"]["auscultation"].update(
               sites={"left_knee": "normal"}),
           "unknown site 'left_knee'")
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


def run_prompt():
    """تعليمات المصنّف عامة: لا مفاتيح حالة بعينها إلا إذا كانت في الحالة."""
    seen = []
    real = osce._groq_chat

    def fake(messages, **kw):
        seen.append(messages[0]["content"])
        return '{"fact_keys": [], "kind": "unknown"}'
    osce._groq_chat = fake
    try:
        for name in sorted(EXPECTED):
            data = _load(name)
            keys = {f["fact_key"] for f in data["facts"]}
            osce.classify_question("وين الوجع؟",
                                   [(f["fact_key"], f["fact_value"])
                                    for f in data["facts"]])
            prompt = seen[-1]
            check(f"{name}: classifier prompt names only this case's keys",
                  ("pain_site" in prompt) == ("pain_site" in keys)
                  and "pain_onset" not in prompt)
    finally:
        osce._groq_chat = real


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
            check(f"{name}: list carries the patient name for the library card",
                  title in listed and listed[title].get("patient_name")
                  == data["version"]["patient_name"])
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

        # السماعة: التسجيل + حساب بند الفحص بعتبة المواقع
        def lung_item(sid):
            live = osce.get_live_score(sid, uid)
            return next(i for s in live["sections"] for i in s["items"]
                        if i["key"] == "pe_lung_auscultation")

        sess = osce.create_session(uid, dana_case)
        sid = sess["session_id"]
        check("Dana: session presentation carries the auscultation field "
              "(+ heart rate from her heart_rate finding)",
              sess["presentation"].get("auscultation")
              == {"heart": "normal", "lungs": "wheeze", "heart_rate": 128},
              sess["presentation"])
        st = osce.get_session_state(sess["session_id"], uid)
        check("Dana: /state presentation has the same heart rate",
              st["presentation"]["auscultation"].get("heart_rate") == 128,
              st["presentation"].get("auscultation"))
        out = osce.post_auscultation(sid, uid, "lung_front_upper_right", 3.24)
        check("stethoscope use is logged (site + seconds)",
              out == {"status": "logged", "site": "lung_front_upper_right",
                      "seconds": 3.2}, out)
        for site in ("lung_front_upper_left", "lung_back_lower_right"):
            osce.post_auscultation(sid, uid, site, 4)
        osce.post_auscultation(sid, uid, "lung_back_lower_left", 0.8)   # قصيرة
        check("3 sites + one too short -> lung item still pending",
              lung_item(sid)["status"] == "pending", lung_item(sid))
        osce.post_auscultation(sid, uid, "lung_back_lower_left", 1.5)   # المجموع 2.3
        check("short listens add up -> 4 sites -> lung item earned",
              lung_item(sid)["status"] == "earned", lung_item(sid))
        row = conn.execute(
            "SELECT action_type, action_details, actor_student_id "
            "FROM public.session_actions WHERE session_id = %s "
            "AND action_details->>'kind' = 'auscultation' ORDER BY id LIMIT 1;",
            (sid,)).fetchone()
        check("stored as a session action with site and duration",
              row["action_type"] == "note_added" and row["actor_student_id"] == uid
              and row["action_details"]["site"] == "lung_front_upper_right"
              and row["action_details"]["seconds"] == 3.2, row)
        try:
            osce.post_auscultation(sid, uid, "left_knee", 3)
            code = None
        except HTTPException as exc:
            code = exc.status_code
        check("unknown stethoscope site -> 404", code == 404, code)

        # تعقيم اليدين: التسجيل + بند «قبل الفحص» (الوقت مضبوط ليكون الترتيب واضحًا)
        def hygiene_item(sid):
            live = osce.get_live_score(sid, uid)
            return next(i for s in live["sections"] for i in s["items"]
                        if i["key"] == "comm_hand_hygiene")

        real_now, clock = osce._now, [datetime.now(timezone.utc)]

        def tick():
            clock[0] += timedelta(seconds=5)
            return clock[0]
        osce._now = tick
        try:
            s1 = osce.create_session(uid, dana_case)["session_id"]
            check("hand hygiene item starts pending",
                  hygiene_item(s1)["status"] == "pending", hygiene_item(s1))
            out = osce.post_protocol_action(s1, uid, "hand_hygiene")
            check("hand hygiene is logged",
                  out == {"status": "logged", "action": "hand_hygiene"}, out)
            osce.post_action(s1, uid, "finding", "general_inspection")
            check("hand hygiene then examination -> earned",
                  hygiene_item(s1)["status"] == "earned", hygiene_item(s1))
            row = conn.execute(
                "SELECT action_type, action_details, actor_student_id "
                "FROM public.session_actions WHERE session_id = %s "
                "AND action_details->>'kind' = 'protocol';", (s1,)).fetchone()
            check("stored as a session action (protocol / hand_hygiene)",
                  row["action_type"] == "note_added"
                  and row["action_details"] == {"kind": "protocol",
                                                "action": "hand_hygiene"}
                  and row["actor_student_id"] == uid, row)

            s2 = osce.create_session(uid, dana_case)["session_id"]
            osce.post_action(s2, uid, "finding", "heart_rate")      # علامات حيوية = فحص
            check("examination before hand hygiene -> lost",
                  hygiene_item(s2)["status"] == "lost", hygiene_item(s2))
            osce.post_protocol_action(s2, uid, "hand_hygiene")
            check("late hand hygiene stays lost",
                  hygiene_item(s2)["status"] == "lost", hygiene_item(s2))

            s3 = osce.create_session(uid, dana_case)["session_id"]
            osce.post_action(s3, uid, "finding", "fbc")             # تحليل دم: ليس فحصًا
            osce.post_protocol_action(s3, uid, "hand_hygiene")
            osce.post_auscultation(s3, uid, "mitral", 1)
            check("blood test first is fine; hygiene before the stethoscope -> earned",
                  hygiene_item(s3)["status"] == "earned", hygiene_item(s3))

            s4 = osce.create_session(uid, dana_case)["session_id"]
            osce.post_auscultation(s4, uid, "mitral", 1)
            check("stethoscope before hand hygiene -> lost",
                  hygiene_item(s4)["status"] == "lost", hygiene_item(s4))
            try:
                osce.post_protocol_action(s4, uid, "dance")
                code = None
            except HTTPException as exc:
                code = exc.status_code
            check("unknown protocol action -> 404", code == 404, code)
        finally:
            osce._now = real_now

        for name in ALL_FILES:
            data = _load(name)
            it = [r for r in data["rubric"] if r["criterion_key"] == "comm_hand_hygiene"]
            check(f"{name}: has the hand hygiene item (communication, 1 point, not critical)",
                  len(it) == 1 and it[0]["section"] == "communication"
                  and it[0]["max_score"] == 1 and it[0]["is_critical"] is False, it)

        # ردّ «مش فاهم» الثابت بصيغة المريض/المريضة (بدون شبكة: المصنّف مستبدَل)
        real_classify = osce.classify_question
        osce.classify_question = lambda q, facts: ([], "unknown")
        try:
            sess = osce.create_session(uid, dana_case)
            out = osce.post_message(sess["session_id"], uid, "شو رأيك بالطقس؟")
            check("Dana: fixed 'not understood' reply is feminine",
                  out["reply"] == osce.UNKNOWN_REPLY_FEMALE, out["reply"])
            sess = osce.create_session(uid, jihad_case)
            out = osce.post_message(sess["session_id"], uid, "شو رأيك بالطقس؟")
            check("Abu Jihad: fixed 'not understood' reply is masculine",
                  out["reply"] == osce.UNKNOWN_REPLY, out["reply"])
        finally:
            osce.classify_question = real_classify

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
    run_prompt()
    run_db()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
