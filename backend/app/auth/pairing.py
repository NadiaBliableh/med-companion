"""ربط النظارة أو المحطة بكود — OAuth 2.0 Device Authorization Grant (RFC 8628).

  1. الجهاز: POST /auth/device/code  ⇒ device_code (سرّي، يبقى في الجهاز) و
     user_code (قصير، يُعرَض للطالب)، صالحان 10 دقائق.
  2. الطالب، داخلًا في التطبيق: يكتب user_code، يرى اسم الجهاز ووقت الطلب، ثم
     يوافق أو يرفض.
  3. الجهاز يسأل POST /auth/device/token كل 5 ثوانٍ: authorization_pending،
     slow_down، access_denied، expired_token، أو — مرة واحدة — توكن جلسة محطة.

الحماية:
  * device_code يُخزَّن hash فقط (SHA-256، مثل توكن الجلسة).
  * user_code قصير، فإدخاله محدود: 5 أكواد خاطئة خلال 15 دقيقة للحساب + IP
    (جدول login_attempts)، وطلب الأكواد محدود لكل IP.
  * الموافقة تحتاج جلسة دخول؛ والتوكن يُسلَّم مرة واحدة ثم يصير الطلب used.
  * لا إيميل «جهاز جديد»: الطالب وافق بنفسه من جهاز هو داخل فيه.
"""

import hashlib
import re
import secrets

from fastapi import HTTPException

from app.auth.service import DEVICE_CODE_ATTEMPT_KEY, issue_session
from app.config import settings
from app.database import get_connection
from app.security import generate_session_token, hash_session_token


# RFC 8628 §6.1: حروف ساكنة فقط — بلا حروف علّة (لا كلمات) وبلا أرقام (لا التباس
# بين 0 و O أو 1 و I). 20^8 ≈ 2.6 × 10^10 احتمالًا.
USER_CODE_ALPHABET = "BCDFGHJKLMNPQRSTVWXZ"
USER_CODE_LENGTH = 8
CODE_TTL_SECONDS = 10 * 60
POLL_INTERVAL_SECONDS = 5
SLOW_DOWN_STEP_SECONDS = 5          # RFC 8628 §3.5
POLL_TOLERANCE_SECONDS = 1          # تأخّر الشبكة لا يُحسَب استعجالًا

WRONG_CODE_WINDOW_SECONDS = 15 * 60
WRONG_CODE_MAX = 5
CODE_REQUEST_WINDOW_SECONDS = 3600

MESSAGES = {
    "pairing_code_invalid": ("الكود غير صحيح أو انتهت صلاحيته.",
                             "The code is not correct or has expired."),
    "pairing_rate_limited": ("محاولات كثيرة. يرجى المحاولة مرة أخرى بعد قليل.",
                             "Too many attempts. Please try again in a little while."),
    "device_code_rate_limited": ("طلبات كثيرة من هذا الجهاز. يرجى المحاولة بعد قليل.",
                                 "Too many requests from this device. Please try again later."),
}

# أوصاف أخطاء /auth/device/token (للمطوّر؛ الصفحة تعرض نصّها الخاص).
TOKEN_ERRORS = {
    "authorization_pending": "The user has not approved the request yet.",
    "slow_down": "Polling too fast. Wait longer between requests.",
    "access_denied": "The user denied the request.",
    "expired_token": "The device code has expired. Request a new one.",
    "invalid_grant": "Unknown or already used device code.",
}


class DeviceTokenError(Exception):
    """ردّ خطأ بصيغة RFC 8628 لمسار /auth/device/token."""

    def __init__(self, error, interval=None):
        super().__init__(error)
        self.error = error
        self.interval = interval

    def body(self):
        data = {"error": self.error, "error_description": TOKEN_ERRORS[self.error]}
        if self.interval is not None:
            data["interval"] = self.interval
        return data


def _error(status, code, lang, *, retry_after=None):
    ar, en = MESSAGES[code]
    headers = {"X-Error-Code": code, "Cache-Control": "no-store"}
    if retry_after is not None:
        headers["Retry-After"] = str(max(1, int(retry_after)))
    return HTTPException(status_code=status, detail=ar if lang == "ar" else en,
                         headers=headers)


def normalize_user_code(raw):
    """ما يكتبه الطالب ⇒ 8 أحرف كبيرة، أو None. لا فرق بين كبير وصغير، والشرطة
    والمسافات تُتجاهَل."""
    text = re.sub(r"[\s\-_]+", "", str(raw or "")).upper()
    if len(text) != USER_CODE_LENGTH or any(ch not in USER_CODE_ALPHABET for ch in text):
        return None
    return text


def format_user_code(code):
    return f"{code[:4]}-{code[4:]}"


def _new_user_code():
    return "".join(secrets.choice(USER_CODE_ALPHABET) for _ in range(USER_CODE_LENGTH))


def wrong_code_key(user_id):
    """مفتاح عدّ الأكواد الخاطئة لحساب (منفصل عن عدّاد كلمة السر)."""
    return hashlib.sha256(f"device-pairing:{user_id}".encode("utf-8")).hexdigest()


# ------------------------------------------------------------------ 1) الجهاز يطلب كودًا
def _count_code_request(ip, lang):
    """حدّ طلبات الأكواد لكل IP (المسار بلا دخول): يمنع ملء الجدول."""
    limit = settings.device_code_max_per_hour_per_ip
    if not limit or not ip:
        return
    ip = str(ip)[:45]
    blocked_for = None
    with get_connection() as connection:
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtext(%s));", ("device-code:" + ip,))
        seen = connection.execute(
            """
            SELECT COUNT(*) AS n,
                   EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - MIN(attempted_at)))::int
                       AS oldest_age
            FROM public.login_attempts
            WHERE identifier_hash = %s AND ip = %s
              AND attempted_at > CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');
            """,
            (DEVICE_CODE_ATTEMPT_KEY, ip, CODE_REQUEST_WINDOW_SECONDS)).fetchone()
        if seen["n"] >= limit:
            blocked_for = CODE_REQUEST_WINDOW_SECONDS - (seen["oldest_age"] or 0)
        else:
            connection.execute(
                "INSERT INTO public.login_attempts (identifier_hash, ip) VALUES (%s, %s);",
                (DEVICE_CODE_ATTEMPT_KEY, ip))
    if blocked_for is not None:
        raise _error(429, "device_code_rate_limited", lang, retry_after=blocked_for)


def start_device_authorization(device, client_ip=None, lang="en"):
    """ينشئ طلب ربط ويعيد الكودين. device: {"id", "label"} من ترويسات الجهاز."""
    _count_code_request(client_ip, lang)
    device = device or {}
    device_code = generate_session_token()
    with get_connection() as connection:
        # تنظيف بلا مهمة مجدولة: الطلبات المنتهية منذ ساعة تُحذَف مع كل طلب جديد.
        connection.execute(
            "DELETE FROM public.device_authorizations "
            "WHERE expires_at < CURRENT_TIMESTAMP - INTERVAL '1 hour';")
        for _ in range(5):
            user_code = _new_user_code()
            # كود منتهٍ ما زال في الجدول لا يحجز قيمته.
            connection.execute(
                "DELETE FROM public.device_authorizations "
                "WHERE user_code = %s AND expires_at <= CURRENT_TIMESTAMP;", (user_code,))
            row = connection.execute(
                """
                INSERT INTO public.device_authorizations
                    (device_code_hash, user_code, device_id, device_label, poll_interval,
                     expires_at)
                VALUES (%s, %s, %s, %s, %s, CURRENT_TIMESTAMP + (%s * INTERVAL '1 second'))
                ON CONFLICT (user_code) DO NOTHING
                RETURNING id;
                """,
                (hash_session_token(device_code), user_code, device.get("id"),
                 device.get("label"), POLL_INTERVAL_SECONDS, CODE_TTL_SECONDS)).fetchone()
            if row is not None:
                break
        else:                                            # خمس تصادمات متتالية: شبه مستحيل
            raise HTTPException(status_code=503, detail="Could not allocate a code.")
    return {
        "device_code": device_code,
        "user_code": format_user_code(user_code),
        "expires_in": CODE_TTL_SECONDS,
        "interval": POLL_INTERVAL_SECONDS,
    }


# ------------------------------------------------------------------ 3) الجهاز يسأل
def poll_device_token(device_code):
    """يعيد ردّ الدخول عند الموافقة (مرة واحدة)، وإلا يرمي DeviceTokenError."""
    if not isinstance(device_code, str) or not 20 <= len(device_code) <= 200:
        raise DeviceTokenError("invalid_grant")
    failure = None
    with get_connection() as connection:
        row = connection.execute(
            """
            SELECT id, status, user_id, device_id, device_label, poll_interval,
                   expires_at <= CURRENT_TIMESTAMP AS expired,
                   EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - last_polled_at)) AS since_poll
            FROM public.device_authorizations
            WHERE device_code_hash = %s
            FOR UPDATE;
            """,
            (hash_session_token(device_code),)).fetchone()
        if row is None or row["status"] == "used":
            failure = DeviceTokenError("invalid_grant")
        elif row["status"] == "denied":
            failure = DeviceTokenError("access_denied")
        elif row["expired"]:
            failure = DeviceTokenError("expired_token")
        elif (row["since_poll"] is not None
              and float(row["since_poll"]) < row["poll_interval"] - POLL_TOLERANCE_SECONDS):
            # أسرع من المسموح: الفاصل يزيد 5 ثوانٍ لهذا الطلب (RFC 8628 §3.5).
            interval = min(row["poll_interval"] + SLOW_DOWN_STEP_SECONDS, 600)
            connection.execute(
                "UPDATE public.device_authorizations "
                "SET poll_interval = %s, last_polled_at = CURRENT_TIMESTAMP WHERE id = %s;",
                (interval, row["id"]))
            failure = DeviceTokenError("slow_down", interval)
        elif row["status"] == "pending":
            connection.execute(
                "UPDATE public.device_authorizations SET last_polled_at = CURRENT_TIMESTAMP "
                "WHERE id = %s;", (row["id"],))
            failure = DeviceTokenError("authorization_pending")
        else:                                            # approved
            user = connection.execute(
                "SELECT id, full_name, email, role, is_active FROM public.users WHERE id = %s;",
                (row["user_id"],)).fetchone()
            if user is None or not user["is_active"]:
                failure = DeviceTokenError("access_denied")
            else:
                # يُسلَّم التوكن مرة واحدة: الطلب يصير used في المعاملة نفسها.
                connection.execute(
                    "UPDATE public.device_authorizations "
                    "SET status = 'used', last_polled_at = CURRENT_TIMESTAMP WHERE id = %s;",
                    (row["id"],))
                token, expires_at = issue_session(
                    connection, user["id"], "station",
                    {"id": row["device_id"], "label": row["device_label"]})
    if failure is not None:
        raise failure
    return {
        "access_token": token,
        "token_type": "bearer",
        "expires_at": expires_at,
        "user": {key: user[key] for key in ("id", "full_name", "email", "role")},
    }


# ------------------------------------------------------------------ 2) الطالب يوافق
def _reserve_wrong_code(user_id, ip, lang):
    """يحجز محاولة قبل فحص الكود (تُحذَف إن كان صحيحًا): 5 خاطئة خلال 15 دقيقة
    للحساب + IP ⇒ 429. الحجز المسبق تحت قفل يمنع الطلبات المتزامنة من تجاوز الحدّ."""
    key = wrong_code_key(user_id)
    blocked_for = None
    with get_connection() as connection:
        connection.execute(
            "DELETE FROM public.login_attempts "
            "WHERE attempted_at < CURRENT_TIMESTAMP - INTERVAL '1 day';")
        connection.execute(
            "SELECT pg_advisory_xact_lock(hashtext(%s));", (f"pairing:{user_id}:{ip}",))
        seen = connection.execute(
            """
            SELECT COUNT(*) AS n,
                   EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - MIN(attempted_at)))::int
                       AS oldest_age
            FROM public.login_attempts
            WHERE identifier_hash = %s AND ip = %s
              AND attempted_at > CURRENT_TIMESTAMP - (%s * INTERVAL '1 second');
            """,
            (key, ip, WRONG_CODE_WINDOW_SECONDS)).fetchone()
        if seen["n"] >= WRONG_CODE_MAX:
            blocked_for = WRONG_CODE_WINDOW_SECONDS - (seen["oldest_age"] or 0)
        else:
            attempt = connection.execute(
                "INSERT INTO public.login_attempts (identifier_hash, ip) VALUES (%s, %s) "
                "RETURNING id;", (key, ip)).fetchone()["id"]
    if blocked_for is not None:
        raise _error(429, "pairing_rate_limited", lang, retry_after=blocked_for)
    return attempt


_PENDING = """
    SELECT id, user_code, device_label, created_at,
           GREATEST(0, EXTRACT(EPOCH FROM (expires_at - CURRENT_TIMESTAMP)))::int AS expires_in
    FROM public.device_authorizations
    WHERE user_code = %s AND status = 'pending' AND expires_at > CURRENT_TIMESTAMP
"""


def _with_pending(session, raw_code, client_ip, lang, action):
    """يجد الطلب المعلَّق بهذا الكود وينفّذ action(connection, row) عليه. كود غير
    موجود أو منتهٍ أو مستعمَل: الرسالة نفسها، وتُحسَب محاولة خاطئة."""
    ip = str(client_ip or "unknown")[:45]
    attempt = _reserve_wrong_code(session["id"], ip, lang)
    code = normalize_user_code(raw_code)
    result = None
    if code is not None:
        with get_connection() as connection:
            row = connection.execute(_PENDING + " FOR UPDATE;", (code,)).fetchone()
            if row is not None:
                result = action(connection, row)
                # كود صحيح: لا تُحسَب هذه المحاولة.
                connection.execute(
                    "DELETE FROM public.login_attempts WHERE id = %s;", (attempt,))
    if result is None:
        raise _error(400, "pairing_code_invalid", lang)
    return result


def _info(row):
    return {
        "user_code": format_user_code(row["user_code"]),
        "device_label": row["device_label"] or "Unknown device",
        "requested_at": row["created_at"],
        "expires_in": row["expires_in"],
    }


def lookup_device_request(session, body, client_ip=None, lang="en"):
    """قبل الموافقة: اسم الجهاز ووقت الطلب، ليتأكد الطالب أنه جهازه."""
    return _with_pending(session, body.user_code, client_ip, lang,
                         lambda connection, row: _info(row))


def _decide(status, user_id):
    def action(connection, row):
        connection.execute(
            "UPDATE public.device_authorizations "
            "SET status = %s, user_id = %s, decided_at = CURRENT_TIMESTAMP WHERE id = %s;",
            (status, user_id, row["id"]))
        return {"status": status, **_info(row)}
    return action


def approve_device_request(session, body, client_ip=None, lang="en"):
    """الطالب يوافق: الجهاز يأخذ توكنه في سؤاله التالي."""
    result = _with_pending(session, body.user_code, client_ip, lang,
                           _decide("approved", session["id"]))
    # موافقة ناجحة تمسح محاولاته الخاطئة السابقة من هذا العنوان.
    with get_connection() as connection:
        connection.execute(
            "DELETE FROM public.login_attempts WHERE identifier_hash = %s AND ip = %s;",
            (wrong_code_key(session["id"]), str(client_ip or "unknown")[:45]))
    return result


def deny_device_request(session, body, client_ip=None, lang="en"):
    """الطالب يرفض: الجهاز يأخذ access_denied."""
    return _with_pending(session, body.user_code, client_ip, lang,
                         _decide("denied", session["id"]))
