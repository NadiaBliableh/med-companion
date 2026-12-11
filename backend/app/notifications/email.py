"""إرسال الإيميلات عبر طبقة قابلة للتبديل (EmailSender).

    get_email_sender().send(message)

الخلفيات (EMAIL_BACKEND):
  smtp     الإرسال الحقيقي (الافتراضي). إن لم تُضبط SMTP_HOST / SMTP_USER /
           SMTP_PASSWORD / EMAIL_FROM يُرمى EmailNotConfigured — لا طباعة ولا تجاهل.
  console  للتطوير على جهازك فقط: يطبع الرسالة (وفيها الكود) في الطرفية.

لا يُسجَّل هنا نص الرسالة ولا الكود ولا عنوان المستلم ولا كلمة سر SMTP — فقط نوع
الرسالة (kind) والمدّة ونوع الخطأ.
"""

import logging
import smtplib
import ssl
import sys
import time
from dataclasses import dataclass
from email.message import EmailMessage as _MimeMessage
from email.utils import formataddr, formatdate, make_msgid, parseaddr
from typing import Protocol

from app.config import settings

log = logging.getLogger("uvicorn.error").getChild("email")

SMTP_TIMEOUT_SECONDS = 10


class EmailNotConfigured(Exception):
    """EMAIL_BACKEND=smtp لكن قيم SMTP ناقصة. يُترجَم إلى خطأ واضح (503)."""


class EmailSendError(Exception):
    """تعذّر تسليم الرسالة لخادم البريد. لا يحمل نص الرسالة ولا أي سرّ."""


@dataclass(frozen=True)
class Email:
    to: str
    subject: str
    text: str                 # نص عادي (دائمًا)
    html: str | None = None   # نسخة HTML بسيطة (اختيارية)
    kind: str = "message"     # للسجل فقط: verify_email / password_reset / ...


class EmailSender(Protocol):
    def send(self, message: Email) -> None: ...


def _build(message, sender):
    name, address = parseaddr(sender)
    mime = _MimeMessage()
    mime["From"] = formataddr((name, address)) if name else address
    mime["To"] = message.to
    mime["Subject"] = message.subject
    mime["Date"] = formatdate(localtime=False)
    mime["Message-ID"] = make_msgid(domain=address.rsplit("@", 1)[-1] or None)
    mime["Auto-Submitted"] = "auto-generated"     # لا ردود آلية على رسائل الأكواد
    mime.set_content(message.text, charset="utf-8")
    if message.html:
        mime.add_alternative(message.html, subtype="html", charset="utf-8")
    return mime, address


class SmtpEmailSender:
    """SMTP مع TLS إجباري: STARTTLS (587 وغيره) أو SSL مباشر (465)."""

    def __init__(self, host, port, user, password, sender):
        self.host, self.port, self.user = host, port, user
        self._password, self.sender = password, sender

    def send(self, message):
        mime, envelope_from = _build(message, self.sender)
        context = ssl.create_default_context()
        started = time.monotonic()
        try:
            if self.port == 465:
                server = smtplib.SMTP_SSL(self.host, self.port, context=context,
                                          timeout=SMTP_TIMEOUT_SECONDS)
            else:
                server = smtplib.SMTP(self.host, self.port,
                                      timeout=SMTP_TIMEOUT_SECONDS)
            with server:
                if self.port != 465:
                    server.starttls(context=context)   # يرمي إن لم يدعمه الخادم
                server.login(self.user, self._password)
                server.send_message(mime, from_addr=envelope_from,
                                    to_addrs=[message.to])
        except (smtplib.SMTPException, OSError) as exc:
            # نوع الخطأ فقط: رسائل smtplib قد تحوي العنوان أو ردّ الخادم.
            log.warning("email %s failed after %d ms: %s", message.kind,
                        (time.monotonic() - started) * 1000, type(exc).__name__)
            raise EmailSendError(type(exc).__name__) from None
        log.info("email %s sent in %d ms", message.kind,
                 (time.monotonic() - started) * 1000)


class ConsoleEmailSender:
    """للتطوير فقط (EMAIL_BACKEND=console): يطبع الرسالة بدل إرسالها."""

    def __init__(self, stream=None):
        self._stream = stream

    def send(self, message):
        out = self._stream or sys.stdout
        out.write(
            "\n" + "=" * 60 + "\n"
            "[EMAIL_BACKEND=console] DEV ONLY - not sent\n"
            f"To: {message.to}\nSubject: {message.subject}\n" + "-" * 60 + "\n"
            f"{message.text}\n" + "=" * 60 + "\n")
        out.flush()


class MemoryEmailSender:
    """للاختبارات: يحتفظ بالرسائل في قائمة."""

    def __init__(self):
        self.sent = []

    def send(self, message):
        self.sent.append(message)


_override = None


def use_email_sender(sender):
    """للاختبارات: يثبّت مُرسِلًا بعينه (None يعيد السلوك العادي)."""
    global _override
    _override = sender


def get_email_sender() -> EmailSender:
    if _override is not None:
        return _override
    if settings.email_backend == "console":
        return ConsoleEmailSender()
    password = settings.smtp_password.get_secret_value() if settings.smtp_password else ""
    if not (settings.smtp_host and settings.smtp_user and password and settings.email_from):
        raise EmailNotConfigured(
            "E-mail is not configured: set SMTP_HOST, SMTP_USER, SMTP_PASSWORD "
            "and EMAIL_FROM (or EMAIL_BACKEND=console on a development machine).")
    if "@" not in parseaddr(settings.email_from)[1]:
        raise EmailNotConfigured("EMAIL_FROM must contain an e-mail address.")
    return SmtpEmailSender(settings.smtp_host, settings.smtp_port,
                           settings.smtp_user, password, settings.email_from)


def email_configured():
    """للفحص عند الإقلاع أو في /health لاحقًا: هل يمكن الإرسال؟ (لا يتصل بالخادم)"""
    try:
        get_email_sender()
    except EmailNotConfigured:
        return False
    return True
