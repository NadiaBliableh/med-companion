"""Post-Encounter Probe: the examiner's oral questions after the station is submitted.

Formative only. Nothing here feeds the automatic score or the pass mark.

Pure part (no database, tested alone):
    prepare(text)                        -> text ready for matching
    score_answer(answer_text, key_points) -> {"hits", "points_hit", "points_total"}
    is_dont_know(answer_text)            -> the whole answer is "I don't know" (or empty)
    examiner_avatar(...)                 -> the examiner's avatar (never the patient's)

Matching is the submission matcher of the scoring engine, unchanged: every key point
is one submission rule (synonyms | any + and_any | groups + min_groups) evaluated by
scoring._eval_submission on text normalised by scoring._normalize. The only addition
is prepare(): digits written in Arabic become 0-9 and punctuation becomes a space, on
both the answer and the rule words (a spoken answer has no reliable punctuation).

Read helpers at the end take an open connection (used by the report).
"""

from app.osce.scoring import _eval_submission, _normalize

DOMAINS = ("diagnosis", "investigations", "management", "safety")
QUESTION_COUNT = 3
MAX_ANSWER_CHARS = 1500
DEFAULT_SECONDS = 45
MIN_SECONDS, MAX_SECONDS = 15, 180
MIN_WORD_CHARS = 3            # shortest word a key point may match (letters and digits)
DEFAULT_EXAMINER = {"male": "female_mid", "female": "male_mid"}
FALLBACK_EXAMINER = "female_mid"

_DIGITS = {ord(a): str(i) for i, a in enumerate("٠١٢٣٤٥٦٧٨٩")}
_DIGITS.update({ord(a): str(i) for i, a in enumerate("۰۱۲۳۴۵۶۷۸۹")})
_RULE_LISTS = ("synonyms", "any", "and_any")


def prepare(text):
    """Normalised text with ASCII digits and punctuation turned into spaces."""
    out = _normalize(str(text or "")).translate(_DIGITS)
    return " ".join("".join(ch if ch.isalnum() else " " for ch in out).split())


def word_size(word):
    """Letters and digits left in a rule word after prepare()."""
    return len(prepare(word).replace(" ", ""))


def _prepared_rule(kp):
    rule = {"field": "answer"}
    for name in _RULE_LISTS:
        if name in kp:
            rule[name] = [prepare(w) for w in kp[name]]
    if "groups" in kp:
        rule["groups"] = {g: [prepare(w) for w in words]
                          for g, words in kp["groups"].items()}
        rule["min_groups"] = kp.get("min_groups", 1)
    return rule


# "I don't know": the whole answer is one of these (after prepare(), with fillers
# removed). Such an answer is never matched and never sent to the AI: the student
# simply gets the key points and the model answer. Same list as isDontKnow() in
# mobile/web/patient_station/lib/probe-flow.mjs.
DONT_KNOW = (
    "لا اعلم", "لا اعرف", "لا ادري", "ما بعرف", "ما اعرف", "مابعرف", "ما بعرفش",
    "بعرفش", "مش عارف", "مش عارفه", "مش متاكد", "مش متاكده", "لست متاكدا",
    "لا اعرف الاجابه", "لا اعلم الاجابه", "ما عندي اجابه", "لا يوجد",
    "i don t know", "i dont know", "i do not know", "dont know", "don t know",
    "do not know", "idk", "no idea", "i have no idea", "not sure", "i am not sure",
    "i m not sure", "im not sure",
)
_DK_FILLERS = ("والله", "بصراحه", "للاسف", "sorry", "honestly", "really", "اسف", "اسفه")
_DONT_KNOW = None


def is_dont_know(answer_text):
    """True when the answer says nothing but "I don't know" (or is empty)."""
    global _DONT_KNOW
    if _DONT_KNOW is None:
        _DONT_KNOW = {prepare(p) for p in DONT_KNOW}
    words = [w for w in prepare(answer_text).split() if w not in _DK_FILLERS]
    return not words or " ".join(words) in _DONT_KNOW


def score_answer(answer_text, key_points):
    """Which key points the answer mentions. One hit per key point at most.
    "I don't know" (or nothing) is not matched at all: no key point is a hit."""
    dont_know = is_dont_know(answer_text)
    session_data = {"submission": {"answer": "" if dont_know else prepare(answer_text)}}
    hits = []
    for kp in key_points or []:
        status, _ = (("missed", None) if dont_know
                     else _eval_submission(_prepared_rule(kp), session_data))
        hits.append({"key": kp.get("key"), "label": kp.get("label"),
                     "hit": status == "earned"})
    return {"hits": hits,
            "points_hit": sum(1 for h in hits if h["hit"]),
            "points_total": len(hits)}


# --------------------------------------------------------------------------
# Speech-to-text prompt for one question (biases Whisper's spelling only)
# --------------------------------------------------------------------------
STT_PROMPT_LEAD = "إجابة طالب طب بالعربي، والمصطلحات الطبية بالإنجليزي: "
STT_PROMPT_MAX_CHARS = 400      # Whisper reads only the last ~224 tokens of a prompt
_STT_LIST_NAMES = ("synonyms", "any")   # and_any is connectors ("only if", "below 90")
_LABEL_STOP = {"without", "decision", "result", "before", "giving", "checks", "activation",
               "continuous", "baseline", "territory", "loading", "primary", "urgent",
               "least", "named", "first", "delay", "leads", "names", "their", "within"}
# Phrases made only of these words are wording, not terms ("not wait", "no delay").
_FUNCTION_WORDS = {"not", "no", "need", "to", "wait", "waiting", "without", "delay",
                   "required", "only", "if", "below", "less", "than", "under", "through"}


def _ascii(word):
    return bool(word) and all(ord(ch) < 128 for ch in word)


def _label_words(label):
    """ASCII words of a key point label: (acronyms, other words)."""
    cleaned = "".join(ch if (ch.isascii() and (ch.isalnum() or ch == "-")) else " "
                      for ch in str(label or ""))
    acronyms, words = [], []
    for w in cleaned.split():
        w = w.strip("-")
        if len(w) >= 2 and w[0].isalpha() and w.upper() == w and any(c.isalpha() for c in w):
            acronyms.append(w)
        elif w.isalpha() and len(w) >= 5 and w.lower() not in _LABEL_STOP:
            words.append(w.lower())
    return acronyms, words


def stt_terms(key_points):
    """English terms a question expects, from its key point labels and word lists.
    Word stems ("allerg") are completed from the label ("allergy") when it has them;
    three-letter terms are written as acronyms (ECG, PCI)."""
    terms, seen = [], set()

    def add(term):
        term = " ".join(str(term).split())
        if term and term.lower() not in seen:
            seen.add(term.lower())
            terms.append(term)

    for kp in key_points or []:
        acronyms, label_words = _label_words(kp.get("label"))
        upper = {a.upper() for a in acronyms}
        for a in acronyms:
            add(a)
        entries = [w for name in _STT_LIST_NAMES for w in (kp.get(name) or [])]
        for g in (kp.get("groups") or {}).values():
            entries += list(g or [])
        for e in entries:
            if not isinstance(e, str) or not _ascii(e):
                continue
            e = " ".join(e.split())
            words = e.lower().split()
            if len(words) > 1 and (all(w in _FUNCTION_WORDS for w in words)
                                   or any(c.isdigit() for c in e)):
                continue                        # "no delay", "v1 to v4": not a term
            if " " not in e:
                longer = next((w for w in label_words
                               if w.startswith(e.lower()) and w != e.lower()), None)
                if longer:
                    e = longer
                elif e.upper() in upper or (len(e) <= 3 and e.isalpha()):
                    e = e.upper()
            add(e)
        for w in label_words:
            if not any(w in t.lower().split() for t in terms):
                add(w)
    return terms


def stt_prompt(key_points):
    """The Whisper prompt for one question: a short Arabic lead and its English terms.
    Falls back to None when the question has no English terms."""
    terms = stt_terms(key_points)
    if not terms:
        return None
    out = STT_PROMPT_LEAD
    for i, t in enumerate(terms):
        piece = (", " if i else "") + t
        if len(out) + len(piece) + 1 > STT_PROMPT_MAX_CHARS:
            break
        out += piece
    return out + "."


def examiner_avatar(probe_settings, avatar_settings, patient_sex):
    """The examiner's avatar (file name without .glb): the case's choice, else the
    mid-age avatar of the other sex. Never the patient's own avatar."""
    patient = (avatar_settings or {}).get("avatar")
    chosen = (probe_settings or {}).get("examiner_avatar")
    if isinstance(chosen, str) and chosen and chosen != patient:
        return chosen
    pick = DEFAULT_EXAMINER.get(patient_sex, FALLBACK_EXAMINER)
    if pick == patient:
        pick = next(a for a in DEFAULT_EXAMINER.values() if a != patient)
    return pick


def seconds_per_question(probe_settings):
    value = (probe_settings or {}).get("seconds_per_question")
    if isinstance(value, int) and not isinstance(value, bool) \
            and MIN_SECONDS <= value <= MAX_SECONDS:
        return value
    return DEFAULT_SECONDS


# --------------------------------------------------------------------------
# Read helpers (open connection passed in)
# --------------------------------------------------------------------------
def load_questions(conn, case_version_id):
    """Active questions of a case version, in display order."""
    return conn.execute(
        "SELECT id, question_key, domain, display_order, prompt_ar, prompt_en, "
        "key_points, model_answer, sources "
        "FROM public.case_probe_questions "
        "WHERE case_version_id = %s AND retired_at IS NULL "
        "ORDER BY display_order, id;",
        (case_version_id,),
    ).fetchall()


def available(conn, session_id):
    """True when this session can have a probe: practice mode and the case has
    questions. (The caller checks that the session is completed.)"""
    row = conn.execute(
        "SELECT 1 FROM public.osce_sessions AS s "
        "WHERE s.id = %s AND s.mode = 'practice' AND EXISTS ("
        "  SELECT 1 FROM public.case_probe_questions AS q "
        "  WHERE q.case_version_id = s.case_version_id AND q.retired_at IS NULL);",
        (session_id,),
    ).fetchone()
    return row is not None


def flagged_keys(review_flags):
    """Key points the student marked "I said it in other words" (no score effect)."""
    out = []
    for f in review_flags or []:
        k = f.get("key") if isinstance(f, dict) else None
        if isinstance(k, str) and k not in out:
            out.append(k)
    return out


def answer_view(row):
    """One stored answer with its question, as the report and the API return it."""
    return {
        "question_key": row["question_key"],
        "domain": row["domain"],
        "prompt_ar": row["prompt_ar"],
        "prompt_en": row["prompt_en"],
        "answer_text": row["answer_text"],
        "input_method": row["input_method"],
        "timed_out": bool(row["timed_out"]),
        "hits": row["hits"] or [],
        "points_hit": int(row["points_hit"]),
        "points_total": int(row["points_total"]),
        "model_answer": row["model_answer"],
        "sources": row["sources"] or [],
        "flagged_keys": flagged_keys(row.get("review_flags")),
        # Not stored: read from the answer itself (no key point is offered for a flag).
        "dont_know": is_dont_know(row["answer_text"]),
    }


ANSWER_SELECT = (
    "SELECT q.question_key, q.domain, q.prompt_ar, q.prompt_en, q.model_answer, "
    "q.sources, a.answer_text, a.input_method, a.timed_out, a.hits, "
    "a.points_hit, a.points_total, a.review_flags "
    "FROM public.session_probe_answers AS a "
    "JOIN public.case_probe_questions AS q ON q.id = a.question_id ")


def report_block(conn, session_id, student_id):
    """The student's own answers for the final report, or None when there are none.
    Model answers appear only for questions this student has already answered."""
    rows = conn.execute(
        ANSWER_SELECT + "WHERE a.session_id = %s AND a.student_id = %s "
        "ORDER BY q.display_order, q.id;",
        (session_id, student_id),
    ).fetchall()
    if not rows:
        return None
    items = [answer_view(r) for r in rows]
    return {"points_hit": sum(i["points_hit"] for i in items),
            "points_total": sum(i["points_total"] for i in items),
            "items": items}
