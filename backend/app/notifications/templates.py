"""نصوص الرسائل (إيميل و SMS) — بالعربية والإنجليزية، قصيرة وواضحة.

كل دالة تُرجع Email جاهزًا للإرسال، بلغة الطلب (lang: ‎"ar" أو "en"، والافتراضي
إنجليزي). الكود يظهر في نص الرسالة فقط، لا في العنوان (العناوين تظهر في إشعارات
شاشة القفل).

الاتجاه: الرسالة العربية من اليمين لليسار — في HTML عبر dir/lang/CSS على كل عنصر،
وفي النص العادي عبر RLM في أول كل سطر، والمقاطع اللاتينية والأرقام تُعزَل بـ<bdi>.
الرسالة الإنجليزية بنفس التصميم من اليسار لليمين.
"""

import re
from html import escape

from app.notifications.email import Email

APP_NAME = "Med Companion"

_TEXTS = {
    "ar": {
        "ignore": "إذا لم تطلب ذلك، تجاهل هذه الرسالة ولن يتغيّر شيء في حسابك.",
        "never_share": "لا تشارك هذا الرمز مع أحد. فريق Med Companion لن يطلبه منك أبدًا.",
        "hello": "مرحبًا،",
        "hello_name": "مرحبًا {first}،",
        "verify_subject": "رمز تأكيد حسابك في Med Companion",
        "verify_intro": "أدخل هذا الرمز في التطبيق لتأكيد بريدك وإكمال إنشاء حسابك:",
        "verify_ignore": "إذا لم تحاول إنشاء حساب، تجاهل هذه الرسالة.",
        "reset_subject": "رمز إعادة تعيين كلمة السر في Med Companion",
        "reset_intro": "وصلنا طلب لإعادة تعيين كلمة السر لحسابك. أدخل هذا الرمز في التطبيق:",
        "change_subject": "رمز تأكيد بريدك الجديد في Med Companion",
        "change_intro": "أدخل هذا الرمز في التطبيق لتأكيد أن هذا البريد لك وتغيير بريد حسابك إليه:",
        "change_ignore": "إذا لم تطلب تغيير البريد، تجاهل هذه الرسالة.",
        "password_changed_subject": "تم تغيير كلمة السر لحسابك في Med Companion",
        "password_changed_others": "تم تغيير كلمة السر لحسابك، وسُجّل خروجك من الأجهزة الأخرى.",
        "password_changed_lines": [
            "تم تغيير كلمة السر لحسابك، وسُجّل خروجك من كل الأجهزة.",
            "إذا لم تكن أنت من غيّرها، استعمل «نسيت كلمة السر» في التطبيق فورًا "
            "لتعيين كلمة سر جديدة."],
        "email_changed_subject": "تم تغيير بريد حسابك في Med Companion",
        "email_changed_lines": [
            "تم تغيير البريد الإلكتروني لحسابك، وهذا العنوان لم يعد مرتبطًا به.",
            "سُجّل خروجك من الأجهزة الأخرى.",
            "إذا لم تكن أنت من غيّره، تواصل مع فريق التطبيق."],
        "new_device_subject": "دخول إلى حسابك في Med Companion من جهاز جديد",
        "new_device_intro": "تم تسجيل الدخول إلى حسابك من جهاز جديد.",
        "new_device_device": "الجهاز: {device} ({client})",
        "new_device_time": "الوقت: {when}",
        "new_device_time_local": "الوقت: {when} (بتوقيت فلسطين)",
        "new_device_action": "إذا لم تكن أنت، غيّر كلمة السر وسجّل الخروج من الأجهزة "
                             "الأخرى من «الحساب والأمان» في التطبيق.",
        "client_app": "التطبيق",
        "client_station": "صفحة المحطة",
    },
    "en": {
        "ignore": "If you did not request this, ignore this message and nothing "
                  "will change in your account.",
        "never_share": "Do not share this code with anyone. The Med Companion team "
                       "will never ask you for it.",
        "hello": "Hello,",
        "hello_name": "Hello {first},",
        "verify_subject": "Your Med Companion verification code",
        "verify_intro": "Enter this code in the app to confirm your e-mail and finish "
                        "creating your account:",
        "verify_ignore": "If you did not try to create an account, ignore this message.",
        "reset_subject": "Your Med Companion password reset code",
        "reset_intro": "We received a request to reset the password of your account. "
                       "Enter this code in the app:",
        "change_subject": "Your Med Companion code to confirm your new e-mail",
        "change_intro": "Enter this code in the app to confirm that this e-mail is yours "
                        "and make it the e-mail of your account:",
        "change_ignore": "If you did not ask to change your e-mail, ignore this message.",
        "password_changed_subject": "Your Med Companion password was changed",
        "password_changed_others": "The password of your account was changed, and you were "
                                   "signed out of your other devices.",
        "password_changed_lines": [
            "The password of your account was changed, and you were signed out of all devices.",
            "If this was not you, use \u201cForgot password\u201d in the app right away "
            "to set a new password."],
        "email_changed_subject": "The e-mail of your Med Companion account was changed",
        "email_changed_lines": [
            "The e-mail address of your account was changed, and this address is no "
            "longer linked to it.",
            "You were signed out of your other devices.",
            "If this was not you, contact the app team."],
        "new_device_subject": "New device signed in to your Med Companion account",
        "new_device_intro": "Your account was signed in to from a new device.",
        "new_device_device": "Device: {device} ({client})",
        "new_device_time": "Time: {when}",
        "new_device_time_local": "Time: {when} (Palestine time)",
        "new_device_action": "If this was not you, change your password and sign out of "
                             "the other devices from \"Account & security\" in the app.",
        "client_app": "app",
        "client_station": "station page",
    },
}


def _lang(lang):
    """أي قيمة غير "ar" ⇒ إنجليزي (الافتراضي)."""
    return "ar" if lang == "ar" else "en"


RLM = "\u200f"   # علامة اتجاه من اليمين لليسار (غير مرئية)

# كلمات لاتينية وأرقام داخل جملة عربية (Med Companion، 10، اسم بالإنجليزية).
_LTR_RUN = re.compile(r"([A-Za-z0-9](?:[A-Za-z0-9 .:'_-]*[A-Za-z0-9])?)")
_DIRECTION = {"ar": ("rtl", "right"), "en": ("ltr", "left")}


def _rtl_text(text):
    """النسخة النصية العربية: كل سطر غير فارغ يبدأ بـRLM، فيُعرَض من اليمين لليسار
    حتى في برامج البريد التي تحدّد الاتجاه من أول حرف (سطر يبدأ برقم أو بكلمة لاتينية)."""
    return "\n".join(RLM + line if line.strip() else line
                     for line in text.split("\n"))


def _plain(lines, lang):
    text = "\n".join(lines)
    return _rtl_text(text) if lang == "ar" else text


def _inline(text, lang):
    """نص إلى HTML مُهرَّب. في العربية كل مقطع لاتيني/رقمي يُعزَل في <bdi>
    حتى لا يختلّ ترتيب الجملة حوله."""
    if lang != "ar":
        return escape(text)
    parts = _LTR_RUN.split(text)
    return "".join(
        f'<bdi dir="ltr">{escape(part)}</bdi>' if index % 2 else escape(part)
        for index, part in enumerate(parts))


def _paragraphs(lines, lang):
    direction, align = _DIRECTION[lang]
    style = f"margin:0 0 14px;direction:{direction};text-align:{align};"
    return "".join(
        f'<p dir="{direction}" lang="{lang}" style="{style}">{_inline(line, lang)}</p>'
        for line in lines)


def _html(lang, greeting, before, code=None, after=()):
    """صفحة HTML بسيطة، بلا صور ولا روابط. الاتجاه مكتوب على html و body وعلى كل
    عنصر نص، كخاصية dir وكـCSS معًا: بعض برامج البريد (Outlook على الجوال) تتجاهل
    ما على العناصر الخارجية. صندوق الرمز دائمًا من اليسار لليمين."""
    direction, align = _DIRECTION[lang]
    flow = f"direction:{direction};text-align:{align};"
    code_block = "" if code is None else (
        '<p dir="ltr" style="margin:22px 0;text-align:center;direction:ltr;">'
        '<span dir="ltr" style="display:inline-block;direction:ltr;unicode-bidi:bidi-override;'
        'font-size:30px;font-weight:bold;'
        'letter-spacing:8px;padding:12px 22px;border:1px solid #cfd8dc;border-radius:10px;'
        f'background:#f5f7f8;color:#102a43;">{escape(code)}</span></p>')
    return (
        f'<!DOCTYPE html><html lang="{lang}" dir="{direction}">'
        '<head><meta charset="utf-8"></head>'
        f'<body dir="{direction}" lang="{lang}" style="margin:0;padding:24px;'
        "background:#ffffff;color:#1f2933;font-family:Tahoma,Arial,sans-serif;"
        f'font-size:16px;line-height:1.8;{flow}">'
        f'<div dir="{direction}" lang="{lang}" style="max-width:480px;margin:0 auto;{flow}">'
        f"{_paragraphs([greeting, *before], lang)}{code_block}{_paragraphs(after, lang)}"
        f'<p dir="{direction}" lang="{lang}" style="margin:26px 0 0;color:#7b8794;'
        f'font-size:13px;{flow}">{_inline(APP_NAME, lang)}</p>'
        "</div></body></html>")


def _compose(*, lang, to, subject, kind, full_name, intro, code, minutes, after):
    """مقدّمة ← الرمز ← مدّة الصلاحية ← تنبيهات."""
    greeting = _greeting(full_name, lang)
    validity = _minutes(minutes, lang)
    text_lines = [greeting, "", intro, "", f"    {code}", "", validity, *after, "", APP_NAME]
    return Email(to=to, subject=subject, text=_plain(text_lines, lang),
                 html=_html(lang, greeting, [intro], code, [validity, *after]), kind=kind)


def _greeting(full_name, lang):
    first = (full_name or "").strip().split(" ")[0]
    texts = _TEXTS[lang]
    return texts["hello_name"].format(first=first) if first else texts["hello"]


def _minutes(minutes, lang):
    if lang == "en":
        unit = "minute" if minutes == 1 else "minutes"
        return f"The code is valid for {minutes} {unit} and can be used once."
    return f"الرمز صالح لمدة {minutes} دقائق ويُستعمل مرة واحدة." if 3 <= minutes <= 10 \
        else f"الرمز صالح لمدة {minutes} دقيقة ويُستعمل مرة واحدة."


def verification_email(to, code, *, full_name=None, minutes=10, lang="en"):
    """تأكيد الإيميل عند إنشاء الحساب."""
    lang = _lang(lang)
    texts = _TEXTS[lang]
    return _compose(
        lang=lang, to=to, kind="verify_email", full_name=full_name,
        subject=texts["verify_subject"], intro=texts["verify_intro"],
        code=code, minutes=minutes,
        after=[texts["never_share"], texts["verify_ignore"]])


def password_reset_email(to, code, *, full_name=None, minutes=10, lang="en"):
    """نسيت كلمة السر."""
    lang = _lang(lang)
    texts = _TEXTS[lang]
    return _compose(
        lang=lang, to=to, kind="password_reset", full_name=full_name,
        subject=texts["reset_subject"], intro=texts["reset_intro"],
        code=code, minutes=minutes,
        after=[texts["never_share"], texts["ignore"]])


def email_change_email(to, code, *, full_name=None, minutes=10, lang="en"):
    """تأكيد بريد جديد (تُرسَل إلى البريد الجديد)."""
    lang = _lang(lang)
    texts = _TEXTS[lang]
    return _compose(
        lang=lang, to=to, kind="email_change", full_name=full_name,
        subject=texts["change_subject"], intro=texts["change_intro"],
        code=code, minutes=minutes,
        after=[texts["never_share"], texts["change_ignore"]])


def _notice(*, lang, to, subject, kind, full_name, lines):
    greeting = _greeting(full_name, lang)
    text = _plain([greeting, "", *lines, "", APP_NAME], lang)
    return Email(to=to, subject=subject, text=text,
                 html=_html(lang, greeting, lines), kind=kind)


def password_changed_email(to, *, full_name=None, lang="en", other_devices_only=False):
    """إشعار بعد تغيير كلمة السر (بلا رمز). other_devices_only: التغيير من داخل
    الحساب — الجهاز الذي غيّرها بقي داخلًا، والباقي سُجّل خروجه."""
    lang = _lang(lang)
    texts = _TEXTS[lang]
    lines = list(texts["password_changed_lines"])
    if other_devices_only:
        lines[0] = texts["password_changed_others"]
    return _notice(
        lang=lang, to=to, kind="password_changed", full_name=full_name,
        subject=texts["password_changed_subject"], lines=lines)


def email_changed_notice(to, *, full_name=None, lang="en"):
    """إشعار إلى البريد القديم بعد تغيير بريد الحساب (بلا رمز)."""
    lang = _lang(lang)
    texts = _TEXTS[lang]
    return _notice(
        lang=lang, to=to, kind="email_changed", full_name=full_name,
        subject=texts["email_changed_subject"], lines=texts["email_changed_lines"])


def new_device_email(to, *, device, when, client="app", palestine_time=True,
                     full_name=None, lang="en"):
    """تنبيه بعد دخول من جهاز لم يدخل منه الحساب من قبل (بلا رمز)."""
    lang = _lang(lang)
    texts = _TEXTS[lang]
    client_name = texts["client_station" if client == "station" else "client_app"]
    time_line = texts["new_device_time_local" if palestine_time else "new_device_time"]
    return _notice(
        lang=lang, to=to, kind="new_device", full_name=full_name,
        subject=texts["new_device_subject"],
        lines=[texts["new_device_intro"],
               texts["new_device_device"].format(device=device, client=client_name),
               time_line.format(when=when),
               texts["new_device_action"]])


def phone_verification_sms(code, *, minutes=10, lang="en"):
    """نص SMS لتأكيد رقم الجوال (غير مفعّل بعد)."""
    if _lang(lang) == "en":
        return f"{APP_NAME} code: {code}. Valid for {minutes} minutes. Do not share it."
    # تبدأ بكلمة عربية: الهاتف يحدّد اتجاه الرسالة من أول حرف.
    return f"رمز {APP_NAME}: {code}. صالح {minutes} دقائق. لا تشاركه مع أحد."
