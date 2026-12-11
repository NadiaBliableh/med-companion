"""إنشاء الحساب على مرحلتين (pending registration).

1) POST /auth/signup         يفحص البيانات، يحفظها مؤقتًا في pending_registrations
                             (كلمة السر argon2id hash)، ويرسل رمزًا من 6 أرقام للإيميل.
2) POST /auth/signup/verify  الرمز صحيح ⇒ يُنشأ الحساب الحقيقي (email_verified=TRUE)
                             ويُحذف السجل المؤقّت، ويُعاد توكن دخول.
   POST /auth/signup/resend  رمز جديد (مرة كل 60 ثانية، 5 مرات في الساعة).

لا حساب في users قبل تأكيد الإيميل. السجلات المؤقّتة الأقدم من 24 ساعة تُحذف مع كل
طلب تسجيل جديد. الرمز يُحفَظ hash فقط ولا يُسجَّل ولا يُعاد في أي ردّ.
"""

import secrets

import psycopg
from fastapi import HTTPException

from app.auth.pwned import check_password_policy
from app.auth.service import SIGNUP_ATTEMPT_KEY, issue_session
from app.auth.validation import (
    InvalidInput,
    check_email_domain,
    normalize_email,
    normalize_phone,
)
from app.config import settings
from app.database import get_connection
from app.notifications import templates
from app.notifications.email import (
    EmailNotConfigured,
    EmailSendError,
    get_email_sender,
)
from app.security import hash_password, verify_password
from app.students.schemas import DEFAULT_UNIVERSITY

CODE_TTL_MINUTES = 10            # NIST SP 800-63B-4
CODE_MAX_ATTEMPTS = 5
RESEND_AFTER_SECONDS = 60
MAX_SENDS_PER_HOUR = 5
PENDING_TTL_HOURS = 24

# طلبات التسجيل تُعَدّ لكل IP في جدول login_attempts تحت معرّف ثابت
# (SIGNUP_ATTEMPT_KEY في service.py؛ لا يتصادم مع محاولات الدخول: تلك معرّفها
# hash إيميل أو رقم جوال).
SIGNUP_WINDOW_SECONDS = 3600

MESSAGES = {
    "signup_failed": ("تعذّر إنشاء الحساب بهذه البيانات.",
                      "The account could not be created with these details."),
    "terms_required": ("يجب الموافقة على الشروط وسياسة الخصوصية لإنشاء الحساب.",
                       "You must accept the terms and the privacy policy to create an account."),
    "code_invalid": ("الرمز غير صحيح.", "The code is not correct."),
    "code_expired": ("انتهت صلاحية الرمز أو تجاوزت عدد المحاولات. اطلب رمزًا جديدًا.",
                     "The code has expired or too many attempts were made. Request a new code."),
    "signup_rate_limited": ("طلبات تسجيل كثيرة من هذه الشبكة. حاول مرة أخرى لاحقًا.",
                            "Too many sign-up requests from this network. Try again later."),
    "resend_too_soon": ("انتظر قليلًا قبل طلب رمز جديد.",
                        "Please wait a little before requesting a new code."),
    "resend_limit": ("طلبت رموزًا كثيرة. حاول مرة أخرى بعد ساعة.",
                     "Too many codes were requested. Try again in an hour."),
    "email_unavailable": ("تعذّر إرسال البريد الآن. حاول بعد قليل.",
                          "The e-mail could not be sent right now. Try again shortly."),
    "email_not_configured": ("خدمة البريد غير مضبوطة على الخادم. تواصل مع فريق التطبيق.",
                             "E-mail is not configured on the server. Contact the app team."),
}


def _error(status, code, lang="en", *, retry_after=None, message=None):
    """HTTPException برسالة للمستخدم + رمز ثابت في X-Error-Code للواجهة."""
    if message is None:
        ar, en = MESSAGES[code]
        message = ar if lang == "ar" else en
    headers = {"X-Error-Code": code, "Cache-Control": "no-store"}
    if retry_after is not None:
        headers["Retry-After"] = str(max(1, int(retry_after)))
    return HTTPException(status_code=status, detail=message, headers=headers)


def _invalid(exc: InvalidInput, lang):
    return _error(422, exc.code, lang, message=exc.message(lang))


def new_code():
    """6 أرقام عشوائية (قد تبدأ بصفر)."""
    return f"{secrets.randbelow(1_000_000):06d}"


def _clean_code(raw):
    code = "".join(ch for ch in str(raw or "") if not ch.isspace() and ch != "-")
    return code if len(code) == 6 and code.isascii() and code.isdigit() else None


def _send_limits(row, lang):
    """حدود إعادة الإرسال على سجل موجود. يرمي 429 مع Retry-After."""
    if row["since_last"] < RESEND_AFTER_SECONDS:
        raise _error(429, "resend_too_soon", lang,
                     retry_after=RESEND_AFTER_SECONDS - row["since_last"])
    if row["window_age"] < 3600 and row["sends_in_window"] >= MAX_SENDS_PER_HOUR:
        raise _error(429, "resend_limit", lang, retry_after=3600 - row["window_age"])


_PENDING_FOR_UPDATE = """
    SELECT id, full_name, email, phone, password_hash, university, study_year,
           preferred_language, terms_version, terms_accepted_at, research_consent,
           code_hash, attempts, sends_in_window,
           (code_expires_at <= CURRENT_TIMESTAMP) AS expired,
           EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - last_sent_at))::int AS since_last,
           EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - send_window_start))::int AS window_age
    FROM public.pending_registrations
    WHERE email = %s
    FOR UPDATE;
"""


def _email_sender(lang):
    try:
        return get_email_sender()
    except EmailNotConfigured:
        raise _error(503, "email_not_configured", lang) from None


def _deliver(connection, sender, message, lang, statement, params):
    """يكتب السجل ويرسل الرمز كوحدة واحدة: إن فشل الإرسال يُتراجَع عن الكتابة،
    فلا يبقى رمز لم يصل ولا يُحتسَب الإرسال الفاشل على المستخدم."""
    try:
        with connection.transaction():
            connection.execute(statement, params)
            sender.send(message)
    except EmailSendError:
        raise _error(503, "email_unavailable", lang) from None


def _count_signup_request(ip, lang):
    """حدّ طلبات التسجيل لكل IP. يُحتسَب كل طلب (ولو رُفض لاحقًا) ويُحفَظ فورًا."""
    limit = settings.signup_max_per_hour_per_ip
    if not limit or not ip:
        return
    ip = str(ip)[:45]
    blocked_for = None
    with get_connection() as connection:
        connection.execute(
            "DELETE FROM public.login_attempts "
            "WHERE attempted_at < CURRENT_TIMESTAMP - INTERVAL '1 day';")
        # قفل استشاري لهذا الـIP: طلبان متزامنان لا يتجاوزان الحدّ معًا.
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtext(%s));", ("signup:" + ip,))
        seen = connection.execute(
            """
            SELECT COUNT(*) AS n,
                   EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - MIN(attempted_at)))::int
                       AS oldest_age
            FROM public.login_attempts
            WHERE identifier_hash = %s AND ip = %s
              AND attempted_at > CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');
            """,
            (SIGNUP_ATTEMPT_KEY, ip, SIGNUP_WINDOW_SECONDS)).fetchone()
        if seen["n"] >= limit:
            blocked_for = SIGNUP_WINDOW_SECONDS - (seen["oldest_age"] or 0)
        else:
            connection.execute(
                "INSERT INTO public.login_attempts (identifier_hash, ip) "
                "VALUES (%s, %s);", (SIGNUP_ATTEMPT_KEY, ip))
    if blocked_for is not None:
        raise _error(429, "signup_rate_limited", lang, retry_after=blocked_for)


def start_signup(body, client_ip=None, lang="en"):
    """lang: لغة الطلب (Accept-Language) — للرسائل والإيميل. اللغة المحفوظة في
    الملف الشخصي تبقى body.preferred_language."""
    _count_signup_request(client_ip, lang)
    try:
        email = normalize_email(body.email)
        check_email_domain(email)
        phone = normalize_phone(body.phone)
        if not body.accept_terms:
            raise _error(422, "terms_required", lang)
        check_password_policy(body.password, email=email,
                              full_name=body.full_name, phone=phone)
    except InvalidInput as exc:
        raise _invalid(exc, lang) from None

    sender = _email_sender(lang)             # قبل أي كتابة: خطأ واضح إن لم يُضبط البريد
    password_hash = hash_password(body.password)
    code = new_code()
    code_hash = hash_password(code)
    university = body.university or DEFAULT_UNIVERSITY

    with get_connection() as connection:
        connection.execute(
            "DELETE FROM public.pending_registrations "
            "WHERE created_at < CURRENT_TIMESTAMP - (%s * INTERVAL '1 hour');",
            (PENDING_TTL_HOURS,))

        taken = connection.execute(
            "SELECT 1 FROM public.users "
            "WHERE LOWER(TRIM(email)) = %s OR phone = %s LIMIT 1;",
            (email, phone)).fetchone()
        if taken is not None:
            raise _error(409, "signup_failed", lang)

        existing = connection.execute(_PENDING_FOR_UPDATE, (email,)).fetchone()
        if existing is not None:
            _send_limits(existing, lang)

        _deliver(
            connection, sender,
            templates.verification_email(email, code, full_name=body.full_name,
                                         minutes=CODE_TTL_MINUTES, lang=lang),
            lang,
            """
            INSERT INTO public.pending_registrations AS p (
                full_name, email, phone, password_hash, university, study_year,
                preferred_language, terms_version, terms_accepted_at,
                research_consent, code_hash, code_expires_at
            )
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, CURRENT_TIMESTAMP, %s, %s,
                    CURRENT_TIMESTAMP + (%s * INTERVAL '1 minute'))
            ON CONFLICT (email) DO UPDATE SET
                full_name = EXCLUDED.full_name,
                phone = EXCLUDED.phone,
                password_hash = EXCLUDED.password_hash,
                university = EXCLUDED.university,
                study_year = EXCLUDED.study_year,
                preferred_language = EXCLUDED.preferred_language,
                terms_version = EXCLUDED.terms_version,
                terms_accepted_at = EXCLUDED.terms_accepted_at,
                research_consent = EXCLUDED.research_consent,
                code_hash = EXCLUDED.code_hash,
                code_expires_at = EXCLUDED.code_expires_at,
                attempts = 0,
                last_sent_at = CURRENT_TIMESTAMP,
                sends_in_window = CASE
                    WHEN p.send_window_start <= CURRENT_TIMESTAMP - INTERVAL '1 hour'
                    THEN 1 ELSE p.sends_in_window + 1 END,
                send_window_start = CASE
                    WHEN p.send_window_start <= CURRENT_TIMESTAMP - INTERVAL '1 hour'
                    THEN CURRENT_TIMESTAMP ELSE p.send_window_start END,
                created_at = CURRENT_TIMESTAMP;
            """,
            (body.full_name, email, phone, password_hash, university,
             body.study_year, body.preferred_language, settings.terms_version,
             body.research_consent, code_hash, CODE_TTL_MINUTES))

    return _pending_response(email)


def _pending_response(email):
    return {
        "status": "pending_verification",
        "email": email,
        "code_ttl_seconds": CODE_TTL_MINUTES * 60,
        "resend_after_seconds": RESEND_AFTER_SECONDS,
    }


def resend_signup_code(body, lang="en"):
    try:
        email = normalize_email(body.email)
    except InvalidInput as exc:
        raise _invalid(exc, lang) from None

    with get_connection() as connection:
        row = connection.execute(_PENDING_FOR_UPDATE, (email,)).fetchone()
        if row is None:
            # لا نكشف إن كان هناك تسجيل معلّق لهذا البريد: نفس الردّ بلا إرسال.
            return _pending_response(email)
        _send_limits(row, lang)
        sender = _email_sender(lang)
        code = new_code()
        _deliver(
            connection, sender,
            templates.verification_email(email, code, full_name=row["full_name"],
                                         minutes=CODE_TTL_MINUTES, lang=lang),
            lang,
            """
            UPDATE public.pending_registrations SET
                code_hash = %s,
                code_expires_at = CURRENT_TIMESTAMP + (%s * INTERVAL '1 minute'),
                attempts = 0,
                last_sent_at = CURRENT_TIMESTAMP,
                sends_in_window = CASE
                    WHEN send_window_start <= CURRENT_TIMESTAMP - INTERVAL '1 hour'
                    THEN 1 ELSE sends_in_window + 1 END,
                send_window_start = CASE
                    WHEN send_window_start <= CURRENT_TIMESTAMP - INTERVAL '1 hour'
                    THEN CURRENT_TIMESTAMP ELSE send_window_start END
            WHERE id = %s;
            """,
            (hash_password(code), CODE_TTL_MINUTES, row["id"]))

    return _pending_response(email)


def verify_signup(body, lang="en", device=None):
    """الرمز صحيح ⇒ ينشئ الحساب ويعيد توكن دخول. غير ذلك ⇒ 400 برسالة عامة."""
    try:
        email = normalize_email(body.email)
    except InvalidInput:
        raise _error(400, "code_invalid", lang) from None
    code = _clean_code(body.code)
    if code is None:
        raise _error(400, "code_invalid", lang)

    failure = None
    result = None
    # الفشل يُرفَع بعد الخروج من المعاملة: زيادة عدّاد المحاولات يجب أن تُحفَظ.
    with get_connection() as connection:
        row = connection.execute(_PENDING_FOR_UPDATE, (email,)).fetchone()
        if row is None:
            verify_password(code, _DUMMY_CODE_HASH)   # نفس كلفة المسار الحقيقي
            failure = "code_invalid"
        elif row["expired"] or row["attempts"] >= CODE_MAX_ATTEMPTS:
            failure = "code_expired"
        elif not verify_password(code, row["code_hash"]):
            connection.execute(
                "UPDATE public.pending_registrations SET attempts = attempts + 1 "
                "WHERE id = %s;", (row["id"],))
            failure = ("code_expired" if row["attempts"] + 1 >= CODE_MAX_ATTEMPTS
                       else "code_invalid")
        else:
            try:
                with connection.transaction():
                    user = _create_account(connection, row)
            except psycopg.errors.UniqueViolation:
                # الإيميل أو الرقم سُجّل لحساب آخر أثناء الانتظار.
                connection.execute(
                    "DELETE FROM public.pending_registrations WHERE id = %s;",
                    (row["id"],))
                failure = "signup_failed"
            else:
                connection.execute(
                    "DELETE FROM public.pending_registrations WHERE id = %s;",
                    (row["id"],))
                token, expires_at = issue_session(connection, user["id"], device=device)
                result = {
                    "access_token": token,
                    "token_type": "bearer",
                    "expires_at": expires_at,
                    "user": user,
                }

    if failure == "signup_failed":
        raise _error(409, failure, lang)
    if failure is not None:
        raise _error(400, failure, lang)
    return result


_DUMMY_CODE_HASH = hash_password(new_code())


def _create_account(connection, row):
    user = connection.execute(
        """
        INSERT INTO public.users (
            full_name, email, phone, password_hash, role,
            email_verified, phone_verified,
            terms_version, terms_accepted_at,
            research_consent, research_consent_at
        )
        VALUES (%s, %s, %s, %s, 'student', TRUE, FALSE, %s, %s, %s,
                CASE WHEN %s THEN CURRENT_TIMESTAMP END)
        RETURNING id, full_name, email, role;
        """,
        (row["full_name"], row["email"], row["phone"], row["password_hash"],
         row["terms_version"], row["terms_accepted_at"],
         row["research_consent"], row["research_consent"]),
    ).fetchone()
    connection.execute(
        """
        INSERT INTO public.student_profiles (
            user_id, university, study_year, preferred_language
        )
        VALUES (%s, %s, %s, %s);
        """,
        (user["id"], row["university"], row["study_year"],
         row["preferred_language"]),
    )
    return user
