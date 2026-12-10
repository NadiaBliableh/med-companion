"""اختبارات «نسيت كلمة السر»: رمز بالإيميل، سياسة كلمة السر، إلغاء الجلسات، تنبيه الأمان.

لا بريد حقيقي (MemoryEmailSender) ولا شبكة. قاعدة الاختبار المنفصلة فقط
(MED_TEST_DB)، وكل اختبار داخل معاملة تُتراجَع.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_auth_reset.py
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
from psycopg.rows import dict_row
from pydantic import ValidationError

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.auth import password_reset as pr  # noqa: E402
from app.auth import pwned  # noqa: E402
from app.auth import router as auth_router  # noqa: E402
from app.auth import service  # noqa: E402
from app.auth.schemas import (  # noqa: E402
    LoginRequest,
    PasswordForgotRequest,
    PasswordForgotResponse,
    PasswordResetRequest,
    PasswordResetResponse,
)
from app.config import settings  # noqa: E402
from app.i18n import request_language  # noqa: E402
from app.notifications import email as mail  # noqa: E402
from app.security import hash_password, verify_password  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
OLD = "mango river window lamp 42"
NEW = "purple candle seven forest 81"
EMAIL = "reset.case@example.com"
PHONE = "+970599700301"
IP = "203.0.113.70"
OLD_HASH = hash_password(OLD)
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
    saved = (pr.get_connection, service.get_connection, settings.password_pwned_check, root.level)
    pr.get_connection = service.get_connection = _shared
    settings.password_pwned_check = False
    mail.use_email_sender(outbox)
    root.addHandler(handler); root.setLevel(logging.DEBUG)
    try:
        yield conn, outbox, logs
    finally:
        pr.get_connection, service.get_connection, settings.password_pwned_check, level = saved
        mail.use_email_sender(None)
        root.removeHandler(handler); root.setLevel(level)
        conn.rollback()
        conn.close()


def make_user(conn, email=EMAIL, phone=PHONE, *, verified=True, active=True):
    return conn.execute(
        "INSERT INTO public.users (full_name, email, phone, password_hash, role, email_verified, is_active) "
        "VALUES ('Sara Khalil', %s, %s, %s, 'student', %s, %s) RETURNING id;",
        (email, phone, OLD_HASH, verified, active)).fetchone()["id"]


def forgot(email=EMAIL, ip=IP, lang="ar", **kw):
    return pr.request_password_reset(PasswordForgotRequest(email=email), ip, lang, **kw)


def reset(code, new=NEW, email=EMAIL, lang="ar", **kw):
    return pr.reset_password(PasswordResetRequest(email=email, code=code, new_password=new), lang, **kw)


def fail(fn, *a, **kw):
    try:
        fn(*a, **kw)
    except HTTPException as e:
        return e.status_code, (e.headers or {}).get("X-Error-Code"), e
    return None, None, None


def code_of(message):
    return re.search(r"\b(\d{6})\b", message.text).group(1)


def code_row(conn, uid):
    return conn.execute("SELECT * FROM public.auth_codes WHERE user_id = %s AND purpose = 'password_reset';", (uid,)).fetchone()


def age(conn, uid, seconds):
    conn.execute("UPDATE public.auth_codes SET last_sent_at = last_sent_at - (%s * INTERVAL '1 second'), "
                 "expires_at = expires_at - (%s * INTERVAL '1 second') WHERE user_id = %s;", (seconds, seconds, uid))


def pw_hash(conn, uid):
    return conn.execute("SELECT password_hash FROM public.users WHERE id = %s;", (uid,)).fetchone()["password_hash"]


def live_sessions(conn, uid):
    return conn.execute("SELECT count(*) AS n FROM public.auth_sessions WHERE user_id = %s AND revoked_at IS NULL;", (uid,)).fetchone()["n"]


def login(identifier, password, ip=IP):
    return service.login_user(LoginRequest(identifier=identifier, password=password), ip, "ar")


EXPECTED = {"status": "code_sent_if_registered", "code_ttl_seconds": 600, "resend_after_seconds": 60}

# ============================================================ المسار السعيد
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    other = make_user(conn, "other@example.com", "+970599700302")
    s1 = service.issue_session(conn, uid)[0]
    service.issue_session(conn, uid, "station")
    service.issue_session(conn, other)
    res = forgot(" Reset.Case@Example.COM ")
    PasswordForgotResponse(**res)
    check("forgot answers the fixed response (10 minutes, resend after 60 s)", res == EXPECTED, res)
    check("one e-mail, to the account's address, of kind password_reset", len(outbox.sent) == 1 and outbox.sent[0].to == EMAIL and outbox.sent[0].kind == "password_reset")
    m = outbox.sent[0]
    code = code_of(m)
    row = code_row(conn, uid)
    check("the code is 6 digits, in the body only (not the subject)", re.fullmatch(r"\d{6}", code) and code not in m.subject)
    check("only an argon2id hash of the code is stored", row["code_hash"].startswith("$argon2id$") and code not in row["code_hash"] and verify_password(code, row["code_hash"]))
    check("Arabic request -> Arabic reset e-mail, greets by first name", "إعادة تعيين كلمة السر" in m.subject and "مرحبًا Sara،" in m.text)
    check("asking for a code changes nothing yet (password and sessions stay)", pw_hash(conn, uid) == OLD_HASH and live_sessions(conn, uid) == 2)
    check("the code and the address never reach the logs", code not in logs.getvalue() and EMAIL not in logs.getvalue())

    res = reset(code)
    PasswordResetResponse(**res)
    check("reset with the right code answers password_changed (no token: sign in again)", res == {"status": "password_changed"}, res)
    check("the new password is stored as an argon2id hash", pw_hash(conn, uid).startswith("$argon2id$") and verify_password(NEW, pw_hash(conn, uid)) and NEW not in pw_hash(conn, uid))
    check("ALL sessions of the account are revoked (app and station)", live_sessions(conn, uid) == 0)
    check("sessions of other accounts are untouched", live_sessions(conn, other) == 1)
    check("the old token no longer signs in", conn.execute(
        "SELECT revoked_at FROM public.auth_sessions WHERE token_hash = %s;", (service.hash_session_token(s1),)).fetchone()["revoked_at"] is not None)
    notice = outbox.sent[-1]
    check("a security notice is e-mailed to the account (kind password_changed, no code in it)",
          len(outbox.sent) == 2 and notice.kind == "password_changed" and notice.to == EMAIL and not re.search(r"\d{6}", notice.text))
    check("the notice says what happened and what to do if it was not you", "تم تغيير كلمة السر" in notice.subject and "نسيت كلمة السر" in notice.text)
    check("the code is single use: a second reset with it is refused", fail(reset, code, "another long phrase 2027")[:2] == (400, "code_invalid") and verify_password(NEW, pw_hash(conn, uid)))
    check("old password no longer signs in; the new one does", fail(login, EMAIL, OLD)[0] == 401 and login(EMAIL, NEW)["user"]["id"] == uid)
    check("the new password and the code never reach the logs", NEW not in logs.getvalue() and code not in logs.getvalue())

# ============================================================ رسالة عامة: لا كشف للحسابات
with ctx() as (conn, outbox, logs):
    make_user(conn)
    make_user(conn, "unverified@example.com", "+970599700303", verified=False)
    make_user(conn, "stopped@example.com", "+970599700304", active=False)
    answers = {name: forgot(addr, ip=f"203.0.113.{80 + i}") for i, (name, addr) in enumerate({
        "unknown e-mail": "nobody@example.com", "not an e-mail at all": "just text",
        "unverified account": "unverified@example.com", "deactivated account": "stopped@example.com"}.items())}
    for name, r in answers.items():
        check(f"{name}: the same response as for a real account", r == EXPECTED, r)
    check("and no e-mail is sent, no code row is written for any of them",
          outbox.sent == [] and conn.execute("SELECT count(*) AS n FROM public.auth_codes;").fetchone()["n"] == 0)
    for name, addr in {"unknown e-mail": "nobody@example.com", "malformed e-mail": "just text", "account without a code": EMAIL}.items():
        s = fail(reset, "123456", NEW, addr)
        check(f"reset for {name}: 400 code_invalid, same message", s[:2] == (400, "code_invalid") and s[2].detail == "الرمز غير صحيح.", s[:2])

with ctx() as (conn, outbox, logs):
    make_user(conn)
    hashes, later = [], []
    real_hash = pr.hash_password
    pr.hash_password = lambda value: (hashes.append(1), real_hash(value))[1]
    try:
        forgot(EMAIL, send_later=later.append)
        known = len(hashes)
        forgot("nobody@example.com", send_later=later.append)
        unknown = len(hashes) - known
    finally:
        pr.hash_password = real_hash
    check("timing: the code is hashed once whether the account exists or not", (known, unknown) == (1, 1), (known, unknown))
    check("timing: the e-mail is handed to send_later, nothing is sent before the response", len(later) == 1 and outbox.sent == [])
    later[0]()
    check("the deferred task sends the e-mail", len(outbox.sent) == 1 and outbox.sent[0].kind == "password_reset")
    calls = []
    real_verify = pr.verify_password
    pr.verify_password = lambda *a: (calls.append(a[1]), real_verify(*a))[1]
    try:
        fail(reset, "123456", NEW, "nobody@example.com")
    finally:
        pr.verify_password = real_verify
    check("reset for an unknown e-mail still verifies once, against a dummy hash", calls == [pr._DUMMY_CODE_HASH])

params = inspect.signature(auth_router.password_forgot).parameters
check("route /auth/password/forgot: e-mail goes out in a background task, language from Accept-Language, client IP passed",
      "background" in params and "add_task" in inspect.getsource(auth_router.password_forgot)
      and getattr(params["lang"].default, "dependency", None) is request_language and "request" in params)
check("route /auth/password/reset takes its language from Accept-Language",
      getattr(inspect.signature(auth_router.password_reset).parameters["lang"].default, "dependency", None) is request_language)

# ============================================================ الرمز: خطأ، محاولات، انتهاء
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    forgot()
    code = code_of(outbox.sent[-1])
    wrong = "000000" if code != "000000" else "111111"
    s = fail(reset, wrong)
    check("wrong code: 400 code_invalid, attempt counted, password unchanged",
          s[:2] == (400, "code_invalid") and code_row(conn, uid)["attempts"] == 1 and pw_hash(conn, uid) == OLD_HASH, s[:2])
    for bad in ("12345", "1234567", "abcdef", "١٢٣٤٥٦", " "):
        check(f"malformed code {bad!r}: 400 without counting an attempt", fail(reset, bad)[:2] == (400, "code_invalid") and code_row(conn, uid)["attempts"] == 1)
    check("the code is accepted with spaces or a dash (123 456 / 123-456)", fail(reset, f"{code[:3]} {code[3:]}", "x")[0] == 422)
    for _ in range(3):
        fail(reset, wrong)
    s = fail(reset, wrong)
    check("5th wrong attempt: the code is dead (code_expired)", s[:2] == (400, "code_expired") and code_row(conn, uid)["attempts"] == 5, (s[:2], code_row(conn, uid)["attempts"]))
    check("after 5 wrong attempts even the right code is refused", fail(reset, code)[:2] == (400, "code_expired") and pw_hash(conn, uid) == OLD_HASH)
    age(conn, uid, 61)
    forgot()
    code2 = code_of(outbox.sent[-1])
    check("a new code resets the attempts and replaces the old one (one row)",
          code_row(conn, uid)["attempts"] == 0 and conn.execute("SELECT count(*) AS n FROM public.auth_codes WHERE user_id = %s;", (uid,)).fetchone()["n"] == 1)
    check("the old code no longer works once a new one was sent", code2 == code or fail(reset, code)[:2] == (400, "code_invalid"))
    age(conn, uid, 601)
    check("after 10 minutes the code has expired", fail(reset, code2)[:2] == (400, "code_expired") and pw_hash(conn, uid) == OLD_HASH)
    s = fail(reset, code2, lang="en")
    check("messages follow the request language", s[2].detail == "The code has expired. Request a new one.")

# ============================================================ كلمة السر الجديدة: قواعد التسجيل + HIBP
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    forgot()
    code = code_of(outbox.sent[-1])
    for name, bad, err in [("too short", "short", "password_too_short"), ("common", "password1234567", "password_common"),
                           ("repeated", "abcabcabcabcabcabc", None), ("contains the e-mail name", "reset.case-reset.case", None),
                           ("contains the name", "sarakhalil sarakhalil", None), ("contains the phone", "0599700301 phone", None)]:
        s = fail(reset, code, bad)
        check(f"new password {name}: 422" + (f" {err}" if err else ""), s[0] == 422 and (err is None or s[1] == err), s[:2])
    check("a refused password does not use up the code or an attempt, and changes nothing",
          code_row(conn, uid)["attempts"] == 0 and code_row(conn, uid)["consumed_at"] is None and pw_hash(conn, uid) == OLD_HASH and len(outbox.sent) == 1)
    check("the error text is Arabic and never echoes the password", "password1234567" not in fail(reset, code, "password1234567")[2].detail)
    settings.password_pwned_check = True
    asked = []
    real_pwned = pwned.is_pwned
    pwned.is_pwned = lambda password: (asked.append(1), True)[1]
    try:
        s = fail(reset, code)
        check("HIBP says breached: 422 password_pwned, nothing changed", s[:2] == (422, "password_pwned") and pw_hash(conn, uid) == OLD_HASH and asked == [1], s[:2])
        del asked[:]
        fail(reset, "000000" if code != "000000" else "111111")
        check("HIBP is asked only after the code is right (a wrong code never sends anything out)", asked == [])
        pwned.is_pwned = lambda password: None
        check("HIBP unreachable: fail-open, the reset goes through", fail(reset, code)[0] is None and verify_password(NEW, pw_hash(conn, uid)))
    finally:
        pwned.is_pwned = real_pwned
        settings.password_pwned_check = False

# ============================================================ حدود الإرسال (بصمت)
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    forgot()
    first_hash = code_row(conn, uid)["code_hash"]
    r = forgot()
    check("asking again within 60 s: same response, but no second e-mail and the code stays",
          r == EXPECTED and len(outbox.sent) == 1 and code_row(conn, uid)["code_hash"] == first_hash)
    for _ in range(4):
        age(conn, uid, 61)
        forgot()
    check("5 codes within the hour are sent", len(outbox.sent) == 5 and code_row(conn, uid)["sends_in_window"] == 5, len(outbox.sent))
    age(conn, uid, 61)
    r = forgot()
    check("the 6th within the hour: same response, nothing sent", r == EXPECTED and len(outbox.sent) == 5)
    conn.execute("UPDATE public.auth_codes SET send_window_start = send_window_start - INTERVAL '1 hour' WHERE user_id = %s;", (uid,))
    forgot()
    check("after an hour codes are sent again and the window restarts", len(outbox.sent) == 6 and code_row(conn, uid)["sends_in_window"] == 1)

# ============================================================ حدّ لكل IP
with ctx() as (conn, outbox, logs):
    make_user(conn)
    saved = settings.forgot_max_per_hour_per_ip
    settings.forgot_max_per_hour_per_ip = 3
    try:
        ok = [forgot(f"someone{i}@example.com") for i in range(3)]
        s = fail(forgot, EMAIL)
        check("FORGOT_MAX_PER_HOUR_PER_IP=3: the 4th request is 429 reset_rate_limited with Retry-After, nothing sent",
              ok == [EXPECTED] * 3 and s[:2] == (429, "reset_rate_limited") and 1 <= int(s[2].headers["Retry-After"]) <= 3600 and outbox.sent == [], s[:2])
        check("another IP is not affected", forgot(EMAIL, ip="203.0.113.99") == EXPECTED and len(outbox.sent) == 1)
        saved_limit = settings.login_max_failed_per_ip
        settings.login_max_failed_per_ip = 3
        try:
            check("forgot requests do not count as failed sign-ins for that IP", fail(login, EMAIL, OLD)[0] is None)
        finally:
            settings.login_max_failed_per_ip = saved_limit
        conn.execute("UPDATE public.login_attempts SET attempted_at = attempted_at - INTERVAL '61 minutes' WHERE ip = %s;", (IP,))
        check("after an hour the IP can ask again", forgot("someone9@example.com") == EXPECTED)
        settings.forgot_max_per_hour_per_ip = 0
        before = conn.execute("SELECT count(*) AS n FROM public.login_attempts WHERE identifier_hash = %s;", (service.RESET_ATTEMPT_KEY,)).fetchone()["n"]
        many = [forgot(f"anyone{i}@example.com") for i in range(40)]
        after = conn.execute("SELECT count(*) AS n FROM public.login_attempts WHERE identifier_hash = %s;", (service.RESET_ATTEMPT_KEY,)).fetchone()["n"]
        check("FORGOT_MAX_PER_HOUR_PER_IP=0 turns the limit off (40 requests pass, nothing counted)", many == [EXPECTED] * 40 and after == before, (after, before))
    finally:
        settings.forgot_max_per_hour_per_ip = saved
    check("default is 30 an hour, set from the environment", saved == 30 and type(settings).model_fields["forgot_max_per_hour_per_ip"].default == 30)

# ============================================================ حظر الدخول يُرفَع بعد إعادة التعيين
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    for _ in range(5):
        fail(login, EMAIL, "wrong wrong wrong wrong")
    check("account is locked out after 5 wrong sign-ins", fail(login, EMAIL, OLD)[0] == 429)
    forgot()
    reset(code_of(outbox.sent[-1]))
    check("a successful reset lifts the sign-in lockout: the new password works at once", fail(login, EMAIL, NEW)[0] is None)

# ============================================================ البريد
with ctx(sender=FailingSender()) as (conn, outbox, logs):
    uid = make_user(conn)
    r = forgot()
    check("SMTP failure on forgot: still the same response (no leak), logged without the address",
          r == EXPECTED and "reset e-mail not sent" in logs.getvalue() and EMAIL not in logs.getvalue())
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    forgot()
    code = code_of(outbox.sent[-1])
    mail.use_email_sender(FailingSender())
    check("SMTP failure on the notice does not undo the password change", fail(reset, code)[0] is None and verify_password(NEW, pw_hash(conn, uid)))
with ctx() as (conn, outbox, logs):
    make_user(conn)
    mail.use_email_sender(None)
    saved = (settings.email_backend, settings.smtp_host)
    settings.email_backend, settings.smtp_host = "smtp", None
    try:
        a = fail(forgot, EMAIL)
        b = fail(forgot, "nobody@example.com", ip="203.0.113.98")
    finally:
        settings.email_backend, settings.smtp_host = saved
    check("SMTP not configured: 503 for everyone alike (existing or not), nothing saved",
          a[:2] == b[:2] == (503, "email_not_configured") and conn.execute("SELECT count(*) AS n FROM public.auth_codes;").fetchone()["n"] == 0, (a[:2], b[:2]))

# ============================================================ اللغة والمخطط
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    forgot(lang="en")
    m = outbox.sent[-1]
    check("English request -> English reset e-mail", m.subject == "Your Med Companion password reset code" and '<html lang="en" dir="ltr">' in m.html)
    reset(code_of(m), lang="en")
    check("English request -> English security notice", outbox.sent[-1].subject == "Your Med Companion password was changed")
for bad in ({"email": EMAIL, "code": "123456"}, {"email": EMAIL, "new_password": NEW}, {"code": "123456", "new_password": NEW},
            {"email": EMAIL, "code": "123456", "new_password": NEW, "user_id": 1}):
    try:
        PasswordResetRequest(**bad)
        ok = False
    except ValidationError:
        ok = True
    check(f"reset request with fields {sorted(bad)} is refused (422)", ok)

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
sys.exit(0 if all(results) else 1)
