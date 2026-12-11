"""اختبارات فحص التسريبات (Have I Been Pwned) — الشبكة مُستبدَلة بالكامل.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_auth_pwned.py
"""

import hashlib
import io
import logging
import os
import socket
import sys
import urllib.error

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.auth import pwned  # noqa: E402
from app.auth.validation import InvalidInput  # noqa: E402
from app.config import settings  # noqa: E402

results = []
PASSWORD = "mango river window lamp 42"
DIGEST = hashlib.sha1(PASSWORD.encode()).hexdigest().upper()
PREFIX, SUFFIX = DIGEST[:5], DIGEST[5:]
OTHER = "0" * 35


def check(label, cond, extra=""):
    results.append(bool(cond))
    print("PASS" if cond else "FAIL", label, f"- {extra}" if (extra != "" and not cond) else "")


class _Resp(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


class Net:
    """يستبدل urlopen ويلتقط السجل."""

    def __init__(self, body=None, error=None):
        self.body, self.error, self.calls = body, error, []
        self.logs = io.StringIO()

    def __enter__(self):
        self._orig = pwned.urllib.request.urlopen
        pwned.urllib.request.urlopen = self._urlopen
        self._handler = logging.StreamHandler(self.logs)
        self._level = pwned.log.level
        pwned.log.addHandler(self._handler); pwned.log.setLevel(logging.DEBUG)
        return self

    def __exit__(self, *a):
        pwned.urllib.request.urlopen = self._orig
        pwned.log.removeHandler(self._handler); pwned.log.setLevel(self._level)

    def _urlopen(self, req, timeout=None):
        self.calls.append((req, timeout))
        if self.error is not None:
            raise self.error
        return _Resp(self.body.encode())


def policy_code(password, **who):
    try:
        pwned.check_password_policy(password, **who)
    except InvalidInput as e:
        return e.code
    return None


# ---- ما الذي يغادر الخادم
with Net(body=f"{OTHER}:5\r\n{SUFFIX}:1234\r\n") as net:
    found = pwned.is_pwned(PASSWORD)
    req, timeout = net.calls[0]
check("listed suffix -> pwned", found is True)
check("request goes to the range API with ONLY the 5-character prefix",
      req.full_url == "https://api.pwnedpasswords.com/range/" + PREFIX)
sent = req.full_url + repr(req.header_items()) + repr(req.data)
check("neither the password nor the rest of the hash is sent",
      PASSWORD not in sent and SUFFIX not in sent and DIGEST not in sent and req.data is None)
check("padding requested and timeout is 2 seconds",
      req.get_header("Add-padding") == "true" and timeout == 2, (req.header_items(), timeout))

# ---- قراءة الردّ
with Net(body=f"{OTHER}:5\r\n{OTHER[:-1]}1:9\r\n"):
    check("suffix not in the list -> not pwned", pwned.is_pwned(PASSWORD) is False)
with Net(body=f"{SUFFIX}:0\r\n"):
    check("padding line (count 0) is not a breach", pwned.is_pwned(PASSWORD) is False)
with Net(body=f"{SUFFIX.lower()}:7\n"):
    check("case of the reply does not matter", pwned.is_pwned(PASSWORD) is True)
with Net(body=""):
    check("empty reply -> not pwned", pwned.is_pwned(PASSWORD) is False)

# ---- fail-open + لا شيء حسّاس في السجل
FAILURES = [
    ("timeout", socket.timeout("timed out")),
    ("dns / no network", urllib.error.URLError("getaddrinfo failed for " + PASSWORD)),
    ("connection reset", ConnectionResetError("reset")),
    ("HTTP 503", urllib.error.HTTPError("https://api.pwnedpasswords.com/range/" + PREFIX, 503, "busy", {}, io.BytesIO(b""))),
    ("HTTP 429", urllib.error.HTTPError("https://api.pwnedpasswords.com/range/" + PREFIX, 429, "slow down", {}, io.BytesIO(b""))),
]
for name, err in FAILURES:
    with Net(error=err) as net:
        res = pwned.is_pwned(PASSWORD)
        code = policy_code(PASSWORD)
        logged = net.logs.getvalue()
    check(f"{name}: unknown (None) and the password is still accepted", res is None and code is None, (res, code))
    check(f"{name}: one warning logged, without password or hash",
          "check skipped" in logged and PASSWORD not in logged and PREFIX not in logged
          and SUFFIX not in logged and DIGEST not in logged, logged)

# ---- السياسة كاملة
with Net(body=f"{SUFFIX}:42\r\n") as net:
    check("policy: breached password is refused with its own code", policy_code(PASSWORD) == "password_pwned")
    check("policy: message is Arabic and does not echo the password",
          "تسريبات" in InvalidInput("password_pwned").message() and PASSWORD not in InvalidInput("password_pwned").message())
with Net(body=f"{SUFFIX}:42\r\n") as net:
    check("policy: local rules run first - no network call for a short password",
          policy_code("short") == "password_too_short" and net.calls == [])
    check("policy: no network call for a locally common password",
          policy_code("password1234567") == "password_common" and net.calls == [])
with Net(body=f"{OTHER}:1\r\n") as net:
    check("policy: clean password passes", policy_code(PASSWORD) is None and len(net.calls) == 1)
saved = settings.password_pwned_check
settings.password_pwned_check = False
try:
    with Net(body=f"{SUFFIX}:42\r\n") as net:
        check("PASSWORD_PWNED_CHECK=false: no call, password accepted", policy_code(PASSWORD) is None and net.calls == [])
finally:
    settings.password_pwned_check = saved

print(f"\nALL_PASS {all(results)} ({sum(results)}/{len(results)})")
sys.exit(0 if all(results) else 1)
