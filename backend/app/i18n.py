"""لغة الطلب من ترويسة Accept-Language (يرسلها التطبيق حسب لغته الحالية).

لغتان فقط: "ar" و "en". غياب الترويسة أو أي لغة أخرى ⇒ إنجليزي.
"""

from fastapi import Request

DEFAULT_LANGUAGE = "en"


def parse_accept_language(value):
    """'ar', 'ar-PS,ar;q=0.9,en;q=0.8' ⇒ "ar". اللغة ذات أعلى q هي المعتمدة؛
    إن لم تكن العربية (أو كانت الترويسة فارغة/غير مفهومة) ⇒ "en"."""
    best_tag, best_q = None, 0.0
    for part in (value or "")[:200].split(","):
        tag, _, params = part.strip().partition(";")
        tag = tag.strip().lower()
        if not tag:
            continue
        q = 1.0
        params = params.strip().lower()
        if params.startswith("q="):
            try:
                q = float(params[2:])
            except ValueError:
                continue
        if q > best_q:                      # عند التساوي يبقى الأسبق في الترتيب
            best_tag, best_q = tag, q
    if best_tag is not None and best_tag.split("-")[0] == "ar":
        return "ar"
    return DEFAULT_LANGUAGE


def request_language(request: Request):
    """Depends: لغة رسائل الخطأ والإيميلات لهذا الطلب."""
    return parse_accept_language(request.headers.get("accept-language"))
