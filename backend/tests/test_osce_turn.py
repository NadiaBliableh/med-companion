"""اختبارات خوادم ICE (TURN من Cloudflare) للجلسة المشتركة.

لا نداء حقيقي لـCloudflare: urlopen مُستبدَل، والمفتاحان قيمتان وهميتان.
قاعدة الاختبار المنفصلة فقط (MED_TEST_DB)، وكل اختبار داخل معاملة تُتراجَع.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_turn.py
"""

import io
import json
import logging
import os
import sys
import urllib.error
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row
from pydantic import SecretStr

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce.router import router as osce_router  # noqa: E402
from app.osce import service as osce  # noqa: E402
from app.osce import turn  # noqa: E402
from app.osce.schemas import IceServersResponse  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
FAKE_KEY_ID = "kid-SECRET-0123456789abcdef"
FAKE_TOKEN = "tok-SECRET-fedcba9876543210"
CF_REPLY = {"iceServers": [
    {"urls": ["stun:stun.cloudflare.com:3478", "stun:stun.cloudflare.com:53"]},
    {"urls": ["turn:turn.cloudflare.com:3478?transport=udp",
              "turn:turn.cloudflare.com:3478?transport=tcp",
              "turns:turn.cloudflare.com:5349?transport=tcp",
              "javascript:alert(1)"],
     "username": "temp-user", "credential": "temp-pass", "extra": "dropped"},
]}


class _Resp(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


@contextmanager
def ctx(reply=CF_REPLY, error=None, configured=True):
    conn = psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)

    @contextmanager
    def _shared():
        yield conn

    calls, logs = [], io.StringIO()

    def _urlopen(req, timeout=None):
        calls.append(req)
        if error is not None:
            raise error
        return _Resp(json.dumps(reply).encode() if not isinstance(reply, bytes) else reply)

    handler = logging.StreamHandler(logs)
    handler.setLevel(logging.DEBUG)
    root = logging.getLogger()
    saved = (seed_mod.get_connection, osce.get_connection, turn.get_connection,
             turn.urllib.request.urlopen, settings.cloudflare_turn_key_id,
             settings.cloudflare_turn_api_token, root.level, turn.log.level)
    seed_mod.get_connection = osce.get_connection = turn.get_connection = _shared
    turn.urllib.request.urlopen = _urlopen
    settings.cloudflare_turn_key_id = SecretStr(FAKE_KEY_ID) if configured else None
    settings.cloudflare_turn_api_token = SecretStr(FAKE_TOKEN) if configured else None
    root.addHandler(handler); root.setLevel(logging.DEBUG); turn.log.setLevel(logging.DEBUG)
    turn._recent.clear()
    try:
        yield conn, calls, logs
    finally:
        (seed_mod.get_connection, osce.get_connection, turn.get_connection,
         turn.urllib.request.urlopen, settings.cloudflare_turn_key_id,
         settings.cloudflare_turn_api_token) = saved[:6]
        root.removeHandler(handler); root.setLevel(saved[6]); turn.log.setLevel(saved[7])
        turn._recent.clear()
        conn.rollback()
        conn.close()


def _mk_student(conn, name):
    uid = conn.execute(
        "INSERT INTO public.users (full_name, email, password_hash, role) "
        "VALUES (%s, %s, 'x', 'student') RETURNING id;",
        (name, f"{name.replace(' ', '.').lower()}@test.local")).fetchone()["id"]
    conn.execute(
        "INSERT INTO public.student_profiles (user_id, university, study_year, "
        "preferred_language) VALUES (%s, 'Test U', 'year_4', 'ar');", (uid,))
    return uid


def _session(conn, host):
    seed_mod.seed_case(seed_mod.DEFAULT_SEED)
    cid = conn.execute("SELECT id FROM public.clinical_cases "
                       "WHERE title='Chest pain – Anterior STEMI';").fetchone()["id"]
    return osce.create_session(host, cid)


def _no_secret(*texts):
    for t in texts:
        assert FAKE_KEY_ID not in t and FAKE_TOKEN not in t, "a Cloudflare key leaked"


def _fail(fn, *a):
    try:
        fn(*a)
    except HTTPException as e:
        return e.status_code, str(e.detail)
    raise AssertionError("expected an HTTP error")


def test_participants_get_temporary_credentials_only():
    with ctx() as (conn, calls, logs):
        a, b = _mk_student(conn, "Turn Host One"), _mk_student(conn, "Turn Member One")
        res = _session(conn, a)
        osce.join_session(b, res["join_code"])
        for who in (a, b):
            out = turn.get_ice_servers(res["session_id"], who)
            IceServersResponse(**out)
            body = json.dumps(out)
            _no_secret(body)
            assert "temp-user" in body and "temp-pass" in body
            assert "javascript" not in body and "extra" not in body  # الحقول المعروفة فقط
            assert 0 < out["ttl"] <= turn.TURN_TTL_SECONDS
        # الطلب إلى Cloudflare كما هو مطلوب: المفتاح بالرابط والتوكن بالترويسة، ttl=7200
        req = calls[0]
        assert req.full_url == ("https://rtc.live.cloudflare.com/v1/turn/keys/"
                                + FAKE_KEY_ID + "/credentials/generate-ice-servers")
        assert req.get_method() == "POST"
        assert req.get_header("Authorization") == "Bearer " + FAKE_TOKEN
        assert json.loads(req.data) == {"ttl": 7200}
        _no_secret(logs.getvalue())
        assert "temp-pass" not in logs.getvalue() and "temp-user" not in logs.getvalue()


def test_non_participant_is_refused_without_calling_cloudflare():
    with ctx() as (conn, calls, logs):
        a, c = _mk_student(conn, "Turn Host Two"), _mk_student(conn, "Turn Outsider Two")
        res = _session(conn, a)
        assert _fail(turn.get_ice_servers, res["session_id"], c)[0] == 404
        assert _fail(turn.get_ice_servers, 999999999, a)[0] == 404
        assert calls == []


def test_same_student_reuses_recent_credentials():
    with ctx() as (conn, calls, logs):
        a = _mk_student(conn, "Turn Host Three")
        sid = _session(conn, a)["session_id"]
        turn.get_ice_servers(sid, a)
        turn.get_ice_servers(sid, a)
        assert len(calls) == 1


def test_upstream_failures_become_503_and_leak_nothing():
    url = "https://rtc.live.cloudflare.com/v1/turn/keys/" + FAKE_KEY_ID + "/x"
    errors = [
        urllib.error.HTTPError(url, 401, "Unauthorized " + FAKE_TOKEN, {}, io.BytesIO(b"bad " + FAKE_TOKEN.encode())),
        urllib.error.HTTPError(url, 429, "Too Many", {}, io.BytesIO(b"")),
        urllib.error.URLError("dns " + FAKE_KEY_ID),
        TimeoutError("timed out " + url),
    ]
    for err in errors:
        with ctx(error=err) as (conn, calls, logs):
            a = _mk_student(conn, "Turn Host Four")
            sid = _session(conn, a)["session_id"]
            code, detail = _fail(turn.get_ice_servers, sid, a)
            assert code == 503
            _no_secret(detail, logs.getvalue())
    for bad in (b"not json " + FAKE_TOKEN.encode(), {"iceServers": []}, {"oops": FAKE_KEY_ID},
                {"iceServers": [{"urls": ["turn:turn.cloudflare.com:3478"]}]}):
        with ctx(reply=bad) as (conn, calls, logs):
            a = _mk_student(conn, "Turn Host Five")
            sid = _session(conn, a)["session_id"]
            code, detail = _fail(turn.get_ice_servers, sid, a)
            assert code == 503
            _no_secret(detail, logs.getvalue())


def test_not_configured_is_503_without_any_request():
    with ctx(configured=False) as (conn, calls, logs):
        a = _mk_student(conn, "Turn Host Six")
        sid = _session(conn, a)["session_id"]
        assert _fail(turn.get_ice_servers, sid, a)[0] == 503
        # سطر فارغ في .env (CLOUDFLARE_TURN_KEY_ID=) يُعامَل كغير مضبوط
        settings.cloudflare_turn_key_id = SecretStr("")
        settings.cloudflare_turn_api_token = SecretStr("")
        assert _fail(turn.get_ice_servers, sid, a)[0] == 503
        assert calls == []


def test_route_requires_a_logged_in_student():
    route = [r for r in osce_router.routes
             if getattr(r, "path", "") == "/osce/sessions/{session_id}/ice"]
    assert len(route) == 1 and route[0].methods == {"GET"}
    deps = [d.call.__name__ for d in route[0].dependant.dependencies]
    assert "get_student_session" in deps, deps


def test_settings_never_show_the_keys():
    with ctx() as _:
        _no_secret(repr(settings), str(settings.cloudflare_turn_key_id),
                   str(settings.cloudflare_turn_api_token))


if __name__ == "__main__":
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    failed = 0
    for t in tests:
        try:
            t()
            print(f"PASS {t.__name__}")
        except Exception as e:  # noqa: BLE001
            failed += 1
            import traceback
            traceback.print_exc()
            print(f"FAIL {t.__name__}: {type(e).__name__}")
    print(f"\n{len(tests) - failed}/{len(tests)} passed")
    sys.exit(1 if failed else 0)
