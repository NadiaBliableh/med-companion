"""الأجهزة المتصلة: معرّف الجهاز واسمه، تنبيه «دخول من جهاز جديد»، وقائمة الجلسات.

معرّف الجهاز (X-Device-Id) رقم عشوائي يولّده العميل ويحفظه. ليس سرًّا ولا يكفي
للدخول؛ يُستعمل فقط لمعرفة هل دخل الحساب من هذا الجهاز من قبل. اسم الجهاز
(X-Device-Name) للعرض فقط، وإن غاب يُشتقّ من User-Agent.

لا يُخزَّن عنوان الـIP مع الجلسة.
"""

import logging
import re
from datetime import datetime, timezone

from fastapi import HTTPException

from app.database import get_connection
from app.notifications.email import (
    EmailNotConfigured,
    EmailSendError,
    get_email_sender,
)
from app.notifications.templates import new_device_email


log = logging.getLogger(__name__)

DEVICE_ID_PATTERN = re.compile(r"^[A-Za-z0-9-]{8,64}$")
DEVICE_LABEL_MAX = 80
UNKNOWN_DEVICE = "Unknown device"
# last_seen_at لا يُحدَّث أكثر من مرة كل 5 دقائق للجلسة الواحدة.
LAST_SEEN_EVERY_SECONDS = 5 * 60

MESSAGES = {
    "session_not_found": ("هذا الجهاز غير موجود أو سُجّل خروجه من قبل.",
                          "This device was not found or is already signed out."),
}

# الترتيب مهم: Quest و Edge و Opera و Samsung تذكر "Chrome" أيضًا، و Chrome يذكر "Safari".
_BROWSERS = (
    ("OculusBrowser", "Quest Browser"),
    ("Quest", "Quest Browser"),
    ("Edg", "Edge"),
    ("OPR", "Opera"),
    ("SamsungBrowser", "Samsung Internet"),
    ("Firefox", "Firefox"),
    ("FxiOS", "Firefox"),
    ("CriOS", "Chrome"),
    ("Chrome", "Chrome"),
    ("Safari", "Safari"),
)
_SYSTEMS = (
    ("iPhone", "iPhone"),
    ("iPad", "iPad"),
    ("Android", "Android"),
    ("Windows", "Windows"),
    ("CrOS", "ChromeOS"),
    ("Mac OS X", "Mac"),
    ("Macintosh", "Mac"),
    ("Linux", "Linux"),
)


def label_from_user_agent(user_agent):
    """اسم مقروء من User-Agent: "Chrome on Windows"، "Quest Browser"، "Safari on iPhone"."""
    ua = user_agent or ""
    browser = next((name for mark, name in _BROWSERS if mark in ua), None)
    if browser == "Quest Browser":
        return browser
    system = next((name for mark, name in _SYSTEMS if mark in ua), None)
    if browser and system:
        return f"{browser} on {system}"
    return browser or system or UNKNOWN_DEVICE


def _clean_label(raw):
    """اسم يرسله العميل: أحرف ASCII مطبوعة فقط، بلا فراغات زائدة، بحدّ أقصى."""
    text = "".join(ch if " " <= ch <= "~" else " " for ch in (raw or ""))
    text = re.sub(r"[<>\"'&]", "", text)
    return re.sub(r"\s+", " ", text).strip()[:DEVICE_LABEL_MAX]


def device_from_request(request):
    """{"id": معرّف الجهاز أو None، "label": اسمه} من ترويسات الطلب."""
    raw_id = (request.headers.get("x-device-id") or "").strip()
    device_id = raw_id if DEVICE_ID_PATTERN.fullmatch(raw_id) else None
    label = (_clean_label(request.headers.get("x-device-name"))
             or label_from_user_agent(request.headers.get("user-agent")))
    return {"id": device_id, "label": label}


# ------------------------------------------------------------------ جهاز جديد؟
def is_new_device(connection, user_id, device):
    """True إن وجب تنبيه «دخول من جهاز جديد». يُستدعى قبل إنشاء الجلسة الجديدة.

    القاعدة: للحساب جلسة سابقة واحدة على الأقل لها معرّف جهاز (أي نعرف أجهزته)،
    وهذا الدخول ليس من أحدها. فلا تنبيه لأول جهاز بعد التسجيل، ولا لأول دخول لحساب
    قديم بعد إضافة هذه الخاصية (جلساته القديمة بلا معرّف). دخول بلا معرّف أصلًا
    يُعَدّ جهازًا جديدًا — وإلا لتفادى التنبيهَ من يحذف الترويسة.
    """
    row = connection.execute(
        """
        SELECT COUNT(*) AS known,
               COUNT(*) FILTER (WHERE device_id = %s) AS same
        FROM public.auth_sessions
        WHERE user_id = %s AND device_id IS NOT NULL;
        """,
        (device.get("id"), user_id),
    ).fetchone()
    return row["known"] > 0 and row["same"] == 0


def _palestine_now():
    """(الوقت نصًّا، هل هو توقيت فلسطين؟). بلا بيانات المناطق الزمنية: UTC."""
    now = datetime.now(timezone.utc)
    try:
        from zoneinfo import ZoneInfo
        return now.astimezone(ZoneInfo("Asia/Hebron")).strftime("%Y-%m-%d %H:%M"), True
    except Exception:                                   # tzdata غير متوفّرة
        return now.strftime("%Y-%m-%d %H:%M") + " UTC", False


def notify_new_device(user, device, client, lang, send_later):
    """إيميل «دخول من جهاز جديد» بعد الردّ. فشله يُسجَّل بنوعه فقط ولا يُفشل الدخول."""
    try:
        sender = get_email_sender()
    except EmailNotConfigured:
        log.warning("new-device sign-in but e-mail is not configured: no notice sent")
        return
    when, local = _palestine_now()
    message = new_device_email(
        user["email"], full_name=user["full_name"], device=device["label"],
        client=client, when=when, palestine_time=local, lang=lang)

    def task():
        try:
            sender.send(message)
        except EmailSendError as exc:
            log.warning("new-device notice not sent error=%s", exc)

    send_later(task)


# ------------------------------------------------------------------ last_seen_at
def touch_session(connection, session_id):
    """يحدّث last_seen_at إن مضى على آخر تحديث 5 دقائق أو أكثر (كتابة واحدة على
    الأكثر كل 5 دقائق لكل جلسة، مهما كثرت الطلبات)."""
    connection.execute(
        """
        UPDATE public.auth_sessions
        SET last_seen_at = CURRENT_TIMESTAMP
        WHERE id = %s
          AND (last_seen_at IS NULL
               OR last_seen_at < CURRENT_TIMESTAMP - (%s * INTERVAL '1 second'));
        """,
        (session_id, LAST_SEEN_EVERY_SECONDS),
    )


# ------------------------------------------------------------------ القائمة والتطليع
_ACTIVE = "revoked_at IS NULL AND expires_at > CURRENT_TIMESTAMP"


def list_sessions(session):
    """الأجهزة الفعّالة للحساب: الجهاز الحالي أولًا ثم الأحدث استخدامًا.

    صفّ واحد لكل جهاز: كل دخول ينشئ جلسة جديدة والقديمة تبقى حتى تنتهي، فالجوال
    الذي يسجّل الدخول مع كل فتحة له جلسات كثيرة بالمعرّف نفسه. الجلسات التي لها
    device_id تُجمع على (device_id, client) ويمثّلها صفّ واحد: الجلسة الحالية إن كانت
    من هذا الجهاز، وإلا الأحدث استخدامًا؛ وlast_seen_at = أحدث استخدام لأي جلسة منها.
    الجلسات بلا device_id (قديمة أو عميل لا يرسله) تبقى صفًّا لكل جلسة.
    شكل الردّ لم يتغيّر."""
    with get_connection() as connection:
        rows = connection.execute(
            f"""
            SELECT id, client, device_id, device_label, created_at,
                   COALESCE(last_seen_at, created_at) AS last_seen_at
            FROM public.auth_sessions
            WHERE user_id = %s AND {_ACTIVE}
            ORDER BY (id = %s) DESC, COALESCE(last_seen_at, created_at) DESC, id DESC;
            """,
            (session["id"], session["session_id"]),
        ).fetchall()
    # الترتيب أعلاه يضع الحالية أولًا ثم الأحدث: أول صفّ يُرى لكل جهاز هو ممثّله.
    groups = {}
    for row in rows:
        key = ((row["device_id"], row["client"]) if row["device_id"]
               else ("", row["id"]))
        item = groups.get(key)
        if item is None:
            groups[key] = {
                "id": row["id"],
                "device_label": row["device_label"] or UNKNOWN_DEVICE,
                "client": row["client"],
                "created_at": row["created_at"],
                "last_seen_at": row["last_seen_at"],
                "current": row["id"] == session["session_id"],
            }
        elif row["last_seen_at"] > item["last_seen_at"]:
            item["last_seen_at"] = row["last_seen_at"]
    items = sorted(groups.values(), key=lambda i: (i["last_seen_at"], i["id"]),
                   reverse=True)
    items.sort(key=lambda i: not i["current"])          # ثابت: الحالي أولًا
    return {"sessions": items}


def revoke_session(session, session_id, lang="en"):
    """يطلّع جهازًا واحدًا. جلسات الحساب نفسه فقط: جلسة حساب آخر = غير موجودة.

    القائمة تعرض صفًّا واحدًا لكل جهاز، فتطليعه يلغي كل جلسات الحساب الفعّالة على هذا
    الجهاز (نفس device_id ونفس client). جلسة بلا device_id تُلغى وحدها."""
    with get_connection() as connection:
        target = connection.execute(
            f"""
            SELECT id, device_id, client FROM public.auth_sessions
            WHERE id = %s AND user_id = %s AND {_ACTIVE}
            FOR UPDATE;
            """,
            (session_id, session["id"]),
        ).fetchone()
        if target is not None and target["device_id"]:
            connection.execute(
                f"""
                UPDATE public.auth_sessions
                SET revoked_at = CURRENT_TIMESTAMP
                WHERE user_id = %s AND device_id = %s
                  AND client IS NOT DISTINCT FROM %s AND {_ACTIVE};
                """,
                (session["id"], target["device_id"], target["client"]),
            )
        elif target is not None:
            connection.execute(
                "UPDATE public.auth_sessions SET revoked_at = CURRENT_TIMESTAMP "
                "WHERE id = %s;", (target["id"],))
    if target is None:
        ar, en = MESSAGES["session_not_found"]
        raise HTTPException(
            status_code=404, detail=ar if lang == "ar" else en,
            headers={"X-Error-Code": "session_not_found", "Cache-Control": "no-store"})


def revoke_other_sessions(session):
    """يطلّع كل أجهزة الحساب غير الحالي. يعيد عددها."""
    with get_connection() as connection:
        rows = connection.execute(
            f"""
            UPDATE public.auth_sessions
            SET revoked_at = CURRENT_TIMESTAMP
            WHERE user_id = %s AND id <> %s AND {_ACTIVE}
            RETURNING id;
            """,
            (session["id"], session["session_id"]),
        ).fetchall()
    return {"revoked": len(rows)}
