"""اختبارات جلسات التركيز ورحلة المدن (migration 022).

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB، افتراضيًا med_companion_test، تحتاج 022).
كل اختبار داخل معاملة تُتراجَع في النهاية. اختبار migration نفسها يعمل داخل schema
مؤقتة في معاملة متراجَعة أيضًا.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_focus_journey.py
"""

import os
import re
import sys
import uuid
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, Response
from pydantic import ValidationError

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import BASE_DIR  # noqa: E402
from app.students import focus, journey, journey_rules, router, service  # noqa: E402
from app.students.schemas import CityLayoutSave, FocusSessionCreate  # noqa: E402
from test_student_activity import (  # noqa: E402
    TEST_DB, _connect, _local, _mk_student,
)

H = 3600
RULES = journey_rules.get_rules()
_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if (extra != "" and not cond) else "")
    return bool(cond)


@contextmanager
def tx():
    conn = _connect()
    modules = (service, focus, journey)
    originals = [m.get_connection for m in modules]

    @contextmanager
    def _shared():
        yield conn

    for m in modules:
        m.get_connection = _shared
    try:
        yield conn
    finally:
        for m, original in zip(modules, originals):
            m.get_connection = original
        conn.rollback()
        conn.close()


def _now():
    return datetime.now(timezone.utc)


def _body(start, minutes=25, active=None, **over):
    """كما يرسلها التطبيق: بلا activity، و planned_seconds فقط مع هدف."""
    seconds = round(minutes * 60)
    body = {
        "client_id": str(uuid.uuid4()),
        "kind": "in_app",
        "active_seconds": active if active is not None else seconds,
        "started_at": start.isoformat(),
        "ended_at": (start + timedelta(seconds=seconds)).isoformat(),
    }
    body.update(over)
    return body


def _post(sid, body, lang="en"):
    payload = FocusSessionCreate.model_validate(body)
    resp = Response()
    resp.status_code = None
    out = router.post_my_focus_session(
        payload, resp, session={"id": sid, "role": "student"}, lang=lang)
    return (resp.status_code or 201), out


def _refused(call):
    try:
        call()
        return None
    except HTTPException as e:
        return e.status_code, e.headers["X-Error-Code"]


def _invalid(body):
    try:
        FocusSessionCreate.model_validate(body)
        return False
    except ValidationError:
        return True


def _hours(c, sid, hours, days_ago=20):
    """وقت دراسة سابق (صف قديم بلا kind) لبلوغ عدد ساعات معيّن."""
    start = _local(c, days_ago, "00:00")
    c.execute(
        "INSERT INTO public.focus_sessions (student_id, phase, planned_seconds, "
        "status, started_at, accumulated_active_seconds, ended_at) "
        "VALUES (%s, 'study', %s, 'completed', %s, %s, %s);",
        (sid, round(hours * H), start, round(hours * H),
         start + timedelta(seconds=1)))


def _save(sid, city, items, lang="en"):
    return router.post_my_city_layout(
        city, CityLayoutSave.model_validate({"items": items}), Response(),
        session={"id": sid, "role": "student"}, lang=lang)


def _at(item, x, z, r=0):
    return {"item": item, "x": x, "z": z, "r": r}


# ------------------------------ migration ------------------------------

def test_migration_runs_twice_and_keeps_old_rows():
    """على نسخة من جدول 002 القديم داخل schema مؤقتة: مرتان، والصف القديم كما هو."""
    def load(name):
        text = (BASE_DIR / "sql" / name).read_text(encoding="utf-8")
        text = re.sub(r"(?m)^(BEGIN|COMMIT);\s*$", "", text)
        return text.replace("public.focus_sessions", "t022.focus_sessions") \
                   .replace("public.city_layouts", "t022.city_layouts") \
                   .replace("public.saved_lessons", "t022.saved_lessons")

    conn = _connect()
    try:
        sid = _mk_student(conn, "Mig A")
        conn.execute("CREATE SCHEMA t022;")
        conn.execute(load("002_focus_sessions_and_saved_lessons.sql"))
        conn.execute(
            "INSERT INTO t022.focus_sessions (student_id, planned_seconds, status, "
            "started_at, accumulated_active_seconds, ended_at) VALUES "
            "(%s, 1500, 'completed', now() - interval '1 hour', 900, now()), "
            "(%s, 1500, 'completed', now() - interval '3 hour', 600, now());",
            (sid, sid))
        before = conn.execute(
            "SELECT id, student_id, planned_seconds, status, started_at, "
            "accumulated_active_seconds, ended_at, version FROM t022.focus_sessions "
            "ORDER BY id;").fetchall()
        migration = load("022_focus_sessions_and_city_layouts.sql")
        conn.execute(migration)
        conn.execute(migration)
        after = conn.execute(
            "SELECT id, student_id, planned_seconds, status, started_at, "
            "accumulated_active_seconds, ended_at, version FROM t022.focus_sessions "
            "ORDER BY id;").fetchall()
        blank = conn.execute(
            "SELECT count(*) AS n FROM t022.focus_sessions WHERE client_id IS NULL "
            "AND kind IS NULL AND activity IS NULL;").fetchone()["n"]
        check("022 runs twice on the old table", True)
        check("022 keeps the old rows as they are", before == after and blank == 2,
              (before, after))
        check("022 creates city_layouts", conn.execute(
            "SELECT to_regclass('t022.city_layouts') AS t;").fetchone()["t"] is not None)
    finally:
        conn.rollback()
        conn.close()


# ------------------------------ الحفظ ------------------------------

def test_save_and_idempotency():
    with tx() as c:
        a = _mk_student(c, "Focus A")
        body = _body(_now() - timedelta(minutes=40), minutes=25)
        s1, o1 = _post(a, body)
        s2, o2 = _post(a, body)
        rows = c.execute(
            "SELECT phase, status, kind, activity, planned_seconds, "
            "accumulated_active_seconds, client_id FROM public.focus_sessions "
            "WHERE student_id = %s;", (a,)).fetchall()
        check("first POST -> 201 recorded", s1 == 201 and o1["status"] == "recorded", o1)
        check("same client_id -> 200 duplicate, same total",
              s2 == 200 and o2["status"] == "duplicate"
              and o2["total_study_seconds"] == o1["total_study_seconds"] == 1500, o2)
        check("duplicate still names the same new items",
              o2["new_items"] == o1["new_items"])
        check("one row, saved as study + completed",
              len(rows) == 1 and rows[0]["phase"] == "study"
              and rows[0]["status"] == "completed" and rows[0]["kind"] == "in_app"
              and rows[0]["activity"] is None, rows)
        check("no goal: planned_seconds holds the 3-hour limit",
              rows[0]["planned_seconds"] == 3 * H, rows)
        b = _mk_student(c, "Focus B")
        sb, _ = _post(b, body)
        check("same client_id from another student is their own session", sb == 201)

        early = _body(_now() - timedelta(minutes=10), minutes=3, planned_seconds=1500)
        s, o = _post(a, early)
        check("stopped before the goal: the minutes studied are kept",
              s == 201 and o["active_seconds"] == 180
              and o["total_study_seconds"] == 1680, o)
        past = _body(_now() - timedelta(hours=3), minutes=60, planned_seconds=1500)
        s, o = _post(a, past)
        check("past the goal: every minute counts",
              s == 201 and o["active_seconds"] == H
              and o["total_study_seconds"] == 1680 + H, o)
        full = _body(_now() - timedelta(hours=7), minutes=180)
        check("a full 3-hour session is saved", _post(a, full)[1]["active_seconds"] == 3 * H)

        # جلسات بقيت في طابور نسخة أقدم من التطبيق.
        c_old = _mk_student(c, "Focus Old App")
        for i, (kind, activity) in enumerate((("outside", "outside"), ("in_app", "quiz"))):
            s, _ = _post(c_old, _body(_now() - timedelta(hours=2 + i), kind=kind,
                                      activity=activity, planned_seconds=1500))
            check(f"a queued session of an older app is accepted ({activity})", s == 201)
        kinds = c.execute(
            "SELECT DISTINCT kind, activity FROM public.focus_sessions "
            "WHERE student_id = %s;", (c_old,)).fetchall()
        check("and saved as in_app", [dict(k) for k in kinds]
              == [{"kind": "in_app", "activity": None}], kinds)


def test_refused_sessions():
    with tx() as c:
        a = _mk_student(c, "Refuse A")
        start = _now() - timedelta(minutes=90)

        long = _body(start, minutes=25, active=1501)
        check("active longer than the real elapsed time -> refused",
              _refused(lambda: _post(a, long)) == (422, "focus_too_long"))
        future = _body(_now() - timedelta(minutes=10), minutes=25)
        check("end in the future -> refused",
              _refused(lambda: _post(a, future)) == (422, "focus_future"))
        skew = _body(_now() - timedelta(minutes=24), minutes=25)
        check("a device clock one minute ahead is accepted", _post(a, skew)[0] == 201)
        backwards = _body(start, ended_at=(start - timedelta(minutes=1)).isoformat())
        check("end before start -> refused",
              _refused(lambda: _post(a, backwards)) == (422, "focus_time_order"))
        old = _body(_now() - timedelta(days=31))
        check("older than 30 days -> refused",
              _refused(lambda: _post(a, old)) == (422, "focus_too_old"))
        n = c.execute("SELECT count(*) n FROM public.focus_sessions "
                      "WHERE student_id = %s;", (a,)).fetchone()["n"]
        check("nothing refused was stored", n == 1, n)

        check("under one minute rejected", _invalid(_body(start, active=59)))
        check("over 3 hours rejected", _invalid(_body(start, active=3 * H + 1)))
        check("a goal under 5 minutes or over 3 hours rejected",
              _invalid(_body(start, planned_seconds=299))
              and _invalid(_body(start, planned_seconds=3 * H + 1)))
        check("unknown kind rejected", _invalid(_body(start, kind="osce")))
        check("time without a timezone rejected",
              _invalid(_body(start, started_at="2026-12-20T10:00:00")))
        check("student_id in the body rejected", _invalid(_body(start, student_id=1)))
        check("client_id must be a UUID", _invalid(_body(start, client_id="abc")))


def test_overlap():
    with tx() as c:
        a = _mk_student(c, "Overlap A")
        start = _now() - timedelta(hours=5)
        _post(a, _body(start, minutes=30))
        end = start + timedelta(minutes=30)
        for label, s, m in (
                ("inside", start + timedelta(minutes=5), 10),
                ("around", start - timedelta(minutes=5), 50),
                ("over the start", start - timedelta(minutes=10), 15),
                ("over the end", end - timedelta(minutes=1), 15)):
            check(f"overlap {label} -> 409",
                  _refused(lambda s=s, m=m: _post(a, _body(s, minutes=m)))
                  == (409, "focus_overlap"))
        check("back to back is not an overlap",
              _post(a, _body(end, minutes=20))[0] == 201)
        b = _mk_student(c, "Overlap B")
        check("another student at the same time is fine",
              _post(b, _body(start, minutes=30))[0] == 201)
        try:
            _post(a, _body(start, minutes=10), lang="ar")
        except HTTPException as e:
            check("message in Arabic when the app is in Arabic", "تتداخل" in e.detail
                  or "يتداخل" in e.detail, e.detail)


# ------------------------------ المجاميع والـstreak ------------------------------

def _streak(sid):
    return service.get_profile_overview(sid)


def test_streak_rules():
    with tx() as c:
        today_noon = _now() - timedelta(minutes=30)

        def fresh(name, **over):
            sid = _mk_student(c, name)
            _post(sid, _body(today_noon, **over))
            return _streak(sid)

        ov = fresh("Streak In", minutes=5)
        check("300 s -> streak 1, today is a studied day",
              ov["stats"]["current_streak_days"] == 1
              and ov["weekly_activity"][-1]["studied"])
        ov = fresh("Streak Short", minutes=4.9)
        check("294 s -> no streak, as before",
              ov["stats"]["current_streak_days"] == 0)

        # صفوف قديمة: kind فارغ (قبل 022) أو outside (قبل هذا التغيير).
        old = _mk_student(c, "Streak Old")
        for days, kind in ((1, None), (2, "outside"), (3, "in_app")):
            at = _local(c, days, "10:00")
            c.execute(
                "INSERT INTO public.focus_sessions (student_id, kind, phase, "
                "planned_seconds, status, started_at, accumulated_active_seconds, "
                "ended_at) VALUES (%s, %s, 'study', 1500, 'completed', %s, 300, %s);",
                (old, kind, at, at + timedelta(minutes=5)))
        ov = _streak(old)
        check("old rows of every kind count the same: streak 3",
              ov["stats"]["current_streak_days"] == 3
              and ov["stats"]["total_study_seconds"] == 900, ov["stats"])


def test_equal_totals():
    with tx() as c:
        a = _mk_student(c, "Total A")
        _hours(c, a, 2)
        # 8 ساعات في يوم واحد: لا سقف يومي.
        day = _local(c, 3, "08:00")
        for i in range(4):
            _, out = _post(a, _body(day + timedelta(hours=2 * i), minutes=120))
        _, out = _post(a, _body(_local(c, 2, "09:00"), minutes=30))
        profile = _streak(a)["stats"]["total_study_seconds"]
        state = journey.get_journey(a)
        expected = 2 * H + 8 * H + 1800
        check("no daily cap: 8 hours in one day all count",
              profile == expected, profile)
        check("profile study time = city total = session answer",
              profile == state["total_study_seconds"] == out["total_study_seconds"],
              (profile, state["total_study_seconds"], out["total_study_seconds"]))
        check("city hours are the same number", state["hours"] == 10.5, state["hours"])

        b = _mk_student(c, "Total B")
        start = _local(c, 1, "23:30")
        _post(b, _body(start, minutes=60))
        week = _streak(b)["weekly_activity"]
        check("across midnight: nothing lost, all on the start day",
              week[-2]["study_seconds"] == 3600 and week[-1]["study_seconds"] == 0, week[-2:])


# ------------------------------ المدينة ------------------------------

def test_journey_state():
    with tx() as c:
        a = _mk_student(c, "City A")
        s = router.read_my_journey(Response(), session={"id": a, "role": "student"})
        check("before the first session: 0 hours, only the first city",
              s["hours"] == 0 and s["open_cities"] == ["nablus"]
              and s["current_city"]["id"] == "nablus"
              and all(v == [] for v in s["cities"].values()), s)
        check("next item and next city", s["next_item"]["seconds_left"] == H
              and s["next_city"]["id"] == "jenin"
              and s["next_city"]["seconds_left"] == 40 * H, s)

        _hours(c, a, 39.75)
        _, out = _post(a, _body(_now() - timedelta(minutes=30), minutes=25))
        check("the session that reaches 40 h opens Jenin and its items",
              [x["id"] for x in out["new_cities"]] == ["jenin"]
              and {x["id"] for x in out["new_items"]} == {"melon", "jenin_p1"}
              and out["new_cities"][0]["name_ar"] == "جنين", out)
        s = journey.get_journey(a)
        check("state after it: two open cities, Jenin is current",
              s["open_cities"] == ["nablus", "jenin"] and s["current_city"]["id"] == "jenin", s)
        s = router.read_my_journey(Response(), session={"id": a, "role": "student"})
        check("open cities come with their names (the picture may show an older one)",
              s["open_city_names"] == [
                  {"id": "nablus", "name_ar": "نابلس", "name_en": "Nablus"},
                  {"id": "jenin", "name_ar": "جنين", "name_en": "Jenin"}], s)

        z = _mk_student(c, "City Z")
        _hours(c, z, 1000)
        s = journey.get_journey(z)
        check("everything open: no next city, no next item",
              s["next_city"] is None and s["next_item"] is None
              and len(s["open_cities"]) == len(RULES.cities))

        n = _mk_student(c, "City N")
        _hours(c, n, 3599 / H)
        s = journey.get_journey(n)
        check("hours are rounded down: one second short of 1 h stays under 1",
              s["total_study_seconds"] == 3599 and 0.99 < s["hours"] < 1, s["hours"])


def test_layouts():
    with tx() as c:
        a = _mk_student(c, "Layout A")
        _hours(c, a, 45)
        who = lambda items, city="nablus", lang="en": _refused(
            lambda: _save(a, city, items, lang))

        items = [_at("tent", -12, -1), _at("clinic", 0, 0, 1), _at("soap", 5, 0),
                 _at("student_f", 0, 4), _at("ambulance", 3, 4), _at("nablus_p1", -6, 6, 2)]
        out = _save(a, "nablus", items)
        check("a good layout is saved", out["city"] == "nablus" and out["items"] == items)
        check("and comes back in the state", journey.get_journey(a)["cities"]["nablus"] == items)
        _save(a, "nablus", items[:2])
        rows = c.execute("SELECT city_id, layout FROM public.city_layouts "
                         "WHERE student_id = %s;", (a,)).fetchall()
        check("saving again replaces the same row",
              len(rows) == 1 and rows[0]["layout"] == items[:2], rows)
        check("an empty city can be saved", _save(a, "jenin", [])["items"] == [])

        check("unknown city", who([], "atlantis") == (404, "journey_unknown_city"))
        check("locked city", who([], "tulkarm") == (422, "journey_locked_city"))
        check("unknown item", who([_at("castle", 0, 0)]) == (422, "journey_unknown_item"))
        check("locked item", who([_at("imaging", 0, 0)]) == (422, "journey_locked_item"))
        check("item of another city, both ways",
              who([_at("melon", 0, 0)]) == (422, "journey_wrong_city")
              and who([_at("soap", 0, 0)], "jenin") == (422, "journey_wrong_city"))
        check("more than 80 items",
              who([_at("tree", 0, 0)] * 81) == (422, "journey_too_many_items"))
        eighty = [_at("tree", x, z) for z in (-1, 0, 1, 2) for x in range(-10, 10)]
        check("exactly 80 items is fine", len(_save(a, "nablus", eighty)["items"]) == 80)
        for x, z in ((-13, 0), (11, 0), (0, -2), (0, 9)):
            check(f"out of the grid at {x},{z}",
                  who([_at("tent", x, z)]) == (422, "journey_out_of_grid"))
        check("rotation swaps the footprint",
              who([_at("clinic", 9, 0)]) is None
              and who([_at("clinic", 10, 0)]) == (422, "journey_out_of_grid")
              and who([_at("clinic", 10, 0, 1)]) is None)
        check("overlap", who([_at("tent", 0, 0), _at("tree", 1, 1)])
              == (422, "journey_items_overlap"))
        check("touching is not an overlap",
              who([_at("tent", 0, 0), _at("tree", 2, 0)]) is None)
        check("building on the road, also by its edge",
              who([_at("tent", 0, 4)]) == (422, "journey_on_road")
              and who([_at("tent", 0, 3)]) == (422, "journey_on_road")
              and who([_at("tent", 0, 2)]) is None
              and who([_at("tent", 0, 6)]) is None)
        check("people and vehicles may be on the road",
              who([_at("nurse", 0, 5), _at("moto", 1, 4)]) is None)

        def bad(**over):
            try:
                CityLayoutSave.model_validate({"items": [{**_at("tree", 0, 0), **over}]})
                return False
            except ValidationError:
                return True
        check("positions must be whole numbers, r 0..3, no extra fields",
              bad(x=0.5) and bad(x="1") and bad(z=True) and bad(r=4) and bad(colour="red"))

        b = _mk_student(c, "Layout B")
        check("another student sees their own empty city",
              journey.get_journey(b)["cities"]["nablus"] == [])


def test_rules_file():
    docker = (BASE_DIR / "Dockerfile").read_text(encoding="utf-8")
    ignore = (BASE_DIR.parent / ".dockerignore").read_text(encoding="utf-8").splitlines()
    check("Docker image carries data.json",
          "COPY --chown=app:app mobile/web/city_journey ./journey" in docker
          and "JOURNEY_DIR=/app/journey" in docker
          and "!mobile/web/city_journey/**" in ignore)
    check("no local item unlocks before its city",
          all(i["hours"] >= RULES.city_index[i["city"]] * 40
              for i in RULES.items.values() if i.get("city")))


def run():
    try:
        conn = _connect()
        ready = conn.execute(
            "SELECT to_regclass('public.city_layouts') AS t;").fetchone()["t"]
        conn.close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach test DB '{TEST_DB}': {exc}")
        return
    if ready is None:
        print("SKIP: apply sql/022_focus_sessions_and_city_layouts.sql to the test DB first.")
        return

    test_migration_runs_twice_and_keeps_old_rows()
    test_save_and_idempotency()
    test_refused_sessions()
    test_overlap()
    test_streak_rules()
    test_equal_totals()
    test_journey_state()
    test_layouts()
    test_rules_file()

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
