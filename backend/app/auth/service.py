"""الدخول والجلسات.

الدخول بخانة واحدة (إيميل أو جوال). كل فشل — حساب غير موجود، كلمة سر خاطئة،
حساب موقوف، بريد غير مؤكَّد — يعطي الردّ نفسه (401 برسالة عامة) ويأخذ الوقت
نفسه (كلمة السر تُفحَص دائمًا، مع hash وهمي إن لم يوجد الحساب).

حدّ المحاولات في جدول login_attempts:
  * 5 محاولات خاطئة خلال 15 دقيقة لنفس الحساب + IP — عدّاد واحد للحساب سواء
    كُتب إيميله أو رقم جواله؛ وإن لم يوجد الحساب فالعدّ على ما كُتب بعد توحيده؛
  * LOGIN_MAX_FAILED_PER_IP (30) محاولة خاطئة خلال 15 دقيقة من IP واحد على أي
    حسابات (ضد password spraying).
بعد الحدّ: 429 مع Retry-After، ولا تُفحَص كلمة السر أصلًا.
"""

import hashlib

from fastapi import HTTPException

from app.auth.devices import is_new_device, notify_new_device
from app.auth.schemas import LoginRequest
from app.auth.validation import (
    InvalidInput,
    looks_like_email,
    normalize_email,
    normalize_phone,
)
from app.config import settings
from app.database import get_connection
from app.security import (
    generate_session_token,
    hash_password,
    hash_session_token,
    verify_password,
)


# مدة الجلسة حسب العميل: التطبيق 30 يومًا، محطة OSCE (متصفح/نظارة) 12 ساعة.
SESSION_HOURS = {"app": 30 * 24, "station": 12}

LOGIN_WINDOW_SECONDS = 15 * 60
LOGIN_MAX_FAILED_PER_ACCOUNT_IP = 5

# hash وهمي ثابت (يُحسَب مرة عند التشغيل): تُفحَص عليه كلمة السر عندما لا يوجد
# الحساب، فيبقى وقت الردّ نفسه ولا يُكشَف وجود الحساب من التوقيت.
DUMMY_PASSWORD_HASH = hash_password(generate_session_token())

# طلبات التسجيل تُعَدّ في الجدول نفسه تحت هذا المفتاح (انظر registration.py)؛
# تُستثنى من عدّ محاولات الدخول لكل IP.
SIGNUP_ATTEMPT_KEY = hashlib.sha256(b"signup-request").hexdigest()
# وكذلك طلبات «نسيت كلمة السر» (انظر password_reset.py).
RESET_ATTEMPT_KEY = hashlib.sha256(b"password-reset-request").hexdigest()
# طلبات كود ربط الجهاز لكل IP (app.auth.pairing).
DEVICE_CODE_ATTEMPT_KEY = hashlib.sha256(b"device-code-request").hexdigest()
_NOT_SIGN_INS = [SIGNUP_ATTEMPT_KEY, RESET_ATTEMPT_KEY, DEVICE_CODE_ATTEMPT_KEY]


def account_attempt_key(user_id):
    """مفتاح عدّ محاولات الدخول لحساب موجود (إيميله وجواله عدّاد واحد)."""
    return hashlib.sha256(f"account:{user_id}".encode("utf-8")).hexdigest()

MESSAGES = {
    "invalid_credentials": ("البيانات غير صحيحة.", "The details are not correct."),
    "login_rate_limited": ("محاولات دخول كثيرة. حاول مرة أخرى بعد قليل.",
                           "Too many sign-in attempts. Try again in a little while."),
}


def _error(status, code, lang, *, retry_after=None):
    ar, en = MESSAGES[code]
    headers = {"X-Error-Code": code, "Cache-Control": "no-store"}
    if status == 401:
        headers["WWW-Authenticate"] = "Bearer"
    if retry_after is not None:
        headers["Retry-After"] = str(max(1, int(retry_after)))
    return HTTPException(status_code=status, detail=ar if lang == "ar" else en,
                         headers=headers)


def issue_session(connection, user_id, client="app", device=None):
    """ينشئ جلسة دخول ويعيد (التوكن، وقت الانتهاء). يُحفَظ hash التوكن فقط.
    device: {"id", "label"} من ترويسات الطلب (انظر app.auth.devices)."""
    client = client if client in SESSION_HOURS else "app"
    device = device or {}
    token = generate_session_token()
    session = connection.execute(
        """
        INSERT INTO public.auth_sessions
            (user_id, token_hash, client, device_id, device_label, last_seen_at, expires_at)
        VALUES (%s, %s, %s, %s, %s, CURRENT_TIMESTAMP,
                CURRENT_TIMESTAMP + (%s * INTERVAL '1 hour'))
        RETURNING expires_at;
        """,
        (user_id, hash_session_token(token), client, device.get("id"),
         device.get("label"), SESSION_HOURS[client]),
    ).fetchone()
    return token, session["expires_at"]


def _normalize_identifier(raw):
    """(نوع، قيمة موحّدة) — النوع 'email' أو 'phone' أو None إن كانت الصيغة غير
    مقبولة (يُعامَل كحساب غير موجود، بالردّ نفسه)."""
    raw = (raw or "").strip()
    try:
        if looks_like_email(raw):
            return "email", normalize_email(raw)
        return "phone", normalize_phone(raw)
    except InvalidInput:
        return None, raw.lower()[:254]


def _window(connection, where, params):
    row = connection.execute(
        f"""
        SELECT COUNT(*) AS n,
               EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - MIN(attempted_at)))::int AS oldest_age
        FROM public.login_attempts
        WHERE {where}
          AND attempted_at > CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');
        """,
        (*params, LOGIN_WINDOW_SECONDS)).fetchone()
    return row["n"], LOGIN_WINDOW_SECONDS - (row["oldest_age"] or 0)


def _reserve_attempt(identifier_hash, ip, lang):
    """يفحص الحدّين ويسجّل المحاولة مسبقًا (تُحذَف عند النجاح). التسجيل قبل فحص
    كلمة السر، وتحت قفل لهذا الـIP، يمنع الطلبات المتزامنة من تجاوز الحدّ."""
    blocked_for = None
    with get_connection() as connection:
        connection.execute(
            "DELETE FROM public.login_attempts "
            "WHERE attempted_at < CURRENT_TIMESTAMP - INTERVAL '1 day';")
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtext(%s));", ("login:" + ip,))
        count, wait = _window(
            connection, "identifier_hash = %s AND ip = %s", (identifier_hash, ip))
        if count >= LOGIN_MAX_FAILED_PER_ACCOUNT_IP:
            blocked_for = wait
        ip_limit = settings.login_max_failed_per_ip
        if blocked_for is None and ip_limit:
            count, wait = _window(
                connection, "ip = %s AND identifier_hash <> ALL(%s)", (ip, _NOT_SIGN_INS))
            if count >= ip_limit:
                blocked_for = wait
        if blocked_for is None:
            connection.execute(
                "INSERT INTO public.login_attempts (identifier_hash, ip) VALUES (%s, %s);",
                (identifier_hash, ip))
    if blocked_for is not None:
        raise _error(429, "login_rate_limited", lang, retry_after=blocked_for)


def login_user(body: LoginRequest, client_ip=None, lang="en", device=None,
               send_later=None):
    """device: معرّف الجهاز واسمه من الترويسات. send_later: يؤجّل إيميل «جهاز
    جديد» لما بعد الردّ (BackgroundTasks في المسار)؛ None = لا تنبيه."""
    kind, identifier = _normalize_identifier(body.identifier)
    ip = str(client_ip or "unknown")[:45]

    user = None
    if kind is not None:
        column = "LOWER(TRIM(email))" if kind == "email" else "phone"
        with get_connection() as connection:
            user = connection.execute(
                f"""
                SELECT id, full_name, email, password_hash, role, is_active, email_verified
                FROM public.users
                WHERE {column} = %s;
                """,
                (identifier,),
            ).fetchone()

    # مفتاح العدّ: الحساب نفسه إن وُجد (إيميله وجواله عدّاد واحد)، وإلا ما كُتب بعد
    # توحيده. البادئة تمنع تطابق مفتاح حساب مع hash معرّف مكتوب.
    identifier_hash = (
        account_attempt_key(user["id"]) if user is not None
        else hashlib.sha256(f"identifier:{identifier}".encode("utf-8")).hexdigest())
    _reserve_attempt(identifier_hash, ip, lang)

    # تُفحَص كلمة السر دائمًا — مع hash وهمي إن لم يوجد الحساب — ليتساوى وقت الردّ.
    stored_hash = user["password_hash"] if user is not None else DUMMY_PASSWORD_HASH
    password_valid = verify_password(body.password, stored_hash)

    if (user is None or not password_valid or not user["is_active"]
            or not user["email_verified"]):
        raise _error(401, "invalid_credentials", lang)

    with get_connection() as connection:
        # دخول ناجح: تُمسَح محاولات هذا الحساب من هذا العنوان (ومنها المحجوزة الآن).
        connection.execute(
            "DELETE FROM public.login_attempts WHERE identifier_hash = %s AND ip = %s;",
            (identifier_hash, ip))
        # يُسأل قبل إنشاء الجلسة الجديدة: هل للحساب أجهزة معروفة وهذا ليس منها؟
        new_device = device is not None and is_new_device(connection, user["id"], device)
        token, expires_at = issue_session(connection, user["id"], body.client, device)

    if new_device and send_later is not None:
        notify_new_device(user, device, body.client, lang, send_later)

    return {
        "access_token": token,
        "token_type": "bearer",
        "expires_at": expires_at,
        "user": {
            "id": user["id"],
            "full_name": user["full_name"],
            "email": user["email"],
            "role": user["role"],
        },
    }


def logout_session(session_id):
    with get_connection() as connection:
        connection.execute(
            """
            UPDATE public.auth_sessions
            SET revoked_at = CURRENT_TIMESTAMP
            WHERE id = %s
              AND revoked_at IS NULL;
            """,
            (session_id,),
        )
