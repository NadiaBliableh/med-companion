"""اختبارات ملفات مستكشف القلب الثابتة على /heart (يفتحها التطبيق داخل WebView).

لا قاعدة بيانات ولا شبكة: تطبيق الـASGI يُستدعى مباشرة (لا httpx في الـvenv).

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_heart_static.py
"""

import asyncio
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import BASE_DIR  # noqa: E402
from app.main import app  # noqa: E402

HEART_DIR = BASE_DIR.parent / "mobile" / "web" / "heart_explorer"
REQUEST_TIMEOUT_S = 10

_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if (extra != "" and not cond) else "")
    return bool(cond)


def _request(path, method="GET", headers=None):
    """طلب ASGI واحد. يرجع (status, headers dict بأحرف صغيرة, طول الجسم)."""
    raw_headers = [(b"host", b"testserver")]
    for k, v in (headers or {}).items():
        raw_headers.append((k.lower().encode(), v.encode()))
    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method,
        "scheme": "http",
        "path": path,
        "raw_path": path.encode(),
        "query_string": b"",
        "root_path": "",
        "headers": raw_headers,
        "client": ("127.0.0.1", 50000),
        "server": ("testserver", 80),
    }
    out = {"status": None, "headers": {}, "size": 0}

    async def _one():
        done = asyncio.Event()
        sent_request = False

        async def receive():
            # Starlette FileResponse يقرأ receive() في حلقة حتى http.disconnect.
            # receive لا تنتظر شيئًا ⇒ حلقة لا تتخلّى عن الـevent loop ⇒ تعليق
            # (سبب تعليق النسخة السابقة). الطلب مرة واحدة، ثم ننتظر نهاية الرد.
            nonlocal sent_request
            if not sent_request:
                sent_request = True
                return {"type": "http.request", "body": b"", "more_body": False}
            await done.wait()
            return {"type": "http.disconnect"}

        async def send(message):
            if message["type"] == "http.response.start":
                out["status"] = message["status"]
                out["headers"] = {k.decode().lower(): v.decode()
                                  for k, v in message.get("headers", [])}
            elif message["type"] == "http.response.body":
                out["size"] += len(message.get("body", b""))
                if not message.get("more_body", False):
                    done.set()

        await app(scope, receive, send)

    # حدّ صلب لكل طلب: لا تعليق أبدًا حتى لو تغيّر سلوك Starlette.
    asyncio.run(asyncio.wait_for(_one(), timeout=REQUEST_TIMEOUT_S))
    return out["status"], out["headers"], out["size"]


def test_viewer_page():
    status, h, size = _request("/heart/heart-natural-separated.html")
    check("viewer page: 200", status == 200, status)
    check("viewer page: text/html", h.get("content-type", "").startswith("text/html"),
          h.get("content-type"))
    check("viewer page: revalidated (no-cache)", h.get("cache-control") == "no-cache",
          h.get("cache-control"))
    check("viewer page: full body",
          size == (HEART_DIR / "heart-natural-separated.html").stat().st_size, size)


def test_model():
    status, h, size = _request("/heart/heart-natural.glb")
    check("model: 200", status == 200, status)
    check("model: model/gltf-binary", h.get("content-type") == "model/gltf-binary",
          h.get("content-type"))
    check("model: cached one day", h.get("cache-control") == "public, max-age=86400",
          h.get("cache-control"))
    check("model: full body", size == (HEART_DIR / "heart-natural.glb").stat().st_size, size)
    check("model: has ETag", bool(h.get("etag")))

    # إعادة التحقق: نفس الـETag ⇒ 304 بلا جسم.
    status2, h2, size2 = _request("/heart/heart-natural.glb",
                                  headers={"If-None-Match": h.get("etag", "")})
    check("model: 304 on matching ETag", status2 == 304 and size2 == 0, (status2, size2))


def test_cutaway_and_scripts():
    status, h, _ = _request("/heart/chamber-cutaway.html")
    check("cutaway page: 200 html",
          status == 200 and h.get("content-type", "").startswith("text/html"), (status, h))
    for name in ("chamber-cutaway.js", "valve-leaflet-motion.js", "cardiac-cycle-motion.js"):
        status, h, _ = _request(f"/heart/{name}")
        check(f"{name}: 200 javascript",
              status == 200 and h.get("content-type", "").startswith("text/javascript"),
              (status, h.get("content-type")))


def test_every_local_asset_resolves():
    """كل ملف محلّي تشير له صفحتا التطبيق موجود تحت /heart/ (لا مسار خارج المجلّد)."""
    refs = set()
    for page in ("heart-natural-separated.html", "chamber-cutaway.html"):
        text = (HEART_DIR / page).read_text(encoding="utf-8")
        refs.update(re.findall(r'<script[^>]*\ssrc="([^"]+)"', text))
        refs.update(re.findall(r'gltf-model="url\(([^)]+)\)"', text))
    cutaway_js = (HEART_DIR / "chamber-cutaway.js").read_text(encoding="utf-8")
    refs.update(m.split("?")[0] for m in re.findall(r"\.src = '([^']+)'", cutaway_js))
    local = sorted(r for r in refs if not re.match(r"^(?:[a-z]+:)?//", r))
    check("pages reference local assets", len(local) >= 4, local)
    check("heart-natural.glb is referenced", "heart-natural.glb" in local, local)
    for ref in local:
        check(f"asset path stays inside /heart/: {ref}",
              not ref.startswith("/") and ".." not in ref, ref)
        status, _, _ = _request(f"/heart/{ref}")
        check(f"asset resolves: /heart/{ref}", status == 200, status)


def test_read_only_and_contained():
    status, _, _ = _request("/heart/heart-natural.glb", method="POST")
    check("POST is refused (read-only)", status == 405, status)
    status, _, _ = _request("/heart/missing-file.glb")
    check("missing file: 404", status == 404, status)
    status, _, _ = _request("/heart/../backend/.env")
    check("path traversal: not served", status in (400, 404), status)
    status, _, _ = _request("/heart/%2e%2e/%2e%2e/backend/.env")
    check("encoded traversal: not served", status in (400, 404), status)


def test_api_routes_keep_priority():
    status, h, _ = _request("/health")
    check("/health still JSON",
          status == 200 and h.get("content-type", "").startswith("application/json"), status)
    status, h, _ = _request("/station/index.html")
    check("/station still served", status == 200, status)


def run():
    test_viewer_page()
    test_model()
    test_cutaway_and_scripts()
    test_every_local_asset_resolves()
    test_read_only_and_contained()
    test_api_routes_keep_priority()
    failed = [label for ok, label in _results if not ok]
    print(f"\n{len(_results) - len(failed)}/{len(_results)} passed")
    if failed:
        print("FAILED:", *failed, sep="\n  ")
        sys.exit(1)


if __name__ == "__main__":
    run()
