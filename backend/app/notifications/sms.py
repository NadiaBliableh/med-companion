"""إرسال الرسائل النصية عبر طبقة قابلة للتبديل (SmsSender).

مطفأة الآن (SMS_PROVIDER=none): الأرقام تُحفَظ غير مؤكَّدة (phone_verified=false).
لتفعيلها لاحقًا: صنف جديد فيه send(to, text)، وفرع له في get_sms_sender، وقيمة
جديدة في SMS_PROVIDER — بقية الكود (كود تأكيد الجوال) لا يتغيّر.

لا يُسجَّل نص الرسالة ولا الرقم.
"""

from typing import Protocol

from app.config import settings


class SmsDisabled(Exception):
    """لا مزوّد SMS مضبوط. يُترجَم إلى "تأكيد الرقم غير متاح حاليًا"."""


class SmsSendError(Exception):
    """المزوّد رفض الرسالة أو لم يردّ."""


class SmsSender(Protocol):
    def send(self, to: str, text: str) -> None: ...


class DisabledSmsSender:
    def send(self, to, text):
        raise SmsDisabled("SMS is switched off (SMS_PROVIDER=none).")


class MemorySmsSender:
    """للاختبارات: يحتفظ بالرسائل في قائمة."""

    def __init__(self):
        self.sent = []

    def send(self, to, text):
        self.sent.append((to, text))


_override = None


def use_sms_sender(sender):
    """للاختبارات: يثبّت مُرسِلًا بعينه (None يعيد السلوك العادي)."""
    global _override
    _override = sender


def sms_enabled():
    return _override is not None or settings.sms_provider != "none"


def get_sms_sender() -> SmsSender:
    if _override is not None:
        return _override
    return DisabledSmsSender()      # SMS_PROVIDER=none هو الخيار الوحيد حاليًا
