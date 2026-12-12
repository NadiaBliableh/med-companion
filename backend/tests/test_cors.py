"""CORS regression coverage that does not require the database or httpx."""

import asyncio
import json

from app.main import app


def asgi_request(method, path, headers, body=b""):
    sent = []
    request_sent = False

    async def receive():
        nonlocal request_sent
        if request_sent:
            return {"type": "http.disconnect"}
        request_sent = True
        return {"type": "http.request", "body": body, "more_body": False}

    async def send(message):
        sent.append(message)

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
        "headers": [(key.lower().encode(), value.encode()) for key, value in headers.items()],
        "client": ("127.0.0.1", 12345),
        "server": ("127.0.0.1", 8001),
    }
    asyncio.run(app(scope, receive, send))
    start = next(message for message in sent if message["type"] == "http.response.start")
    return start["status"], dict(start["headers"])


def test_login_preflight_allows_local_flutter_web_origin():
    status, headers = asgi_request(
        "OPTIONS",
        "/auth/login",
        {
            "Origin": "http://localhost:55546",
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "content-type",
        },
    )

    assert status == 200
    assert headers[b"access-control-allow-origin"] == b"http://localhost:55546"
    assert b"POST" in headers[b"access-control-allow-methods"]
    assert b"content-type" in headers[b"access-control-allow-headers"].lower()


def test_authenticated_students_preflight_allows_authorization():
    status, headers = asgi_request(
        "OPTIONS",
        "/students/me",
        {
            "Origin": "http://127.0.0.1:55546",
            "Access-Control-Request-Method": "GET",
            "Access-Control-Request-Headers": "authorization",
        },
    )

    assert status == 200
    assert headers[b"access-control-allow-origin"] == b"http://127.0.0.1:55546"
    assert b"authorization" in headers[b"access-control-allow-headers"].lower()
    assert b"GET" in headers[b"access-control-allow-methods"]


def test_login_validation_response_has_cors_and_external_origins_are_rejected():
    status, headers = asgi_request(
        "POST",
        "/auth/login",
        {"Origin": "http://localhost:55546", "Content-Type": "application/json"},
        json.dumps({}).encode(),
    )
    assert status == 422
    assert headers[b"access-control-allow-origin"] == b"http://localhost:55546"

    status, headers = asgi_request(
        "OPTIONS",
        "/auth/login",
        {
            "Origin": "https://attacker.example",
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "content-type",
        },
    )
    assert status == 400
    assert b"access-control-allow-origin" not in headers
