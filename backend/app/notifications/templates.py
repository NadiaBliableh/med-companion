"""نصوص الرسائل (إيميل و SMS) — بالعربية، قصيرة وواضحة.

كل دالة تُرجع Email جاهزًا للإرسال. الكود يظهر في نص الرسالة فقط، لا في العنوان
(العناوين تظهر في إشعارات شاشة القفل).

الاتجاه: كل الرسائل من اليمين لليسار — في HTML عبر dir/lang/CSS على كل عنصر،
وفي النص العادي عبر RLM في أول كل سطر. المقاطع اللاتينية والأرقام تُعزَل بـdir="ltr".
"""

import re
from html import escape

from app.notifications.email import Email

APP_NAME = "Med Companion"
_IGNORE = "إذا لم تطلب ذلك، تجاهل هذه الرسالة ولن يتغيّر شيء في حسابك."
_NEVER_SHARE = "لا تشارك هذا الرمز مع أحد. فريق Med Companion لن يطلبه منك أبدًا."


RLM = "\u200f"   # علامة اتجاه من اليمين لليسار (غير مرئية)

# كلمات لاتينية وأرقام داخل جملة عربية (Med Companion، 10، اسم بالإنجليزية).
_LTR_RUN = re.compile(r"([A-Za-z0-9](?:[A-Za-z0-9 .:'_-]*[A-Za-z0-9])?)")
_P_STYLE = "margin:0 0 14px;direction:rtl;text-align:right;"


def _rtl_text(text):
    """النسخة النصية: كل سطر غير فارغ يبدأ بـRLM، فيُعرَض من اليمين لليسار حتى في
    برامج البريد التي تحدّد الاتجاه من أول حرف (سطر يبدأ برقم أو بكلمة لاتينية)."""
    return "\n".join(RLM + line if line.strip() else line
                     for line in text.split("\n"))


def _inline(text):
    """نص عربي إلى HTML: يُهرَّب، وكل مقطع لاتيني/رقمي يُعزَل في <span dir="ltr">
    حتى لا يختلّ ترتيب الجملة حوله."""
    parts = _LTR_RUN.split(text)
    return "".join(
        f'<span dir="ltr">{escape(part)}</span>' if index % 2 else escape(part)
        for index, part in enumerate(parts))


def _paragraphs(lines):
    return "".join(
        f'<p dir="rtl" lang="ar" style="{_P_STYLE}">{_inline(line)}</p>'
        for line in lines)


def _html(greeting, before, code=None, after=()):
    """صفحة HTML بسيطة، بلا صور ولا روابط. الاتجاه (rtl) مكتوب على html و body
    وعلى كل عنصر نص، كخاصية dir وكـCSS معًا: بعض برامج البريد (Outlook على الجوال)
    تتجاهل ما على العناصر الخارجية."""
    code_block = "" if code is None else (
        '<p dir="ltr" style="margin:22px 0;text-align:center;direction:ltr;">'
        '<span dir="ltr" style="display:inline-block;direction:ltr;unicode-bidi:bidi-override;'
        'font-size:30px;font-weight:bold;'
        'letter-spacing:8px;padding:12px 22px;border:1px solid #cfd8dc;border-radius:10px;'
        f'background:#f5f7f8;color:#102a43;">{escape(code)}</span></p>')
    return (
        '<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head>'
        '<body dir="rtl" lang="ar" style="margin:0;padding:24px;'
        "background:#ffffff;color:#1f2933;font-family:Tahoma,Arial,sans-serif;"
        'font-size:16px;line-height:1.8;direction:rtl;text-align:right;">'
        '<div dir="rtl" lang="ar" style="max-width:480px;margin:0 auto;'
        'direction:rtl;text-align:right;">'
        f"{_paragraphs([greeting, *before])}{code_block}{_paragraphs(after)}"
        '<p dir="rtl" lang="ar" style="margin:26px 0 0;color:#7b8794;font-size:13px;'
        f'direction:rtl;text-align:right;"><span dir="ltr">{APP_NAME}</span></p>'
        "</div></body></html>")


def _compose(*, to, subject, kind, greeting, intro, code, validity, after):
    """مقدّمة ← الرمز ← مدّة الصلاحية ← تنبيهات."""
    text_lines = [greeting, "", intro, "", f"    {code}", "", validity, *after, "", APP_NAME]
    return Email(to=to, subject=subject, text=_rtl_text("\n".join(text_lines)),
                 html=_html(greeting, [intro], code, [validity, *after]), kind=kind)


def _greeting(full_name):
    first = (full_name or "").strip().split(" ")[0]
    return f"مرحبًا {first}،" if first else "مرحبًا،"


def _minutes(minutes):
    return f"الرمز صالح لمدة {minutes} دقائق ويُستعمل مرة واحدة." if 3 <= minutes <= 10 \
        else f"الرمز صالح لمدة {minutes} دقيقة ويُستعمل مرة واحدة."


def verification_email(to, code, *, full_name=None, minutes=10):
    """تأكيد الإيميل عند إنشاء الحساب."""
    return _compose(
        to=to, kind="verify_email",
        subject=f"رمز تأكيد حسابك في {APP_NAME}",
        greeting=_greeting(full_name),
        intro="أدخل هذا الرمز في التطبيق لتأكيد بريدك وإكمال إنشاء حسابك:",
        code=code, validity=_minutes(minutes),
        after=[_NEVER_SHARE, "إذا لم تحاول إنشاء حساب، تجاهل هذه الرسالة."])


def password_reset_email(to, code, *, full_name=None, minutes=10):
    """نسيت كلمة السر."""
    return _compose(
        to=to, kind="password_reset",
        subject=f"رمز إعادة تعيين كلمة السر في {APP_NAME}",
        greeting=_greeting(full_name),
        intro="وصلنا طلب لإعادة تعيين كلمة السر لحسابك. أدخل هذا الرمز في التطبيق:",
        code=code, validity=_minutes(minutes),
        after=[_NEVER_SHARE, _IGNORE])


def email_change_email(to, code, *, full_name=None, minutes=10):
    """تأكيد بريد جديد (تُرسَل إلى البريد الجديد)."""
    return _compose(
        to=to, kind="email_change",
        subject=f"رمز تأكيد بريدك الجديد في {APP_NAME}",
        greeting=_greeting(full_name),
        intro="أدخل هذا الرمز في التطبيق لتأكيد أن هذا البريد لك وتغيير بريد حسابك إليه:",
        code=code, validity=_minutes(minutes),
        after=[_NEVER_SHARE, "إذا لم تطلب تغيير البريد، تجاهل هذه الرسالة."])


def _notice(*, to, subject, kind, full_name, lines):
    greeting = _greeting(full_name)
    text = _rtl_text("\n".join([greeting, "", *lines, "", APP_NAME]))
    return Email(to=to, subject=subject, text=text, html=_html(greeting, lines), kind=kind)


def password_changed_email(to, *, full_name=None):
    """إشعار بعد تغيير كلمة السر (بلا رمز)."""
    return _notice(
        to=to, kind="password_changed", full_name=full_name,
        subject=f"تم تغيير كلمة السر لحسابك في {APP_NAME}",
        lines=["تم تغيير كلمة السر لحسابك، وسُجّل خروجك من كل الأجهزة.",
               "إذا لم تكن أنت من غيّرها، استعمل «نسيت كلمة السر» في التطبيق فورًا "
               "لتعيين كلمة سر جديدة."])


def email_changed_notice(to, *, full_name=None):
    """إشعار إلى البريد القديم بعد تغيير بريد الحساب (بلا رمز)."""
    return _notice(
        to=to, kind="email_changed", full_name=full_name,
        subject=f"تم تغيير بريد حسابك في {APP_NAME}",
        lines=["تم تغيير البريد الإلكتروني لحسابك، وهذا العنوان لم يعد مرتبطًا به.",
               "إذا لم تكن أنت من غيّره، تواصل مع فريق التطبيق."])


def phone_verification_sms(code, *, minutes=10):
    """نص SMS لتأكيد رقم الجوال (غير مفعّل بعد)."""
    # تبدأ بكلمة عربية: الهاتف يحدّد اتجاه الرسالة من أول حرف.
    return f"رمز {APP_NAME}: {code}. صالح {minutes} دقائق. لا تشاركه مع أحد."
