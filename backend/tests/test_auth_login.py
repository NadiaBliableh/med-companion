"""اختبارات الدخول: إيميل أو جوال، مدة الجلسة حسب العميل، حدّ المحاولات، رسالة عامة.

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB)، وكل اختبار داخل معاملة تُتراجَع.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_auth_login.py
"""

import inspect
import io
import logging
import os
import sys
import time
from contextlib import contextmanager
from datetime import datetime, timezone

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row
from pydantic import ValidationError

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.auth import registration as reg  # noqa: E402
from app.auth import router as auth_router  # noqa: E402
from app.auth import service  # noqa: E402
from app.auth.schemas import LoginRequest, LoginResponse  # noqa: E402
from app.config import settings  # noqa: E402
from app.i18n import request_language  # noqa: E402
from app.security import hash_password, hash_session_token  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
PASSWORD = "mango river window lamp 42"
WRONG = "not the right phrase 99"
EMAIL = "login.case@example.com"
PHONE = "+970599700201"
IP = "203.0.113.50"
GENERIC_AR = "البيانات غير صحيحة."
GENERIC_EN = "The details are not correct."
PASSWORD_HASH = hash_password(PASSWORD)
results = []


def check(label, cond, extra=""):
    results.append(bool(cond))
    print("PASS" if cond else "FAIL", label, f"- {extra}" if (extra != "" and not cond) else "")


@contextmanager
def ctx(ip_limit=30):
    conn = psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)
    assert conn.info.dbname == TEST_DB

    @contextmanager
    def _shared():
        yield conn

    calls = []
    real_verify = service.verify_password

    def spy(password, stored_hash):
        calls.append(stored_hash)
        return real_verify(password, stored_hash)

    logs = io.StringIO()
    handler = logging.StreamHandler(logs)
    root = logging.getLogger()
    saved = (service.get_connection, reg.get_connection, settings.login_max_failed_per_ip,
             settings.signup_max_per_hour_per_ip, root.level)
    service.get_connection = reg.get_connection = _shared
    service.verify_password = spy
    settings.login_max_failed_per_ip = ip_limit
    root.addHandler(handler); root.setLevel(logging.DEBUG)
    try:
        yield conn, calls, logs
    finally:
        (service.get_connection, reg.get_connection, settings.login_max_failed_per_ip,
         settings.signup_max_per_hour_per_ip, level) = saved
        service.verify_password = real_verify
        root.removeHandler(handler); root.setLevel(level)
        conn.rollback()
        conn.close()


def make_user(conn, email=EMAIL, phone=PHONE, *, verified=True, active=True):
    return conn.execute(
        "INSERT INTO public.users (full_name, email, phone, password_hash, role, email_verified, is_active) "
        "VALUES ('Sara Khalil', %s, %s, %s, 'student', %s, %s) RETURNING id;",
        (email, phone, PASSWORD_HASH, verified, active)).fetchone()["id"]


def login(identifier=EMAIL, password=PASSWORD, ip=IP, lang="ar", **extra):
    return service.login_user(LoginRequest(identifier=identifier, password=password, **extra), ip, lang)


def fail(*a, **kw):
    try:
        login(*a, **kw)
    except HTTPException as e:
        return e.status_code, (e.headers or {}).get("X-Error-Code"), e
    return None, None, None


def attempts(conn, ip=IP):
    return conn.execute("SELECT count(*) AS n FROM public.login_attempts WHERE ip = %s;", (ip,)).fetchone()["n"]


def session_row(conn, token):
    return conn.execute(
        "SELECT client, EXTRACT(EPOCH FROM (expires_at - created_at)) / 3600 AS hours "
        "FROM public.auth_sessions WHERE token_hash = %s;", (hash_session_token(token),)).fetchone()


def age_attempts(conn, seconds, ip=IP):
    conn.execute("UPDATE public.login_attempts SET attempted_at = attempted_at - (%s * INTERVAL '1 second') WHERE ip = %s;", (seconds, ip))


# ============================================================ الدخول بالإيميل أو الجوال
with ctx() as (conn, calls, logs):
    uid = make_user(conn)
    res = login()
    LoginResponse(**res)
    check("e-mail + password signs in; response has token, expiry and the user",
          res["user"] == {"id": uid, "full_name": "Sara Khalil", "email": EMAIL, "role": "student"} and len(res["access_token"]) >= 40)
    check("e-mail is matched without regard to case or spaces", login("  Login.Case@EXAMPLE.com ")["user"]["id"] == uid)
    for typed in ("0599700201", "+970599700201", "+972599700201", "0599 700 201", "00970599700201"):
        r = fail(typed)
        check(f"phone as {typed!r} signs in to the same account", r[0] is None, r[:2])
    check("a successful sign-in leaves no attempt rows behind", attempts(conn) == 0, attempts(conn))
    check("only the SHA-256 of the token is stored", session_row(conn, res["access_token"]) is not None
          and conn.execute("SELECT 1 FROM public.auth_sessions WHERE token_hash = %s;", (res["access_token"],)).fetchone() is None)

# ============================================================ مدة الجلسة حسب العميل
with ctx() as (conn, calls, logs):
    make_user(conn)
    app_s = session_row(conn, login()["access_token"])
    app_s2 = session_row(conn, login(client="app")["access_token"])
    station = session_row(conn, login(client="station")["access_token"])
    check("no client given -> app session, 30 days", app_s["client"] == "app" and round(app_s["hours"]) == 720, dict(app_s))
    check("client=app -> 30 days", app_s2["client"] == "app" and round(app_s2["hours"]) == 720)
    check("client=station -> 12 hours", station["client"] == "station" and round(station["hours"]) == 12, dict(station))
    res = login(client="station")
    left = (res["expires_at"] - datetime.now(timezone.utc)).total_seconds() / 3600
    check("expires_at in the response matches (station: about 12 h from now)", 11.9 < left < 12.1, left)
    try:
        LoginRequest(identifier=EMAIL, password=PASSWORD, client="kiosk")
        ok = False
    except ValidationError:
        ok = True
    check("an unknown client value is refused (422)", ok)
    old = LoginRequest(email=EMAIL, password=PASSWORD)
    check("old request shape {email, password} is still accepted", old.identifier == EMAIL and service.login_user(old, IP, "ar")["user"]["email"] == EMAIL)
    for bad in ({}, {"identifier": "   "}, {"email": ""}):
        try:
            LoginRequest(password=PASSWORD, **bad)
            ok = False
        except ValidationError:
            ok = True
        check(f"no identifier ({bad}) is refused (422)", ok)

# ============================================================ رسالة عامة واحدة + التوقيت
with ctx() as (conn, calls, logs):
    make_user(conn)
    make_user(conn, "unverified@example.com", "+970599700202", verified=False)
    make_user(conn, "stopped@example.com", "+970599700203", active=False)
    cases = {
        "wrong password": fail(EMAIL, WRONG, ip="203.0.113.1"),
        "unknown e-mail": fail("nobody@example.com", PASSWORD, ip="203.0.113.2"),
        "unknown phone": fail("0599700299", PASSWORD, ip="203.0.113.3"),
        "not an e-mail or phone at all": fail("just some text", PASSWORD, ip="203.0.113.4"),
        "unverified e-mail, right password": fail("unverified@example.com", PASSWORD, ip="203.0.113.5"),
        "unverified e-mail, by phone": fail("0599700202", PASSWORD, ip="203.0.113.6"),
        "deactivated account, right password": fail("stopped@example.com", PASSWORD, ip="203.0.113.7"),
    }
    for name, r in cases.items():
        check(f"{name}: 401 invalid_credentials", r[:2] == (401, "invalid_credentials"), r[:2])
    details = {r[2].detail for r in cases.values()}
    headers = {tuple(sorted(r[2].headers.items())) for r in cases.values()}
    check("every failure gives exactly the same message and headers", details == {GENERIC_AR} and len(headers) == 1, details)
    check("the message does not say what was wrong", not any(w in GENERIC_AR + GENERIC_EN.lower() for w in ("بريد", "إيميل", "كلمة", "email", "password", "verif")))
    check("English request -> the same single English message", fail(EMAIL, WRONG, ip="203.0.113.8", lang="en")[2].detail == GENERIC_EN)
    check("no sessions were created by any failure",
          conn.execute("SELECT count(*) AS n FROM public.auth_sessions s JOIN public.users u ON u.id = s.user_id "
                       "WHERE u.email IN (%s, 'unverified@example.com', 'stopped@example.com');", (EMAIL,)).fetchone()["n"] == 0)
    text = logs.getvalue()
    check("nothing typed reaches the logs (password, e-mail)", WRONG not in text and PASSWORD not in text and "nobody@example.com" not in text)

with ctx() as (conn, calls, logs):
    make_user(conn)
    del calls[:]
    fail(EMAIL, WRONG, ip="203.0.113.11")
    check("existing account: the password is checked once, against the account's hash", calls == [PASSWORD_HASH])
    del calls[:]
    fail("nobody@example.com", WRONG, ip="203.0.113.12")
    check("unknown account: the password is STILL checked once, against the fixed dummy hash",
          calls == [service.DUMMY_PASSWORD_HASH], len(calls))
    del calls[:]
    fail("just some text", WRONG, ip="203.0.113.13")
    check("malformed identifier: checked against the dummy hash too", calls == [service.DUMMY_PASSWORD_HASH])
    check("the dummy hash is a real argon2id hash, fixed for the process, and matches no account",
          service.DUMMY_PASSWORD_HASH.startswith("$argon2id$") and service.DUMMY_PASSWORD_HASH != PASSWORD_HASH)
    t = time.perf_counter(); fail(EMAIL, WRONG, ip="203.0.113.14"); known = time.perf_counter() - t
    t = time.perf_counter(); fail("nobody@example.com", WRONG, ip="203.0.113.15"); unknown = time.perf_counter() - t
    check("response time is of the same order for a known and an unknown account", 0.33 < known / unknown < 3, (round(known, 3), round(unknown, 3)))

# ============================================================ 5 محاولات / 15 دقيقة لنفس الحساب + IP
with ctx() as (conn, calls, logs):
    make_user(conn)
    first = [fail(EMAIL, WRONG)[:2] for _ in range(5)]
    check("5 wrong attempts are each answered 401", first == [(401, "invalid_credentials")] * 5, first)
    del calls[:]
    s = fail(EMAIL, WRONG)
    check("the 6th is 429 login_rate_limited with Retry-After (1..900 s)",
          s[:2] == (429, "login_rate_limited") and 1 <= int(s[2].headers["Retry-After"]) <= 900, s[:2])
    check("while blocked the password is not even checked, and no row is added", calls == [] and attempts(conn) == 5, (len(calls), attempts(conn)))
    s = fail(EMAIL, PASSWORD)
    check("the right password is refused too while blocked", s[:2] == (429, "login_rate_limited"))
    check("429 message follows the request language", "محاولات دخول كثيرة" in s[2].detail and "Too many" in fail(EMAIL, PASSWORD, lang="en")[2].detail)
    for typed in ("0599700201", "+972599700201", " Login.Case@EXAMPLE.com "):
        check(f"the same account typed as {typed!r} is blocked too (one counter per account)", fail(typed, PASSWORD)[:2] == (429, "login_rate_limited"))
    check("one counter: still exactly 5 rows for the account", attempts(conn) == 5, attempts(conn))
    check("the same account from another IP is not blocked", fail(EMAIL, PASSWORD, ip="203.0.113.60")[0] is None)
    check("another account from the blocked IP is not blocked (wrong password -> 401)", fail("other@example.com", WRONG)[:2] == (401, "invalid_credentials"))
    age_attempts(conn, 10 * 60)
    s = fail(EMAIL, PASSWORD)
    check("still blocked after 10 minutes, Retry-After is about 5 minutes", s[0] == 429 and 290 <= int(s[2].headers["Retry-After"]) <= 300, s[2].headers.get("Retry-After") if s[2] else s)
    age_attempts(conn, 5 * 60 + 1)
    check("after 15 minutes the account can sign in again", fail(EMAIL, PASSWORD)[0] is None)

with ctx() as (conn, calls, logs):
    make_user(conn)
    for _ in range(4):
        fail(EMAIL, WRONG)
    check("4 wrong then the right password: signs in", fail(EMAIL, PASSWORD)[0] is None)
    again = [fail(EMAIL, WRONG)[0] for _ in range(5)]
    check("success resets the counter: 5 more wrong attempts are allowed before the block", again == [401] * 5 and fail(EMAIL, WRONG)[0] == 429, again)

with ctx() as (conn, calls, logs):
    make_user(conn)
    mixed = [fail(t, WRONG)[0] for t in (EMAIL, "0599700201", EMAIL, "+970599700201", "+972599700201")]
    check("e-mail and phone of one account share the 5 attempts (3 by phone + 2 by e-mail)", mixed == [401] * 5, mixed)
    check("the 6th is blocked whichever one is typed", fail(EMAIL, PASSWORD)[0] == 429 and fail("0599700201", PASSWORD)[0] == 429)
    keys = conn.execute("SELECT count(DISTINCT identifier_hash) AS n FROM public.login_attempts WHERE ip = %s;", (IP,)).fetchone()["n"]
    check("all of them are stored under one key", keys == 1, keys)
    age_attempts(conn, 15 * 60 + 1)
    for _ in range(3):
        fail("0599700201", WRONG)
    check("signing in by e-mail clears the attempts made by phone", fail(EMAIL, PASSWORD)[0] is None and attempts(conn) == 0, attempts(conn))

with ctx() as (conn, calls, logs):
    make_user(conn)
    ghosts = [fail(t, WRONG)[0] for t in ("ghost@example.com",) * 5]
    check("unknown account: counted on the normalised identifier (5 then blocked, any spelling)",
          ghosts == [401] * 5 and fail(" GHOST@Example.com ", WRONG)[0] == 429)
    phones = [fail(t, WRONG)[0] for t in ("0599700288", "+970599700288", "+972599700288", "0599 700 288", "00970599700288")]
    check("unknown phone: every spelling of the number is one counter", phones == [401] * 5 and fail("0599700288", WRONG)[0] == 429, phones)
    check("unknown identifiers do not block a real account from that IP", fail(EMAIL, PASSWORD)[0] is None)
    import hashlib
    raw = hashlib.sha256(EMAIL.encode()).hexdigest()
    for _ in range(5):
        conn.execute("INSERT INTO public.login_attempts (identifier_hash, ip) VALUES (%s, %s);", (raw, IP))
    check("an account key cannot be hit through a bare identifier hash (prefixed keys)", fail(EMAIL, PASSWORD)[0] is None)

with ctx() as (conn, calls, logs):
    for _ in range(5):
        fail("ghost@example.com", WRONG)
    s = fail("ghost@example.com", WRONG)
    check("an account that does not exist is limited the same way (no way to tell it apart)", s[:2] == (429, "login_rate_limited"))
    row = conn.execute("SELECT identifier_hash FROM public.login_attempts WHERE ip = %s LIMIT 1;", (IP,)).fetchone()
    check("attempt rows keep a SHA-256, never what was typed", len(row["identifier_hash"]) == 64 and "ghost" not in row["identifier_hash"])
    check("no IP on the request -> counted under 'unknown' instead of failing", fail("ghost2@example.com", WRONG, ip=None)[:2] == (401, "invalid_credentials") and attempts(conn, "unknown") == 1)

# ============================================================ حدّ لكل IP على أي حسابات
with ctx(ip_limit=4) as (conn, calls, logs):
    make_user(conn)
    spray = [fail(f"victim{i}@example.com", WRONG)[:2] for i in range(4)]
    check("LOGIN_MAX_FAILED_PER_IP=4: four wrong attempts on four different accounts are 401", spray == [(401, "invalid_credentials")] * 4, spray)
    del calls[:]
    s = fail("victim5@example.com", WRONG)
    check("the next account from that IP is 429 with Retry-After",
          s[:2] == (429, "login_rate_limited") and 1 <= int(s[2].headers["Retry-After"]) <= 900 and calls == [], s[:2])
    check("a real account with the right password is blocked from that IP too", fail(EMAIL, PASSWORD)[0] == 429)
    check("another IP is not affected", fail(EMAIL, PASSWORD, ip="203.0.113.61")[0] is None)
    age_attempts(conn, 15 * 60 + 1)
    check("after 15 minutes the IP can try again", fail(EMAIL, PASSWORD)[0] is None)

with ctx(ip_limit=4) as (conn, calls, logs):
    make_user(conn)
    settings.signup_max_per_hour_per_ip = 30
    for _ in range(6):
        reg._count_signup_request(IP, "ar")
    check("sign-up requests from the IP (same table) do not count as failed sign-ins", attempts(conn) == 6 and fail(EMAIL, PASSWORD)[0] is None)
    for i in range(4):
        fail(f"victim{i}@example.com", WRONG)
    n_signup = conn.execute("SELECT count(*) AS n FROM public.login_attempts WHERE identifier_hash = %s AND ip = %s;", (service.SIGNUP_ATTEMPT_KEY, IP)).fetchone()["n"]
    check("and failed sign-ins do not touch the sign-up counter", n_signup == 6 and reg.SIGNUP_ATTEMPT_KEY == service.SIGNUP_ATTEMPT_KEY, n_signup)

with ctx(ip_limit=0) as (conn, calls, logs):
    many = {fail(f"victim{i}@example.com", WRONG)[0] for i in range(35)}
    check("LOGIN_MAX_FAILED_PER_IP=0 turns the IP limit off (35 accounts, all 401)", many == {401}, many)
    for _ in range(4):
        fail("victim0@example.com", WRONG)
    check("the per-account limit still applies when the IP limit is off", fail("victim0@example.com", WRONG)[0] == 429)

check("default IP limit is 30 and can be set from the environment", type(settings).model_fields["login_max_failed_per_ip"].default == 30)

# ============================================================ المسار
params = inspect.signature(auth_router.login).parameters
check("route /auth/login passes the client IP and takes its language from Accept-Language",
      "request" in params and getattr(params["lang"].default, "dependency", None) is request_language)
src = inspect.getsource(auth_router.login)
check("route sends no-store", "no-store" in src)

# ============================================================ التسجيل ثم الدخول
with ctx() as (conn, calls, logs):
    make_user(conn, "fresh@example.com", "+970599700210")
    token, _ = service.issue_session(conn, conn.execute("SELECT id FROM public.users WHERE email = 'fresh@example.com';").fetchone()["id"])
    check("a session issued without a client (sign-up verify) is an app session of 30 days",
          session_row(conn, token)["client"] == "app" and round(session_row(conn, token)["hours"]) == 720)

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
sys.exit(0 if all(results) else 1)
