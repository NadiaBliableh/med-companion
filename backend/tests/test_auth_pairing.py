"""اختبارات ربط النظارة أو المحطة بكود (RFC 8628): طلب الكود، السؤال الدوري وردوده،
الموافقة والرفض من التطبيق، وحدود المحاولات.

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB)، وكل اختبار داخل معاملة تُتراجَع.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_auth_pairing.py
"""

import inspect
import io
import json
import logging
import os
import re
import sys
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException
from fastapi.security import HTTPAuthorizationCredentials
from psycopg.rows import dict_row
from pydantic import ValidationError

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app import dependencies as deps  # noqa: E402
from app.auth import devices  # noqa: E402
from app.auth import pairing  # noqa: E402
from app.auth import router as auth_router  # noqa: E402
from app.auth import service  # noqa: E402
from app.auth.schemas import (  # noqa: E402
    DeviceCodeResponse,
    DeviceDecisionResponse,
    DeviceRequestInfo,
    DeviceTokenRequest,
    DeviceUserCodeRequest,
    LoginRequest,
    LoginResponse,
)
from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.notifications import email as mail  # noqa: E402
from app.security import hash_password, hash_session_token  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")


def _no_connection_outside_ctx():
    raise AssertionError("database used outside ctx(): tests run on the test database only")


# حارس: أي استعلام خارج ctx() يفشل فورًا بدل أن يصل إلى قاعدة غير قاعدة الاختبار.
for _module in (service, devices, deps, pairing):
    _module.get_connection = _no_connection_outside_ctx
PASSWORD = "mango river window lamp 42"
EMAIL = "pairing.case@example.com"
PHONE = "+970599700501"
IP = "203.0.113.90"
HEADSET_IP = "203.0.113.91"
HEADSET = {"id": "44444444-4444-4444-8444-444444444444", "label": "Quest Browser"}
PHONE_APP = {"id": "55555555-5555-4555-8555-555555555555", "label": "Android app"}
PASSWORD_HASH = hash_password(PASSWORD)
results = []


def check(label, cond, extra=""):
    results.append(bool(cond))
    print("PASS" if cond else "FAIL", label, f"- {extra}" if (extra != "" and not cond) else "")


@contextmanager
def ctx(code_limit=30):
    conn = psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)
    assert conn.info.dbname == TEST_DB

    @contextmanager
    def _shared():
        yield conn

    outbox = mail.MemoryEmailSender()
    logs = io.StringIO()
    handler = logging.StreamHandler(logs)
    root = logging.getLogger()
    modules = (service, devices, deps, pairing)
    saved = [m.get_connection for m in modules]
    saved_settings = (settings.device_code_max_per_hour_per_ip, root.level)
    for m in modules:
        m.get_connection = _shared
    settings.device_code_max_per_hour_per_ip = code_limit
    mail.use_email_sender(outbox)
    root.addHandler(handler); root.setLevel(logging.DEBUG)
    try:
        yield conn, outbox, logs
    finally:
        for m, original in zip(modules, saved):
            m.get_connection = original
        settings.device_code_max_per_hour_per_ip, level = saved_settings
        mail.use_email_sender(None)
        root.removeHandler(handler); root.setLevel(level)
        conn.rollback()
        conn.close()


def make_user(conn, email=EMAIL, phone=PHONE, *, active=True):
    return conn.execute(
        "INSERT INTO public.users (full_name, email, phone, password_hash, role, email_verified, is_active) "
        "VALUES ('Sara Khalil', %s, %s, %s, 'student', TRUE, %s) RETURNING id;",
        (email, phone, PASSWORD_HASH, active)).fetchone()["id"]


def signed_in(conn, email=EMAIL, phone=PHONE):
    """حساب داخل من التطبيق: (معرّف المستخدم، الجلسة كما يراها المسار)."""
    uid = make_user(conn, email, phone)
    token = service.login_user(LoginRequest(identifier=email, password=PASSWORD), IP, "ar", PHONE_APP,
                               lambda task: task())["access_token"]
    return uid, deps.get_current_session(HTTPAuthorizationCredentials(scheme="Bearer", credentials=token))


def start(device=HEADSET, ip=HEADSET_IP, lang="ar"):
    return pairing.start_device_authorization(device, ip, lang)


def poll(device_code):
    """(النتيجة، None) أو (None، خطأ RFC)."""
    try:
        return pairing.poll_device_token(device_code), None
    except pairing.DeviceTokenError as e:
        return None, e


def code(text):
    return DeviceUserCodeRequest(user_code=text)


def fail(fn, *a, **kw):
    try:
        fn(*a, **kw)
    except HTTPException as e:
        return e.status_code, (e.headers or {}).get("X-Error-Code"), e
    return None, None, None


def row(conn, device_code):
    return conn.execute("SELECT * FROM public.device_authorizations WHERE device_code_hash = %s;",
                        (hash_session_token(device_code),)).fetchone()


def wait(conn, seconds, device_code):
    """يرجّع ساعة آخر سؤال للخلف (محاكاة مرور الوقت بين سؤالين)."""
    conn.execute("UPDATE public.device_authorizations SET last_polled_at = last_polled_at - (%s * INTERVAL '1 second') "
                 "WHERE device_code_hash = %s;", (seconds, hash_session_token(device_code)))


def expire(conn, device_code):
    conn.execute("UPDATE public.device_authorizations SET created_at = created_at - INTERVAL '11 minutes', "
                 "expires_at = CURRENT_TIMESTAMP - INTERVAL '1 second' WHERE device_code_hash = %s;",
                 (hash_session_token(device_code),))


def wrong_attempts(conn, uid, ip=IP):
    return conn.execute("SELECT count(*) AS n FROM public.login_attempts WHERE identifier_hash = %s AND ip = %s;",
                        (pairing.wrong_code_key(uid), ip)).fetchone()["n"]


# ============================================================ شكل الكود
check("user-code alphabet is the RFC 8628 one: 20 consonants, no vowels, no digits",
      pairing.USER_CODE_ALPHABET == "BCDFGHJKLMNPQRSTVWXZ" and not set(pairing.USER_CODE_ALPHABET) & set("AEIOUY0123456789"))
for typed, expected in [("BCDF-GHJK", "BCDFGHJK"), ("bcdf-ghjk", "BCDFGHJK"), ("bcdfghjk", "BCDFGHJK"),
                        ("  BcDf  gHjK ", "BCDFGHJK"), ("BC-DF-GH-JK", "BCDFGHJK"), ("bcdf_ghjk", "BCDFGHJK")]:
    check(f"typed {typed!r} is read as {expected}", pairing.normalize_user_code(typed) == expected)
for typed in ("BCDF-GHJ", "BCDF-GHJKL", "ABCD-EFGH", "BCDF-GH1K", "", None, "BCDF/GHJK", "بسشي-بسشي"):
    check(f"typed {typed!r} is not a code", pairing.normalize_user_code(typed) is None)

# ============================================================ الجهاز يطلب كودًا
with ctx() as (conn, outbox, logs):
    res = start()
    DeviceCodeResponse(**res)
    check("the answer has device_code, user_code, expires_in = 600 and interval = 5",
          res["expires_in"] == 600 and res["interval"] == 5 and set(res) == {"device_code", "user_code", "expires_in", "interval"})
    check("user_code looks like XXXX-XXXX from the allowed letters",
          re.fullmatch(r"[BCDFGHJKLMNPQRSTVWXZ]{4}-[BCDFGHJKLMNPQRSTVWXZ]{4}", res["user_code"]) is not None, res["user_code"])
    check("device_code is long and random (at least 40 characters)", len(res["device_code"]) >= 40)
    r = row(conn, res["device_code"])
    check("only the SHA-256 of device_code is stored",
          r is not None and res["device_code"] not in json.dumps({k: str(v) for k, v in r.items()}))
    check("the request starts pending, with no user, and records the device",
          r["status"] == "pending" and r["user_id"] is None and r["device_id"] == HEADSET["id"] and r["device_label"] == "Quest Browser")
    check("it expires 10 minutes after it was created",
          abs((r["expires_at"] - r["created_at"]).total_seconds() - 600) < 1)
    cols = [c["column_name"] for c in conn.execute(
        "SELECT column_name FROM information_schema.columns WHERE table_name = 'device_authorizations';").fetchall()]
    check("the table has no IP column", not [c for c in cols if "ip" in c.lower()], cols)
    other = start()
    check("two requests get different codes", other["user_code"] != res["user_code"] and other["device_code"] != res["device_code"])
    check("neither code is written to the logs", res["device_code"] not in logs.getvalue() and res["user_code"] not in logs.getvalue())

    # تنظيف بلا مهمة مجدولة
    conn.execute("UPDATE public.device_authorizations SET created_at = created_at - INTERVAL '3 hours', "
                 "expires_at = CURRENT_TIMESTAMP - INTERVAL '2 hours' WHERE device_code_hash = %s;",
                 (hash_session_token(other["device_code"]),))
    start()
    check("requests expired more than an hour ago are deleted when a new one is made", row(conn, other["device_code"]) is None)

with ctx(code_limit=3) as (conn, outbox, logs):
    for _ in range(3):
        start()
    r = fail(start)
    check("code requests are limited per IP: 429 with Retry-After",
          r[:2] == (429, "device_code_rate_limited") and 0 < int(r[2].headers["Retry-After"]) <= 3600, r[:2])
    check("the message is in the request language", r[2].detail == "طلبات كثيرة من هذا الجهاز. يرجى المحاولة بعد قليل.")
    check("another IP is not affected", "user_code" in start(ip="203.0.113.92"))
    uid = make_user(conn)
    check("code requests do not count as failed sign-ins for that IP",
          "access_token" in service.login_user(LoginRequest(identifier=EMAIL, password=PASSWORD), HEADSET_IP, "ar"))

with ctx(code_limit=0) as (conn, outbox, logs):
    for _ in range(6):
        start()
    check("DEVICE_CODE_MAX_PER_HOUR_PER_IP=0 turns the limit off", True)

# ============================================================ السؤال الدوري قبل القرار
with ctx() as (conn, outbox, logs):
    res = start()
    out, err = poll(res["device_code"])
    check("first poll before approval: authorization_pending", out is None and err.error == "authorization_pending")
    out, err = poll(res["device_code"])
    check("asking again at once: slow_down, and the interval grows by 5 seconds",
          err.error == "slow_down" and err.interval == 10 and row(conn, res["device_code"])["poll_interval"] == 10, err.body())
    wait(conn, 6, res["device_code"])
    out, err = poll(res["device_code"])
    check("6 seconds later is now too soon (the interval is 10): slow_down again, interval 15",
          err.error == "slow_down" and err.interval == 15)
    wait(conn, 15, res["device_code"])
    out, err = poll(res["device_code"])
    check("waiting the full interval: authorization_pending again", err.error == "authorization_pending")
    body = err.body()
    check("errors have the RFC 8628 shape: error + error_description", set(body) == {"error", "error_description"})

    fresh = start()
    poll(fresh["device_code"])
    wait(conn, 4.5, fresh["device_code"])
    out, err = poll(fresh["device_code"])
    check("a poll 4.5 seconds after the last one is accepted (1 second of tolerance for the network)",
          err.error == "authorization_pending")

    out, err = poll("x" * 43)
    check("an unknown device_code: invalid_grant", err.error == "invalid_grant")
    out, err = poll("short")
    check("a malformed device_code: invalid_grant (no database lookup)", err.error == "invalid_grant")
    expire(conn, res["device_code"])
    out, err = poll(res["device_code"])
    check("after 10 minutes: expired_token", err.error == "expired_token")

# ============================================================ الطالب يرى الطلب ثم يوافق
with ctx() as (conn, outbox, logs):
    uid, me = signed_in(conn)
    res = start()
    typed = res["user_code"].lower().replace("-", " ")
    info = pairing.lookup_device_request(me, code(typed), IP, "ar")
    DeviceRequestInfo(**info)
    check("lookup shows the device name and when it asked (typed in lower case, with a space)",
          info["device_label"] == "Quest Browser" and info["user_code"] == res["user_code"]
          and info["requested_at"] == row(conn, res["device_code"])["created_at"] and 590 <= info["expires_in"] <= 600, info)
    check("looking does not approve anything", row(conn, res["device_code"])["status"] == "pending" and poll(res["device_code"])[1].error == "authorization_pending")
    check("a correct code is not counted as a wrong attempt", wrong_attempts(conn, uid) == 0)

    outbox.sent.clear()
    done = pairing.approve_device_request(me, code(res["user_code"]), IP, "ar")
    DeviceDecisionResponse(**done)
    r = row(conn, res["device_code"])
    check("approve: the request is approved for this account",
          done["status"] == "approved" and r["status"] == "approved" and r["user_id"] == uid and r["decided_at"] is not None)

    wait(conn, 10, res["device_code"])
    out, err = poll(res["device_code"])
    LoginResponse(**out)
    check("the device's next poll gets a token and the user",
          err is None and len(out["access_token"]) >= 40 and out["user"] == {"id": uid, "full_name": "Sara Khalil", "email": EMAIL, "role": "student"})
    s = conn.execute("SELECT *, EXTRACT(EPOCH FROM (expires_at - created_at)) / 3600 AS hours FROM public.auth_sessions WHERE token_hash = %s;",
                     (hash_session_token(out["access_token"]),)).fetchone()
    check("it is a station session: 12 hours", s["client"] == "station" and abs(float(s["hours"]) - 12) < 0.01)
    check("the session records the headset as the device (connected devices)",
          s["device_id"] == HEADSET["id"] and s["device_label"] == "Quest Browser" and s["last_seen_at"] is not None)
    check("the token works", deps.get_current_session(HTTPAuthorizationCredentials(scheme="Bearer", credentials=out["access_token"]))["id"] == uid)
    listing = [i["device_label"] for i in devices.list_sessions(me)["sessions"]]
    check("the headset shows up in the account's connected devices", listing == ["Android app", "Quest Browser"], listing)
    check("no 'new device' e-mail: the student approved it personally", outbox.sent == [])
    check("the request is now used", row(conn, res["device_code"])["status"] == "used")

    wait(conn, 60, res["device_code"])
    out2, err = poll(res["device_code"])
    check("the token is handed out once: asking again gives invalid_grant", out2 is None and err.error == "invalid_grant")
    n_sessions = conn.execute("SELECT count(*) AS n FROM public.auth_sessions WHERE user_id = %s AND client = 'station';", (uid,)).fetchone()["n"]
    check("and no second session was created", n_sessions == 1)
    check("the used code cannot be approved, denied or looked up again",
          fail(pairing.approve_device_request, me, code(res["user_code"]), IP, "ar")[:2] == (400, "pairing_code_invalid")
          and fail(pairing.deny_device_request, me, code(res["user_code"]), IP, "ar")[:2] == (400, "pairing_code_invalid")
          and fail(pairing.lookup_device_request, me, code(res["user_code"]), IP, "ar")[:2] == (400, "pairing_code_invalid"))
    check("nothing secret in the logs (no device_code, user_code, token or e-mail)",
          res["device_code"] not in logs.getvalue() and res["user_code"] not in logs.getvalue()
          and out["access_token"] not in logs.getvalue() and EMAIL not in logs.getvalue())

# ============================================================ الرفض
with ctx() as (conn, outbox, logs):
    uid, me = signed_in(conn)
    res = start()
    done = pairing.deny_device_request(me, code(res["user_code"]), IP, "ar")
    check("deny: the request is denied", done["status"] == "denied" and row(conn, res["device_code"])["status"] == "denied")
    out, err = poll(res["device_code"])
    check("the device's next poll gets access_denied and no token", out is None and err.error == "access_denied")
    check("a denied request cannot be approved afterwards",
          fail(pairing.approve_device_request, me, code(res["user_code"]), IP, "ar")[:2] == (400, "pairing_code_invalid"))
    check("no station session was created",
          conn.execute("SELECT count(*) AS n FROM public.auth_sessions WHERE user_id = %s AND client = 'station';", (uid,)).fetchone()["n"] == 0)

# ============================================================ انتهاء الصلاحية والحساب الموقوف
with ctx() as (conn, outbox, logs):
    uid, me = signed_in(conn)
    res = start()
    expire(conn, res["device_code"])
    r = fail(pairing.approve_device_request, me, code(res["user_code"]), IP, "ar")
    check("an expired code cannot be approved: same message as a wrong one",
          r[:2] == (400, "pairing_code_invalid") and r[2].detail == "الكود غير صحيح أو انتهت صلاحيته.", r[:2])
    check("it still shows as pending in the table (nobody decided), and the device gets expired_token",
          row(conn, res["device_code"])["status"] == "pending" and poll(res["device_code"])[1].error == "expired_token")

    late = start()
    pairing.approve_device_request(me, code(late["user_code"]), IP, "ar")
    expire(conn, late["device_code"])
    out, err = poll(late["device_code"])
    check("approved but never collected within 10 minutes: expired_token, no token", out is None and err.error == "expired_token")

    blocked = start()
    pairing.approve_device_request(me, code(blocked["user_code"]), IP, "ar")
    conn.execute("UPDATE public.users SET is_active = FALSE WHERE id = %s;", (uid,))
    out, err = poll(blocked["device_code"])
    check("account deactivated after approving: access_denied, no token", out is None and err.error == "access_denied")

# ============================================================ حدّ الأكواد الخاطئة
with ctx() as (conn, outbox, logs):
    uid, me = signed_in(conn)
    res = start()
    r = fail(pairing.lookup_device_request, me, code("ZZZZ-ZZZZ"), IP, "en")
    check("a wrong code: 400 with one generic message",
          r[:2] == (400, "pairing_code_invalid") and r[2].detail == "The code is not correct or has expired.", r[:2])
    check("it is counted", wrong_attempts(conn, uid) == 1)
    fail(pairing.approve_device_request, me, code("not a code"), IP, "ar")
    fail(pairing.deny_device_request, me, code("XXXX-XXXX"), IP, "ar")
    fail(pairing.lookup_device_request, me, code("BCDF-GHJK"), IP, "ar")
    fail(pairing.approve_device_request, me, code("QQQQ-QQQQ"), IP, "ar")
    check("lookup, approve and deny share one counter (5 wrong so far)", wrong_attempts(conn, uid) == 5)
    r = fail(pairing.approve_device_request, me, code(res["user_code"]), IP, "ar")
    check("the 6th try is blocked even with the right code: 429 with Retry-After (15 minutes at most)",
          r[:2] == (429, "pairing_rate_limited") and 0 < int(r[2].headers["Retry-After"]) <= 900, r[:2])
    check("the blocked try approved nothing", row(conn, res["device_code"])["status"] == "pending")
    check("the block is per account + IP: the same account from another IP may still try",
          pairing.lookup_device_request(me, code(res["user_code"]), "198.51.100.7", "ar")["device_label"] == "Quest Browser")
    other_uid, other = signed_in(conn, "pairing.other@example.com", "+970599700502")
    check("another account on the same IP is not blocked",
          pairing.lookup_device_request(other, code(res["user_code"]), IP, "ar")["device_label"] == "Quest Browser")
    check("wrong pairing codes do not lock the password sign-in counter",
          "access_token" in service.login_user(LoginRequest(identifier=EMAIL, password=PASSWORD), IP, "ar"))
    conn.execute("UPDATE public.login_attempts SET attempted_at = attempted_at - INTERVAL '16 minutes' WHERE identifier_hash = %s;",
                 (pairing.wrong_code_key(uid),))
    done = pairing.approve_device_request(me, code(res["user_code"]), IP, "ar")
    check("after 15 minutes the account can approve again", done["status"] == "approved")

with ctx() as (conn, outbox, logs):
    uid, me = signed_in(conn)
    res = start()
    for _ in range(3):
        fail(pairing.lookup_device_request, me, code("ZZZZ-ZZZZ"), IP, "ar")
    pairing.approve_device_request(me, code(res["user_code"]), IP, "ar")
    check("a successful approval clears the account's earlier wrong tries", wrong_attempts(conn, uid) == 0)

# ============================================================ حسابان وكود واحد
with ctx() as (conn, outbox, logs):
    uid, me = signed_in(conn)
    other_uid, other = signed_in(conn, "pairing.other@example.com", "+970599700502")
    res = start()
    pairing.approve_device_request(me, code(res["user_code"]), IP, "ar")
    check("once one account approved, another account cannot take the same code",
          fail(pairing.approve_device_request, other, code(res["user_code"]), IP, "ar")[:2] == (400, "pairing_code_invalid"))
    wait_code = res["device_code"]
    out, err = poll(wait_code)
    check("the device signs in as the account that approved", out["user"]["id"] == uid)

# ============================================================ المسارات
paths = app.openapi()["paths"]
check("routes exist: /auth/device/code, /token, /lookup, /approve, /deny (all POST)",
      all("post" in paths.get(f"/auth/device/{name}", {}) for name in ("code", "token", "lookup", "approve", "deny")))
for name in ("device_lookup", "device_approve", "device_deny"):
    params = inspect.signature(getattr(auth_router, name)).parameters
    check(f"{name} requires a signed-in session", "session" in params and params["session"].default.dependency is deps.get_current_session)
for name in ("device_code", "device_token"):
    check(f"{name} needs no session (the device is not signed in yet)", "session" not in inspect.signature(getattr(auth_router, name)).parameters)

with ctx() as (conn, outbox, logs):
    response = auth_router.device_token(DeviceTokenRequest(device_code="x" * 43))
    check("an error from /auth/device/token is HTTP 400 with the RFC body and no-store",
          response.status_code == 400 and json.loads(response.body)["error"] == "invalid_grant"
          and response.headers["cache-control"] == "no-store")
    uid, me = signed_in(conn)
    res = start()
    pairing.approve_device_request(me, code(res["user_code"]), IP, "ar")
    response = auth_router.device_token(DeviceTokenRequest(device_code=res["device_code"]))
    data = json.loads(response.body)
    check("success from /auth/device/token is HTTP 200 with the same body as /auth/login, no-store",
          response.status_code == 200 and set(data) == {"access_token", "token_type", "expires_at", "user"}
          and response.headers["cache-control"] == "no-store")
for bad in ({}, {"device_code": ""}, {"device_code": "x" * 201}, {"device_code": "x" * 43, "extra": 1}):
    try:
        DeviceTokenRequest(**bad); ok = False
    except ValidationError:
        ok = True
    check(f"token request {list(bad)}: rejected by validation", ok)

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
