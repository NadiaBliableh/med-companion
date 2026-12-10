"""فحوص بيانات الحساب: الإيميل، رقم الجوال، كلمة السر.

دوال صافية (لا قاعدة بيانات ولا شبكة) يستعملها التسجيل، الدخول، تعديل الحساب،
وسكربت create_test_user. كل فشل يرمي InvalidInput برمز ثابت؛ النص المعروض
للمستخدم يؤخذ من MESSAGES (عربي/إنجليزي) — لا تحتوي الرسائل قيمة ما أدخله.
"""

import re
import unicodedata
from functools import lru_cache
from pathlib import Path

import phonenumbers
from email_validator import EmailNotValidError, validate_email

from app.config import settings

DEFAULT_REGION = "PS"
PASSWORD_MIN_LENGTH = 15          # NIST SP 800-63B-4: كلمة السر كعامل وحيد
PASSWORD_MAX_LENGTH = 128         # المطلوب 64 على الأقل
EMAIL_MAX_LENGTH = 254

MESSAGES = {
    "email_invalid": ("البريد الإلكتروني غير صالح.", "The e-mail address is not valid."),
    "email_domain_not_allowed": (
        "التسجيل متاح فقط ببريد من الجهات المعتمدة.",
        "Sign-up is limited to approved e-mail domains."),
    "phone_invalid": (
        "رقم الجوال غير صالح. اكتبيه مثل 0599123456 أو ‎+970599123456.",
        "The mobile number is not valid. Write it like 0599123456 or +970599123456."),
    "password_too_short": (
        f"كلمة السر قصيرة: {PASSWORD_MIN_LENGTH} حرفًا على الأقل. استخدم جملة سهلة تتذكرها.",
        f"Password is too short: at least {PASSWORD_MIN_LENGTH} characters. Use a phrase you can remember."),
    "password_too_long": (
        f"كلمة السر طويلة جدًا (الحد {PASSWORD_MAX_LENGTH} حرفًا).",
        f"Password is too long (maximum {PASSWORD_MAX_LENGTH} characters)."),
    "password_common": (
        "كلمة السر هذه شائعة أو سهلة التخمين. اختر جملة مختلفة.",
        "This password is common or easy to guess. Choose a different phrase."),
    "password_pwned": (
        "كلمة السر هذه ظهرت في تسريبات بيانات سابقة. اختر جملة مختلفة.",
        "This password has appeared in a known data breach. Choose a different phrase."),
    "password_personal": (
        "كلمة السر لا يجوز أن تكون اسمك أو بريدك أو رقمك.",
        "The password must not be your name, e-mail or phone number."),
}


class InvalidInput(ValueError):
    """قيمة مرفوضة. code مفتاح في MESSAGES."""

    def __init__(self, code):
        super().__init__(code)
        self.code = code

    def message(self, lang="ar"):
        ar, en = MESSAGES[self.code]
        return en if lang == "en" else ar


# ------------------------------------------------------------------ الإيميل
def normalize_email(raw):
    """صيغة موحّدة (أحرف صغيرة بلا فراغات) أو InvalidInput. لا فحص DNS."""
    if not isinstance(raw, str):
        raise InvalidInput("email_invalid")
    try:
        email = validate_email(raw.strip(), check_deliverability=False).normalized
    except EmailNotValidError:
        raise InvalidInput("email_invalid") from None
    email = email.lower()
    if len(email) > EMAIL_MAX_LENGTH:
        raise InvalidInput("email_invalid")
    return email


def check_email_domain(email, allowed=None):
    """ALLOWED_EMAIL_DOMAINS فارغ = الكل مسموح. النطاق الفرعي مقبول:
    السماح لـ najah.edu يقبل stu.najah.edu أيضًا."""
    allowed = settings.allowed_email_domains_list if allowed is None else allowed
    if not allowed:
        return
    domain = email.rsplit("@", 1)[-1].lower()
    if not any(domain == d or domain.endswith("." + d) for d in allowed):
        raise InvalidInput("email_domain_not_allowed")


# ------------------------------------------------------------------ الجوال
_MOBILE_TYPES = {
    phonenumbers.PhoneNumberType.MOBILE,
    phonenumbers.PhoneNumberType.FIXED_LINE_OR_MOBILE,   # دول لا تميّز (أمريكا/كندا)
}
# جوّال (59) و Ooredoo (56) يُكتبان بمفتاح ‎+970 أو ‎+972 لنفس الخط.
_PS_MOBILE_PREFIXES = ("59", "56")


def normalize_phone(raw):
    """رقم جوال صالح بصيغة E.164 أو InvalidInput.

    - بلا مفتاح دولة ⇒ فلسطين (0599… ⇒ ‎+970599…).
    - ‎+972 لرقم جوّال/Ooredoo يُوحَّد إلى ‎+970، حتى لا يُسجَّل الخط نفسه مرتين.
    - أرقام دول أخرى مقبولة إن كُتبت بمفتاحها وكانت أرقام جوال صالحة.
    """
    if not isinstance(raw, str):
        raise InvalidInput("phone_invalid")
    # أرقام عربية/فارسية ⇒ لاتينية، وحذف محارف الاتجاه الخفية
    text = "".join(
        str(unicodedata.digit(ch)) if ch.isdigit() else ch
        for ch in raw.strip() if unicodedata.category(ch) != "Cf")
    if not text or len(text) > 32:
        raise InvalidInput("phone_invalid")
    try:
        number = phonenumbers.parse(text, DEFAULT_REGION)
    except phonenumbers.NumberParseException:
        raise InvalidInput("phone_invalid") from None
    if (not phonenumbers.is_valid_number(number)
            or phonenumbers.number_type(number) not in _MOBILE_TYPES):
        raise InvalidInput("phone_invalid")
    national = str(number.national_number)
    if number.country_code == 972 and national.startswith(_PS_MOBILE_PREFIXES):
        number = phonenumbers.PhoneNumber(country_code=970,
                                          national_number=number.national_number)
        if not phonenumbers.is_valid_number(number):
            raise InvalidInput("phone_invalid")
    return phonenumbers.format_number(number, phonenumbers.PhoneNumberFormat.E164)


def looks_like_email(identifier):
    """خانة الدخول الموحّدة: فيها @ ⇒ إيميل، غير ذلك ⇒ رقم جوال."""
    return isinstance(identifier, str) and "@" in identifier


# ------------------------------------------------------------------ كلمة السر
_COMMON_FILE = Path(__file__).with_name("common_passwords.txt")
_KEYBOARD_ROWS = ("qwertyuiop", "asdfghjkl", "zxcvbnm", "1234567890",
                  "abcdefghijklmnopqrstuvwxyz", "ضصثقفغعهخحجد", "شسيبلاتنمكط")
_PADDING = re.compile(r"^[\d\W_]+|[\d\W_]+$")


@lru_cache(maxsize=1)
def _common_words():
    words = set()
    for line in _COMMON_FILE.read_text(encoding="utf-8").splitlines():
        line = line.strip().lower()
        if line and not line.startswith("#"):
            words.add(line)
    return frozenset(words)


def _squash(text):
    return re.sub(r"[\s\W_]+", "", text.lower())


def _is_repeated_unit(text):
    """aaaaaaaaaaaaaaa، abcabcabcabcabc، passwordpassword."""
    n = len(text)
    return any(n % size == 0 and text == text[:size] * (n // size)
               for size in range(1, n // 2 + 1))


def _is_sequence(text):
    """تسلسلات على لوحة المفاتيح أو الأبجدية أو الأرقام (بالاتجاهين) موصولة ببعضها:
    123456789012345، qwertyuiopasdfg، abcdefghijklmnop."""
    lines = [line for row in _KEYBOARD_ROWS for line in (row * 2, row[::-1] * 2)]
    n = len(text)
    reachable = {0}
    for end in range(3, n + 1):
        for start in range(end - 3, -1, -1):          # قطعة لا تقل عن 3 محارف
            piece = text[start:end]
            if not any(piece in line for line in lines):
                break                                 # قطعة أطول لن تنجح أيضًا
            if start in reachable:
                reachable.add(end)
                break
    return n in reachable


def _made_of_common_words(text):
    """كلمة شائعة (أو كلمات شائعة متتالية) مع حشو أرقام/رموز: password1234567."""
    core = _PADDING.sub("", text)
    if not core:
        return False                     # أرقام/رموز فقط: التسلسل والتكرار يُفحصان على حدة
    words = _common_words()
    if core in words:
        return True
    # تقطيع إلى كلمات شائعة متتالية (iloveyouiloveyou، welcomepassword)
    reachable = {0}
    for end in range(1, len(core) + 1):
        if any(start in reachable and core[start:end] in words
               for start in range(max(0, end - 20), end)):
            reachable.add(end)
    return len(core) in reachable


def check_password(password, *, email=None, full_name=None, phone=None):
    """يرمي InvalidInput إن كانت كلمة السر لا تصلح. لا قواعد تعقيد (NIST)."""
    if not isinstance(password, str) or len(password) < PASSWORD_MIN_LENGTH:
        raise InvalidInput("password_too_short")
    if len(password) > PASSWORD_MAX_LENGTH:
        raise InvalidInput("password_too_long")

    lowered = password.lower()
    squashed = _squash(password)

    # شخصية: الإيميل، اسم المستخدم فيه، الاسم الكامل، رقم الجوال
    personal = []
    if email:
        personal += [email.lower(), email.split("@", 1)[0].lower()]
    if full_name:
        personal.append(_squash(full_name))
    if phone:
        digits = re.sub(r"\D", "", phone)
        personal += [digits, digits[-9:]]
    for item in personal:
        item_sq = _squash(item)
        if len(item_sq) < 5:
            continue
        rest = squashed.replace(item_sq, "")
        if item_sq in squashed and (len(rest) < 8 or rest.isdigit()):
            raise InvalidInput("password_personal")

    if (len(set(lowered)) <= 4 or _is_repeated_unit(lowered)
            or _is_sequence(squashed)
            or lowered in _common_words() or squashed in _common_words()
            or _made_of_common_words(squashed)):
        raise InvalidInput("password_common")
