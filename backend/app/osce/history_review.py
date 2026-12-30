"""'What did I forget to ask?': the history headings of a submitted practice session,
each marked asked or not asked.

Feedback only. It reads what the session already stored (the fact keys matched to the
students' messages) and the fact categories of the case; it writes nothing and takes no
part in the score, the pass mark or the critical items.

Rules:
  - only for a session that is submitted (completed) and in practice mode; otherwise the
    report carries no block at all (None), so exam mode and a live session show nothing
  - a heading appears only when the case has at least one fact under it, so "not asked"
    always means the patient had an answer
  - a heading is "asked" when at least one of its facts was matched to a student message
    (any participant of a shared session)
  - the block carries heading ids only: no fact, no patient answer, no diagnosis. The
    heading names and the example question are fixed texts in the station page.
"""

# Home and daily life is split from the rest of the social history on purpose: every case
# has an answer for it and no rubric scores it.
HOME_KEYS = frozenset({"home_family", "functional_status"})
ICE_KEYS = frozenset({"ideas_concerns_expectations", "patient_priority"})

# (heading id, fact categories, keys inside them: None = all, a set = only these,
#  ("not", set) = all but these). Order = the order of a history.
HEADINGS = (
    ("presenting_complaint", ("presenting_history",), None),
    ("associated_symptoms", ("associated_symptoms",), None),
    ("past_history", ("medical_history", "surgical_history"), None),
    ("medications", ("medications",), None),
    ("allergies", ("allergies",), None),
    ("family_history", ("family_history",), None),
    ("lifestyle", ("social_history",), ("not", HOME_KEYS)),
    ("home_life", ("social_history",), HOME_KEYS),
    ("ideas_concerns", ("other",), ICE_KEYS),
)


def _belongs(rule, category, key):
    _hid, categories, keys = rule
    if category not in categories:
        return False
    if keys is None:
        return True
    if isinstance(keys, tuple):
        return key not in keys[1]
    return key in keys


def headings_for(facts, asked_keys):
    """Pure part: facts = [(category, fact_key)], asked_keys = set of matched fact keys.
    Returns [{"id", "asked"}] for the headings this case has facts for."""
    out = []
    for rule in HEADINGS:
        keys = [k for c, k in facts if _belongs(rule, c, k)]
        if keys:
            out.append({"id": rule[0], "asked": any(k in asked_keys for k in keys)})
    return out


def report_block(conn, session_id):
    """{"headings": [...]} for a submitted practice session, else None."""
    sess = conn.execute(
        "SELECT status, mode, case_version_id FROM public.osce_sessions WHERE id = %s;",
        (session_id,),
    ).fetchone()
    if not sess or sess["status"] != "completed" or sess["mode"] != "practice":
        return None
    facts = [(r["category"], r["fact_key"]) for r in conn.execute(
        "SELECT category, fact_key FROM public.case_facts "
        "WHERE case_version_id = %s ORDER BY id;",
        (sess["case_version_id"],),
    ).fetchall()]
    asked = set()
    for m in conn.execute(
            "SELECT matched_fact_keys FROM public.session_messages "
            "WHERE session_id = %s AND speaker = 'student';",
            (session_id,)).fetchall():
        asked.update(m["matched_fact_keys"] or [])
    headings = headings_for(facts, asked)
    return {"headings": headings} if headings else None
