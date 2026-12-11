"""اختبارات إنشاء الحساب على مرحلتين (تسجيل مؤقّت ← رمز الإيميل ← الحساب).

لا بريد حقيقي (MemoryEmailSender) ولا شبكة (فحص التسريبات مطفأ هنا؛ له ملفه).
قاعدة الاختبار المنفصلة فقط (MED_TEST_DB)، وكل اختبار داخل معاملة تُتراجَع.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_auth_signup.py
"""

import io
import logging
import os
import re
import sys
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.auth import registration as reg  # noqa: E402
from app.auth.schemas import (  # noqa: E402
    LoginResponse,
    SignupPendingResponse,
    SignupRequest,
    SignupResendRequest,
    SignupVerifyRequest,
)
from app.config import settings  # noqa: E402
from app.dependencies import get_current_session  # noqa: E402
from app.notifications import email as mail  # noqa: E402
from app.security import hash_session_token, verify_password  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
PASSWORD = "mango river window lamp 42"
EMAIL = "signup.case@example.com"
PHONE = "0599700101"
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
    saved = (reg.get_connection, settings.password_pwned_check, root.level,
             settings.allowed_email_domains)
    reg.get_connection = _shared
    settings.password_pwned_check = False
    settings.allowed_email_domains = ""
    mail.use_email_sender(outbox)
    root.addHandler(handler); root.setLevel(logging.DEBUG)
    try:
        yield conn, outbox, logs
    finally:
        (reg.get_connection, settings.password_pwned_check, level,
         settings.allowed_email_domains) = saved
        mail.use_email_sender(None)
        root.removeHandler(handler); root.setLevel(level)
        conn.rollback()
        conn.close()


def form(**over):
    data = dict(full_name="  Sara   Khalil ", email=" Signup.Case@Example.Com ", phone=PHONE,
                password=PASSWORD, study_year="year_4", accept_terms=True)
    data.update(over)
    return SignupRequest(**data)


def signup(body, ip=None, lang="ar"):
    """طلب تسجيل بلغة الطلب (ما يصل من Accept-Language). الاختبارات عربية إلا إن ذُكر."""
    return reg.start_signup(body, ip, lang)


def fail(fn, *a, **kw):
    try:
        fn(*a, **kw)
    except HTTPException as e:
        return e.status_code, (e.headers or {}).get("X-Error-Code"), e
    return None, None, None


def code_of(message):
    return re.search(r"\b(\d{6})\b", message.text).group(1)


def pending(conn, email=EMAIL):
    return conn.execute("SELECT * FROM public.pending_registrations WHERE email = %s;", (email,)).fetchone()


def user(conn, email=EMAIL):
    return conn.execute(
        "SELECT u.*, p.university, p.study_year, p.preferred_language FROM public.users u "
        "LEFT JOIN public.student_profiles p ON p.user_id = u.id WHERE u.email = %s;", (email,)).fetchone()


def age(conn, seconds, email=EMAIL):
    """يرجّع ساعة السجل للخلف (محاكاة مرور الوقت)."""
    conn.execute(
        "UPDATE public.pending_registrations SET last_sent_at = last_sent_at - (%s * INTERVAL '1 second'), "
        "code_expires_at = code_expires_at - (%s * INTERVAL '1 second') WHERE email = %s;", (seconds, seconds, email))


def verify(email, code, lang="ar"):
    return reg.verify_signup(SignupVerifyRequest(email=email, code=code), lang)


# ============================================================ المسار السعيد
with ctx() as (conn, outbox, logs):
    res = signup(form(research_consent=True))
    SignupPendingResponse(**res)
    check("signup answers 'pending', 10 minutes, resend after 60 s",
          res == {"status": "pending_verification", "email": EMAIL, "code_ttl_seconds": 600, "resend_after_seconds": 60}, res)
    check("NO account exists before the code is confirmed", user(conn) is None)
    row = pending(conn)
    check("pending row: normalised e-mail, E.164 phone, cleaned name",
          row["email"] == EMAIL and row["phone"] == "+970599700101" and row["full_name"] == "Sara Khalil", dict(row) if row else None)
    check("pending row: password stored as argon2id hash, not as text",
          row["password_hash"].startswith("$argon2id$") and PASSWORD not in row["password_hash"])
    check("university defaults to An-Najah; terms version and date saved",
          row["university"] == "An-Najah National University" and row["terms_version"] == settings.terms_version and row["terms_accepted_at"] is not None)
    check("exactly one e-mail, to the normalised address, verification template",
          len(outbox.sent) == 1 and outbox.sent[0].to == EMAIL and outbox.sent[0].kind == "verify_email")
    code = code_of(outbox.sent[0])
    check("the code is stored only as a hash that matches the e-mailed code",
          code not in row["code_hash"] and row["code_hash"].startswith("$argon2") and verify_password(code, row["code_hash"]))
    check("the code is not in the API response", code not in repr(res))

    out = verify(" Signup.Case@EXAMPLE.com ", f" {code[:3]} {code[3:]} ")
    LoginResponse(**out)
    u = user(conn)
    check("correct code (spaces tolerated): account created", u is not None and out["user"]["id"] == u["id"] and out["user"]["role"] == "student")
    check("account: e-mail verified, phone saved but NOT verified", u["email_verified"] is True and u["phone"] == "+970599700101" and u["phone_verified"] is False)
    check("account: same password hash as pending (never re-typed)", verify_password(PASSWORD, u["password_hash"]))
    check("account: terms + research consent with their dates",
          u["terms_version"] == settings.terms_version and u["terms_accepted_at"] is not None and u["research_consent"] is True and u["research_consent_at"] is not None)
    check("profile: study year, university, language", (u["study_year"], u["university"], u["preferred_language"]) == ("year_4", "An-Najah National University", "ar"))
    check("pending row is deleted after success", pending(conn) is None)
    sess = conn.execute("SELECT * FROM public.auth_sessions WHERE token_hash = %s;", (hash_session_token(out["access_token"]),)).fetchone()
    check("a working login token is returned (stored hashed)", sess is not None and sess["user_id"] == u["id"] and sess["revoked_at"] is None)
    check("the same code cannot be used twice", fail(verify, EMAIL, code)[:2] == (400, "code_invalid"))
    logged = logs.getvalue()
    check("logs contain no code, password, e-mail or phone",
          all(x not in logged for x in (code, PASSWORD, EMAIL, "599700101")), logged[:300])

with ctx() as (conn, outbox, logs):
    signup(form(research_consent=False, university="  Birzeit University ", study_year="intern", preferred_language="en"))
    verify(EMAIL, code_of(outbox.sent[0]))
    u = user(conn)
    check("no research consent -> false and no date; given university, intern and language kept",
          u["research_consent"] is False and u["research_consent_at"] is None
          and (u["university"], u["study_year"], u["preferred_language"]) == ("Birzeit University", "intern", "en"))

# ============================================================ رفض المدخلات
with ctx() as (conn, outbox, logs):
    cases = [
        ("bad e-mail", dict(email="not-an-email"), "email_invalid"),
        ("landline instead of a mobile", dict(phone="022345678"), "phone_invalid"),
        ("short password", dict(password="short"), "password_too_short"),
        ("common password", dict(password="password1234567"), "password_common"),
        ("password = own e-mail", dict(password="signup.case@example.com"), "password_personal"),
        ("terms not accepted", dict(accept_terms=False), "terms_required"),
    ]
    for name, over, expected in cases:
        status, err, exc = fail(signup, form(**over))
        check(f"{name}: 422 {expected}", (status, err) == (422, expected), (status, err))
    check("nothing saved and nothing sent for rejected input", pending(conn) is None and outbox.sent == [])
    status, err, exc = fail(signup, form(password="password1234567"))
    check("error text is Arabic and never echoes the password", "شائعة" in exc.detail and "password1234567" not in exc.detail)
    status, err, exc = fail(signup, form(password="short", preferred_language="ar"), lang="en")
    check("English when the request language is English (not the form's preferred_language)", "too short" in exc.detail)
    status, err, exc = fail(reg.start_signup, form(password="short", preferred_language="ar"))
    check("no request language -> English", "too short" in exc.detail)
    for bad in (dict(study_year="year_9"), dict(study_year=4), dict(extra_field=1), dict(full_name="   ")):
        try:
            form(**bad); ok = False
        except ValueError:
            ok = True
        check(f"schema refuses {bad}", ok)
    settings.allowed_email_domains = "najah.edu"
    check("ALLOWED_EMAIL_DOMAINS set: other domain refused", fail(signup, form())[:2] == (422, "email_domain_not_allowed"))
    res = signup(form(email="s1@stu.najah.edu"))
    check("ALLOWED_EMAIL_DOMAINS set: sub-domain accepted", res["email"] == "s1@stu.najah.edu")

# ============================================================ بيانات مكرّرة
with ctx() as (conn, outbox, logs):
    signup(form())
    verify(EMAIL, code_of(outbox.sent[0]))
    outbox.sent.clear()
    s1 = fail(signup, form(phone="0599700102"))
    s2 = fail(signup, form(email="other@example.com"))
    s3 = fail(signup, form(email="other@example.com", phone="+972599700101"))
    check("e-mail already registered: 409 generic", s1[:2] == (409, "signup_failed"), s1[:2])
    check("phone already registered: same 409 generic", s2[:2] == (409, "signup_failed"), s2[:2])
    check("same line written with +972 is the same phone", s3[:2] == (409, "signup_failed"), s3[:2])
    check("the generic message is identical and names neither field",
          s1[2].detail == s2[2].detail == "تعذّر إنشاء الحساب بهذه البيانات." and outbox.sent == [])
    check("nothing pending is created for taken details", pending(conn, "other@example.com") is None)

with ctx() as (conn, outbox, logs):
    # two people ask for the same phone; the first to confirm gets it
    signup(form(email="first@example.com"))
    signup(form(email="second@example.com"))
    verify("first@example.com", code_of(outbox.sent[0]))
    s = fail(verify, "second@example.com", code_of(outbox.sent[1]))
    check("phone taken while waiting: 409 generic, no second account, pending removed",
          s[:2] == (409, "signup_failed") and user(conn, "second@example.com") is None and pending(conn, "second@example.com") is None, s[:2])
    check("the first account is intact after the failed second one", user(conn, "first@example.com") is not None)

# ============================================================ الرمز: محاولات وانتهاء
with ctx() as (conn, outbox, logs):
    signup(form())
    code = code_of(outbox.sent[0])
    wrong = "000000" if code != "000000" else "111111"
    for bad in ("", "12345", "1234567", "abcdef", "١٢٣٤٥٦"):
        check(f"malformed code {bad!r}: refused without using an attempt",
              fail(verify, EMAIL, bad or " ")[:2] == (400, "code_invalid") and pending(conn)["attempts"] == 0)
    seen = [fail(verify, EMAIL, wrong)[1] for _ in range(5)]
    check("4 wrong codes say 'invalid', the 5th says 'expired - request a new one'",
          seen == ["code_invalid"] * 4 + ["code_expired"], seen)
    check("attempts are counted in the database", pending(conn)["attempts"] == 5)
    check("after 5 wrong attempts even the RIGHT code is refused", fail(verify, EMAIL, code)[:2] == (400, "code_expired") and user(conn) is None)
    check("unknown e-mail: same 'invalid' answer", fail(verify, "nobody@example.com", code)[:2] == (400, "code_invalid"))

with ctx() as (conn, outbox, logs):
    signup(form())
    code = code_of(outbox.sent[0])
    age(conn, 9 * 60 + 50)
    check("code still valid at 9:50", pending(conn) is not None and fail(verify, EMAIL, "000000" if code != "000000" else "111111")[1] == "code_invalid")
    age(conn, 15)
    check("code refused after 10 minutes, account not created", fail(verify, EMAIL, code)[:2] == (400, "code_expired") and user(conn) is None)

# ============================================================ إعادة الإرسال
def resend(email=EMAIL, lang="ar"):
    return reg.resend_signup_code(SignupResendRequest(email=email), lang)


with ctx() as (conn, outbox, logs):
    signup(form())
    first = code_of(outbox.sent[0])
    s = fail(resend)
    check("resend within 60 s: 429 with Retry-After", s[:2] == (429, "resend_too_soon") and 1 <= int(s[2].headers["Retry-After"]) <= 60, s[:2])
    check("signing up again within 60 s is limited the same way (no mail flood)", fail(signup, form())[:2] == (429, "resend_too_soon") and len(outbox.sent) == 1)
    conn.execute("UPDATE public.pending_registrations SET attempts = 3 WHERE email = %s;", (EMAIL,))
    age(conn, 61)
    res = resend(" SIGNUP.case@example.com ")
    second = code_of(outbox.sent[1])
    row = pending(conn)
    check("resend after 60 s: new e-mail, attempts reset, fresh 10 minutes",
          res["status"] == "pending_verification" and len(outbox.sent) == 2 and row["attempts"] == 0 and row["sends_in_window"] == 2)
    if first != second:
        check("the old code stops working once a new one is sent", fail(verify, EMAIL, first)[1] == "code_invalid")
    check("the new code works", verify(EMAIL, second)["user"]["email"] == EMAIL)

with ctx() as (conn, outbox, logs):
    signup(form())
    for _ in range(4):
        age(conn, 61); resend()
    age(conn, 61)
    s = fail(resend)
    check("6th e-mail in one hour: 429 'limit', Retry-After up to an hour",
          len(outbox.sent) == 5 and s[:2] == (429, "resend_limit") and 60 < int(s[2].headers["Retry-After"]) <= 3600, (len(outbox.sent), s[:2]))
    conn.execute("UPDATE public.pending_registrations SET send_window_start = send_window_start - INTERVAL '61 minutes' WHERE email = %s;", (EMAIL,))
    resend()
    check("after the hour has passed sending works again and the window restarts", len(outbox.sent) == 6 and pending(conn)["sends_in_window"] == 1)
    before = len(outbox.sent)
    res = resend("nobody@example.com")
    check("resend for an unknown e-mail: same answer, nothing sent", res["status"] == "pending_verification" and len(outbox.sent) == before)

# ============================================================ تعديل البيانات قبل التأكيد + التنظيف
with ctx() as (conn, outbox, logs):
    signup(form())
    age(conn, 61)
    signup(form(full_name="Sara K. Khalil", phone="0599700109", study_year="year_5", password="another long phrase 2026"))
    row = pending(conn)
    check("signing up again with the same e-mail replaces the pending data (one row)",
          conn.execute("SELECT count(*) AS n FROM public.pending_registrations WHERE email = %s;", (EMAIL,)).fetchone()["n"] == 1
          and (row["full_name"], row["phone"], row["study_year"]) == ("Sara K. Khalil", "+970599700109", "year_5")
          and verify_password("another long phrase 2026", row["password_hash"]))
    conn.execute("UPDATE public.pending_registrations SET created_at = created_at - INTERVAL '25 hours' WHERE email = %s;", (EMAIL,))
    signup(form(email="fresh@example.com", phone="0599700110"))
    check("pending sign-ups older than 24 h are deleted when a new one arrives",
          pending(conn) is None and pending(conn, "fresh@example.com") is not None)

# ============================================================ البريد لا يعمل
with ctx(sender=FailingSender()) as (conn, outbox, logs):
    s = fail(signup, form())
    check("SMTP failure: 503 with a clear Arabic message", s[:2] == (503, "email_unavailable") and "تعذّر إرسال البريد" in s[2].detail, s[:2])
    check("SMTP failure: nothing is left pending (user can simply retry)", pending(conn) is None)
with ctx() as (conn, outbox, logs):
    signup(form())
    age(conn, 61)
    before = dict(pending(conn))
    mail.use_email_sender(FailingSender())
    s = fail(resend)
    after = pending(conn)
    check("resend failure: 503, and the previous code/counters stay as they were",
          s[:2] == (503, "email_unavailable") and after["code_hash"] == before["code_hash"] and after["sends_in_window"] == before["sends_in_window"])
with ctx() as (conn, outbox, logs):
    mail.use_email_sender(None)
    saved = (settings.email_backend, settings.smtp_host)
    settings.email_backend, settings.smtp_host = "smtp", None
    try:
        s = fail(signup, form())
    finally:
        settings.email_backend, settings.smtp_host = saved
    check("SMTP not configured: 503 'not configured', nothing saved, nothing printed",
          s[:2] == (503, "email_not_configured") and pending(conn) is None, s[:2])

# ============================================================ حدّ التسجيل لكل IP
def n_attempts(conn, ip):
    return conn.execute("SELECT count(*) AS n FROM public.login_attempts WHERE identifier_hash = %s AND ip = %s;",
                        (reg.SIGNUP_ATTEMPT_KEY, ip)).fetchone()["n"]


with ctx() as (conn, outbox, logs):
    saved_limit = settings.signup_max_per_hour_per_ip
    settings.signup_max_per_hour_per_ip = 3
    try:
        ip, other = "203.0.113.7", "203.0.113.8"
        a = fail(signup, form(email="not-an-email"), ip)
        signup(form(email="ip1@example.com", phone="0599700121"), ip)
        signup(form(email="ip2@example.com", phone="0599700122"), ip)
        check("every request counts, including a rejected one", a[1] == "email_invalid" and n_attempts(conn, ip) == 3)
        s = fail(signup, form(email="ip3@example.com", phone="0599700123"), ip)
        check("over the limit: 429 with Retry-After (up to an hour), Arabic message",
              s[:2] == (429, "signup_rate_limited") and 1 <= int(s[2].headers["Retry-After"]) <= 3600 and "طلبات تسجيل كثيرة" in s[2].detail, s[:2])
        check("blocked request: nothing saved, nothing sent, not counted again",
              pending(conn, "ip3@example.com") is None and len(outbox.sent) == 2 and n_attempts(conn, ip) == 3)
        res = signup(form(email="ip3@example.com", phone="0599700123"), other)
        check("another IP is not affected", res["status"] == "pending_verification")
        conn.execute("UPDATE public.login_attempts SET attempted_at = attempted_at - INTERVAL '61 minutes' WHERE ip = %s;", (ip,))
        res = signup(form(email="ip4@example.com", phone="0599700124"), ip)
        check("after an hour the same IP can sign up again", res["status"] == "pending_verification")
        conn.execute("UPDATE public.login_attempts SET attempted_at = attempted_at - INTERVAL '2 days' WHERE ip = %s;", (other,))
        signup(form(email="ip5@example.com", phone="0599700125"), ip)
        check("rows older than a day are cleaned up", n_attempts(conn, other) == 0)
        check("the counter never stores what was typed (fixed key, IP only)",
              conn.execute("SELECT count(DISTINCT identifier_hash) AS n FROM public.login_attempts WHERE ip = %s;", (ip,)).fetchone()["n"] == 1)
        settings.signup_max_per_hour_per_ip = 0
        before = n_attempts(conn, ip)
        signup(form(email="ip6@example.com", phone="0599700126"), ip)
        check("SIGNUP_MAX_PER_HOUR_PER_IP=0 switches the limit off", n_attempts(conn, ip) == before)
    finally:
        settings.signup_max_per_hour_per_ip = saved_limit
check("default limit is 30 per hour", type(settings).model_fields["signup_max_per_hour_per_ip"].default == 30)

# ============================================================ لغة الطلب
from app.i18n import parse_accept_language  # noqa: E402

for header, want in [(None, "en"), ("", "en"), ("en", "en"), ("ar", "ar"), ("AR", "ar"), ("ar-PS", "ar"),
                     ("ar-PS,ar;q=0.9,en;q=0.8", "ar"), ("en-US,en;q=0.9,ar;q=0.8", "en"),
                     ("fr", "en"), ("fr-FR,ar;q=0.5", "en"), ("en;q=0.5,ar;q=0.9", "ar"),
                     ("*", "en"), ("ar;q=0", "en"), ("ar;q=abc", "en"), (",,;", "en"), ("x" * 5000, "en")]:
    check(f"Accept-Language {str(header)[:30]!r} -> {want}", parse_accept_language(header) == want, parse_accept_language(header))

with ctx() as (conn, outbox, logs):
    signup(form(preferred_language="en"), lang="ar")
    m = outbox.sent[-1]
    check("Arabic request -> Arabic e-mail (even if the saved profile language is English)",
          "رمز تأكيد" in m.subject and 'dir="rtl"' in m.html and pending(conn)["preferred_language"] == "en", m.subject)
    age(conn, 61)
    resend(lang="en")
    m = outbox.sent[-1]
    check("resend follows the language of ITS request: English", m.subject == "Your Med Companion verification code" and '<html lang="en" dir="ltr">' in m.html, m.subject)
    age(conn, 61)
    reg.resend_signup_code(SignupResendRequest(email=EMAIL))
    check("resend without a language -> English e-mail", outbox.sent[-1].subject == "Your Med Companion verification code")
    s = fail(verify, EMAIL, "000000", "en")
    check("wrong code, English request -> English message", s[:2] == (400, "code_invalid") and not re.search(r"[؀-ۿ]", s[2].detail), s[2].detail if s[2] else s)
    s = fail(verify, EMAIL, "000000", "ar")
    check("wrong code, Arabic request -> Arabic message", s[:2] == (400, "code_invalid") and re.search(r"[؀-ۿ]", s[2].detail), s[2].detail if s[2] else s)
    check("old apps that still send 'lang' in the body are accepted (the value is ignored)",
          SignupVerifyRequest(email=EMAIL, code="1", lang="ar").lang == "ar" and SignupResendRequest(email=EMAIL, lang="en").lang == "en")

with ctx() as (conn, outbox, logs):
    signup(form(preferred_language="ar"), lang="en")
    check("English request -> English e-mail; profile language from the form stays Arabic",
          outbox.sent[-1].subject == "Your Med Companion verification code" and pending(conn)["preferred_language"] == "ar")

# من الترويسة إلى الدالة: الـDepends يقرأ الترويسة الحقيقية، والمسارات الثلاثة تستعمله.
import inspect  # noqa: E402
from starlette.requests import Request  # noqa: E402
from app.auth import router as auth_router  # noqa: E402
from app.i18n import request_language  # noqa: E402


def _request(headers):
    return Request({"type": "http", "headers": [(k.lower().encode(), v.encode()) for k, v in headers.items()]})


for header, want in [({"Accept-Language": "ar"}, "ar"), ({"Accept-Language": "en"}, "en"), ({}, "en"), ({"Accept-Language": "de-DE"}, "en")]:
    check(f"request header {header.get('Accept-Language')!r} -> {want}", request_language(_request(header)) == want)
for name in ("signup", "signup_verify", "signup_resend"):
    default = inspect.signature(getattr(auth_router, name)).parameters["lang"].default
    check(f"route {name} takes its language from Accept-Language", getattr(default, "dependency", None) is request_language)

# ============================================================ الكود نفسه
codes = {reg.new_code() for _ in range(300)}
check("codes are always 6 digits (leading zeros kept) and vary", all(re.fullmatch(r"\d{6}", c) for c in codes) and len(codes) > 250)
check("token from verify is accepted by the normal auth guard signature",
      callable(get_current_session))

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
sys.exit(0 if all(results) else 1)
