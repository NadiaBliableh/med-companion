"""تعديل الحساب لمستخدم مسجَّل الدخول: كلمة السر، الإيميل، رقم الجوال.

  GET  /auth/account               الإيميل والجوال وحالتا التأكيد.
  POST /auth/account/password      كلمة السر الحالية + الجديدة ⇒ تتغيّر، تُلغى كل
                                   الجلسات الأخرى (الحالية تبقى)، وإيميل تنبيه.
  POST /auth/account/email         كلمة السر الحالية + الإيميل الجديد ⇒ رمز من 6
                                   أرقام إلى الإيميل الجديد. لا يتغيّر شيء بعد.
  POST /auth/account/email/resend  رمز جديد لنفس الإيميل (كل 60 ثانية، 5 في الساعة).
  POST /auth/account/email/verify  الرمز صحيح ⇒ يتغيّر الإيميل، تُلغى كل الجلسات
                                   الأخرى (الحالية تبقى)، وتنبيه للإيميل القديم.
  POST /auth/account/phone         كلمة السر الحالية + رقم جديد (E.164) ⇒
                                   phone_verified = FALSE.
  POST /auth/account/phone/verify/send  رمز SMS إلى رقم الحساب.
  POST /auth/account/phone/verify       الرمز صحيح ⇒ phone_verified = TRUE.
      المساران جاهزان، لكن ما دام SMS_PROVIDER=none يردّان 503 برسالة واضحة:
      تأكيد الرقم برسالة نصية غير متاح حاليًا.

كلمة السر الحالية عليها حدّ محاولات: نفس عدّاد الدخول للحساب (5 خاطئة خلال 15
دقيقة للحساب + IP)، فمن سرق جلسة مفتوحة لا يخمّن كلمة السر من هنا.
"""

import logging

import psycopg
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
from app.auth.validation import (
    InvalidInput,
    check_email_domain,
    normalize_email,
    normalize_phone,
)
from app.database import get_connection
from app.notifications import templates
from app.notifications.email import (
    EmailNotConfigured,
    EmailSendError,
    get_email_sender,
)
from app.notifications.sms import SmsDisabled, SmsSendError, get_sms_sender, sms_enabled
from app.security import hash_password, verify_password

log = logging.getLogger("uvicorn.error").getChild("auth.account")

MESSAGES = {
    "current_password_wrong": ("كلمة السر الحالية غير صحيحة.",
                               "The current password is not correct."),
    "password_same": ("كلمة السر الجديدة يجب أن تختلف عن الحالية.",
                      "The new password must be different from the current one."),
    "email_same": ("هذا هو بريد حسابك الحالي.", "This is already the e-mail of your account."),
    "email_change_failed": ("تعذّر استعمال هذا البريد.", "This e-mail cannot be used."),
    "phone_change_failed": ("تعذّر استعمال هذا الرقم.", "This phone number cannot be used."),
    "code_invalid": ("الرمز غير صحيح.", "The code is not correct."),
    "code_expired": ("انتهت صلاحية الرمز. اطلب رمزًا جديدًا.",
                     "The code has expired. Request a new one."),
    "resend_too_soon": ("انتظر قليلًا قبل طلب رمز جديد.",
                        "Please wait a little before requesting a new code."),
    "resend_limit": ("طلبت رموزًا كثيرة. حاول مرة أخرى بعد ساعة.",
                     "Too many codes were requested. Try again in an hour."),
    "email_unavailable": ("تعذّر إرسال البريد الآن. حاول بعد قليل.",
                          "The e-mail could not be sent right now. Try again shortly."),
    "sms_unavailable": ("تأكيد رقم الجوال برسالة نصية غير متاح حاليًا.",
                        "Verifying the phone number by SMS is not available at the moment."),
    "sms_failed": ("تعذّر إرسال الرسالة النصية الآن. حاول بعد قليل.",
                   "The text message could not be sent right now. Try again shortly."),
    "phone_missing": ("أضف رقم جوال إلى حسابك أولًا.", "Add a phone number to your account first."),
    "phone_already_verified": ("رقم الجوال مؤكَّد من قبل.", "The phone number is already verified."),
    "email_not_configured": ("خدمة البريد غير مضبوطة على الخادم. تواصل مع فريق التطبيق.",
                             "E-mail is not configured on the server. Contact the app team."),
}


def _error(status, code, lang, *, retry_after=None, message=None):
    if message is None:
        ar, en = MESSAGES[code]
        message = ar if lang == "ar" else en
    headers = {"X-Error-Code": code, "Cache-Control": "no-store"}
    if retry_after is not None:
        headers["Retry-After"] = str(max(1, int(retry_after)))
    return HTTPException(status_code=status, detail=message, headers=headers)


def _invalid(exc, lang):
    return _error(422, exc.code, lang, message=exc.message(lang))


def _send_now(task):
    task()


def _notify(sender_message, send_later):
    """تنبيه أمان بعد الحفظ: فشله يُسجَّل بنوعه فقط ولا يُفشل العملية."""
    try:
        sender = get_email_sender()
    except EmailNotConfigured:
        log.warning("account changed but e-mail is not configured: no notice sent")
        return

    def task():
        try:
            sender.send(sender_message)
        except EmailSendError as exc:
            log.warning("account notice not sent kind=%s error=%s", sender_message.kind, exc)

    send_later(task)


def _account(connection, user_id):
    return connection.execute(
        "SELECT id, full_name, email, phone, password_hash, email_verified, phone_verified "
        "FROM public.users WHERE id = %s;", (user_id,)).fetchone()


def get_account(session):
    with get_connection() as connection:
        user = _account(connection, session["id"])
    return {key: user[key] for key in ("email", "email_verified", "phone", "phone_verified")}


def _require_current_password(user, password, client_ip, lang):
    """كلمة السر الحالية، بحدّ محاولات الدخول نفسه (429 بعد 5 خاطئة)."""
    key = service.account_attempt_key(user["id"])
    ip = str(client_ip or "unknown")[:45]
    service._reserve_attempt(key, ip, lang)
    if not verify_password(password, user["password_hash"]):
        raise _error(400, "current_password_wrong", lang)
    with get_connection() as connection:
        connection.execute(
            "DELETE FROM public.login_attempts WHERE identifier_hash = %s AND ip = %s;",
            (key, ip))


# ------------------------------------------------------------------ كلمة السر
def change_password(session, body, client_ip=None, lang="en", send_later=_send_now):
    with get_connection() as connection:
        user = _account(connection, session["id"])
    _require_current_password(user, body.current_password, client_ip, lang)

    if verify_password(body.new_password, user["password_hash"]):
        raise _error(422, "password_same", lang)
    try:
        check_password_policy(body.new_password, email=user["email"],
                              full_name=user["full_name"], phone=user["phone"])
    except InvalidInput as exc:
        raise _invalid(exc, lang) from None
    password_hash = hash_password(body.new_password)

    with get_connection() as connection:
        connection.execute(
            "UPDATE public.users SET password_hash = %s WHERE id = %s;",
            (password_hash, user["id"]))
        # كل الجلسات الأخرى تُلغى؛ الجلسة التي طلبت التغيير تبقى.
        connection.execute(
            "UPDATE public.auth_sessions SET revoked_at = CURRENT_TIMESTAMP "
            "WHERE user_id = %s AND id <> %s AND revoked_at IS NULL;",
            (user["id"], session["session_id"]))
        # رمز «نسيت كلمة السر» المعلّق (إن وُجد) لم يعد صالحًا.
        connection.execute(
            "DELETE FROM public.auth_codes WHERE user_id = %s AND purpose = 'password_reset';",
            (user["id"],))

    _notify(templates.password_changed_email(
        user["email"], full_name=user["full_name"], lang=lang,
        other_devices_only=True), send_later)
    return {"status": "password_changed"}


# ------------------------------------------------------------------ الإيميل
_EMAIL_CODE = """
    SELECT id, target, code_hash, attempts, sends_in_window,
           (expires_at <= CURRENT_TIMESTAMP) AS expired,
           EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - last_sent_at))::int AS since_last,
           EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - send_window_start))::int AS window_age
    FROM public.auth_codes
    WHERE user_id = %s AND purpose = 'email_change' AND consumed_at IS NULL
    FOR UPDATE;
"""


def _pending(email):
    return {
        "status": "pending_verification",
        "email": email,
        "code_ttl_seconds": CODE_TTL_MINUTES * 60,
        "resend_after_seconds": RESEND_AFTER_SECONDS,
    }


def _send_email_code(connection, user, new_email, lang):
    """حدود الإرسال ثم كتابة الرمز وإرساله كوحدة واحدة (فشل الإرسال يتراجع عن الكتابة)."""
    row = connection.execute(_EMAIL_CODE, (user["id"],)).fetchone()
    if row is not None:
        if row["since_last"] < RESEND_AFTER_SECONDS:
            raise _error(429, "resend_too_soon", lang,
                         retry_after=RESEND_AFTER_SECONDS - row["since_last"])
        if row["window_age"] < 3600 and row["sends_in_window"] >= MAX_SENDS_PER_HOUR:
            raise _error(429, "resend_limit", lang, retry_after=3600 - row["window_age"])
    try:
        sender = get_email_sender()
    except EmailNotConfigured:
        raise _error(503, "email_not_configured", lang) from None

    code = new_code()
    message = templates.email_change_email(
        new_email, code, full_name=user["full_name"], minutes=CODE_TTL_MINUTES, lang=lang)
    try:
        with connection.transaction():
            connection.execute(
                """
                INSERT INTO public.auth_codes AS c (user_id, purpose, target, code_hash, expires_at)
                VALUES (%s, 'email_change', %s, %s,
                        CURRENT_TIMESTAMP + (%s * INTERVAL '1 minute'))
                ON CONFLICT (user_id, purpose) DO UPDATE SET
                    target = EXCLUDED.target,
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
                (user["id"], new_email, hash_password(code), CODE_TTL_MINUTES))
            sender.send(message)
    except EmailSendError:
        raise _error(503, "email_unavailable", lang) from None


def _email_taken(connection, email, user_id):
    return connection.execute(
        "SELECT 1 FROM public.users WHERE LOWER(TRIM(email)) = %s AND id <> %s LIMIT 1;",
        (email, user_id)).fetchone() is not None


def start_email_change(session, body, client_ip=None, lang="en"):
    with get_connection() as connection:
        user = _account(connection, session["id"])
    _require_current_password(user, body.current_password, client_ip, lang)
    try:
        new_email = normalize_email(body.new_email)
        check_email_domain(new_email)
    except InvalidInput as exc:
        raise _invalid(exc, lang) from None
    if new_email == user["email"].strip().lower():
        raise _error(422, "email_same", lang)

    with get_connection() as connection:
        if _email_taken(connection, new_email, user["id"]):
            raise _error(409, "email_change_failed", lang)
        _send_email_code(connection, user, new_email, lang)
    return _pending(new_email)


def resend_email_change(session, lang="en"):
    with get_connection() as connection:
        user = _account(connection, session["id"])
        row = connection.execute(_EMAIL_CODE, (user["id"],)).fetchone()
        if row is None:
            raise _error(400, "code_expired", lang)
        _send_email_code(connection, user, row["target"], lang)
    return _pending(row["target"])


def verify_email_change(session, body, lang="en", send_later=_send_now):
    code = _clean_code(body.code)
    if code is None:
        raise _error(400, "code_invalid", lang)

    failure = None
    with get_connection() as connection:
        user = _account(connection, session["id"])
        row = connection.execute(_EMAIL_CODE, (user["id"],)).fetchone()
        if row is None:
            failure = (400, "code_invalid")
        elif row["expired"] or row["attempts"] >= CODE_MAX_ATTEMPTS:
            failure = (400, "code_expired")
        elif not verify_password(code, row["code_hash"]):
            connection.execute(
                "UPDATE public.auth_codes SET attempts = attempts + 1 WHERE id = %s;",
                (row["id"],))
            failure = (400, "code_expired" if row["attempts"] + 1 >= CODE_MAX_ATTEMPTS
                       else "code_invalid")
        else:
            connection.execute("DELETE FROM public.auth_codes WHERE id = %s;", (row["id"],))
            try:
                with connection.transaction():
                    if _email_taken(connection, row["target"], user["id"]):
                        raise psycopg.errors.UniqueViolation()
                    connection.execute(
                        "UPDATE public.users SET email = %s, email_verified = TRUE WHERE id = %s;",
                        (row["target"], user["id"]))
            except psycopg.errors.UniqueViolation:
                # البريد سُجّل لحساب آخر أثناء الانتظار.
                failure = (409, "email_change_failed")
            else:
                # كل الجلسات الأخرى تُلغى؛ الجلسة التي أكّدت الرمز تبقى.
                connection.execute(
                    "UPDATE public.auth_sessions SET revoked_at = CURRENT_TIMESTAMP "
                    "WHERE user_id = %s AND id <> %s AND revoked_at IS NULL;",
                    (user["id"], session["session_id"]))
                # رمز «نسيت كلمة السر» المعلّق أُرسل للبريد القديم: يُلغى.
                connection.execute(
                    "DELETE FROM public.auth_codes "
                    "WHERE user_id = %s AND purpose = 'password_reset';", (user["id"],))
    if failure is not None:
        raise _error(failure[0], failure[1], lang)

    _notify(templates.email_changed_notice(
        user["email"], full_name=user["full_name"], lang=lang), send_later)
    return {"email": row["target"], "email_verified": True,
            "phone": user["phone"], "phone_verified": user["phone_verified"]}


# ------------------------------------------------------------------ الجوال
def change_phone(session, body, client_ip=None, lang="en"):
    # الجوال معرّف دخول: تغييره يحتاج كلمة السر الحالية (بنفس عدّاد المحاولات).
    with get_connection() as connection:
        user = _account(connection, session["id"])
    _require_current_password(user, body.current_password, client_ip, lang)
    try:
        phone = normalize_phone(body.phone)
    except InvalidInput as exc:
        raise _invalid(exc, lang) from None

    taken = False
    with get_connection() as connection:
        user = _account(connection, session["id"])
        if phone != user["phone"]:
            try:
                with connection.transaction():
                    connection.execute(
                        "UPDATE public.users SET phone = %s, phone_verified = FALSE WHERE id = %s;",
                        (phone, user["id"]))
                    # رمز تأكيد أُرسل للرقم السابق لم يعد صالحًا.
                    connection.execute(
                        "DELETE FROM public.auth_codes "
                        "WHERE user_id = %s AND purpose = 'phone_verify';", (user["id"],))
            except psycopg.errors.UniqueViolation:
                taken = True
        user = _account(connection, session["id"])
    if taken:
        raise _error(409, "phone_change_failed", lang)
    return {key: user[key] for key in ("email", "email_verified", "phone", "phone_verified")}


# ------------------------------------------------------------------ تأكيد الجوال (SMS)
_PHONE_CODE = """
    SELECT id, target, code_hash, attempts, sends_in_window,
           (expires_at <= CURRENT_TIMESTAMP) AS expired,
           EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - last_sent_at))::int AS since_last,
           EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - send_window_start))::int AS window_age
    FROM public.auth_codes
    WHERE user_id = %s AND purpose = 'phone_verify' AND consumed_at IS NULL
    FOR UPDATE;
"""


def _require_sms(lang):
    """لا مزوّد SMS ⇒ 503 برسالة واضحة، قبل أي قراءة أو كتابة."""
    if not sms_enabled():
        raise _error(503, "sms_unavailable", lang)


def send_phone_code(session, lang="en"):
    _require_sms(lang)
    with get_connection() as connection:
        user = _account(connection, session["id"])
        if not user["phone"]:
            raise _error(422, "phone_missing", lang)
        if user["phone_verified"]:
            raise _error(409, "phone_already_verified", lang)
        row = connection.execute(_PHONE_CODE, (user["id"],)).fetchone()
        if row is not None:
            if row["since_last"] < RESEND_AFTER_SECONDS:
                raise _error(429, "resend_too_soon", lang,
                             retry_after=RESEND_AFTER_SECONDS - row["since_last"])
            if row["window_age"] < 3600 and row["sends_in_window"] >= MAX_SENDS_PER_HOUR:
                raise _error(429, "resend_limit", lang, retry_after=3600 - row["window_age"])
        code = new_code()
        text = templates.phone_verification_sms(code, minutes=CODE_TTL_MINUTES, lang=lang)
        try:
            # الكتابة والإرسال وحدة واحدة: فشل الإرسال يتراجع عن الكتابة.
            with connection.transaction():
                connection.execute(
                    """
                    INSERT INTO public.auth_codes AS c (user_id, purpose, target, code_hash, expires_at)
                    VALUES (%s, 'phone_verify', %s, %s,
                            CURRENT_TIMESTAMP + (%s * INTERVAL '1 minute'))
                    ON CONFLICT (user_id, purpose) DO UPDATE SET
                        target = EXCLUDED.target,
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
                    (user["id"], user["phone"], hash_password(code), CODE_TTL_MINUTES))
                get_sms_sender().send(user["phone"], text)
        except SmsDisabled:
            raise _error(503, "sms_unavailable", lang) from None
        except SmsSendError:
            raise _error(503, "sms_failed", lang) from None
    return {
        "status": "pending_verification",
        "code_ttl_seconds": CODE_TTL_MINUTES * 60,
        "resend_after_seconds": RESEND_AFTER_SECONDS,
    }


def verify_phone_code(session, body, lang="en"):
    _require_sms(lang)
    code = _clean_code(body.code)
    if code is None:
        raise _error(400, "code_invalid", lang)

    failure = None
    with get_connection() as connection:
        user = _account(connection, session["id"])
        row = connection.execute(_PHONE_CODE, (user["id"],)).fetchone()
        if row is None or row["target"] != user["phone"]:
            failure = "code_invalid"
        elif row["expired"] or row["attempts"] >= CODE_MAX_ATTEMPTS:
            failure = "code_expired"
        elif not verify_password(code, row["code_hash"]):
            connection.execute(
                "UPDATE public.auth_codes SET attempts = attempts + 1 WHERE id = %s;",
                (row["id"],))
            failure = ("code_expired" if row["attempts"] + 1 >= CODE_MAX_ATTEMPTS
                       else "code_invalid")
        else:
            connection.execute("DELETE FROM public.auth_codes WHERE id = %s;", (row["id"],))
            connection.execute(
                "UPDATE public.users SET phone_verified = TRUE WHERE id = %s;", (user["id"],))
            user = _account(connection, session["id"])
    if failure is not None:
        raise _error(400, failure, lang)
    return {key: user[key] for key in ("email", "email_verified", "phone", "phone_verified")}
