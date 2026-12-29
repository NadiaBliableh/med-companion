"""اختبارات صفحة «مدينتي» الثابتة على /journey.

لا قاعدة بيانات ولا شبكة: نفس طلب الـASGI المباشر المستعمل في test_heart_static.py.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_journey_static.py
"""

import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import BASE_DIR  # noqa: E402
from app.students.journey_rules import rules_path  # noqa: E402
from test_heart_static import _request  # noqa: E402

REPO = BASE_DIR.parent
JOURNEY_DIR = REPO / "mobile" / "web" / "city_journey"

_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if (extra != "" and not cond) else "")
    return bool(cond)


def test_files():
    for path, name, kind in (
        ("/journey/", "index.html", "text/html"),
        ("/journey/index.html", "index.html", "text/html"),
        ("/journey/journey.js", "journey.js", "text/javascript"),
        ("/journey/three.min.js", "three.min.js", "text/javascript"),
        ("/journey/data.json", "data.json", "application/json"),
    ):
        status, h, size = _request(path)
        check(f"{path}: 200 {kind}",
              status == 200 and h.get("content-type", "").startswith(kind),
              (status, h.get("content-type")))
        check(f"{path}: revalidated (no-cache), with ETag",
              h.get("cache-control") == "no-cache" and bool(h.get("etag")),
              (h.get("cache-control"), h.get("etag")))
        check(f"{path}: full body", size == (JOURNEY_DIR / name).stat().st_size, size)
        status2, _, size2 = _request(path, headers={"If-None-Match": h.get("etag", "")})
        check(f"{path}: 304 on matching ETag", status2 == 304 and size2 == 0, (status2, size2))


def test_same_rules_file():
    check("the page and the API read the same data.json",
          rules_path().resolve() == (JOURNEY_DIR / "data.json").resolve(), rules_path())


def test_no_cdn():
    page = (JOURNEY_DIR / "index.html").read_text(encoding="utf-8")
    refs = re.findall(r'<script[^>]*\ssrc="([^"]+)"', page)
    check("page loads only its own scripts", refs == ["three.min.js", "journey.js"], refs)


def test_read_only_and_contained():
    status, _, _ = _request("/journey/data.json", method="POST")
    check("POST is refused (read-only)", status == 405, status)
    status, _, _ = _request("/journey/missing-file.js")
    check("missing file: 404", status == 404, status)
    for path in ("/journey/../backend/.env", "/journey/%2e%2e/%2e%2e/backend/.env"):
        status, _, _ = _request(path)
        check(f"traversal not served: {path}", status in (400, 404), status)


def test_docker_carries_the_folder():
    """.dockerignore قائمة سماح: بلا هذين السطرين تغيب الصفحة في الإنتاج فقط."""
    docker = (REPO / "backend" / "Dockerfile").read_text(encoding="utf-8")
    ignore = (REPO / ".dockerignore").read_text(encoding="utf-8").splitlines()
    check("Dockerfile copies city_journey",
          "COPY --chown=app:app mobile/web/city_journey ./journey" in docker)
    check("Dockerfile sets JOURNEY_DIR", "JOURNEY_DIR=/app/journey" in docker)
    check(".dockerignore allows city_journey", "!mobile/web/city_journey/**" in ignore)


def test_other_routes_unchanged():
    for path in ("/health", "/station/index.html", "/heart/heart-natural-separated.html",
                 "/body/index.html"):
        status, _, _ = _request(path)
        check(f"{path} still served", status == 200, status)


def run():
    test_files()
    test_same_rules_file()
    test_no_cdn()
    test_read_only_and_contained()
    test_docker_carries_the_folder()
    test_other_routes_unchanged()
    failed = [label for ok, label in _results if not ok]
    print(f"\n{len(_results) - len(failed)}/{len(_results)} passed")
    if failed:
        print("FAILED:", *failed, sep="\n  ")
        sys.exit(1)


if __name__ == "__main__":
    run()
