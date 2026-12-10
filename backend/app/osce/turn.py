"""خوادم ICE لمكالمة الجلسة المشتركة (STUN + TURN من Cloudflare Realtime).

المتصفح لا يرى مفتاحَي Cloudflare أبدًا: الخادم يطلب بهما بيانات دخول مؤقّتة
(اسم مستخدم + كلمة سر تنتهي بعد TURN_TTL_SECONDS) ويعيدها للمشارك في الجلسة فقط.

لا يُسجَّل هنا لا المفتاحان ولا البيانات المؤقّتة ولا رابط الطلب (يحوي معرّف
المفتاح) ولا جسم ردّ Cloudflare — فقط رمز الحالة والمدّة.
"""

import http.client
import json
import logging
import threading
import time
import urllib.error
import urllib.request

from fastapi import HTTPException

from app.config import settings
from app.database import get_connection
from app.osce import service

log = logging.getLogger("uvicorn.error").getChild("osce.turn")

CLOUDFLARE_URL = ("https://rtc.live.cloudflare.com/v1/turn/keys/{key_id}"
                  "/credentials/generate-ice-servers")
TURN_TTL_SECONDS = 7200          # ساعتان؛ الصفحة تجدّد قبل الانتهاء
REUSE_SECONDS = 600              # نفس الطالب يطلب مرارًا (إعادة اتصال): لا نداء جديد
_ALLOWED_SCHEMES = ("stun:", "turn:", "turns:")
_MAX_FIELD = 512

_guard = threading.Lock()
_recent = {}                     # student_id -> (monotonic_issued, ice_servers)


class TurnUnavailable(Exception):
    """TURN غير مضبوط أو Cloudflare لم يردّ — يُترجَم إلى 503 والصفحة تكمل بـSTUN."""


def _clean(raw):
    """يُبقي من ردّ Cloudflare الحقول المعروفة فقط (urls/username/credential)."""
    servers = raw.get("iceServers") if isinstance(raw, dict) else None
    if isinstance(servers, dict):
        servers = [servers]
    out = []
    for item in servers if isinstance(servers, list) else []:
        if not isinstance(item, dict):
            continue
        urls = item.get("urls")
        if isinstance(urls, str):
            urls = [urls]
        urls = [u for u in (urls or []) if isinstance(u, str)
                and u.startswith(_ALLOWED_SCHEMES) and len(u) <= _MAX_FIELD][:16]
        if not urls:
            continue
        entry = {"urls": urls}
        user, cred = item.get("username"), item.get("credential")
        if (isinstance(user, str) and isinstance(cred, str)
                and len(user) <= _MAX_FIELD and len(cred) <= _MAX_FIELD):
            entry["username"], entry["credential"] = user, cred
        elif any(u.startswith(("turn:", "turns:")) for u in urls):
            continue  # TURN بلا بيانات دخول لا ينفع
        out.append(entry)
    return out


def _cloudflare_generate():
    """نداء Cloudflare. يُرجع قائمة iceServers منظّفة أو يرمي TurnUnavailable."""
    key_id, token = settings.cloudflare_turn_key_id, settings.cloudflare_turn_api_token
    # سطر فارغ في .env (كما في .env.example) = غير مضبوط، لا نداء.
    if (key_id is None or token is None
            or not key_id.get_secret_value() or not token.get_secret_value()):
        raise TurnUnavailable("not configured")
    req = urllib.request.Request(
        CLOUDFLARE_URL.format(key_id=key_id.get_secret_value()),
        data=json.dumps({"ttl": TURN_TTL_SECONDS}).encode("utf-8"),
        headers={
            "Authorization": "Bearer " + token.get_secret_value(),
            "Content-Type": "application/json",
            "User-Agent": "osce-station/1.0",
        },
        method="POST",
    )
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            servers = _clean(json.loads(resp.read(256 * 1024)))
    except urllib.error.HTTPError as exc:
        # الرمز فقط: لا الرابط (فيه معرّف المفتاح) ولا جسم الردّ.
        log.warning("turn credentials: HTTP %s after %d ms",
                    exc.code, (time.monotonic() - t0) * 1000)
        raise TurnUnavailable("upstream error") from None
    except (OSError, http.client.HTTPException, ValueError) as exc:
        log.warning("turn credentials failed after %d ms: %s",
                    (time.monotonic() - t0) * 1000, type(exc).__name__)
        raise TurnUnavailable("upstream error") from None
    if not any("credential" in s for s in servers):
        log.warning("turn credentials: reply had no usable TURN server")
        raise TurnUnavailable("upstream error")
    log.info("turn credentials ok: %d ms, %d servers",
             (time.monotonic() - t0) * 1000, len(servers))
    return servers


def get_ice_servers(session_id, student_id):
    """للمشارك في الجلسة فقط (غيره 404 كباقي مسارات الجلسة)."""
    with get_connection() as conn:
        service._owned_session(conn, session_id, student_id)
    now = time.monotonic()
    with _guard:
        hit = _recent.get(student_id)
    if hit is None or now - hit[0] > REUSE_SECONDS:
        try:
            servers = _cloudflare_generate()
        except TurnUnavailable:
            raise HTTPException(status_code=503,
                                detail="TURN is unavailable.") from None
        hit = (now, servers)
        with _guard:
            _recent[student_id] = hit
            for sid in [k for k, v in _recent.items()
                        if now - v[0] > REUSE_SECONDS]:
                del _recent[sid]
    return {"ice_servers": hit[1],
            "ttl": int(TURN_TTL_SECONDS - (now - hit[0]))}
