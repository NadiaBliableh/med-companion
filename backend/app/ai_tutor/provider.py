"""مزوّد الـLLM للمدرّس: OpenAI أو Groq (TUTOR_PROVIDER)، بنفس واجهة chat completions.

* المفتاح من الإعدادات/‎.env فقط: OPENAI_API_KEY أو GROQ_API_KEY. لا يُطبَع ولا يُسجَّل.
* الموديل لكل مزوّد: TUTOR_OPENAI_MODEL (gpt-4o-mini) أو TUTOR_GROQ_MODEL.
* خطّ الشبكة الوحيد هو ‎_post_json‎ (الاختبارات تستبدله، فلا اتصال حقيقي).
* ردّ المزوّد عند الخطأ لا يُمرَّر للطالب ولا يُسجَّل (قد يحوي تفاصيل حساب)؛ يُسجَّل
  رمز HTTP فقط.
"""

import json
import logging
import urllib.error
import urllib.request

from app.config import settings

log = logging.getLogger(__name__)

OPENAI_URL = "https://api.openai.com/v1/chat/completions"
GROQ_URL = "https://api.groq.com/openai/v1/chat/completions"
MAX_COMPLETION_TOKENS = 1200
MAX_ANSWER_CHARS = 12000


class TutorNotConfigured(Exception):
    """لا مفتاح للمزوّد المختار ⇒ 503."""


class TutorProviderError(Exception):
    """تعذّر الاتصال أو ردّ غير صالح ⇒ 502."""


def current():
    """⇒ (provider, url, key, model, env_name) حسب TUTOR_PROVIDER."""
    if settings.tutor_provider == "groq":
        return ("groq", GROQ_URL, settings.groq_api_key, settings.tutor_groq_model, "GROQ_API_KEY")
    return ("openai", OPENAI_URL, settings.openai_api_key, settings.tutor_openai_model,
            "OPENAI_API_KEY")


def _post_json(url, key, body, timeout):
    req = urllib.request.Request(
        url,
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Authorization": "Bearer " + key,
            "Content-Type": "application/json",
            # نفس ترويسة osce/service.py (بعض البوابات ترفض User-Agent بايثون الافتراضي).
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read())


def build_body(provider, model, messages):
    body = {"model": model, "messages": messages,
            "max_completion_tokens": MAX_COMPLETION_TOKENS}
    if provider == "openai":
        body["temperature"] = 0.3
        body["store"] = False                 # لا يحفظ OpenAI المحادثة
    elif model.startswith("openai/gpt-oss"):
        body["reasoning_effort"] = "low"      # موديلات reasoning على Groq
    return body


def complete(messages):
    """messages بصيغة chat completions ⇒ نص الإجابة."""
    provider, url, key, model, env_name = current()
    if key is None or not key.get_secret_value().strip():
        log.warning("ai tutor: %s is not set (TUTOR_PROVIDER=%s)", env_name, provider)
        raise TutorNotConfigured(env_name)
    try:
        out = _post_json(url, key.get_secret_value(), build_body(provider, model, messages),
                         settings.tutor_timeout_seconds)
        text = out["choices"][0]["message"]["content"] or ""
    except urllib.error.HTTPError as exc:
        log.warning("ai tutor: %s HTTP %s", provider, exc.code)
        raise TutorProviderError(f"http {exc.code}") from None
    except (urllib.error.URLError, TimeoutError, OSError, KeyError, IndexError,
            TypeError, ValueError) as exc:
        log.warning("ai tutor: %s failed: %s", provider, type(exc).__name__)
        raise TutorProviderError(type(exc).__name__) from None
    if not isinstance(text, str):
        raise TutorProviderError("invalid answer")
    text = text.strip()
    if not text:
        raise TutorProviderError("empty answer")
    return text[:MAX_ANSWER_CHARS]
