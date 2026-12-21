"""Post-Encounter Probe: the examiner's oral questions after the station is submitted.

Formative only. Nothing here feeds the automatic score or the pass mark.

Pure part (no database, tested alone):
    prepare(text)                        -> text ready for matching
    score_answer(answer_text, key_points) -> {"hits", "points_hit", "points_total"}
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


def score_answer(answer_text, key_points):
    """Which key points the answer mentions. One hit per key point at most."""
    session_data = {"submission": {"answer": prepare(answer_text)}}
    hits = []
    for kp in key_points or []:
        status, _ = _eval_submission(_prepared_rule(kp), session_data)
        hits.append({"key": kp.get("key"), "label": kp.get("label"),
                     "hit": status == "earned"})
    return {"hits": hits,
            "points_hit": sum(1 for h in hits if h["hit"]),
            "points_total": len(hits)}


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
    }


ANSWER_SELECT = (
    "SELECT q.question_key, q.domain, q.prompt_ar, q.prompt_en, q.model_answer, "
    "q.sources, a.answer_text, a.input_method, a.timed_out, a.hits, "
    "a.points_hit, a.points_total "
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
