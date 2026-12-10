"""اختبارات طبقة الإيميل و SMS والقوالب. لا شبكة: smtplib مُستبدَل.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_notifications.py
"""

import io
import logging
import os
import smtplib
import sys
from email import message_from_bytes, policy

from pydantic import SecretStr

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.notifications import email as mail  # noqa: E402
from app.notifications import sms, templates  # noqa: E402

results = []
SMTP_SECRET = "app-password-SECRET-xyz"
CODE = "482915"
TO = "sara.khalil@stu.najah.edu"


def check(label, cond, extra=""):
    results.append(bool(cond))
    print("PASS" if cond else "FAIL", label, f"- {extra}" if (extra != "" and not cond) else "")


class FakeSMTP:
    """يسجّل ما يُطلب منه بدل الاتصال بخادم."""
    log = []
    fail_at = None
    error = None

    def __init__(self, host, port, timeout=None, context=None):
        FakeSMTP.log.append(("connect", type(self).__name__, host, port, timeout))
        self._step("connect")

    def _step(self, name):
        if FakeSMTP.fail_at == name:
            raise FakeSMTP.error

    def __enter__(self):
        return self

    def __exit__(self, *a):
        FakeSMTP.log.append(("quit",))
        return False

    def starttls(self, context=None):
        FakeSMTP.log.append(("starttls", context is not None)); self._step("starttls")

    def login(self, user, password):
        FakeSMTP.log.append(("login", user, password)); self._step("login")

    def send_message(self, msg, from_addr=None, to_addrs=None):
        FakeSMTP.log.append(("send", from_addr, tuple(to_addrs), msg.as_bytes())); self._step("send")


class FakeSMTP_SSL(FakeSMTP):
    pass


class Env:
    """إعدادات مؤقتة + smtplib وهمي + التقاط السجل."""

    def __init__(self, **over):
        self.over = over

    def __enter__(self):
        base = dict(email_backend="smtp", smtp_host="smtp.example.test", smtp_port=587,
                    smtp_user="sender@example.test", smtp_password=SecretStr(SMTP_SECRET),
                    email_from="Med Companion <sender@example.test>")
        base.update(self.over)
        self.saved = {k: getattr(settings, k) for k in base}
        for k, v in base.items():
            setattr(settings, k, v)
        self.orig = (smtplib.SMTP, smtplib.SMTP_SSL)
        smtplib.SMTP, smtplib.SMTP_SSL = FakeSMTP, FakeSMTP_SSL
        FakeSMTP.log, FakeSMTP.fail_at, FakeSMTP.error = [], None, None
        self.logs = io.StringIO()
        self.handler = logging.StreamHandler(self.logs)
        self.level = mail.log.level
        mail.log.addHandler(self.handler); mail.log.setLevel(logging.DEBUG)
        mail.use_email_sender(None)
        return self

    def __exit__(self, *a):
        for k, v in self.saved.items():
            setattr(settings, k, v)
        smtplib.SMTP, smtplib.SMTP_SSL = self.orig
        mail.log.removeHandler(self.handler); mail.log.setLevel(self.level)
        mail.use_email_sender(None)


def raised(fn, *a):
    try:
        fn(*a)
    except Exception as e:  # noqa: BLE001
        return e
    return None


msg = templates.verification_email(TO, CODE, full_name="Sara Khalil")

# ------------------------------------------------------------------ SMTP
with Env() as env:
    mail.get_email_sender().send(msg)
    steps = [s[0] for s in FakeSMTP.log]
    check("587: connect -> STARTTLS -> login -> send -> quit, in that order",
          steps == ["connect", "starttls", "login", "send", "quit"], steps)
    check("plain SMTP class on 587, with a timeout", FakeSMTP.log[0][1:] == ("FakeSMTP", "smtp.example.test", 587, 10), FakeSMTP.log[0])
    check("login uses SMTP_USER and SMTP_PASSWORD", FakeSMTP.log[2] == ("login", "sender@example.test", SMTP_SECRET))
    _, env_from, env_to, raw = FakeSMTP.log[3]
    parsed = message_from_bytes(raw, policy=policy.default)
    check("envelope: bare sender address, exactly one recipient", env_from == "sender@example.test" and env_to == (TO,))
    check("From shows the display name, To is the student", "Med Companion" in parsed["From"] and parsed["To"] == TO)
    check("Arabic subject survives encoding", parsed["Subject"] == msg.subject)
    check("has Date, Message-ID and Auto-Submitted", parsed["Date"] and parsed["Message-ID"] and parsed["Auto-Submitted"] == "auto-generated")
    plain = parsed.get_body(("plain",)).get_content()
    html = parsed.get_body(("html",)).get_content()
    check("plain and HTML parts both carry the code", CODE in plain and CODE in html)
    logged = env.logs.getvalue()
    check("log line says only the kind and the duration", "email verify_email sent" in logged)
    check("log has no code, recipient, subject or SMTP password",
          all(x not in logged for x in (CODE, TO, "sara", SMTP_SECRET, msg.subject)), logged)

with Env(smtp_port=465):
    mail.get_email_sender().send(msg)
    check("465: SSL from the start, no STARTTLS",
          FakeSMTP.log[0][1] == "FakeSMTP_SSL" and [s[0] for s in FakeSMTP.log] == ["connect", "login", "send", "quit"],
          [s[:2] for s in FakeSMTP.log])

FAILS = [("starttls", smtplib.SMTPNotSupportedError("STARTTLS extension not supported by server.")),
         ("login", smtplib.SMTPAuthenticationError(535, b"5.7.8 Username and Password not accepted " + SMTP_SECRET.encode())),
         ("send", smtplib.SMTPRecipientsRefused({TO: (550, b"no such user")})),
         ("connect", TimeoutError("timed out")),
         ("connect", ConnectionRefusedError("refused"))]
for where, err in FAILS:
    with Env() as env:
        FakeSMTP.fail_at, FakeSMTP.error = where, err
        e = raised(mail.get_email_sender().send, msg)
        logged = env.logs.getvalue()
        sent = any(s[0] == "send" for s in FakeSMTP.log) and where != "send"
        check(f"{type(err).__name__} at {where}: EmailSendError, nothing sent",
              isinstance(e, mail.EmailSendError) and not sent, repr(e))
        check(f"{type(err).__name__}: error and log carry no secret, code or address",
              all(x not in str(e) + repr(e.__cause__) + logged for x in (SMTP_SECRET, CODE, TO)), str(e) + logged)
with Env() as env:
    FakeSMTP.fail_at, FakeSMTP.error = "starttls", smtplib.SMTPNotSupportedError("no tls")
    raised(mail.get_email_sender().send, msg)
    check("server without STARTTLS: we never log in over plain text", not any(s[0] == "login" for s in FakeSMTP.log))

# ------------------------------------------------------------------ الإعدادات
for missing in ("smtp_host", "smtp_user", "smtp_password", "email_from"):
    with Env(**{missing: None}):
        e = raised(mail.get_email_sender)
        check(f"smtp backend without {missing.upper()}: EmailNotConfigured (clear, no printing)",
              isinstance(e, mail.EmailNotConfigured) and not mail.email_configured() and FakeSMTP.log == [], repr(e))
with Env(smtp_password=SecretStr("")):
    check("empty SMTP_PASSWORD counts as not configured", isinstance(raised(mail.get_email_sender), mail.EmailNotConfigured))
with Env(email_from="Med Companion"):
    check("EMAIL_FROM without an address is refused", isinstance(raised(mail.get_email_sender), mail.EmailNotConfigured))
with Env(smtp_host=None, smtp_user=None, smtp_password=None, email_from=None) as env:
    e = raised(mail.get_email_sender)
    check("the 'not configured' message names the variables, not their values",
          "SMTP_HOST" in str(e) and SMTP_SECRET not in str(e))
check("default backend is smtp (console must be chosen explicitly)",
      type(settings).model_fields["email_backend"].default == "smtp")

# ------------------------------------------------------------------ console / memory
with Env(email_backend="console", smtp_host=None, smtp_user=None, smtp_password=None, email_from=None) as env:
    sender = mail.get_email_sender()
    check("EMAIL_BACKEND=console gives the console sender without any SMTP value", isinstance(sender, mail.ConsoleEmailSender))
    buf = io.StringIO()
    mail.ConsoleEmailSender(buf).send(msg)
    out = buf.getvalue()
    check("console prints the message with the code, marked DEV ONLY", CODE in out and "DEV ONLY" in out and TO in out)
    check("console sender does not touch SMTP or the log", FakeSMTP.log == [] and env.logs.getvalue() == "")
with Env():
    memory = mail.MemoryEmailSender()
    mail.use_email_sender(memory)
    mail.get_email_sender().send(msg)
    check("tests can swap the sender (memory) - nothing reaches SMTP", memory.sent == [msg] and FakeSMTP.log == [])

# ------------------------------------------------------------------ القوالب
ALL = {
    "verify_email": templates.verification_email(TO, CODE, full_name="Sara Khalil", lang="ar"),
    "password_reset": templates.password_reset_email(TO, CODE, full_name="Sara Khalil", lang="ar"),
    "email_change": templates.email_change_email(TO, CODE, full_name="Sara Khalil", lang="ar"),
}
for kind, m in ALL.items():
    check(f"{kind}: kind, recipient, code in text and HTML", m.kind == kind and m.to == TO and CODE in m.text and CODE in m.html)
    check(f"{kind}: code is NOT in the subject (lock-screen notifications)", CODE not in m.subject)
    check(f"{kind}: Arabic, greets by first name, says 10 minutes and single use",
          "مرحبًا Sara،" in m.text and "10 دقائق" in m.text and "مرة واحدة" in m.text and "Khalil" not in m.text)
    check(f"{kind}: warns not to share the code", "لا تشارك" in m.text)
    check(f"{kind}: HTML is right-to-left, code shown left-to-right, no links or images",
          'dir="rtl"' in m.html and 'dir="ltr"' in m.html and "<a " not in m.html and "<img" not in m.html and "http" not in m.html)
for kind, m in {"password_changed": templates.password_changed_email(TO, full_name="Sara", lang="ar"),
                "email_changed": templates.email_changed_notice(TO, full_name="Sara", lang="ar")}.items():
    check(f"{kind}: notice without any code", m.kind == kind and not any(ch.isdigit() for ch in m.text) and m.html)
check("password_changed tells the user what to do if it was not them", "نسيت كلمة السر" in templates.password_changed_email(TO, lang="ar").text)
check("no name -> neutral greeting", templates.verification_email(TO, CODE, lang="ar").text.startswith("\u200fمرحبًا،"))
# ---- الاتجاه (RTL)
import re as _re  # noqa: E402
EVERY = list(ALL.values()) + [templates.password_changed_email(TO, full_name="Sara", lang="ar"),
                              templates.email_changed_notice(TO, full_name="Sara", lang="ar")]
for m in EVERY:
    lines = [ln for ln in m.text.split("\n") if ln.strip()]
    check(f"{m.kind}: every non-empty plain-text line starts with RLM (U+200F)",
          lines and all(ln.startswith("\u200f") for ln in lines), [ln[:12] for ln in lines if not ln.startswith("\u200f")])
    check(f"{m.kind}: <html> and <body> carry dir=rtl and lang=ar",
          '<html lang="ar" dir="rtl">' in m.html and '<body dir="rtl" lang="ar"' in m.html)
    tags = _re.findall(r"<(p|div|td)\b([^>]*)>", m.html)
    rtl_tags = [a for tag, a in tags if 'dir="ltr"' not in a]
    check(f"{m.kind}: every text element (p/div) has dir=rtl, lang=ar and text-align:right",
          rtl_tags and all('dir="rtl"' in a and 'lang="ar"' in a and "text-align:right" in a and "direction:rtl" in a for a in rtl_tags), rtl_tags)
    check(f"{m.kind}: the app name is always isolated as left-to-right",
          "Med Companion" in m.html and not _re.search(r'(?<!<bdi dir="ltr">)Med Companion', m.html))
    no_code_box = _re.sub(r'<p dir="ltr".*?</p>', "", m.html)
    arabic_parts = _re.sub(r'<bdi dir="ltr">.*?</bdi>', "", _re.sub(r"<(?!/?bdi)[^>]+>", "\n", no_code_box))
    check(f"{m.kind}: no Latin word or number is left bare inside the Arabic sentences",
          not _re.search(r"[A-Za-z0-9]", arabic_parts), _re.findall(r"[A-Za-z0-9]+", arabic_parts)[:5])
sample = ALL["verify_email"]
check("the sentence from the report is marked up: فريق <ltr>Med Companion</ltr> لن يطلبه",
      'فريق <bdi dir="ltr">Med Companion</bdi> لن يطلبه منك أبدًا.' in sample.html)
check("numbers inside sentences are isolated too (10 دقائق)", '<bdi dir="ltr">10</bdi> دقائق' in sample.html)
check("first name in the greeting is isolated", 'مرحبًا <bdi dir="ltr">Sara</bdi>،' in sample.html)
check("code box: the paragraph and the box are both dir=ltr, digits in order",
      _re.search(r'<p dir="ltr"[^>]*><span dir="ltr"[^>]*>' + CODE + "</span></p>", sample.html) is not None)
check("the visual design is unchanged (same font, sizes, colours, box)",
      all(v in sample.html for v in ("font-family:Tahoma,Arial,sans-serif", "font-size:16px", "line-height:1.8", "max-width:480px",
                                     "font-size:30px", "letter-spacing:8px", "border:1px solid #cfd8dc", "background:#f5f7f8", "color:#7b8794")))
arabic_name = templates.verification_email(TO, CODE, full_name="سارة خليل", lang="ar")
check("an Arabic name is not wrapped", "مرحبًا سارة،" in arabic_name.html)
check("SMS starts with an Arabic word so phones show it right-to-left", templates.phone_verification_sms(CODE, lang="ar").startswith("رمز "))

evil = templates.verification_email(TO, CODE, full_name='<script>alert(1)</script> X', lang="ar")
check("a name with HTML is escaped in the HTML part",
      "<script" not in evil.html and "alert(1)<" not in evil.html and "&lt;" in evil.html and "&gt;" in evil.html)
check("15 minutes is worded correctly too", "15 دقيقة" in templates.verification_email(TO, CODE, minutes=15, lang="ar").text)

# ---- النسخة الإنجليزية (نفس التصميم، من اليسار لليمين)
EN = {
    "verify_email": templates.verification_email(TO, CODE, full_name="Sara Khalil", lang="en"),
    "password_reset": templates.password_reset_email(TO, CODE, full_name="Sara Khalil", lang="en"),
    "email_change": templates.email_change_email(TO, CODE, full_name="Sara Khalil", lang="en"),
    "password_changed": templates.password_changed_email(TO, full_name="Sara", lang="en"),
    "email_changed": templates.email_changed_notice(TO, full_name="Sara", lang="en"),
}
AR = {m.kind: m for m in EVERY}
def _shape(html):
    """التصميم بلا نصوص ولا اتجاه: الوسوم وخصائص CSS فقط."""
    html = _re.sub(r"</?bdi[^>]*>", "", html)
    html = _re.sub(r">[^<]+<", "><", html)
    html = _re.sub(r'\s(?:dir|lang)="[^"]*"', "", html)
    return _re.sub(r"direction:\w+;text-align:\w+;", "", html)
for kind, m in EN.items():
    check(f"en {kind}: same kind and recipient, English subject and text, no Arabic letters, no RLM",
          m.kind == kind and m.to == TO and "Med Companion" in m.subject
          and not _re.search(r"[\u0600-\u06FF\u200f]", m.subject + m.text + m.html), m.subject)
    check(f"en {kind}: greets by first name", m.text.startswith("Hello Sara,") and "Khalil" not in m.text)
    check(f"en {kind}: <html>, <body> and every text element are ltr / lang=en / left-aligned",
          '<html lang="en" dir="ltr">' in m.html and '<body dir="ltr" lang="en"' in m.html
          and 'dir="rtl"' not in m.html and "text-align:right" not in m.html and "<bdi" not in m.html)
    check(f"en {kind}: same design as the Arabic one (same tags and styles)", _shape(m.html) == _shape(AR[kind].html))
    check(f"en {kind}: no links or images", "<a " not in m.html and "<img" not in m.html and "http" not in m.html)
for kind in ("verify_email", "password_reset", "email_change"):
    m = EN[kind]
    check(f"en {kind}: code in text and HTML, not in the subject; 10 minutes, single use, do not share",
          CODE in m.text and CODE in m.html and CODE not in m.subject
          and "valid for 10 minutes" in m.text and "used once" in m.text and "Do not share this code" in m.text)
check("en password_changed: notice without a code, tells the user what to do",
      not any(ch.isdigit() for ch in EN["password_changed"].text) and "Forgot password" in EN["password_changed"].text)
check("en: 1 minute is singular", "valid for 1 minute and" in templates.verification_email(TO, CODE, minutes=1, lang="en").text)
check("en: no name -> neutral greeting", templates.verification_email(TO, CODE, lang="en").text.startswith("Hello,"))
check("default language is English (no lang given, or an unknown one)",
      templates.verification_email(TO, CODE) == templates.verification_email(TO, CODE, lang="en")
      and templates.verification_email(TO, CODE, lang="fr") == templates.verification_email(TO, CODE, lang="en")
      and templates.password_changed_email(TO).subject == EN["password_changed"].subject)
evil_en = templates.verification_email(TO, CODE, full_name="<b>x</b> Y", lang="en")
check("en: a name with HTML is escaped", "<b>" not in evil_en.html and "&lt;b&gt;" in evil_en.html)
sms_en = templates.phone_verification_sms(CODE, lang="en")
check("en SMS: has the code and fits one GSM SMS (<= 160 chars); default is English",
      CODE in sms_en and len(sms_en) <= 160 and sms_en.isascii() and templates.phone_verification_sms(CODE) == sms_en, len(sms_en))

# ------------------------------------------------------------------ SMS
sms.use_sms_sender(None)
check("SMS is off by default (SMS_PROVIDER=none)", settings.sms_provider == "none" and not sms.sms_enabled())
e = raised(sms.get_sms_sender().send, "+970599123456", "x")
check("sending while off raises SmsDisabled (never silently 'succeeds')", isinstance(e, sms.SmsDisabled), repr(e))
mem = sms.MemorySmsSender()
sms.use_sms_sender(mem)
sms.get_sms_sender().send("+970599123456", templates.phone_verification_sms(CODE, lang="ar"))
check("a provider can be plugged in (memory sender) and gets number + text",
      sms.sms_enabled() and mem.sent[0][0] == "+970599123456" and CODE in mem.sent[0][1])
sms.use_sms_sender(None)
text = templates.phone_verification_sms(CODE, lang="ar")
check("SMS text: Arabic, has the code, fits one Unicode SMS (<= 70 chars)", CODE in text and len(text) <= 70, len(text))

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
sys.exit(0 if all(results) else 1)
