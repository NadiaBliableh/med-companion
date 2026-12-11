"""اختبارات فحوص بيانات الحساب (الإيميل، الجوال، كلمة السر). لا قاعدة ولا شبكة.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_auth_validation.py
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.auth import validation as v  # noqa: E402
from app.auth.validation import InvalidInput  # noqa: E402

results = []


def check(label, cond, extra=""):
    results.append(bool(cond))
    print("PASS" if cond else "FAIL", label, f"- {extra}" if (extra != "" and not cond) else "")


def code(fn, *a, **k):
    try:
        fn(*a, **k)
    except InvalidInput as e:
        return e.code
    return None


# ------------------------------------------------------------------ الجوال
SAME_LINE = ["0599123456", "059-912 3456", "(059) 9123456", "599123456", "+970599123456",
             "+970 59 912 3456", "00970599123456", "+972599123456", "00972 599 123 456",
             "٠٥٩٩١٢٣٤٥٦", "\u200e+970599123456\u200f", "  0599123456  "]
for raw in SAME_LINE:
    check(f"phone {raw!r} -> +970599123456", code(v.normalize_phone, raw) is None
          and v.normalize_phone(raw) == "+970599123456", code(v.normalize_phone, raw))
check("Ooredoo 056 local", v.normalize_phone("0569123456") == "+970569123456")
check("Ooredoo with +972 is unified to +970", v.normalize_phone("+972569123456") == "+970569123456")
check("a real Israeli mobile keeps +972", v.normalize_phone("+972544567890") == "+972544567890")
check("foreign mobile with its country code is accepted",
      v.normalize_phone("+447911123456") == "+447911123456" and v.normalize_phone("+12025550123") == "+12025550123")
for bad in ["", "   ", "abc", "12345", "+970123", "0501234567", "022345678", "+97022345678",
            "0599", "05991234567890", "+", "0599123456" * 4, None, 599123456]:
    check(f"phone {bad!r} rejected", code(v.normalize_phone, bad) == "phone_invalid", code(v.normalize_phone, bad))
import re  # noqa: E402
check("every accepted number matches the database CHECK (E.164)",
      all(re.fullmatch(r"\+[1-9][0-9]{7,14}", v.normalize_phone(r)) for r in SAME_LINE + ["+447911123456"]))

# ------------------------------------------------------------------ الإيميل
check("email is lower-cased and trimmed", v.normalize_email("  Sara.Ali@Stu.Najah.EDU ") == "sara.ali@stu.najah.edu")
for bad in ["", "sara", "sara@", "@najah.edu", "sara@@najah.edu", "sa ra@najah.edu", "a" * 250 + "@najah.edu", None]:
    check(f"email {str(bad)[:24]!r} rejected", code(v.normalize_email, bad) == "email_invalid")
check("no allowed list = every domain is accepted", code(v.check_email_domain, "x@gmail.com", []) is None)
allowed = ["najah.edu", "stu.najah.edu"]
check("allowed domain passes", code(v.check_email_domain, "x@najah.edu", allowed) is None)
check("sub-domain of an allowed domain passes", code(v.check_email_domain, "x@med.najah.edu", ["najah.edu"]) is None)
check("other domain is refused", code(v.check_email_domain, "x@gmail.com", allowed) == "email_domain_not_allowed")
check("look-alike domain is refused (notnajah.edu, najah.edu.evil.com)",
      code(v.check_email_domain, "x@notnajah.edu", allowed) == "email_domain_not_allowed"
      and code(v.check_email_domain, "x@najah.edu.evil.com", allowed) == "email_domain_not_allowed")
from app.config import Settings  # noqa: E402
s = Settings(db_name="x", db_user="x", db_password="x", allowed_email_domains=" Najah.edu, @stu.najah.edu ,, ")
check("ALLOWED_EMAIL_DOMAINS is parsed (spaces, @, case, empty items)",
      s.allowed_email_domains_list == ["najah.edu", "stu.najah.edu"], s.allowed_email_domains_list)
check("identifier with @ is an e-mail, otherwise a phone",
      v.looks_like_email("a@b.co") and not v.looks_like_email("0599123456"))

# ------------------------------------------------------------------ كلمة السر
GOOD = ["correct horse battery staple", "بحب القهوة الصبح بكير كتير", "my cat sleeps on the red sofa",
        "Tr4vel-to-Nablus-by-bus!", "شتوية نابلس حلوة والكنافة أحلى", "x" * 0 + "mango river window lamp 42",
        "839201746501937"]
for p in GOOD:
    check(f"good password accepted ({len(p)} chars)", code(v.check_password, p) is None, code(v.check_password, p))
check("14 characters is too short", code(v.check_password, "a1b2c3d4e5f6g7") == "password_too_short")
check("15 characters is the minimum", code(v.check_password, "mango river lamp") is None)
check("128 accepted, 129 too long",
      code(v.check_password, "mango river window lamp " * 5 + "abcdefgh") is None
      and code(v.check_password, ("mango river window lamp " * 6)[:129]) == "password_too_long")
check("no complexity rules: lower-case letters and spaces only is fine",
      code(v.check_password, "quiet morning coffee walk") is None)
COMMON = ["passwordpassword", "password1234567", "Password12345678!", "123456789012345", "111111111111111",
          "aaaaaaaaaaaaaaaa", "abcabcabcabcabc", "qwertyuiopasdfg", "qwertyuiopqwertyuiop", "abcdefghijklmnop",
          "zyxwvutsrqponmlk", "987654321098765", "iloveyouiloveyou", "welcomepassword123", "P@ssw0rdP@ssw0rd",
          "1q2w3e4r5t1q2w3e4r5t", "palestine12345678", "najahuniversity2026", "medcompanion12345",
          "admin admin admin", "letmein letmein!!", "فلسطين123456789", "ababababababababab", "1212121212121212"]
for p in COMMON:
    check(f"common password rejected: {p!r}", code(v.check_password, p) == "password_common", code(v.check_password, p))
who = dict(email="sara.khalil@stu.najah.edu", full_name="Sara Khalil", phone="+970599123456")
for p in ["sara.khalil@stu.najah.edu", "sara.khalil123456", "SaraKhalil2026!!", "sarakhalil0599123456", "0599123456059912", "+970599123456!!!"]:
    check(f"personal password rejected: {p!r}", code(v.check_password, p, **who) in ("password_personal", "password_common"),
          code(v.check_password, p, **who))
check("a real phrase that merely mentions the first name is fine",
      code(v.check_password, "sara drinks tea near the old window", **who) is None, code(v.check_password, "sara drinks tea near the old window", **who))
check("short names are ignored (no false alarm for 'Ali')",
      code(v.check_password, "valid long phrase with ali inside", email="ali@x.co", full_name="Ali") is None)

# ------------------------------------------------------------------ الرسائل
check("every code has an Arabic and an English message",
      all(len(m) == 2 and all(m) for m in v.MESSAGES.values()))
e = InvalidInput("password_common")
check("messages never echo the value", "passwordpassword" not in e.message("ar") + e.message("en") + str(e))
check("password hint mentions an easy phrase", "جملة سهلة" in InvalidInput("password_too_short").message())

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
sys.exit(0 if all(results) else 1)
