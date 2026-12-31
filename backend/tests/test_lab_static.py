"""اختبارات صفحة المختبر التفاعلي الثابتة على /lab.

لا قاعدة بيانات ولا شبكة: نفس طلب الـASGI المباشر المستعمل في test_heart_static.py.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_lab_static.py
"""

import json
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
from test_heart_static import _request  # noqa: E402

REPO = BASE_DIR.parent
LAB_DIR = REPO / "mobile" / "web" / "break_it_lab"

_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if (extra != "" and not cond) else "")
    return bool(cond)


def test_files():
    for path, name, kind in (
        ("/lab/", "index.html", "text/html"),
        ("/lab/index.html", "index.html", "text/html"),
        ("/lab/lab.js", "lab.js", "text/javascript"),
        ("/lab/conduction.json", "conduction.json", "application/json"),
        ("/lab/ecg-basics.json", "ecg-basics.json", "application/json"),
    ):
        status, h, size = _request(path)
        check(f"{path}: 200 {kind}",
              status == 200 and h.get("content-type", "").startswith(kind),
              (status, h.get("content-type")))
        check(f"{path}: revalidated (no-cache), with ETag",
              h.get("cache-control") == "no-cache" and bool(h.get("etag")),
              (h.get("cache-control"), h.get("etag")))
        check(f"{path}: full body", size == (LAB_DIR / name).stat().st_size, size)
        status2, _, size2 = _request(path, headers={"If-None-Match": h.get("etag", "")})
        check(f"{path}: 304 on matching ETag", status2 == 304 and size2 == 0, (status2, size2))


def test_every_catalog_lesson_is_served():
    """درس في فهرس التطبيق بلا ملف هنا يفتح رسالة خطأ في الإنتاج فقط."""
    catalog = json.loads((REPO / "mobile" / "assets" / "labs" / "catalog.json").read_text(encoding="utf-8"))
    # مجلد الدرس يحدّد صفحته: مختبر التوصيل على /lab، مختبر أصوات القلب على /lab-sounds.
    routes = {"break_it_lab": "/lab", "heart_sounds_lab": "/lab-sounds"}
    for lesson in catalog["lessons"]:
        folder, name = lesson["asset"].rsplit("/", 2)[-2:]
        route = routes.get(folder)
        if not check(f"{lesson['id']}: known lab folder", route is not None, folder):
            continue
        status, _, _ = _request(f"{route}/{name}")
        check(f"{lesson['id']}: {route}/{name} served", status == 200, status)


def test_no_cdn():
    page = (LAB_DIR / "index.html").read_text(encoding="utf-8")
    refs = re.findall(r'<script[^>]*\ssrc="([^"]+)"', page)
    check("page loads only its own script", refs == ["lab.js"], refs)
    check("page has no external address", "http://" not in page and "https://" not in page)


def test_read_only_and_contained():
    status, _, _ = _request("/lab/conduction.json", method="POST")
    check("POST is refused (read-only)", status == 405, status)
    status, _, _ = _request("/lab/missing-file.js")
    check("missing file: 404", status == 404, status)
    for path in ("/lab/../backend/.env", "/lab/%2e%2e/%2e%2e/backend/.env"):
        status, _, _ = _request(path)
        check(f"traversal not served: {path}", status in (400, 404), status)


def test_docker_carries_the_folder():
    """.dockerignore قائمة سماح: بلا هذين السطرين تغيب الصفحة في الإنتاج فقط."""
    docker = (REPO / "backend" / "Dockerfile").read_text(encoding="utf-8")
    ignore = (REPO / ".dockerignore").read_text(encoding="utf-8").splitlines()
    check("Dockerfile copies break_it_lab",
          "COPY --chown=app:app mobile/web/break_it_lab ./lab" in docker)
    check("Dockerfile sets LAB_DIR", "LAB_DIR=/app/lab" in docker)
    check(".dockerignore allows break_it_lab", "!mobile/web/break_it_lab/**" in ignore)


def test_other_routes_unchanged():
    for path in ("/health", "/station/index.html", "/heart/heart-natural-separated.html",
                 "/body/index.html", "/journey/index.html", "/lab-sounds/index.html"):
        status, _, _ = _request(path)
        check(f"{path} still served", status == 200, status)


def run():
    test_files()
    test_every_catalog_lesson_is_served()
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
