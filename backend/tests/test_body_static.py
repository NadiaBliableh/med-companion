"""اختبارات ملفات مستكشف الجسم الثابتة على /body (تاب «الجسم» في التطبيق).

لا قاعدة بيانات ولا شبكة: نفس طلب الـASGI المباشر المستعمل في test_heart_static.py.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_body_static.py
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
BODY_DIR = REPO / "mobile" / "web" / "body_explorer"

_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if (extra != "" and not cond) else "")
    return bool(cond)


def test_page():
    for path in ("/body/index.html", "/body/"):
        status, h, size = _request(path)
        check(f"{path}: 200", status == 200, status)
        check(f"{path}: text/html", h.get("content-type", "").startswith("text/html"),
              h.get("content-type"))
        check(f"{path}: revalidated (no-cache)", h.get("cache-control") == "no-cache",
              h.get("cache-control"))
        check(f"{path}: full body", size == (BODY_DIR / "index.html").stat().st_size, size)


def test_script_and_data():
    status, h, _ = _request("/body/body-explorer.js")
    check("viewer script: 200 javascript",
          status == 200 and h.get("content-type", "").startswith("text/javascript"),
          (status, h.get("content-type")))
    for name in ("body-index.json", "definitions.json", "topics.json", "cases.json"):
        status, h, size = _request(f"/body/{name}")
        check(f"{name}: 200 json",
              status == 200 and h.get("content-type", "").startswith("application/json"),
              (status, h.get("content-type")))
        check(f"{name}: revalidated (no-cache)", h.get("cache-control") == "no-cache",
              h.get("cache-control"))
        check(f"{name}: full body", size == (BODY_DIR / name).stat().st_size, size)


def test_every_model():
    """كل جهاز (sys) في الفهرس له ملف .glb يُقدَّم بالنوع والتخزين الصحيحين."""
    index = json.loads((BODY_DIR / "body-index.json").read_text(encoding="utf-8"))
    names = sorted({("f-" if x.get("body") == "f" else "") + x["sys"] + ".glb"
                    for x in index if x.get("kind") != "omit"})
    on_disk = sorted(p.name for p in (BODY_DIR / "models").glob("*.glb"))
    check("every system in the index has a model file", set(names) <= set(on_disk),
          sorted(set(names) - set(on_disk)))
    for name in on_disk:
        status, h, size = _request(f"/body/models/{name}")
        check(f"model {name}: 200 model/gltf-binary, cached one day, full body",
              status == 200 and h.get("content-type") == "model/gltf-binary"
              and h.get("cache-control") == "public, max-age=86400"
              and size == (BODY_DIR / "models" / name).stat().st_size,
              (status, h.get("content-type"), h.get("cache-control"), size))

    status, h, _ = _request("/body/models/heart.glb")
    check("model: has ETag", bool(h.get("etag")))
    status2, _, size2 = _request("/body/models/heart.glb",
                                 headers={"If-None-Match": h.get("etag", "")})
    check("model: 304 on matching ETag", status2 == 304 and size2 == 0, (status2, size2))


def test_no_cdn_and_no_source():
    page = (BODY_DIR / "index.html").read_text(encoding="utf-8")
    refs = re.findall(r'<script[^>]*\ssrc="([^"]+)"', page)
    check("page loads only its own script", refs == ["body-explorer.js"], refs)
    status, _, _ = _request("/body/source/main.js")
    check("build source is not published", status == 404, status)


def test_read_only_and_contained():
    status, _, _ = _request("/body/models/heart.glb", method="POST")
    check("POST is refused (read-only)", status == 405, status)
    status, _, _ = _request("/body/models/missing-file.glb")
    check("missing file: 404", status == 404, status)
    status, _, _ = _request("/body/../backend/.env")
    check("path traversal: not served", status in (400, 404), status)
    status, _, _ = _request("/body/%2e%2e/%2e%2e/backend/.env")
    check("encoded traversal: not served", status in (400, 404), status)


def test_docker_carries_the_folder():
    """.dockerignore قائمة سماح: بلا هذين السطرين يكون /body غائبًا في الإنتاج فقط."""
    docker = (REPO / "backend" / "Dockerfile").read_text(encoding="utf-8")
    ignore = (REPO / ".dockerignore").read_text(encoding="utf-8").splitlines()
    check("Dockerfile copies body_explorer",
          "COPY --chown=app:app mobile/web/body_explorer ./body" in docker)
    check("Dockerfile sets BODY_DIR", "BODY_DIR=/app/body" in docker)
    check(".dockerignore allows body_explorer", "!mobile/web/body_explorer/**" in ignore)


def test_other_routes_unchanged():
    for path in ("/health", "/station/index.html", "/heart/heart-natural-separated.html"):
        status, _, _ = _request(path)
        check(f"{path} still served", status == 200, status)


def run():
    test_page()
    test_script_and_data()
    test_every_model()
    test_no_cdn_and_no_source()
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
