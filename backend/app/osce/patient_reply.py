"""How the virtual patient replies. Pure: no database and no network.

The model only CHOOSES: which stored facts the student's message asks about, and
one label for the message. It never writes a patient answer. The reply is then
built here from stored text only:

  - facts matched  -> their stored answers joined word for word, in the order
                      asked, without duplicates, MAX_PARTS at most;
  - no fact        -> the fixed reply of the label.

Every part of a reply is therefore a stored text, which makes the reply
traceable and lets recorded voice files be played one after another
(app/osce/recorded_voice.py).

service.classify_question sends build_messages() to the model and reads the
answer with parse(); service.post_message calls decide().
"""

import json
import re
from dataclasses import dataclass, field

# Labels of a student message. "fact" = it asks about at least one stored fact.
LABELS = (
    "fact", "greeting", "introduction", "medical_no_answer", "reassurance",
    "exam_request", "result_request", "telling", "thanks", "off_topic",
    "unclear", "wrong_name",
)

# Fixed replies. Neutral wording: they fit a male or female student and a male
# or female patient. wrong_name has none: the patient says the stored
# identity_name answer instead.
FIXED_REPLIES = {
    "greeting": "أهلين.",
    "introduction": "أهلا وسهلا، ما في مشكلة.",
    # Never "no": a denial would invent a medical fact.
    "medical_no_answer": "والله ما بعرف.",
    "reassurance": "إن شاء الله خير.",
    "exam_request": "آه، ما في مشكلة.",
    "result_request": "أنا ما معي نتايج.",
    "telling": "ماشي.",
    "thanks": "يعطيكم العافية.",
    "off_topic": "خلّينا نحكي باللي جابني.",
    "unclear": "ما فهمت السؤال.",
}

# Labels the older prompt used (and older fakes in tests still return).
_LEGACY_LABELS = {"small_talk": "off_topic", "unknown": "unclear"}

MAX_PARTS = 3          # stored answers joined in one reply, at most
JOINER = " "           # nothing is added between two stored answers but a space
NAME_FACT = "identity_name"
ALLERGY_FACT = "drug_allergy"
ALLERGY_FACTS = (ALLERGY_FACT, "other_allergies")
ALLERGY_CATEGORY = "allergies"
_CONTEXT_MAX_CHARS = 300


# ---------------------------------------------------------------------------
# The prompt
# ---------------------------------------------------------------------------
_SYSTEM = (
    "You label ONE message from a medical student to a virtual patient in an "
    "OSCE station. You never write the patient's answer: you only choose.\n"
    "You are given the patient's name, the patient's facts as "
    "`fact_key: fact_value`, sometimes the previous exchange, and the new "
    "student message.\n"
    "Respond ONLY with JSON of the exact shape "
    '{"fact_keys": [..], "label": "<one label>"}.\n'
    "\n"
    "fact_keys: the facts the NEW message ASKS about, in the order asked, each "
    "key once, copied exactly as given. Use [] when none apply.\n"
    "- A fact counts only if the new message asks about it. Do not add a fact "
    "because it is related to the question, or because the previous exchange "
    "was about it.\n"
    "- Choose a fact only if its value answers the question. If no fact "
    "answers it, use [] and the label medical_no_answer. Never choose the "
    "nearest fact instead.\n"
    "- An OPEN opening question that does not name a specific symptom maps to "
    "['presenting_complaint'] ONLY, never to facts about a specific symptom, "
    "its site or its onset.\n"
    "- The previous exchange is context only. Use it only to understand a "
    "short follow-up such as 'من متى؟' or 'وشو كمان؟'.\n"
    "\n"
    "label, exactly one of:\n"
    "- fact: the message asks about one or more of the facts (fact_keys is "
    "not empty).\n"
    "- medical_no_answer: a fair medical or personal question to the patient "
    "that none of the facts answers.\n"
    "- greeting: only a hello or 'how are you', with no other question.\n"
    "- introduction: the student gives their name or role, or asks permission "
    "to talk or to ask questions.\n"
    "- reassurance: the student comforts or calms the patient.\n"
    "- exam_request: the student asks permission to examine the patient, or "
    "says they will examine.\n"
    "- result_request: the student asks for a test, an investigation or its "
    "result (ECG, bloods, X-ray...).\n"
    "- telling: the student TELLS instead of asking: a summary of what the "
    "patient said, an explanation, a diagnosis or a plan, even when it ends "
    "with 'صح؟' or 'تمام؟'. fact_keys must be [].\n"
    "- thanks: thanks or goodbye.\n"
    "- off_topic: not about this visit (weather, sport...).\n"
    "- unclear: the message cannot be understood.\n"
    "- wrong_name: the student calls the patient by a name that is not the "
    "patient's name. Still list in fact_keys what the message asks about.\n"
    "A message with a real question to the patient AND a greeting, an "
    "introduction, thanks or reassurance is labelled by the question (fact or "
    "medical_no_answer), not by the greeting.\n"
    "\n"
    "Examples:\n"
    '- "شو اسمك؟" -> {"fact_keys": ["identity_name"], "label": "fact"}\n'
    '- "كم عمرك؟" -> {"fact_keys": ["identity_age"], "label": "fact"}\n'
    '- "شو صار معك؟" -> {"fact_keys": ["presenting_complaint"], "label": "fact"}\n'
    '- "كيف صارت معك؟" -> {"fact_keys": ["presenting_complaint"], "label": "fact"}\n'
    '- "احكيلي شو بتشكي" -> {"fact_keys": ["presenting_complaint"], "label": "fact"}\n'
    '- "شو اللي جابك عالطوارئ؟" -> {"fact_keys": ["presenting_complaint"], "label": "fact"}\n'
    "{case_examples}"
    '- "أهلين كيفك؟" -> {"fact_keys": [], "label": "greeting"}\n'
    '- "مرحبا، أنا من الفريق الطبي، ممكن أسألك كم سؤال؟" -> '
    '{"fact_keys": [], "label": "introduction"}\n'
    '- "لا تقلق، إحنا معك" -> {"fact_keys": [], "label": "reassurance"}\n'
    '- "ممكن أفحصك؟" -> {"fact_keys": [], "label": "exam_request"}\n'
    '- "ممكن نتيجة التخطيط؟" -> {"fact_keys": [], "label": "result_request"}\n'
    '- "يعني الوجع بلّش من يومين وبزيد مع الحركة، صح؟" -> '
    '{"fact_keys": [], "label": "telling"}\n'
    '- "رح نعملك فحوصات ونعطيك دوا" -> {"fact_keys": [], "label": "telling"}\n'
    '- "شكرًا، سلامتك" -> {"fact_keys": [], "label": "thanks"}\n'
    '- "شو رأيك بالطقس؟" -> {"fact_keys": [], "label": "off_topic"}'
)

# Examples that name a fact key are given only when the case has that fact (no
# key of one case in the general instructions).
_CASE_EXAMPLES = (
    ("pain_site", "وين الوجع؟"),
    (ALLERGY_FACT, "عندك حساسية من أي دوا؟"),
)


def _clip(text):
    text = " ".join(str(text or "").split())
    return text if len(text) <= _CONTEXT_MAX_CHARS else text[:_CONTEXT_MAX_CHARS] + "…"


def build_messages(question, fact_pairs, previous=None, patient_name=None):
    """Chat messages for the classifier call.

    fact_pairs = [(fact_key, fact_value), ...]
    previous   = (last student message or None, last patient reply) or None
    """
    keys = {k for k, _ in fact_pairs}
    examples = "".join(
        f'- "{text}" -> {{"fact_keys": ["{key}"], "label": "fact"}}\n'
        for key, text in _CASE_EXAMPLES if key in keys)
    system = _SYSTEM.replace("{case_examples}", examples)

    blocks = []
    if patient_name:
        blocks.append(f"Patient's name: {patient_name}")
    blocks.append("Available facts:\n"
                  + "\n".join(f"- {k}: {v}" for k, v in fact_pairs))
    if previous and previous[1]:
        student, patient = previous
        blocks.append(
            "Previous exchange (context only):\n"
            + (f"Student: {_clip(student)}\n" if student else "")
            + f"Patient: {_clip(patient)}")
    blocks.append(f"New student message:\n{question}")
    return [{"role": "system", "content": system},
            {"role": "user", "content": "\n\n".join(blocks)}]


def parse(raw):
    """(fact_keys, label) from the model's JSON text. Raises ValueError if the
    text is not a JSON object. Keys come back in order, each once."""
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("classifier did not return a JSON object")
    keys = data.get("fact_keys", [])
    if not isinstance(keys, list):
        keys = []
    keys = unique([k for k in keys if isinstance(k, str)])
    label = data.get("label", data.get("kind"))
    label = _LEGACY_LABELS.get(label, label)
    if label not in LABELS:
        label = "unclear"
    return keys, label


def unique(items):
    """Same items, first occurrence only, order kept."""
    seen, out = set(), []
    for item in items:
        if item not in seen:
            seen.add(item)
            out.append(item)
    return out


# ---------------------------------------------------------------------------
# Allergy safety net
# ---------------------------------------------------------------------------
# "Allergy before aspirin" is a critical item. If the message has an allergy
# word, the classifier returned no allergy fact and the message is not
# "telling", the drug allergy fact is added.
_AR_MARKS = re.compile("[\u064B-\u065F\u0670\u0640]")     # tashkeel + tatweel
_AR_FOLD = str.maketrans({"أ": "ا", "إ": "ا", "آ": "ا", "ى": "ي", "ة": "ه"})
_ALLERGY_STEMS = ("حساسي", "تحسس", "allerg")
_ALLERGY_PHRASES = ("حساس من", "حساس على", "حساس ع")
# Whole words only: "الرجي" is also the start of "الرجيم" (diet).
_ALLERGY_TOKEN = re.compile(r"^(ال[اي]?رج(ي|يا|يك)|اليرج\w*)$")


def has_allergy_word(text):
    """True if the message has an allergy word, Arabic or English."""
    norm = _AR_MARKS.sub("", str(text or "")).translate(_AR_FOLD).lower()
    if any(s in norm for s in _ALLERGY_STEMS + _ALLERGY_PHRASES):
        return True
    return any(_ALLERGY_TOKEN.match(tok) for tok in re.findall(r"\w+", norm))


# ---------------------------------------------------------------------------
# The reply
# ---------------------------------------------------------------------------
@dataclass
class Decision:
    label: str                                   # final label, saved with the message
    reply: str                                   # what the patient says
    matched: list = field(default_factory=list)  # fact keys saved as asked
    parts: list = field(default_factory=list)    # the stored texts, in order
    model_label: str = ""                        # what the classifier returned
    allergy_net: bool = False                    # the safety net added drug_allergy


def _compose(keys, answer, lead, cap):
    """Stored answers in the order asked, no text twice, `cap` parts at most.
    A key is counted as asked only if its answer is in the reply."""
    parts, matched = list(lead), []
    for key in keys:
        text = answer[key]
        if text in parts:            # the same words are already in the reply
            matched.append(key)
        elif len(parts) < cap:
            parts.append(text)
            matched.append(key)
    return parts, matched


def decide(message, keys, label, facts, max_parts=MAX_PARTS):
    """Builds the patient's reply from the classifier's choice.

    facts = rows of the case: {fact_key, category, patient_answer}.
    """
    answer = {f["fact_key"]: f["patient_answer"] for f in facts
              if f.get("patient_answer")}
    category = {f["fact_key"]: f.get("category") for f in facts}
    label = _LEGACY_LABELS.get(label, label)
    if label not in LABELS:
        label = "unclear"
    model_label = label

    # Unknown keys, keys without a stored answer and repeated keys are dropped.
    keys = [k for k in unique(keys) if k in answer]
    if label == "telling":           # asking is not telling: nothing is recorded
        keys = []

    lead = []
    if label == "wrong_name":
        # The patient corrects the name. identity_name is not counted as asked.
        keys = [k for k in keys if k != NAME_FACT]
        if NAME_FACT in answer:
            lead = [answer[NAME_FACT]]
        else:                        # no stored name to say
            label = "greeting"
    room = max(1, max_parts - len(lead))

    net = False
    if (label != "telling" and ALLERGY_FACT in answer and has_allergy_word(message)
            and not any(k in ALLERGY_FACTS or category.get(k) == ALLERGY_CATEGORY
                        for k in keys)):
        # Placed so that it is always among the answers that fit in the reply.
        keys = keys[:room - 1] + [ALLERGY_FACT] + keys[room - 1:]
        net = True

    if keys:
        parts, matched = _compose(keys, answer, lead, len(lead) + room)
        if label != "wrong_name":
            label = "fact"
    elif lead:
        parts, matched = lead, []
    else:
        if label == "fact":          # the model named no fact of this case
            label = "unclear"
        parts, matched = [FIXED_REPLIES[label]], []
    return Decision(label=label, reply=JOINER.join(parts), matched=matched,
                    parts=parts, model_label=model_label, allergy_net=net)
