"""اختبارات صفحة مختبر أصوات القلب الثابتة على /lab-sounds.

لا قاعدة بيانات ولا شبكة: نفس طلب الـASGI المباشر المستعمل في test_lab_static.py.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_lab_sounds_static.py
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
DIR = REPO / "mobile" / "web" / "heart_sounds_lab"

_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if (extra != "" and not cond) else "")
    return bool(cond)


def test_files():
    for path, name, kind in (
        ("/lab-sounds/", "index.html", "text/html"),
        ("/lab-sounds/index.html", "index.html", "text/html"),
        ("/lab-sounds/lab.js", "lab.js", "text/javascript"),
        ("/lab-sounds/scene.js", "scene.js", "text/javascript"),
        ("/lab-sounds/heart-model.js", "heart-model.js", "text/javascript"),
        ("/lab-sounds/heart-audio.js", "heart-audio.js", "text/javascript"),
        ("/lab-sounds/heart-sounds.json", "heart-sounds.json", "application/json"),
        ("/lab-sounds/broken-valve.json", "broken-valve.json", "application/json"),
        ("/lab-sounds/ear-training.json", "ear-training.json", "application/json"),
    ):
        status, h, size = _request(path)
        check(f"{path}: 200 {kind}",
              status == 200 and h.get("content-type", "").startswith(kind),
              (status, h.get("content-type")))
        check(f"{path}: revalidated (no-cache), with ETag",
              h.get("cache-control") == "no-cache" and bool(h.get("etag")),
              (h.get("cache-control"), h.get("etag")))
        check(f"{path}: full body", size == (DIR / name).stat().st_size, size)
        status2, _, size2 = _request(path, headers={"If-None-Match": h.get("etag", "")})
        check(f"{path}: 304 on matching ETag", status2 == 304 and size2 == 0, (status2, size2))


def test_models_come_from_heart_and_body():
    """الصفحة لا تحمل نسخة من النماذج: تقرأ القلب من /heart والصدر من /body."""
    script = (DIR / "lab.js").read_text(encoding="utf-8")
    check("page asks for ../heart/heart-natural.glb", "'../heart/heart-natural.glb'" in script)
    check("page asks for ../body/models/", "'../body/models/'" in script)
    for path in ("/heart/heart-natural.glb", "/body/models/skeleton.glb", "/body/models/skin.glb"):
        status, _, size = _request(path)
        check(f"{path} served", status == 200 and size > 10000, (status, size))
    check("no model copied into the lab folder", not list(DIR.glob("*.glb")))


def test_no_cdn_no_key():
    page = (DIR / "index.html").read_text(encoding="utf-8")
    refs = re.findall(r'<script[^>]*\ssrc="([^"]+)"', page)
    check("page loads only its own script", refs == ["lab.js"], refs)
    check("page has no external address", "http://" not in page and "https://" not in page)
    for name in ("lab.js", "heart-model.js", "heart-audio.js"):
        # اسم فضاء SVG نصّ ثابت يحتاجه createElementNS، وليس عنوانًا يُطلب.
        text = (DIR / name).read_text(encoding="utf-8").replace("http://www.w3.org/2000/svg", "")
        check(f"{name}: no external address, no token",
              "http://" not in text and "https://" not in text and "token" not in text.lower())
    scene = (DIR / "scene.js").read_text(encoding="utf-8")
    check("scene.js fetches nothing from another site",
          not re.search(r"""(fetch|import)\s*\(\s*["']https?://""", scene))


def test_lessons_stay_for_review():
    for name, lesson_id in (("heart-sounds.json", "bs.cvs.heart-sounds-lab"),
                            ("broken-valve.json", "bs.cvs.broken-valve-lab"),
                            ("ear-training.json", "bs.cvs.ear-training")):
        data = json.loads((DIR / name).read_text(encoding="utf-8"))
        check(f"{name}: id and needs_review", data.get("id") == lesson_id and data.get("needs_review") is True,
              (data.get("id"), data.get("needs_review")))


def test_read_only_and_contained():
    status, _, _ = _request("/lab-sounds/heart-sounds.json", method="POST")
    check("POST is refused (read-only)", status == 405, status)
    status, _, _ = _request("/lab-sounds/missing-file.js")
    check("missing file: 404", status == 404, status)
    for path in ("/lab-sounds/../backend/.env", "/lab-sounds/%2e%2e/%2e%2e/backend/.env"):
        status, _, _ = _request(path)
        check(f"traversal not served: {path}", status in (400, 404), status)


def test_docker_carries_the_folder():
    """.dockerignore قائمة سماح: بلا هذه الأسطر تغيب الصفحة في الإنتاج فقط."""
    docker = (REPO / "backend" / "Dockerfile").read_text(encoding="utf-8")
    ignore = (REPO / ".dockerignore").read_text(encoding="utf-8").splitlines()
    check("Dockerfile copies heart_sounds_lab",
          "COPY --chown=app:app mobile/web/heart_sounds_lab ./lab-sounds" in docker)
    check("Dockerfile sets LAB_SOUNDS_DIR", "LAB_SOUNDS_DIR=/app/lab-sounds" in docker)
    check("Dockerfile keeps LAB_DIR", "LAB_DIR=/app/lab \\" in docker)
    check(".dockerignore allows heart_sounds_lab", "!mobile/web/heart_sounds_lab/**" in ignore)


def test_other_routes_unchanged():
    for path in ("/health", "/station/index.html", "/heart/heart-natural-separated.html",
                 "/body/index.html", "/journey/index.html", "/lab/index.html", "/lab/conduction.json"):
        status, _, _ = _request(path)
        check(f"{path} still served", status == 200, status)


def run():
    test_files()
    test_models_come_from_heart_and_body()
    test_no_cdn_no_key()
    test_lessons_stay_for_review()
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
