"""اختبارات تعديل الحساب: كلمة السر، الإيميل (برمز)، الجوال، وبيانات الملف.

لا بريد حقيقي (MemoryEmailSender) ولا شبكة. قاعدة الاختبار المنفصلة فقط
(MED_TEST_DB)، وكل اختبار داخل معاملة تُتراجَع.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_auth_account.py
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

from app.auth import account  # noqa: E402
from app.auth import pwned  # noqa: E402
from app.auth import router as auth_router  # noqa: E402
from app.auth import service  # noqa: E402
from app.auth.schemas import (  # noqa: E402
    AccountResponse,
    EmailChangeRequest,
    EmailChangeVerifyRequest,
    LoginRequest,
    PasswordChangeRequest,
    PhoneChangeRequest,
    PhoneVerifyRequest,
)
from app.config import settings  # noqa: E402
from app.dependencies import get_current_session  # noqa: E402
from app.i18n import request_language  # noqa: E402
from app.notifications import email as mail  # noqa: E402
from app.notifications import sms  # noqa: E402
from app.security import hash_password, verify_password  # noqa: E402
from app.students import service as students  # noqa: E402
from app.students.schemas import StudentProfileUpdate  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
OLD = "mango river window lamp 42"
NEW = "purple candle seven forest 81"
WRONG = "not the right phrase 99"
EMAIL = "account.case@example.com"
NEW_EMAIL = "account.new@example.com"
PHONE = "+970599700401"
IP = "203.0.113.120"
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
    saved = (account.get_connection, service.get_connection, students.get_connection,
             settings.password_pwned_check, settings.allowed_email_domains, root.level)
    account.get_connection = service.get_connection = students.get_connection = _shared
    settings.password_pwned_check = False
    settings.allowed_email_domains = ""
    mail.use_email_sender(outbox)
    root.addHandler(handler); root.setLevel(logging.DEBUG)
    try:
        yield conn, outbox, logs
    finally:
        (account.get_connection, service.get_connection, students.get_connection,
         settings.password_pwned_check, settings.allowed_email_domains, level) = saved
        mail.use_email_sender(None)
        root.removeHandler(handler); root.setLevel(level)
        conn.rollback()
        conn.close()


def make_user(conn, email=EMAIL, phone=PHONE, *, phone_verified=False):
    uid = conn.execute(
        "INSERT INTO public.users (full_name, email, phone, password_hash, role, email_verified, phone_verified) "
        "VALUES ('Sara Khalil', %s, %s, %s, 'student', TRUE, %s) RETURNING id;",
        (email, phone, OLD_HASH, phone_verified)).fetchone()["id"]
    conn.execute("INSERT INTO public.student_profiles (user_id, university, study_year, preferred_language) "
                 "VALUES (%s, 'An-Najah National University', 'year_4', 'ar');", (uid,))
    return uid


def session_for(conn, uid, client="app"):
    """جلسة حقيقية + القاموس الذي يعطيه get_current_session للمسارات."""
    token, _ = service.issue_session(conn, uid, client)
    row = conn.execute("SELECT s.id AS session_id, u.id, u.full_name, u.email, u.role FROM public.auth_sessions s "
                       "JOIN public.users u ON u.id = s.user_id WHERE s.token_hash = %s;", (service.hash_session_token(token),)).fetchone()
    return dict(row)


def fail(fn, *a, **kw):
    try:
        fn(*a, **kw)
    except HTTPException as e:
        return e.status_code, (e.headers or {}).get("X-Error-Code"), e
    return None, None, None


def user(conn, uid):
    return conn.execute("SELECT * FROM public.users WHERE id = %s;", (uid,)).fetchone()


def live(conn, uid):
    return {r["id"] for r in conn.execute("SELECT id FROM public.auth_sessions WHERE user_id = %s AND revoked_at IS NULL;", (uid,)).fetchall()}


def code_of(message):
    return re.search(r"\b(\d{6})\b", message.text).group(1)


def code_row(conn, uid, purpose="email_change"):
    return conn.execute("SELECT * FROM public.auth_codes WHERE user_id = %s AND purpose = %s;", (uid, purpose)).fetchone()


def age(conn, uid, seconds):
    conn.execute("UPDATE public.auth_codes SET last_sent_at = last_sent_at - (%s * INTERVAL '1 second'), "
                 "expires_at = expires_at - (%s * INTERVAL '1 second') WHERE user_id = %s;", (seconds, seconds, uid))


def change_pw(s, current=OLD, new=NEW, ip=IP, lang="ar", **kw):
    return account.change_password(s, PasswordChangeRequest(current_password=current, new_password=new), ip, lang, **kw)


def start_email(s, new_email=NEW_EMAIL, current=OLD, ip=IP, lang="ar"):
    return account.start_email_change(s, EmailChangeRequest(current_password=current, new_email=new_email), ip, lang)


def verify_email(s, code, lang="ar", **kw):
    return account.verify_email_change(s, EmailChangeVerifyRequest(code=code), lang, **kw)


def set_phone(s, phone, current=OLD, ip=IP, lang="ar"):
    return account.change_phone(s, PhoneChangeRequest(current_password=current, phone=phone), ip, lang)


def login(identifier, password, ip=IP):
    return service.login_user(LoginRequest(identifier=identifier, password=password), ip, "ar")


# ============================================================ قراءة الحساب
with ctx() as (conn, outbox, logs):
    uid = make_user(conn, phone_verified=True)
    s = session_for(conn, uid)
    res = account.get_account(s)
    AccountResponse(**res)
    check("GET account: e-mail, phone and both verified flags, nothing else",
          res == {"email": EMAIL, "email_verified": True, "phone": PHONE, "phone_verified": True}, res)

# ============================================================ تغيير كلمة السر
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    other = make_user(conn, "other@example.com", "+970599700402")
    s = session_for(conn, uid)
    second = session_for(conn, uid)
    station = session_for(conn, uid, "station")
    theirs = session_for(conn, other)
    conn.execute("INSERT INTO public.auth_codes (user_id, purpose, code_hash, expires_at) VALUES (%s, 'password_reset', 'x', CURRENT_TIMESTAMP + INTERVAL '10 minutes');", (uid,))

    r = fail(change_pw, s, WRONG)
    check("wrong current password: 400 current_password_wrong, nothing changes",
          r[:2] == (400, "current_password_wrong") and user(conn, uid)["password_hash"] == OLD_HASH and len(live(conn, uid)) == 3, r[:2])
    check("the message says only that the current password is wrong", r[2].detail == "كلمة السر الحالية غير صحيحة.")
    r = fail(change_pw, s, OLD, OLD)
    check("new password equal to the current one: 422 password_same", r[:2] == (422, "password_same") and user(conn, uid)["password_hash"] == OLD_HASH, r[:2])
    for name, bad, err in [("too short", "short", "password_too_short"), ("common", "password1234567", "password_common"),
                           ("contains the name", "sarakhalil sarakhalil", "password_personal"), ("contains the phone", "0599700401 phone", "password_personal")]:
        r = fail(change_pw, s, OLD, bad)
        check(f"new password {name}: 422 {err} (same rules as sign-up)", r[:2] == (422, err), r[:2])
    settings.password_pwned_check = True
    real_pwned = pwned.is_pwned
    pwned.is_pwned = lambda password: True
    try:
        r = fail(change_pw, s)
        check("HIBP says breached: 422 password_pwned, nothing changes", r[:2] == (422, "password_pwned") and user(conn, uid)["password_hash"] == OLD_HASH, r[:2])
    finally:
        pwned.is_pwned = real_pwned
        settings.password_pwned_check = False
    check("no e-mail was sent by any refusal", outbox.sent == [])

    res = change_pw(s)
    check("right current + good new password: password_changed", res == {"status": "password_changed"}, res)
    h = user(conn, uid)["password_hash"]
    check("the new password is stored as an argon2id hash", h.startswith("$argon2id$") and verify_password(NEW, h) and not verify_password(OLD, h))
    check("every OTHER session of the account is revoked, the current one stays",
          live(conn, uid) == {s["session_id"]}, (live(conn, uid), s["session_id"], second["session_id"], station["session_id"]))
    check("sessions of other accounts are untouched", live(conn, other) == {theirs["session_id"]})
    m = outbox.sent[-1]
    check("a security notice goes to the account's e-mail (no code in it)", len(outbox.sent) == 1 and m.kind == "password_changed" and m.to == EMAIL and not re.search(r"\d{6}", m.text))
    check("the notice says the OTHER devices were signed out", "الأجهزة الأخرى" in m.text and "كل الأجهزة" not in m.text, m.text)
    check("a pending forgot-password code is cancelled", code_row(conn, uid, "password_reset") is None)
    check("old password no longer signs in, the new one does", fail(login, EMAIL, OLD)[0] == 401 and login(EMAIL, NEW)["user"]["id"] == uid)
    check("passwords never reach the logs", all(p not in logs.getvalue() for p in (OLD, NEW, WRONG)))
    res = change_pw(s, NEW, "another long phrase 2027", lang="en")
    check("English request -> English notice", outbox.sent[-1].subject == "Your Med Companion password was changed" and "other devices" in outbox.sent[-1].text)

# ---- حدّ المحاولات على كلمة السر الحالية
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    tries = [fail(change_pw, s, WRONG)[:2] for _ in range(5)]
    check("5 wrong current passwords are each 400", tries == [(400, "current_password_wrong")] * 5, tries)
    r = fail(change_pw, s, WRONG)
    check("the 6th is 429 with Retry-After (1..900 s)", r[0] == 429 and 1 <= int(r[2].headers["Retry-After"]) <= 900, r[:2])
    check("while blocked the right current password is refused too, and nothing changes",
          fail(change_pw, s)[0] == 429 and user(conn, uid)["password_hash"] == OLD_HASH)
    check("the block also covers changing the e-mail (same counter)", fail(start_email, s)[0] == 429 and outbox.sent == [])
    check("and signing in to that account from that IP (one counter per account)", fail(login, EMAIL, OLD)[0] == 429)
    check("another IP is not blocked", fail(change_pw, s, OLD, NEW, "203.0.113.121")[0] is None)

with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    for _ in range(4):
        fail(change_pw, s, WRONG)
    check("4 wrong then the right one works and resets the counter",
          fail(change_pw, s)[0] is None and [fail(change_pw, s, WRONG)[0] for _ in range(5)] == [400] * 5)

with ctx(sender=FailingSender()) as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    check("SMTP failure on the notice does not undo the password change",
          fail(change_pw, s)[0] is None and verify_password(NEW, user(conn, uid)["password_hash"]) and EMAIL not in logs.getvalue())

with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    later = []
    change_pw(s, send_later=later.append)
    check("the notice is handed to send_later (sent after the response)", len(later) == 1 and outbox.sent == [])

# ============================================================ تغيير الإيميل
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    other = make_user(conn, "taken@example.com", "+970599700403")
    s = session_for(conn, uid)
    second = session_for(conn, uid)
    conn.execute("INSERT INTO public.auth_codes (user_id, purpose, code_hash, expires_at) VALUES (%s, 'password_reset', 'x', CURRENT_TIMESTAMP + INTERVAL '10 minutes');", (uid,))

    r = fail(start_email, s, NEW_EMAIL, WRONG)
    check("wrong current password: 400, no code, no e-mail", r[:2] == (400, "current_password_wrong") and code_row(conn, uid) is None and outbox.sent == [], r[:2])
    for name, bad, err in [("malformed", "not-an-email", None), ("same as current", " Account.Case@EXAMPLE.com ", "email_same")]:
        r = fail(start_email, s, bad)
        check(f"new e-mail {name}: 422" + (f" {err}" if err else ""), r[0] == 422 and (err is None or r[1] == err) and outbox.sent == [], r[:2])
    r = fail(start_email, s, "Taken@Example.com")
    check("e-mail of another account: 409 with a generic message, nothing sent",
          r[:2] == (409, "email_change_failed") and r[2].detail == "تعذّر استعمال هذا البريد." and outbox.sent == [], r[:2])
    settings.allowed_email_domains = "najah.edu"
    check("ALLOWED_EMAIL_DOMAINS applies to the new e-mail too", fail(start_email, s)[:2] == (422, "email_domain_not_allowed")
          and fail(start_email, s, "s1@stu.najah.edu")[0] is None)
    settings.allowed_email_domains = ""
    conn.execute("DELETE FROM public.auth_codes WHERE user_id = %s AND purpose = 'email_change';", (uid,))
    del outbox.sent[:]

    res = start_email(s, "  Account.New@Example.COM ")
    check("start: pending response with the normalised new e-mail, 10 minutes, resend after 60 s",
          res == {"status": "pending_verification", "email": NEW_EMAIL, "code_ttl_seconds": 600, "resend_after_seconds": 60}, res)
    m = outbox.sent[-1]
    code = code_of(m)
    row = code_row(conn, uid)
    check("the code goes to the NEW e-mail only (kind email_change), not in the subject",
          len(outbox.sent) == 1 and m.to == NEW_EMAIL and m.kind == "email_change" and code not in m.subject)
    check("only an argon2id hash of the code is stored, with the new e-mail as target",
          row["code_hash"].startswith("$argon2id$") and code not in row["code_hash"] and row["target"] == NEW_EMAIL)
    check("NOTHING changes before the code: e-mail stays, old e-mail still signs in",
          user(conn, uid)["email"] == EMAIL and login(EMAIL, OLD)["user"]["id"] == uid and fail(login, NEW_EMAIL, OLD)[0] == 401)

    wrong = "000000" if code != "000000" else "111111"
    r = fail(verify_email, s, wrong)
    check("wrong code: 400 code_invalid, attempt counted, e-mail unchanged",
          r[:2] == (400, "code_invalid") and code_row(conn, uid)["attempts"] == 1 and user(conn, uid)["email"] == EMAIL, r[:2])
    check("malformed code: 400 without counting", fail(verify_email, s, "12ab")[:2] == (400, "code_invalid") and code_row(conn, uid)["attempts"] == 1)
    check("another account cannot use this code", fail(verify_email, session_for(conn, other), code)[:2] == (400, "code_invalid") and user(conn, other)["email"] == "taken@example.com")

    res = verify_email(s, code)
    AccountResponse(**res)
    u = user(conn, uid)
    check("right code: the e-mail changes and is marked verified", u["email"] == NEW_EMAIL and u["email_verified"] is True and res["email"] == NEW_EMAIL, res)
    notice = outbox.sent[-1]
    check("a notice goes to the OLD e-mail (kind email_changed, no code, does not reveal the new address)",
          len(outbox.sent) == 2 and notice.to == EMAIL and notice.kind == "email_changed" and not re.search(r"\d{6}", notice.text) and NEW_EMAIL not in notice.text)
    check("the code is single use", code_row(conn, uid) is None and fail(verify_email, s, code)[:2] == (400, "code_invalid"))
    check("sign-in now works with the new e-mail and not with the old one", login(NEW_EMAIL, OLD)["user"]["id"] == uid and fail(login, EMAIL, OLD)[0] == 401)
    check("every OTHER session is revoked after an e-mail change, the current one stays",
          s["session_id"] in live(conn, uid) and second["session_id"] not in live(conn, uid), live(conn, uid))
    check("sessions of other accounts are untouched by it", len(live(conn, other)) >= 1)
    check("the notice says the other devices were signed out", "سُجّل خروجك من الأجهزة الأخرى" in notice.text)
    check("a pending forgot-password code (sent to the old address) is cancelled", code_row(conn, uid, "password_reset") is None)
    check("the session dependency reads the new e-mail from the database", "u.email" in inspect.getsource(get_current_session))
    check("codes and addresses never reach the logs", code not in logs.getvalue() and NEW_EMAIL not in logs.getvalue())

# ---- محاولات الرمز، الانتهاء، إعادة الإرسال
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    start_email(s)
    code = code_of(outbox.sent[-1])
    wrong = "000000" if code != "000000" else "111111"
    for _ in range(4):
        fail(verify_email, s, wrong)
    r = fail(verify_email, s, wrong)
    check("5th wrong code: the code is dead (code_expired), even the right one is refused",
          r[:2] == (400, "code_expired") and fail(verify_email, s, code)[:2] == (400, "code_expired") and user(conn, uid)["email"] == EMAIL, r[:2])
    r = fail(account.resend_email_change, s, "ar")
    check("resend within 60 s: 429 resend_too_soon with Retry-After", r[:2] == (429, "resend_too_soon") and 1 <= int(r[2].headers["Retry-After"]) <= 60, r[:2])
    check("starting again within 60 s is limited the same way", fail(start_email, s)[:2] == (429, "resend_too_soon") and len(outbox.sent) == 1)
    age(conn, uid, 61)
    res = account.resend_email_change(s, "en")
    m = outbox.sent[-1]
    check("resend needs no password, goes to the same new e-mail, in the request language, attempts reset",
          res["email"] == NEW_EMAIL and m.to == NEW_EMAIL and m.subject == "Your Med Companion code to confirm your new e-mail" and code_row(conn, uid)["attempts"] == 0)
    code2 = code_of(m)
    age(conn, uid, 601)
    check("after 10 minutes the code has expired", fail(verify_email, s, code2)[:2] == (400, "code_expired") and user(conn, uid)["email"] == EMAIL)
    for _ in range(3):
        age(conn, uid, 61)
        account.resend_email_change(s, "ar")
    age(conn, uid, 61)
    r = fail(account.resend_email_change, s, "ar")
    check("at most 5 codes an hour: the 6th is 429 resend_limit", r[:2] == (429, "resend_limit") and len(outbox.sent) == 5, (r[:2], len(outbox.sent)))

with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    check("resend with nothing pending: 400 code_expired, nothing sent", fail(account.resend_email_change, s, "ar")[:2] == (400, "code_expired") and outbox.sent == [])
    start_email(s)
    code = code_of(outbox.sent[-1])
    age(conn, uid, 61)
    start_email(s, "third@example.com")
    check("asking for a different new e-mail replaces the pending one (old code is useless)",
          code_row(conn, uid)["target"] == "third@example.com" and (code_of(outbox.sent[-1]) == code or fail(verify_email, s, code)[:2] == (400, "code_invalid")))
    make_user(conn, "third@example.com", "+970599700404")
    r = fail(verify_email, s, code_of(outbox.sent[-1]))
    check("the new e-mail was registered by someone else meanwhile: 409, e-mail unchanged, no notice",
          r[:2] == (409, "email_change_failed") and user(conn, uid)["email"] == EMAIL and all(m.kind != "email_changed" for m in outbox.sent), r[:2])

with ctx(sender=FailingSender()) as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    r = fail(start_email, s)
    check("SMTP failure when sending the code: 503, and no code is left behind", r[:2] == (503, "email_unavailable") and code_row(conn, uid) is None, r[:2])
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    mail.use_email_sender(None)
    saved = (settings.email_backend, settings.smtp_host)
    settings.email_backend, settings.smtp_host = "smtp", None
    try:
        r = fail(start_email, s)
    finally:
        settings.email_backend, settings.smtp_host = saved
    check("SMTP not configured: 503 email_not_configured, nothing saved", r[:2] == (503, "email_not_configured") and code_row(conn, uid) is None, r[:2])
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    s = session_for(conn, uid)
    start_email(s)
    code = code_of(outbox.sent[-1])
    mail.use_email_sender(FailingSender())
    check("SMTP failure on the notice to the old address does not undo the change", fail(verify_email, s, code)[0] is None and user(conn, uid)["email"] == NEW_EMAIL)

# ============================================================ تغيير الجوال
with ctx() as (conn, outbox, logs):
    uid = make_user(conn, phone_verified=True)
    make_user(conn, "other@example.com", "+970599700405")
    s = session_for(conn, uid)
    r = fail(set_phone, s, "0599700499", WRONG)
    check("phone change with a wrong current password: 400, nothing changes",
          r[:2] == (400, "current_password_wrong") and user(conn, uid)["phone"] == PHONE and user(conn, uid)["phone_verified"] is True, r[:2])
    try:
        PhoneChangeRequest(phone="0599700499")
        ok = False
    except ValidationError:
        ok = True
    check("phone change without current_password is refused (422)", ok)
    res = set_phone(s, "0599 700 499")
    AccountResponse(**res)
    u = user(conn, uid)
    check("new phone is stored as E.164 and becomes unverified", u["phone"] == "+970599700499" and u["phone_verified"] is False and res["phone"] == "+970599700499" and res["phone_verified"] is False, res)
    check("sign-in works with the new number and not the old one", login("0599700499", OLD)["user"]["id"] == uid and fail(login, "0599700401", OLD)[0] == 401)
    conn.execute("UPDATE public.users SET phone_verified = TRUE WHERE id = %s;", (uid,))
    set_phone(s, "+972599700499")
    check("the same number in another spelling changes nothing (stays verified)", user(conn, uid)["phone_verified"] is True)
    for bad in ("12345", "abc", "+97022345678", "0599"):
        r = fail(set_phone, s, bad)
        check(f"invalid phone {bad!r}: 422 with the sign-up message", r[0] == 422 and r[1].startswith("phone") and user(conn, uid)["phone"] == "+970599700499", r[:2])
    r = fail(set_phone, s, "0599700405")
    check("phone of another account: 409 with a generic message, nothing changes",
          r[:2] == (409, "phone_change_failed") and r[2].detail == "تعذّر استعمال هذا الرقم." and user(conn, uid)["phone"] == "+970599700499", r[:2])
    check("a foreign mobile number with its country code is accepted", fail(set_phone, s, "+447911123456")[0] is None and user(conn, uid)["phone"] == "+447911123456")

with ctx() as (conn, outbox, logs):
    uid = make_user(conn, phone_verified=True)
    s = session_for(conn, uid)
    tries = [fail(set_phone, s, "0599700499", WRONG)[0] for _ in range(5)]
    r = fail(set_phone, s, "0599700499")
    check("phone change shares the attempt counter: 5 wrong passwords, then 429 even with the right one",
          tries == [400] * 5 and r[0] == 429 and 1 <= int(r[2].headers["Retry-After"]) <= 900 and user(conn, uid)["phone"] == PHONE, (tries, r[:2]))
    check("and the block covers changing the password too", fail(change_pw, s)[0] == 429)
    check("an invalid number still costs nothing when the password is right (other IP)",
          fail(set_phone, s, "12345", OLD, "203.0.113.122")[0] == 422 and fail(set_phone, s, "0599700499", OLD, "203.0.113.122")[0] is None)

with ctx() as (conn, outbox, logs):
    uid = conn.execute("INSERT INTO public.users (full_name, email, password_hash, role, email_verified) "
                       "VALUES ('Old Account', 'old.account@example.com', %s, 'student', TRUE) RETURNING id;", (OLD_HASH,)).fetchone()["id"]
    s = session_for(conn, uid)
    check("an old account without a phone reads phone = null", account.get_account(s)["phone"] is None)
    check("and can add one", set_phone(s, "0599700406")["phone"] == "+970599700406")

# ============================================================ تأكيد الجوال (SMS)
def verify_phone(s, code, lang="ar"):
    return account.verify_phone_code(s, PhoneVerifyRequest(code=code), lang)


class FailingSms:
    def send(self, to, text):
        raise sms.SmsSendError("provider down")


# ---- SMS_PROVIDER=none (الوضع الحالي): رسالة واضحة، ولا شيء يُكتَب
with ctx() as (conn, outbox, logs):
    sms.use_sms_sender(None)
    uid = make_user(conn)
    s = session_for(conn, uid)
    check("SMS is off by default (SMS_PROVIDER=none)", settings.sms_provider == "none" and not sms.sms_enabled())
    r = fail(account.send_phone_code, s, "ar")
    check("send while SMS is off: 503 sms_unavailable with a clear Arabic message",
          r[:2] == (503, "sms_unavailable") and r[2].detail == "تأكيد رقم الجوال برسالة نصية غير متاح حاليًا.", r[:2])
    check("English request -> the English message", fail(account.send_phone_code, s, "en")[2].detail == "Verifying the phone number by SMS is not available at the moment.")
    r = fail(verify_phone, s, "123456")
    check("verify while SMS is off: the same 503", r[:2] == (503, "sms_unavailable"), r[:2])
    check("nothing is written and the number stays unverified", code_row(conn, uid, "phone_verify") is None and user(conn, uid)["phone_verified"] is False)

# ---- مع مزوّد (MemorySmsSender): المسار كاملًا جاهز
with ctx() as (conn, outbox, logs):
    box = sms.MemorySmsSender()
    sms.use_sms_sender(box)
    try:
        uid = make_user(conn)
        other = make_user(conn, "other@example.com", "+970599700407")
        s = session_for(conn, uid)
        res = account.send_phone_code(s, "ar")
        check("with a provider: pending response (10 minutes, resend after 60 s)",
              res == {"status": "pending_verification", "code_ttl_seconds": 600, "resend_after_seconds": 60}, res)
        to, text = box.sent[-1]
        code = re.search(r"\b(\d{6})\b", text).group(1)
        row = code_row(conn, uid, "phone_verify")
        check("the SMS goes to the account's number, Arabic text, one message",
              len(box.sent) == 1 and to == PHONE and text.startswith("رمز ") and len(text) <= 70)
        check("only an argon2id hash is stored, with the number as target", row["code_hash"].startswith("$argon2id$") and code not in row["code_hash"] and row["target"] == PHONE)
        check("the code and the number never reach the logs", code not in logs.getvalue() and PHONE not in logs.getvalue())
        wrong = "000000" if code != "000000" else "111111"
        r = fail(verify_phone, s, wrong)
        check("wrong code: 400 code_invalid, attempt counted, still unverified",
              r[:2] == (400, "code_invalid") and code_row(conn, uid, "phone_verify")["attempts"] == 1 and user(conn, uid)["phone_verified"] is False, r[:2])
        check("another account cannot use this code", fail(verify_phone, session_for(conn, other), code)[:2] == (400, "code_invalid") and user(conn, other)["phone_verified"] is False)
        r = fail(account.send_phone_code, s, "ar")
        check("asking again within 60 s: 429 resend_too_soon", r[:2] == (429, "resend_too_soon") and len(box.sent) == 1, r[:2])
        res = verify_phone(s, code)
        check("right code: phone_verified becomes TRUE", res["phone_verified"] is True and res["phone"] == PHONE and user(conn, uid)["phone_verified"] is True, res)
        check("the code is single use", code_row(conn, uid, "phone_verify") is None and fail(verify_phone, s, code)[:2] == (400, "code_invalid"))
        check("an already verified number is not sent another code", fail(account.send_phone_code, s, "ar")[:2] == (409, "phone_already_verified") and len(box.sent) == 1)

        # تغيير الرقم يلغي الرمز المعلّق ويعيد الحالة إلى غير مؤكَّد
        s2 = session_for(conn, other)
        account.send_phone_code(s2, "en")
        old_code = re.search(r"\b(\d{6})\b", box.sent[-1][1]).group(1)
        check("English request -> English SMS", box.sent[-1][1].startswith("Med Companion code: "))
        account.change_phone(s2, PhoneChangeRequest(current_password=OLD, phone="0599700408"), IP, "ar")
        check("changing the number cancels the code sent to the old one",
              code_row(conn, other, "phone_verify") is None and fail(verify_phone, s2, old_code)[:2] == (400, "code_invalid") and user(conn, other)["phone_verified"] is False)

        # محاولات، انتهاء، حدّ الساعة
        account.send_phone_code(s2, "ar")
        code = re.search(r"\b(\d{6})\b", box.sent[-1][1]).group(1)
        wrong = "000000" if code != "000000" else "111111"
        for _ in range(4):
            fail(verify_phone, s2, wrong)
        check("5th wrong code kills it, even the right one is refused",
              fail(verify_phone, s2, wrong)[:2] == (400, "code_expired") and fail(verify_phone, s2, code)[:2] == (400, "code_expired"))
        age(conn, other, 61)
        account.send_phone_code(s2, "ar")
        code = re.search(r"\b(\d{6})\b", box.sent[-1][1]).group(1)
        age(conn, other, 601)
        check("after 10 minutes the code has expired", fail(verify_phone, s2, code)[:2] == (400, "code_expired"))
        sent_before = len(box.sent)
        for _ in range(3):
            age(conn, other, 61)
            account.send_phone_code(s2, "ar")
        age(conn, other, 61)
        r = fail(account.send_phone_code, s2, "ar")
        check("at most 5 SMS an hour per account: the 6th is 429 resend_limit", r[:2] == (429, "resend_limit") and len(box.sent) == sent_before + 3, (r[:2], len(box.sent) - sent_before))

        uid3 = conn.execute("INSERT INTO public.users (full_name, email, password_hash, role, email_verified) "
                            "VALUES ('No Phone', 'no.phone@example.com', %s, 'student', TRUE) RETURNING id;", (OLD_HASH,)).fetchone()["id"]
        check("an account without a phone: 422 phone_missing", fail(account.send_phone_code, session_for(conn, uid3), "ar")[:2] == (422, "phone_missing"))

        uid4 = make_user(conn, "sms.fail@example.com", "+970599700409")
        sms.use_sms_sender(FailingSms())
        r = fail(account.send_phone_code, session_for(conn, uid4), "ar")
        check("provider failure: 503 sms_failed and no code is left behind", r[:2] == (503, "sms_failed") and code_row(conn, uid4, "phone_verify") is None, r[:2])
    finally:
        sms.use_sms_sender(None)

# ============================================================ بيانات الملف (نفس تحقق التسجيل)
with ctx() as (conn, outbox, logs):
    uid = make_user(conn)
    p = students.update_student_profile(uid, StudentProfileUpdate(full_name="  Sara   M.  Khalil ").model_dump(exclude_unset=True))
    check("name: spaces are trimmed and collapsed as at sign-up", p["full_name"] == "Sara M. Khalil", p["full_name"])
    p = students.update_student_profile(uid, StudentProfileUpdate(study_year="intern", university="  Birzeit University ").model_dump(exclude_unset=True))
    check("study year and university are saved", (p["study_year"], p["university"]) == ("intern", "Birzeit University"))
    for value in ("", "   ", None):
        p = students.update_student_profile(uid, StudentProfileUpdate(university=value).model_dump(exclude_unset=True))
        check(f"university {value!r} falls back to An-Najah as at sign-up", p["university"] == "An-Najah National University")
    for name, bad in [("empty name", {"full_name": "   "}), ("name over 150", {"full_name": "x" * 151}), ("null name", {"full_name": None}),
                      ("study year out of the list", {"study_year": "year_7"}), ("numeric study year", {"study_year": 4}),
                      ("null study year", {"study_year": None}), ("university over 200", {"university": "x" * 201}),
                      ("e-mail through the profile", {"email": "x@example.com"}), ("phone through the profile", {"phone": "0599700401"}),
                      ("password through the profile", {"password": NEW}), ("nothing", {})]:
        try:
            StudentProfileUpdate(**bad)
            ok = False
        except ValidationError:
            ok = True
        check(f"profile update refused: {name}", ok)
    check("e-mail is untouched by profile edits", user(conn, uid)["email"] == EMAIL)

# ============================================================ المسارات
for name in ("account_read", "account_password", "account_email", "account_email_resend", "account_email_verify", "account_phone",
             "account_phone_verify_send", "account_phone_verify"):
    params = inspect.signature(getattr(auth_router, name)).parameters
    check(f"route {name} requires a signed-in session", getattr(params["session"].default, "dependency", None) is get_current_session)
for name in ("account_password", "account_email", "account_phone"):
    check(f"route {name} passes the client IP (attempt limit on the current password)",
          "request" in inspect.signature(getattr(auth_router, name)).parameters)
for name in ("account_password", "account_email", "account_email_resend", "account_email_verify", "account_phone"):
    params = inspect.signature(getattr(auth_router, name)).parameters
    check(f"route {name} takes its language from Accept-Language", getattr(params["lang"].default, "dependency", None) is request_language)
for model, extra in [(PasswordChangeRequest, dict(current_password=OLD, new_password=NEW)), (EmailChangeRequest, dict(current_password=OLD, new_email=NEW_EMAIL)),
                     (EmailChangeVerifyRequest, dict(code="123456")), (PhoneChangeRequest, dict(current_password=OLD, phone="0599700401"))]:
    try:
        model(**extra, user_id=1)
        ok = False
    except ValidationError:
        ok = True
    check(f"{model.__name__} refuses unknown fields (no user_id from the client)", ok)
    try:
        model(**dict(list(extra.items())[1:]))
        ok = False
    except ValidationError:
        ok = True
    check(f"{model.__name__} requires all its fields", ok)

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
sys.exit(0 if all(results) else 1)
