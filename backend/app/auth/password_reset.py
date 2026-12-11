"""نسيت كلمة السر (رمز بالإيميل).

1) POST /auth/password/forgot  الإيميل ⇒ رمز من 6 أرقام (10 دقائق، 5 محاولات، مرة
                               واحدة، يُحفَظ hash فقط). الردّ نفسه دائمًا، وُجد
                               الحساب أم لا، وبالوقت نفسه (الإرسال بعد الردّ).
2) POST /auth/password/reset   إيميل + رمز + كلمة سر جديدة (سياسة التسجيل نفسها
                               وفحص HIBP) ⇒ تتغيّر كلمة السر، تُلغى كل الجلسات،
                               ويُرسَل إيميل تنبيه أمان. لا دخول تلقائي.

حدود الإرسال للحساب: مرة كل 60 ثانية، 5 في الساعة — تُطبَّق بصمت (الردّ لا يتغيّر،
وإلا كُشف وجود الحساب). حدّ لكل IP على الطلبات كلها (FORGOT_MAX_PER_HOUR_PER_IP):
429 مع Retry-After.
"""

import logging

from fastapi import HTTPException

from app.auth import service
from app.auth.pwned import check_password_policy
from app.auth.registration import (
    CODE_MAX_ATTEMPTS,
    CODE_TTL_MINUTES,
    MAX_SENDS_PER_HOUR,
    RESEND_AFTER_SECONDS,
    _clean_code,
    new_code,
)
from app.auth.validation import InvalidInput, normalize_email
from app.config import settings
from app.database import get_connection
from app.notifications import templates
from app.notifications.email import (
    EmailNotConfigured,
    EmailSendError,
    get_email_sender,
)
from app.security import hash_password, verify_password

log = logging.getLogger("uvicorn.error").getChild("auth.reset")

RESET_WINDOW_SECONDS = 3600

MESSAGES = {
    "code_invalid": ("الرمز غير صحيح.", "The code is not correct."),
    "code_expired": ("انتهت صلاحية الرمز. اطلب رمزًا جديدًا.",
                     "The code has expired. Request a new one."),
    "reset_rate_limited": ("طلبات كثيرة من هذا الاتصال. حاول مرة أخرى لاحقًا.",
                           "Too many requests from this connection. Try again later."),
    "email_not_configured": ("خدمة البريد غير مضبوطة على الخادم. تواصل مع فريق التطبيق.",
                             "E-mail is not configured on the server. Contact the app team."),
}

_DUMMY_CODE_HASH = hash_password(new_code())


def _error(status, code, lang, *, retry_after=None, message=None):
    if message is None:
        ar, en = MESSAGES[code]
        message = ar if lang == "ar" else en
    headers = {"X-Error-Code": code, "Cache-Control": "no-store"}
    if retry_after is not None:
        headers["Retry-After"] = str(max(1, int(retry_after)))
    return HTTPException(status_code=status, detail=message, headers=headers)


def _send_now(task):
    task()


def _send_quietly(sender, message):
    """إرسال بعد الردّ: الفشل يُسجَّل بنوعه فقط (لا عنوان ولا رمز) ولا يصل للمستخدم."""
    try:
        sender.send(message)
    except EmailSendError as exc:
        log.warning("reset e-mail not sent kind=%s error=%s", message.kind, exc)


def _count_request(ip, lang):
    """حدّ طلبات «نسيت كلمة السر» لكل IP (كل طلب يُحتسَب، وُجد الحساب أم لا)."""
    limit = settings.forgot_max_per_hour_per_ip
    if not limit:
        return
    ip = str(ip or "unknown")[:45]
    blocked_for = None
    with get_connection() as connection:
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtext(%s));", ("reset:" + ip,))
        seen = connection.execute(
            """
            SELECT COUNT(*) AS n,
                   EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - MIN(attempted_at)))::int AS oldest_age
            FROM public.login_attempts
            WHERE identifier_hash = %s AND ip = %s
              AND attempted_at > CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');
            """,
            (service.RESET_ATTEMPT_KEY, ip, RESET_WINDOW_SECONDS)).fetchone()
        if seen["n"] >= limit:
            blocked_for = RESET_WINDOW_SECONDS - (seen["oldest_age"] or 0)
        else:
            connection.execute(
                "INSERT INTO public.login_attempts (identifier_hash, ip) VALUES (%s, %s);",
                (service.RESET_ATTEMPT_KEY, ip))
    if blocked_for is not None:
        raise _error(429, "reset_rate_limited", lang, retry_after=blocked_for)


def _response():
    return {
        "status": "code_sent_if_registered",
        "code_ttl_seconds": CODE_TTL_MINUTES * 60,
        "resend_after_seconds": RESEND_AFTER_SECONDS,
    }


def request_password_reset(body, client_ip=None, lang="en", send_later=_send_now):
    """send_later(callable): يؤجّل الإرسال لما بعد الردّ (BackgroundTasks في المسار)،
    فلا يختلف وقت الردّ بين حساب موجود وغير موجود."""
    _count_request(client_ip, lang)
    try:
        sender = get_email_sender()          # خطأ إعداد عام، لا علاقة له بالحساب
    except EmailNotConfigured:
        raise _error(503, "email_not_configured", lang) from None

    code = new_code()
    code_hash = hash_password(code)          # دائمًا: نفس الكلفة للحالتين
    try:
        email = normalize_email(body.email)
    except InvalidInput:
        return _response()

    message = None
    with get_connection() as connection:
        user = connection.execute(
            """
            SELECT u.id, u.full_name, u.email,
                   EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - c.last_sent_at))::int AS since_last,
                   EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - c.send_window_start))::int AS window_age,
                   c.sends_in_window
            FROM public.users u
            LEFT JOIN public.auth_codes c
                   ON c.user_id = u.id AND c.purpose = 'password_reset'
            WHERE LOWER(TRIM(u.email)) = %s AND u.is_active AND u.email_verified
            FOR UPDATE OF u;
            """,
            (email,)).fetchone()
        allowed = user is not None and (
            user["since_last"] is None
            or (user["since_last"] >= RESEND_AFTER_SECONDS
                and not (user["window_age"] < 3600
                         and user["sends_in_window"] >= MAX_SENDS_PER_HOUR)))
        if allowed:
            connection.execute(
                """
                INSERT INTO public.auth_codes AS c (user_id, purpose, code_hash, expires_at)
                VALUES (%s, 'password_reset', %s,
                        CURRENT_TIMESTAMP + (%s * INTERVAL '1 minute'))
                ON CONFLICT (user_id, purpose) DO UPDATE SET
                    code_hash = EXCLUDED.code_hash,
                    expires_at = EXCLUDED.expires_at,
                    attempts = 0,
                    consumed_at = NULL,
                    last_sent_at = CURRENT_TIMESTAMP,
                    sends_in_window = CASE
                        WHEN c.send_window_start <= CURRENT_TIMESTAMP - INTERVAL '1 hour'
                        THEN 1 ELSE c.sends_in_window + 1 END,
                    send_window_start = CASE
                        WHEN c.send_window_start <= CURRENT_TIMESTAMP - INTERVAL '1 hour'
                        THEN CURRENT_TIMESTAMP ELSE c.send_window_start END;
                """,
                (user["id"], code_hash, CODE_TTL_MINUTES))
            message = templates.password_reset_email(
                user["email"], code, full_name=user["full_name"],
                minutes=CODE_TTL_MINUTES, lang=lang)

    if message is not None:
        send_later(lambda: _send_quietly(sender, message))
    return _response()


_CODE_FOR_UPDATE = """
    SELECT u.id AS user_id, u.full_name, u.email, u.phone,
           c.id AS code_id, c.code_hash, c.attempts,
           (c.expires_at <= CURRENT_TIMESTAMP) AS expired
    FROM public.users u
    JOIN public.auth_codes c ON c.user_id = u.id AND c.purpose = 'password_reset'
    WHERE LOWER(TRIM(u.email)) = %s AND u.is_active AND u.email_verified
      AND c.consumed_at IS NULL
    FOR UPDATE OF c;
"""


def reset_password(body, lang="en", send_later=_send_now):
    try:
        email = normalize_email(body.email)
    except InvalidInput:
        raise _error(400, "code_invalid", lang) from None
    code = _clean_code(body.code)
    if code is None:
        raise _error(400, "code_invalid", lang)

    # 1) الرمز. الفشل يُرفَع بعد الخروج من المعاملة لتُحفَظ زيادة عدّاد المحاولات.
    failure = None
    with get_connection() as connection:
        row = connection.execute(_CODE_FOR_UPDATE, (email,)).fetchone()
        if row is None:
            verify_password(code, _DUMMY_CODE_HASH)   # نفس كلفة المسار الحقيقي
            failure = "code_invalid"
        elif row["expired"] or row["attempts"] >= CODE_MAX_ATTEMPTS:
            failure = "code_expired"
        elif not verify_password(code, row["code_hash"]):
            connection.execute(
                "UPDATE public.auth_codes SET attempts = attempts + 1 WHERE id = %s;",
                (row["code_id"],))
            failure = ("code_expired" if row["attempts"] + 1 >= CODE_MAX_ATTEMPTS
                       else "code_invalid")
    if failure is not None:
        raise _error(400, failure, lang)

    # 2) كلمة السر الجديدة (بعد صحة الرمز فقط). الرفض لا يستهلك الرمز ولا محاولة.
    try:
        check_password_policy(body.new_password, email=row["email"],
                              full_name=row["full_name"], phone=row["phone"])
    except InvalidInput as exc:
        raise _error(422, exc.code, lang, message=exc.message(lang)) from None
    password_hash = hash_password(body.new_password)

    # 3) التغيير: الرمز يُستهلَك مرة واحدة (طلبان متزامنان: ينجح واحد فقط).
    with get_connection() as connection:
        used = connection.execute(
            "UPDATE public.auth_codes SET consumed_at = CURRENT_TIMESTAMP "
            "WHERE id = %s AND code_hash = %s AND consumed_at IS NULL "
            "AND expires_at > CURRENT_TIMESTAMP RETURNING id;",
            (row["code_id"], row["code_hash"])).fetchone()
        if used is not None:
            connection.execute(
                "UPDATE public.users SET password_hash = %s WHERE id = %s;",
                (password_hash, row["user_id"]))
            connection.execute(
                "UPDATE public.auth_sessions SET revoked_at = CURRENT_TIMESTAMP "
                "WHERE user_id = %s AND revoked_at IS NULL;", (row["user_id"],))
            # صاحب الحساب أثبت ملكيته: يُرفَع حظر محاولات الدخول عنه.
            connection.execute(
                "DELETE FROM public.login_attempts WHERE identifier_hash = %s;",
                (service.account_attempt_key(row["user_id"]),))
    if used is None:
        raise _error(400, "code_expired", lang)

    # 4) تنبيه أمان (بعد الحفظ؛ فشله لا يُفشل التغيير).
    try:
        sender = get_email_sender()
    except EmailNotConfigured:
        log.warning("password changed but e-mail is not configured: no notice sent")
    else:
        notice = templates.password_changed_email(
            row["email"], full_name=row["full_name"], lang=lang)
        send_later(lambda: _send_quietly(sender, notice))

    return {"status": "password_changed"}
