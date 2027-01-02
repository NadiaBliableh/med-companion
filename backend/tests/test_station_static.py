"""Static files of the patient station on /station: same cache rule as /heart, /body,
/journey, /lab and /lab-sounds.

Pages and scripts answer `Cache-Control: no-cache` with an ETag, so the browser asks
again on every open (304 when nothing changed) and an old index.html is never used with
a new .mjs after a deploy. Models (.glb) are kept for one day.

No database and no network: the ASGI app is called directly (no httpx in the venv), the
same way as tests/test_heart_static.py.

Run:
    .\\.venv\\Scripts\\python.exe tests\\test_station_static.py
"""

import asyncio
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import BASE_DIR  # noqa: E402
from app.main import app  # noqa: E402

STATION_DIR = BASE_DIR.parent / "mobile" / "web" / "patient_station"
REQUEST_TIMEOUT_S = 10

_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if (extra != "" and not cond) else "")
    return bool(cond)


def _request(path, method="GET", headers=None):
    """One ASGI request. Returns (status, lower-case headers, body size)."""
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
            # The request once, then wait for the end of the response (a receive that
            # never waits makes Starlette's FileResponse spin: see test_heart_static).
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

    asyncio.run(asyncio.wait_for(_one(), timeout=REQUEST_TIMEOUT_S))
    return out["status"], out["headers"], out["size"]


def _revalidated(path, kind):
    status, h, size = _request(path)
    check(f"{path}: 200", status == 200, status)
    check(f"{path}: {kind}", h.get("content-type", "").startswith(kind),
          h.get("content-type"))
    check(f"{path}: Cache-Control no-cache", h.get("cache-control") == "no-cache",
          h.get("cache-control"))
    check(f"{path}: has an ETag", bool(h.get("etag")), h)
    check(f"{path}: full body",
          size == (STATION_DIR / path[len("/station/"):]).stat().st_size, size)
    status2, h2, size2 = _request(path, headers={"If-None-Match": h.get("etag", "")})
    check(f"{path}: 304 on the same ETag, no body", status2 == 304 and size2 == 0,
          (status2, size2))
    check(f"{path}: the 304 keeps no-cache", h2.get("cache-control") in ("no-cache", None),
          h2.get("cache-control"))


def test_page_and_scripts_are_revalidated():
    _revalidated("/station/index.html", "text/html")
    _revalidated("/station/lib/talk-control.mjs", "text/javascript")
    _revalidated("/station/lib/api-base.mjs", "text/javascript")


def test_every_module_of_the_page_has_the_header():
    """Every lib/*.mjs the page can load: none is left with the browser's own guess."""
    names = sorted(p.name for p in (STATION_DIR / "lib").glob("*.mjs"))
    check("the station has script modules", len(names) >= 10, len(names))
    bad = []
    for name in names:
        status, h, _ = _request(f"/station/lib/{name}")
        if status != 200 or h.get("cache-control") != "no-cache" or not h.get("etag"):
            bad.append((name, status, h.get("cache-control")))
    check("every lib/*.mjs: 200, no-cache, ETag", bad == [], bad)


def test_folder_address_serves_the_page():
    status, h, _ = _request("/station/")
    check("/station/ serves index.html", status == 200
          and h.get("content-type", "").startswith("text/html"), (status, h))
    check("/station/: no-cache", h.get("cache-control") == "no-cache",
          h.get("cache-control"))


def test_models_are_kept_one_day():
    models = sorted(STATION_DIR.rglob("*.glb"))
    if not models:
        # Binary models are not always in a working copy: say so, do not pass silently.
        check("a .glb model exists under patient_station (needed for this check)", False,
              "no .glb file found")
        return
    rel = models[0].relative_to(STATION_DIR).as_posix()
    status, h, _ = _request(f"/station/{rel}")
    check(f"model {rel}: 200", status == 200, status)
    check(f"model {rel}: kept one day", h.get("cache-control") == "public, max-age=86400",
          h.get("cache-control"))


def test_read_only_and_contained():
    status, _, _ = _request("/station/index.html", method="POST")
    check("POST is refused (read-only)", status == 405, status)
    status, _, _ = _request("/station/missing-file.mjs")
    check("missing file: 404", status == 404, status)
    status, _, _ = _request("/station/../backend/.env")
    check("path traversal: not served", status in (400, 404), status)
    status, _, _ = _request("/station/%2e%2e/%2e%2e/backend/.env")
    check("encoded traversal: not served", status in (400, 404), status)


def test_api_routes_keep_priority():
    status, h, _ = _request("/health")
    check("/health still JSON",
          status == 200 and h.get("content-type", "").startswith("application/json"), status)
    status, h, _ = _request("/heart/heart-natural-separated.html")
    check("/heart still served with no-cache",
          status == 200 and h.get("cache-control") == "no-cache", (status, h.get("cache-control")))


def run():
    test_page_and_scripts_are_revalidated()
    test_every_module_of_the_page_has_the_header()
    test_folder_address_serves_the_page()
    test_models_are_kept_one_day()
    test_read_only_and_contained()
    test_api_routes_keep_priority()
    failed = [label for ok, label in _results if not ok]
    print(f"\n{len(_results) - len(failed)}/{len(_results)} passed")
    if failed:
        print("FAILED:", *failed, sep="\n  ")
        sys.exit(1)


if __name__ == "__main__":
    run()
