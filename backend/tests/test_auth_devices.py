"""اختبارات الأجهزة المتصلة: معرّف الجهاز واسمه، last_seen_at، تنبيه «جهاز جديد»،
قائمة الجلسات وتطليع الأجهزة.

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB)، وكل اختبار داخل معاملة تُتراجَع.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_auth_devices.py
"""

import inspect
import io
import logging
import os
import re
import sys
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException
from fastapi.security import HTTPAuthorizationCredentials
from psycopg.rows import dict_row
from starlette.requests import Request

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app import dependencies as deps  # noqa: E402
from app.auth import devices  # noqa: E402
from app.auth import registration as reg  # noqa: E402
from app.auth import router as auth_router  # noqa: E402
from app.auth import service  # noqa: E402
from app.auth.schemas import (  # noqa: E402
    DeviceSessionsResponse,
    LoginRequest,
    SignupRequest,
    SignupVerifyRequest,
)
from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.notifications import email as mail  # noqa: E402
from app.security import hash_password, hash_session_token  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
PASSWORD = "mango river window lamp 42"
EMAIL = "devices.case@example.com"
PHONE = "+970599700401"
IP = "203.0.113.70"
PHONE_A = {"id": "11111111-1111-4111-8111-111111111111", "label": "Android app"}
PHONE_B = {"id": "22222222-2222-4222-8222-222222222222", "label": "iPhone app"}
LAB_PC = {"id": "33333333-3333-4333-8333-333333333333", "label": "Chrome on Windows"}
NO_ID = {"id": None, "label": "Firefox on Linux"}
PASSWORD_HASH = hash_password(PASSWORD)
results = []


def check(label, cond, extra=""):
    results.append(bool(cond))
    print("PASS" if cond else "FAIL", label, f"- {extra}" if (extra != "" and not cond) else "")


class FailingSender:
    def send(self, message):
        raise mail.EmailSendError("SMTPServerDisconnected")


@contextmanager
def ctx(sender=None):
    conn = psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row)
    assert conn.info.dbname == TEST_DB

    @contextmanager
    def _shared():
        yield conn

    outbox = sender or mail.MemoryEmailSender()
    logs = io.StringIO()
    handler = logging.StreamHandler(logs)
    root = logging.getLogger()
    modules = (service, reg, devices, deps)
    saved = [m.get_connection for m in modules]
    saved_settings = (settings.password_pwned_check, settings.allowed_email_domains, root.level)
    for m in modules:
        m.get_connection = _shared
    settings.password_pwned_check = False
    settings.allowed_email_domains = ""
    mail.use_email_sender(outbox)
    root.addHandler(handler); root.setLevel(logging.DEBUG)
    try:
        yield conn, outbox, logs
    finally:
        for m, original in zip(modules, saved):
            m.get_connection = original
        settings.password_pwned_check, settings.allowed_email_domains, level = saved_settings
        mail.use_email_sender(None)
        root.removeHandler(handler); root.setLevel(level)
        conn.rollback()
        conn.close()


def make_user(conn, email=EMAIL, phone=PHONE):
    return conn.execute(
        "INSERT INTO public.users (full_name, email, phone, password_hash, role, email_verified, is_active) "
        "VALUES ('Sara Khalil', %s, %s, %s, 'student', TRUE, TRUE) RETURNING id;",
        (email, phone, PASSWORD_HASH)).fetchone()["id"]


def login(device=None, *, identifier=EMAIL, client="app", lang="ar", later=None):
    """دخول كما يفعل المسار: الجهاز من الترويسات، والتنبيه يُسلَّم لـsend_later."""
    send_later = later.append if later is not None else (lambda task: task())
    return service.login_user(
        LoginRequest(identifier=identifier, password=PASSWORD, client=client),
        IP, lang, device, send_later)


def current(token):
    """ما يعيده get_current_session لطلب يحمل هذا التوكن."""
    return deps.get_current_session(HTTPAuthorizationCredentials(scheme="Bearer", credentials=token))


def row(conn, token):
    return conn.execute(
        "SELECT * FROM public.auth_sessions WHERE token_hash = %s;", (hash_session_token(token),)).fetchone()


def request_with(headers):
    return Request({"type": "http", "method": "POST", "path": "/auth/login",
                    "headers": [(k.lower().encode("latin-1"), v.encode("latin-1")) for k, v in headers.items()]})


def fail(fn, *a, **kw):
    try:
        fn(*a, **kw)
    except HTTPException as e:
        return e.status_code, (e.headers or {}).get("X-Error-Code")
    return None, None


CHROME_WIN = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) "
              "Chrome/131.0.0.0 Safari/537.36")

# ============================================================ اسم الجهاز ومعرّفه من الترويسات
for ua, expected in [
    (CHROME_WIN, "Chrome on Windows"),
    ("Mozilla/5.0 (X11; Linux x86_64; Quest 3) AppleWebKit/537.36 (KHTML, like Gecko) "
     "OculusBrowser/35.0 Chrome/128.0 VR Safari/537.36", "Quest Browser"),
    ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36 Edg/131.0",
     "Edge on Windows"),
    ("Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
     "Version/18.1 Mobile/15E148 Safari/604.1", "Safari on iPhone"),
    ("Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36",
     "Chrome on Android"),
    ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
     "Version/17.0 Safari/605.1.15", "Safari on Mac"),
    ("Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0", "Firefox on Linux"),
    ("Dart/3.5 (dart:io)", "Unknown device"),
    (None, "Unknown device"),
]:
    check(f"User-Agent -> {expected!r}", devices.label_from_user_agent(ua) == expected,
          devices.label_from_user_agent(ua))

d = devices.device_from_request(request_with(
    {"X-Device-Id": PHONE_A["id"], "X-Device-Name": "Android app", "User-Agent": CHROME_WIN}))
check("X-Device-Id and X-Device-Name are used as sent", d == PHONE_A, d)
d = devices.device_from_request(request_with({"X-Device-Id": LAB_PC["id"], "User-Agent": CHROME_WIN}))
check("no X-Device-Name: the name comes from User-Agent", d == LAB_PC, d)
d = devices.device_from_request(request_with({"User-Agent": CHROME_WIN}))
check("no headers at all: no id, name from User-Agent", d == {"id": None, "label": "Chrome on Windows"}, d)
for bad in ("short", "has spaces in it 1234", "x" * 65, "<script>alert(1)</script>", "id;drop table--"):
    d = devices.device_from_request(request_with({"X-Device-Id": bad, "User-Agent": CHROME_WIN}))
    check(f"malformed X-Device-Id {bad[:12]!r}... is ignored", d["id"] is None)
d = devices.device_from_request(request_with(
    {"X-Device-Id": PHONE_A["id"], "X-Device-Name": "  <b>My\tphone</b> " + "y" * 200}))
check("X-Device-Name is cleaned (no markup, no control characters) and capped at 80",
      len(d["label"]) == 80 and d["label"].startswith("bMy phone/b ") and "<" not in d["label"], d["label"])

# ============================================================ الجلسة تحفظ الجهاز؛ لا IP
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    res = login(PHONE_A)
    s = row(conn, res["access_token"])
    check("the session stores the device id, its name and last_seen_at",
          s["device_id"] == PHONE_A["id"] and s["device_label"] == "Android app" and s["last_seen_at"] is not None)
    cols = [r["column_name"] for r in conn.execute(
        "SELECT column_name FROM information_schema.columns WHERE table_name = 'auth_sessions';").fetchall()]
    check("auth_sessions has no IP column", not [c for c in cols if "ip" in c.lower()], cols)
    check("the raw IP is not stored anywhere in the session row", IP not in " ".join(str(v) for v in s.values()))
    res = login(None)
    s = row(conn, res["access_token"])
    check("a caller that passes no device still signs in (id and name empty)",
          s["device_id"] is None and s["device_label"] is None)

# ============================================================ last_seen_at كل 5 دقائق
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    token = login(PHONE_A)["access_token"]
    first = row(conn, token)["last_seen_at"]
    session = current(token)
    check("the session dependency still returns the user and the session id",
          session["id"] == uid and session["email"] == EMAIL and "session_id" in session and "stale" not in session)
    check("a request within 5 minutes does not rewrite last_seen_at", row(conn, token)["last_seen_at"] == first)
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '4 minutes 50 seconds' WHERE user_id = %s;", (uid,))
    before = row(conn, token)["last_seen_at"]
    current(token)
    check("4:50 after the last update: still not rewritten", row(conn, token)["last_seen_at"] == before)
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '6 minutes' WHERE user_id = %s;", (uid,))
    before = row(conn, token)["last_seen_at"]
    current(token)
    after = row(conn, token)["last_seen_at"]
    check("6 minutes after: the next request updates it", after > before, (before, after))
    current(token)
    check("and the request after that does not write again", row(conn, token)["last_seen_at"] == after)
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = NULL WHERE user_id = %s;", (uid,))
    current(token)
    check("an old session without last_seen_at gets one on its first request", row(conn, token)["last_seen_at"] is not None)

# ============================================================ تنبيه «دخول من جهاز جديد»
with ctx() as (conn, outbox, logs):
    # حساب جديد: التسجيل من الجهاز A
    reg.start_signup(SignupRequest(full_name="Sara Khalil", email=EMAIL, phone=PHONE, password=PASSWORD,
                                   study_year="year_4", accept_terms=True), IP, "ar")
    code = re.search(r"\b(\d{6})\b", outbox.sent[-1].text).group(1)
    signed = reg.verify_signup(SignupVerifyRequest(email=EMAIL, code=code), "ar", PHONE_A)
    s = row(conn, signed["access_token"])
    check("the session created by sign-up stores the device", s["device_id"] == PHONE_A["id"] and s["device_label"] == "Android app")
    outbox.sent.clear()

    login(PHONE_A)
    check("first device after sign-up: signing in again from it sends nothing", outbox.sent == [])

    later = []
    res = login(PHONE_B, later=later)
    check("a device never seen before: the notice is handed to send_later (sent after the response)",
          len(later) == 1 and outbox.sent == [] and len(res["access_token"]) >= 40)
    later[0]()
    m = outbox.sent[-1]
    check("the notice goes to the account's e-mail, kind new_device, with no code in it",
          len(outbox.sent) == 1 and m.to == EMAIL and m.kind == "new_device" and not re.search(r"\b\d{6}\b", m.text))
    check("Arabic request -> Arabic notice with the device name, the client and the time",
          m.subject == "دخول إلى حسابك في Med Companion من جهاز جديد" and "iPhone app" in m.text
          and "التطبيق" in m.text and re.search(r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}", m.text) is not None, m.text)
    check("it says what to do: change the password and sign out the other devices",
          "غيّر كلمة السر" in m.text and "الأجهزة الأخرى" in m.text)
    check("the HTML part is right-to-left and carries the device name too", 'dir="rtl"' in m.html and "iPhone app" in m.html)

    outbox.sent.clear()
    login(PHONE_B)
    check("the same device a second time: no notice", outbox.sent == [])

    login(LAB_PC, client="station", lang="en")
    m = outbox.sent[-1] if outbox.sent else None
    check("station sign-in from a new computer, English request -> English notice",
          m is not None and m.subject == "New device signed in to your Med Companion account"
          and "Chrome on Windows (station page)" in m.text and "change your password" in m.text, m and m.text)

    outbox.sent.clear()
    conn.execute("UPDATE public.auth_sessions SET revoked_at = CURRENT_TIMESTAMP WHERE user_id = %s AND device_id = %s;",
                 (signed["user"]["id"], PHONE_B["id"]))
    login(PHONE_B)
    check("a known device whose session was signed out is still a known device", outbox.sent == [])

    login(NO_ID)
    check("a sign-in without any device id counts as a new device (dropping the header does not hide it)",
          len(outbox.sent) == 1 and "Firefox on Linux" in outbox.sent[-1].text)
    check("nothing about the device, the address or the IP in the logs",
          EMAIL not in logs.getvalue() and IP not in logs.getvalue() and PHONE_B["id"] not in logs.getvalue())

with ctx() as (conn, outbox, logs):
    # حساب قديم: جلساته قبل هذه الخاصية بلا معرّف جهاز
    uid = make_user(conn)
    conn.execute("INSERT INTO public.auth_sessions (user_id, token_hash, expires_at) "
                 "VALUES (%s, %s, CURRENT_TIMESTAMP + INTERVAL '1 day');", (uid, hash_session_token("old-token-" + "x" * 30)))
    login(PHONE_A)
    check("an account from before this feature: its first sign-in with a device id sends nothing", outbox.sent == [])
    login(PHONE_B)
    check("...and from then on a second device is announced", len(outbox.sent) == 1 and "iPhone app" in outbox.sent[-1].text)

with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    login(PHONE_A)
    other = make_user(conn, "devices.other@example.com", "+970599700402")
    login(PHONE_A, identifier="devices.other@example.com")
    check("a device known to one account is not 'known' for another account's first sign-in rule "
          "(first device of each account: no notice)", outbox.sent == [])
    login(PHONE_B, identifier="devices.other@example.com")
    check("the notice goes only to the account that signed in",
          [m.to for m in outbox.sent] == ["devices.other@example.com"])

with ctx(FailingSender()) as (conn, outbox, logs):
    uid = make_user(conn)
    login(PHONE_A)
    res = login(PHONE_B)
    check("if the notice cannot be sent, the sign-in still succeeds", len(res["access_token"]) >= 40)
    check("the failure is logged by type only (no address, no device id)",
          "new-device notice not sent" in logs.getvalue() and EMAIL not in logs.getvalue()
          and PHONE_B["id"] not in logs.getvalue())

with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    login(PHONE_A)
    try:
        service.login_user(LoginRequest(identifier=EMAIL, password="not the right phrase 99"), IP, "ar", PHONE_B,
                           lambda task: task())
    except HTTPException:
        pass
    check("a failed sign-in from a new device sends nothing", outbox.sent == [])

# ============================================================ قائمة الجلسات
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    t_a = login(PHONE_A)["access_token"]
    t_b = login(PHONE_B)["access_token"]
    t_pc = login(LAB_PC, client="station")["access_token"]
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '2 hours' WHERE token_hash = %s;", (hash_session_token(t_a),))
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '3 days' WHERE token_hash = %s;", (hash_session_token(t_b),))
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '1 hour' WHERE token_hash = %s;", (hash_session_token(t_pc),))
    # جلسات يجب ألا تظهر: ملغاة، منتهية، وجلسة حساب آخر
    t_revoked = login(PHONE_A)["access_token"]
    conn.execute("UPDATE public.auth_sessions SET revoked_at = CURRENT_TIMESTAMP WHERE token_hash = %s;", (hash_session_token(t_revoked),))
    conn.execute("INSERT INTO public.auth_sessions (user_id, token_hash, created_at, expires_at, device_label) "
                 "VALUES (%s, %s, CURRENT_TIMESTAMP - INTERVAL '2 days', CURRENT_TIMESTAMP - INTERVAL '1 day', 'Expired phone');",
                 (uid, hash_session_token("expired-token-" + "x" * 30)))
    other = make_user(conn, "devices.other@example.com", "+970599700402")
    t_other = login(PHONE_B, identifier="devices.other@example.com")["access_token"]

    me = current(t_b)                       # الطلب من الجهاز B (الأقدم استخدامًا)
    listing = devices.list_sessions(me)
    DeviceSessionsResponse(**listing)
    items = listing["sessions"]
    check("the list has only this account's active sessions (not revoked, expired or another account's)",
          [i["device_label"] for i in items] == ["iPhone app", "Chrome on Windows", "Android app"],
          [i["device_label"] for i in items])
    check("the current session is first and is the only one marked current",
          [i["current"] for i in items] == [True, False, False] and items[0]["id"] == me["session_id"])
    check("the rest are ordered by last use, newest first", items[1]["last_seen_at"] > items[2]["last_seen_at"])
    check("each item says whether it is the app or the station", [i["client"] for i in items] == ["app", "station", "app"])
    check("the list exposes no token, token hash or device id",
          set(items[0]) == {"id", "device_label", "client", "created_at", "last_seen_at", "current"})
    conn.execute("UPDATE public.auth_sessions SET device_label = NULL, last_seen_at = NULL WHERE token_hash = %s;", (hash_session_token(t_a),))
    old = [i for i in devices.list_sessions(me)["sessions"] if i["id"] == row(conn, t_a)["id"]][0]
    check("an old session without a name shows 'Unknown device' and its sign-in time as last use",
          old["device_label"] == "Unknown device" and old["last_seen_at"] == row(conn, t_a)["created_at"])

    # ---------------------------------------------------------- تطليع جهاز واحد
    id_a, id_pc, id_other = row(conn, t_a)["id"], row(conn, t_pc)["id"], row(conn, t_other)["id"]
    devices.revoke_session(me, id_pc, "ar")
    check("signing out one device revokes exactly that session",
          row(conn, t_pc)["revoked_at"] is not None and row(conn, t_a)["revoked_at"] is None and row(conn, t_b)["revoked_at"] is None)
    check("that device's token stops working at once", fail(current, t_pc)[0] == 401)
    check("signing it out a second time: 404", fail(devices.revoke_session, me, id_pc, "ar") == (404, "session_not_found"))
    check("another account's session: 404, and it is left untouched",
          fail(devices.revoke_session, me, id_other, "ar") == (404, "session_not_found") and row(conn, t_other)["revoked_at"] is None)
    check("an id that does not exist: 404", fail(devices.revoke_session, me, 2_000_000_000, "ar")[0] == 404)
    try:
        devices.revoke_session(me, id_other, "en")
    except HTTPException as e:
        check("the 404 message follows the request language", e.detail == "This device was not found or is already signed out.")
    check("the expired session cannot be 'signed out' either (it is not listed)",
          fail(devices.revoke_session, me, conn.execute("SELECT id FROM public.auth_sessions WHERE device_label = 'Expired phone';").fetchone()["id"], "ar")[0] == 404)

    # ---------------------------------------------------------- تطليع كل الأجهزة الأخرى
    t_c = login(LAB_PC, client="station")["access_token"]
    out = devices.revoke_other_sessions(me)
    check("sign out all other devices: returns how many were signed out", out == {"revoked": 2}, out)
    check("this device stays signed in", current(t_b)["session_id"] == me["session_id"])
    check("the others stop working", fail(current, t_a)[0] == 401 and fail(current, t_c)[0] == 401)
    check("another account's session is untouched", current(t_other)["id"] == other)
    check("the list now has this device only", [i["current"] for i in devices.list_sessions(me)["sessions"]] == [True])
    check("nothing left to sign out: 0", devices.revoke_other_sessions(me) == {"revoked": 0})

# ============================================================ صفّ واحد لكل جهاز
# التطبيق بلا قفل البصمة يسجّل الدخول مع كل فتحة: كل دخول جلسة جديدة بنفس X-Device-Id.
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    phone_tokens = [login(PHONE_A)["access_token"] for _ in range(4)]
    for n, t in enumerate(phone_tokens):        # الأقدم دخولًا هو الأقدم استخدامًا
        conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - (%s * INTERVAL '1 hour') "
                     "WHERE token_hash = %s;", (4 - n, hash_session_token(t)))
    me = current(phone_tokens[1])               # الطلب من جلسة ليست الأحدث
    listing = devices.list_sessions(me)
    DeviceSessionsResponse(**listing)
    items = listing["sessions"]
    check("four sign-ins from the same device id: one row", len(items) == 1, len(items))
    check("that row is the current session and is marked current",
          items[0]["current"] is True and items[0]["id"] == me["session_id"], items)
    # (current() above counted as a use of the current session: it is now the latest.)
    latest = max(row(conn, t)["last_seen_at"] for t in phone_tokens)
    check("the row shows the device's latest use (of any of its sessions)",
          items[0]["last_seen_at"] == latest, (items[0]["last_seen_at"], latest))
    # the current session is not the most recently used one: the row still shows the latest use
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '2 minutes' WHERE token_hash = %s;",
                 (hash_session_token(phone_tokens[1]),))
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '1 minute' WHERE token_hash = %s;",
                 (hash_session_token(phone_tokens[3]),))
    one = devices.list_sessions(me)["sessions"]
    check("a sibling session used later: still one row, still the current session, with the later time",
          len(one) == 1 and one[0]["id"] == me["session_id"] and one[0]["current"] is True
          and one[0]["last_seen_at"] == row(conn, phone_tokens[3])["last_seen_at"], one)
    check("the response shape is unchanged",
          set(items[0]) == {"id", "device_label", "client", "created_at", "last_seen_at", "current"})
    check("all four tokens still work (nothing is revoked at sign-in)",
          all(current(t)["id"] == uid for t in phone_tokens))

    # جهاز ثانٍ: صفّ واحد إضافي
    pc_tokens = [login(LAB_PC, client="station")["access_token"] for _ in range(2)]
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '10 minutes' WHERE token_hash = %s;",
                 (hash_session_token(pc_tokens[0]),))
    conn.execute("UPDATE public.auth_sessions SET last_seen_at = CURRENT_TIMESTAMP - INTERVAL '20 minutes' WHERE token_hash = %s;",
                 (hash_session_token(pc_tokens[1]),))
    items = devices.list_sessions(me)["sessions"]
    check("a second device adds one row", [i["device_label"] for i in items] == ["Android app", "Chrome on Windows"],
          [i["device_label"] for i in items])
    check("a device that is not the current one is shown by its most recently used session",
          items[1]["id"] == row(conn, pc_tokens[0])["id"] and items[1]["current"] is False, items[1])

    # نفس معرّف الجهاز مع عميل آخر (التطبيق والمحطة على الجهاز نفسه): صفّان
    t_same_id_station = login(PHONE_A, client="station")["access_token"]
    items = devices.list_sessions(me)["sessions"]
    check("the same device id under another client is its own row",
          sorted((i["device_label"], i["client"]) for i in items)
          == [("Android app", "app"), ("Android app", "station"), ("Chrome on Windows", "station")], items)

    # جلسات بلا معرّف جهاز: صفّ لكل جلسة كما كان
    no_id_tokens = [login(NO_ID)["access_token"] for _ in range(2)]
    items = devices.list_sessions(me)["sessions"]
    check("sessions without a device id are still listed one by one",
          [i["device_label"] for i in items].count("Firefox on Linux") == 2 and len(items) == 5, items)
    check("still exactly one row is marked current, and it is first",
          [i["current"] for i in items] == [True, False, False, False, False])

    # تطليع صفّ جلسة بلا معرّف: تلك الجلسة وحدها
    devices.revoke_session(me, row(conn, no_id_tokens[0])["id"], "ar")
    check("signing out a session without a device id revokes only that session",
          fail(current, no_id_tokens[0])[0] == 401 and current(no_id_tokens[1])["id"] == uid)

    # تطليع صفّ الجهاز الأول من جهاز آخر: كل جلساته الأربع، والباقي كما هو
    from_pc = current(pc_tokens[0])
    phone_row = [i for i in devices.list_sessions(from_pc)["sessions"]
                 if i["device_label"] == "Android app" and i["client"] == "app"]
    check("from the other device the phone is still one row, not current",
          len(phone_row) == 1 and phone_row[0]["current"] is False, phone_row)
    devices.revoke_session(from_pc, phone_row[0]["id"], "ar")
    check("signing out the phone's row revokes all four of its tokens",
          all(fail(current, t)[0] == 401 for t in phone_tokens))
    check("the second device stays signed in (both of its sessions)",
          all(current(t)["id"] == uid for t in pc_tokens))
    check("the same device id under the other client is not touched",
          current(t_same_id_station)["id"] == uid)
    check("the session without a device id is not touched", current(no_id_tokens[1])["id"] == uid)
    check("the phone is gone from the list",
          not [i for i in devices.list_sessions(from_pc)["sessions"]
               if i["device_label"] == "Android app" and i["client"] == "app"])
    check("signing the same row out again: 404",
          fail(devices.revoke_session, from_pc, phone_row[0]["id"], "ar") == (404, "session_not_found"))

    # حساب آخر على نفس معرّف الجهاز (جهاز مشترك): لا يُمَسّ
    other = make_user(conn, "devices.shared@example.com", "+970599700403")
    t_other_pc = login(LAB_PC, identifier="devices.shared@example.com", client="station")["access_token"]
    devices.revoke_session(from_pc, row(conn, pc_tokens[1])["id"], "ar")
    check("signing out a device revokes this account's sessions on it only",
          all(fail(current, t)[0] == 401 for t in pc_tokens) and current(t_other_pc)["id"] == other)

# ============================================================ المسارات
paths = app.openapi()["paths"]
check("routes exist: GET /auth/sessions, DELETE /auth/sessions/{id}, POST /auth/sessions/revoke-others",
      "get" in paths.get("/auth/sessions", {}) and "delete" in paths.get("/auth/sessions/{session_id}", {})
      and "post" in paths.get("/auth/sessions/revoke-others", {}))
for name in ("sessions_list", "sessions_revoke", "sessions_revoke_others"):
    params = inspect.signature(getattr(auth_router, name)).parameters
    check(f"{name} requires a signed-in session", "session" in params and params["session"].default.dependency is deps.get_current_session)
src = inspect.getsource(auth_router.login) + inspect.getsource(auth_router.signup_verify)
check("login and sign-up verification read the device from the request headers", src.count("devices.device_from_request(request)") == 2)
check("login hands the notice to BackgroundTasks (sent after the response)", "background.add_task" in inspect.getsource(auth_router.login))
cors = next(m for m in app.user_middleware if m.cls.__name__ == "CORSMiddleware").kwargs
check("CORS lets a web client send X-Device-Id / X-Device-Name and call DELETE",
      {"X-Device-Id", "X-Device-Name"} <= set(cors["allow_headers"]) and "DELETE" in cors["allow_methods"])
check("CORS still exposes X-Error-Code and Retry-After", {"X-Error-Code", "Retry-After"} <= set(cors["expose_headers"]))
check("CORS never allows every origin and sends no credentials", "*" not in cors["allow_origins"] and not cors.get("allow_credentials"))


def _preflight(origin):
    """طلب preflight على التطبيق نفسه (ASGI مباشرة، بلا شبكة ولا قاعدة بيانات)."""
    import asyncio
    from types import SimpleNamespace
    sent = []
    scope = {"type": "http", "asgi": {"version": "3.0"}, "http_version": "1.1", "method": "OPTIONS",
             "scheme": "https", "path": "/auth/login", "raw_path": b"/auth/login", "query_string": b"",
             "root_path": "", "client": ("127.0.0.1", 1), "server": ("test", 443),
             "headers": [(b"origin", origin.encode()), (b"access-control-request-method", b"POST"),
                         (b"access-control-request-headers", b"content-type,x-device-id")]}

    async def receive():
        return {"type": "http.request", "body": b"", "more_body": False}

    async def send(message):
        sent.append(message)

    asyncio.run(app(scope, receive, send))
    start = next(m for m in sent if m["type"] == "http.response.start")
    return SimpleNamespace(status_code=start["status"],
                           headers={k.decode().lower(): v.decode() for k, v in start["headers"]})


for origin in ("http://localhost:3100", "http://localhost:54321", "http://127.0.0.1:8080", "http://localhost"):
    r = _preflight(origin)
    check(f"CORS allows the local dev origin {origin}",
          r.status_code == 200 and r.headers.get("access-control-allow-origin") == origin)
for origin in ("https://evil.example", "http://localhost.evil.example", "http://localhost:3000.evil.example",
               "http://evil.example/?http://localhost:3000", "https://localhost:3000", "http://192.168.1.5:3000",
               "http://xlocalhost:3000", "null"):
    r = _preflight(origin)
    check(f"CORS refuses {origin}", "access-control-allow-origin" not in r.headers)

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
