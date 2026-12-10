"""فحص كلمة السر في تسريبات معروفة (Have I Been Pwned – Pwned Passwords).

k-anonymity: يُرسَل أول 5 محارف من SHA-1 فقط؛ كلمة السر والـhash الكامل لا يغادران
الخادم. الخدمة تُرجع كل اللواحق التي تبدأ بهذه المحارف ونطابق محليًا.

fail-open: المهلة قصيرة، وأي فشل (شبكة، مهلة، ردّ غريب) يُعتبر "غير معروف" فيكمل
التسجيل. السجل يذكر نوع الخطأ فقط — لا كلمة السر ولا أي جزء من الـhash.
"""

import hashlib
import http.client
import logging
import urllib.error
import urllib.request

from app.auth.validation import InvalidInput, check_password
from app.config import settings

log = logging.getLogger("uvicorn.error").getChild("auth.pwned")

RANGE_URL = "https://api.pwnedpasswords.com/range/"
TIMEOUT_SECONDS = 2
_MAX_BYTES = 2 * 1024 * 1024


def is_pwned(password):
    """True = ظهرت في تسريب، False = لم تظهر، None = تعذّر الفحص (يُعامَل كمقبول)."""
    digest = hashlib.sha1(password.encode("utf-8")).hexdigest().upper()  # noqa: S324 — صيغة الخدمة
    prefix, suffix = digest[:5], digest[5:]
    req = urllib.request.Request(
        RANGE_URL + prefix,
        headers={
            "Add-Padding": "true",          # ردود بحجم موحّد: لا يُستدلّ على البادئة من الحجم
            "User-Agent": "password-policy-check",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT_SECONDS) as resp:
            body = resp.read(_MAX_BYTES).decode("ascii", "replace")
    except urllib.error.HTTPError as exc:
        log.warning("pwned-passwords check skipped: HTTP %s", exc.code)
        return None
    except (OSError, http.client.HTTPException, ValueError) as exc:
        log.warning("pwned-passwords check skipped: %s", type(exc).__name__)
        return None
    for line in body.splitlines():
        candidate, _, count = line.strip().partition(":")
        if candidate.upper() == suffix:
            # أسطر الحشو (Add-Padding) عددها 0: ليست تسريبًا حقيقيًا
            return count.strip().isdigit() and int(count) > 0
    return False


def check_password_policy(password, *, email=None, full_name=None, phone=None):
    """السياسة كاملة: القواعد المحلية أولًا (بلا شبكة)، ثم فحص التسريبات.
    يرمي InvalidInput. تُستعمل عند التسجيل وتغيير/إعادة تعيين كلمة السر."""
    check_password(password, email=email, full_name=full_name, phone=phone)
    if settings.password_pwned_check and is_pwned(password):
        raise InvalidInput("password_pwned")
