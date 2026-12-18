"""اختيار مادة الدرس التي تُرسَل مع السؤال (grounding).

* الدروس المؤهّلة: منشورة، ولها lesson_key (عمود ثابت، migration 015)، ولها بلوكات
  نصّية. لا أرقام id ثابتة في الكود: الـid يختلف بين القواعد، والمفتاح لا.
* إن أرسل التطبيق lesson_key (الطالب داخل درس) ⇒ هذا الدرس وحده.
  وإلا ⇒ الدرس الأقرب للسؤال، وإن لم يقترب أي درس ⇒ بلا درس.
* من الدرس المختار تُرسَل الأقسام الأقرب للسؤال فقط (حدّ أعلى للطول)، لا الدرس
  كله ولا كل الدروس. سؤال عام بلا كلمات مطابقة داخل درس مفتوح ⇒ أول أقسامه.
* المطابقة لفظية بسيطة (كلمات + وزن IDF)، والكلمات العربية تُقابَل بمصطلحات
  إنجليزية (نص البلوكات إنجليزي). حتمية وقابلة للاختبار؛ ليست embeddings.
"""

import math
import re
from dataclasses import dataclass, field

from app.ai_tutor.safety import normalize

MAX_SECTIONS = 4
MAX_SECTION_CHARS = 1500
MAX_TOTAL_CHARS = 6000

_STOP = {
    "the", "and", "for", "with", "what", "why", "how", "does", "did", "are", "was", "were",
    "is", "of", "to", "in", "on", "a", "an", "it", "its", "this", "that", "these", "those",
    "can", "could", "would", "should", "you", "your", "me", "my", "i", "we", "our", "do",
    "explain", "tell", "about", "between", "difference", "which", "when", "where", "who",
    "please", "simple", "simply", "words", "mean", "means", "meaning", "lesson", "quiz",
    "question", "questions", "help", "understand", "role", "function", "work", "works",
    "from", "into", "through", "during", "after", "before", "than", "then", "there",
}
_KEEP_SHORT = {"sa", "av", "s1", "s2", "ecg", "ekg", "qrs", "his", "lv", "rv", "la", "ra",
               "edv", "esv", "ef", "co", "sv"}
# تقارب مشتقّات إنجليزية لها جذر مختلف في أول 5 حروف.
_FOLD = {"atrium": "atria", "atrial": "atria", "aortic": "aorta", "venous": "vein",
         "veins": "vein", "venae": "vena", "cavae": "cava", "arteries": "arter",
         "arterial": "arter", "artery": "arter", "lungs": "lung", "pulmonic": "pulmo",
         "beats": "beat", "heartbeat": "beat"}

# كلمة عربية (بعد normalize وحذف "ال"/حروف الجر) ⇒ مصطلحات إنجليزية.
# المطابقة بالاحتواء، فـ"البطينين" و"بطيني" يقابلان "بطين".
_AR_TERMS = [
    ("صمام", "valve"), ("صمامات", "valve"), ("تاجي", "mitral"), ("ثلاثي شرف", "tricuspid"),
    ("ثلاثي", "tricuspid"), ("ابهر", "aorta"), ("اورطي", "aorta"), ("رئوي", "pulmonary"),
    ("رئه", "lung"), ("رئة", "lung"), ("رئتين", "lung"), ("اذين", "atria"), ("بطين", "ventricle"),
    ("حجر", "chamber"), ("وريد", "vein"), ("اورده", "vein"), ("اوردة", "vein"), ("اجوف", "cava"),
    ("شريان", "arter"), ("شرايين", "arter"), ("جذع", "trunk"), ("دوره", "cycle"), ("دورة", "cycle"),
    ("انقباض", "systole"), ("انقباض", "contraction"), ("انبساط", "diastole"), ("ارتخاء", "relaxation"),
    ("امتلاء", "filling"), ("قذف", "ejection"), ("ضخ", "ejection"), ("حجم", "volume"),
    ("ضغط", "pressure"), ("متساوي حجم", "isovolumetric"), ("توصيل", "conduction"),
    ("كهرب", "electrical"), ("عقده", "node"), ("عقدة", "node"), ("جيبيه", "sa"), ("جيبية", "sa"),
    ("اذينيه بطيني", "av"), ("اذينية بطينية", "av"), ("هس", "his"), ("بوركنجي", "purkinje"), ("حزمه", "bundle"),
    ("حزمة", "bundle"), ("فرع", "branch"), ("تخطيط", "ecg"), ("موجه", "wave"), ("موجة", "wave"),
    ("صوت", "sound"), ("اصوات", "sound"), ("دم", "blood"), ("تدفق", "flow"), ("جريان", "flow"),
    ("اكسج", "oxygen"), ("دوران", "circulation"), ("جهازي", "systemic"), ("قلب", "heart"),
    ("نبض", "beat"), ("معدل", "rate"), ("نتاج", "output"), ("ضربه", "stroke"), ("كسر قذف", "fraction"),
    ("حاجز", "septum"), ("قمه", "apex"), ("قمة", "apex"), ("جدار", "wall"), ("عضله", "muscle"),
    ("عضلة", "muscle"), ("هلالي", "semilunar"), ("شرفات", "leaflet"), ("وريقات", "leaflet"),
]
_AR_PREFIXES = ("وبال", "فال", "بال", "كال", "لل", "وال", "ال", "و", "ب", "ل")


@dataclass
class Grounding:
    lesson: dict | None = None            # {"key", "title", "title_ar"} أو None
    sections: list = field(default_factory=list)   # [{"block_key","section","title","text"}]
    sources: list = field(default_factory=list)    # [{"title","url"}]
    available_titles: list = field(default_factory=list)

    @property
    def text(self):
        return "\n\n".join(f"[{s['section']}] {s['title']}\n{s['text']}" for s in self.sections)


def _en_stem(word):
    word = _FOLD.get(word, word)
    return word[:5] if len(word) > 5 else word


def terms(text):
    """كلمات السؤال/البلوك ⇒ مجموعة جذور قابلة للمطابقة (إنجليزية)."""
    out = set()
    t = normalize(text)
    for w in re.findall(r"[a-z0-9]+", t):
        if w in _STOP or (len(w) < 3 and w not in _KEEP_SHORT):
            continue
        out.add(_en_stem(w))
    arabic = [_strip_prefix(w) for w in re.findall(r"[ء-ي]+", t)]
    joined = " " + " ".join(arabic) + " "
    for ar, en in _AR_TERMS:
        if " " in ar:
            hit = ar in joined
        elif len(ar) <= 2:          # "دم"، "ضخ"، "هس": كلمة كاملة فقط (لا "مقدمة")
            hit = ar in arabic
        else:
            hit = any(ar in w for w in arabic)
        if hit:
            out.add(_en_stem(en))
    return out


def _strip_prefix(word):
    for p in _AR_PREFIXES:
        if word.startswith(p) and len(word) - len(p) >= 2:
            return word[len(p):]
    return word


def _load(connection, lesson_key):
    return connection.execute(
        """
        SELECT l.id AS lesson_id, l.lesson_key, l.title_en, l.title_ar, l.display_order,
               b.block_key, COALESCE(b.section, 'general') AS section,
               COALESCE(b.title, '') AS block_title, b.text_content
        FROM public.lessons l
        JOIN public.lesson_blocks b ON b.lesson_id = l.id
        WHERE l.status = 'published'
          AND l.lesson_key IS NOT NULL
          AND b.block_type = 'text'
          AND NULLIF(BTRIM(b.text_content), '') IS NOT NULL
          AND (%(key)s::text IS NULL OR l.lesson_key = %(key)s)
        ORDER BY l.display_order, l.id, b.display_order, b.id;
        """,
        {"key": lesson_key},
    ).fetchall()


def _available_titles(connection):
    rows = connection.execute(
        """
        SELECT l.title_en FROM public.lessons l
        WHERE l.status = 'published' AND l.lesson_key IS NOT NULL
          AND EXISTS (SELECT 1 FROM public.lesson_blocks b WHERE b.lesson_id = l.id)
        ORDER BY l.display_order, l.id;
        """).fetchall()
    return [r["title_en"] for r in rows]


def _sources(connection, lesson_id):
    rows = connection.execute(
        """
        SELECT sd.title, COALESCE(sd.source_url, '') AS url
        FROM public.lesson_sources ls
        JOIN public.source_documents sd ON sd.id = ls.source_document_id
        WHERE ls.lesson_id = %s
        ORDER BY ls.id;
        """, (lesson_id,)).fetchall()
    return [{"title": r["title"], "url": r["url"]} for r in rows]


class LessonNotFound(Exception):
    """lesson_key غير معروف أو درسه غير منشور/بلا محتوى."""


def select(connection, question, lesson_key=None):
    """⇒ Grounding. LessonNotFound إن أُرسل lesson_key لا يطابق درسًا مؤهّلًا."""
    rows = _load(connection, lesson_key)
    available = _available_titles(connection)
    if not rows:
        if lesson_key is not None:
            raise LessonNotFound(lesson_key)
        return Grounding(available_titles=available)

    q = terms(question)
    blocks = []
    for r in rows:
        bt = terms(f"{r['block_title']} {r['text_content']}")
        blocks.append((r, bt))
    n = len(blocks)
    df = {}
    for _, bt in blocks:
        for t in bt:
            df[t] = df.get(t, 0) + 1

    def score(bt):
        return sum(math.log(1 + n / df[t]) for t in q & bt)

    scored = [(score(bt), i, r) for i, (r, bt) in enumerate(blocks)]

    # الدرس: المفتوح إن أُرسل، وإلا الأعلى مجموعًا (أفضل 3 أقسام + عنوانه).
    by_lesson = {}
    for s, i, r in scored:
        by_lesson.setdefault(r["lesson_key"], []).append((s, i, r))
    if lesson_key is not None:
        chosen = lesson_key
    else:
        def lesson_score(key):
            items = by_lesson[key]
            first = items[0][2]
            title_bonus = 2.0 * len(q & terms(f"{first['title_en']} {first['title_ar']}"))
            return sum(sorted((s for s, _, _ in items), reverse=True)[:3]) + title_bonus
        best = max(by_lesson, key=lesson_score)
        if lesson_score(best) <= 0:
            return Grounding(available_titles=available)
        chosen = best

    items = by_lesson[chosen]
    relevant = sorted((x for x in items if x[0] > 0), key=lambda x: (-x[0], x[1]))[:MAX_SECTIONS]
    if not relevant:            # سؤال عام داخل درس مفتوح ⇒ أقسامه الأولى بالترتيب
        relevant = items[:MAX_SECTIONS]
    relevant.sort(key=lambda x: x[1])   # بترتيب الدرس

    sections, total = [], 0
    for _, _, r in relevant:
        text = r["text_content"].strip()[:MAX_SECTION_CHARS]
        if total + len(text) > MAX_TOTAL_CHARS:
            break
        total += len(text)
        sections.append({"block_key": r["block_key"], "section": r["section"],
                         "title": r["block_title"], "text": text})

    first = items[0][2]
    return Grounding(
        lesson={"key": first["lesson_key"], "title": first["title_en"], "title_ar": first["title_ar"]},
        sections=sections,
        sources=_sources(connection, first["lesson_id"]),
        available_titles=available,
    )
