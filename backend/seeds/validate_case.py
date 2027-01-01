"""Checks an OSCE case JSON file before it is seeded.

The main check: every rubric rule points at a fact, finding or intervention
that exists in the same file. It also checks the values the database restricts
(categories, types, sections), the visible signs and the avatar.

    validate_case(data) -> list of error strings (empty list = valid)

Command line (no database needed):
    .\\.venv\\Scripts\\python.exe seeds\\validate_case.py            # every seeds\\*.json
    .\\.venv\\Scripts\\python.exe seeds\\validate_case.py path\\to\\case.json
    .\\.venv\\Scripts\\python.exe seeds\\validate_case.py --strict-sources path\\to\\case.json
Exit code 1 if any file has errors. --strict-sources adds the item-level provenance
rules (every fact, finding and intervention has a "source" or "authored": true;
quotes of at most 15 words); the review block is checked whenever present.
"""

import glob
import json
import os
import re
import sys

SEEDS_DIR = os.path.dirname(os.path.abspath(__file__))
# app.osce.probe is pure (no database): the examiner-question checks reuse its matcher.
sys.path.insert(0, os.path.dirname(SEEDS_DIR))
from app.osce import probe  # noqa: E402
# The avatars folder: in the repository, or next to the app in the api image.
_AVATAR_DIRS = [
    os.path.join(SEEDS_DIR, "..", "..", "mobile", "web", "patient_station",
                 "avatars"),
    os.path.join(SEEDS_DIR, "..", "station", "avatars"),
]
AVATARS_DIR = next(
    (os.path.normpath(d) for d in _AVATAR_DIRS if os.path.isdir(d)),
    os.path.normpath(_AVATAR_DIRS[0]))

DIFFICULTIES = {"easy", "medium", "hard"}
SEXES = {"male", "female", "other", "unknown"}
FACT_CATEGORIES = {
    "presenting_history", "associated_symptoms", "medical_history",
    "surgical_history", "medications", "allergies", "family_history",
    "social_history", "other"}
FINDING_TYPES = {"vital_sign", "physical_exam", "laboratory", "imaging",
                 "procedure", "other"}
AVAILABILITY = {"initial", "on_request"}
INTERVENTION_CATEGORIES = {"medication", "oxygen", "escalation", "procedure"}
# Class of a treatment or escalation option (app/osce/treatments.py). wrong and
# harmful cost marks after submission; no class means acceptable.
TREATMENT_CLASSES = ("right", "acceptable", "wrong", "harmful")
DEDUCTED_CLASSES = ("wrong", "harmful")
SECTIONS = {"history", "communication", "physical_exam", "investigations",
            "clinical_reasoning", "safety", "other"}
EVIDENCE_TYPES = {"llm", "question", "action", "timing", "order", "absence",
                  "submission"}
DIAGNOSIS_FIELD = "proposed_diagnosis"
SUBMISSION_FIELDS = {"proposed_diagnosis", "differential_diagnosis",
                     "diagnostic_reasoning", "management_plan"}
SOURCE_TYPES = {"book", "article", "guideline", "website", "other",
                "educational_website", "reference", "reference_range"}
COLOUR_SIGNS = {"pallor", "cyanosis", "jaundice", "erythema"}
SIGN_TYPES = COLOUR_SIGNS | {"sweating"}
SEVERITIES = {"mild", "moderate", "severe"}
# السماعة: نفس القوائم في app/osce/auscultation.py (اختبار يتأكد من تطابقها).
HEART_SITES = ("aortic", "pulmonary", "tricuspid", "mitral")
LUNG_SITES = (
    "lung_front_upper_right", "lung_front_upper_left",
    "lung_front_lower_right", "lung_front_lower_left",
    "lung_back_upper_right", "lung_back_upper_left",
    "lung_back_lower_right", "lung_back_lower_left",
)
AUSCULTATION_SITES = set(HEART_SITES + LUNG_SITES)
AUSCULTATION_SOUNDS = {
    "normal", "s31", "s41", "as-early", "ms", "mr", "ar", "ps", "asd", "vsd",
    "rub2", "splits21", "vesicular", "b_breath", "wheeze", "crackles",
    "pleuralr"}
REF_KINDS = ("fact", "intervention", "viewed", "finding", "any_finding",
             "any_intervention", "protocol", "first_exam")
# أفعال البروتوكول: نفس القائمة في app/osce/protocol.py.
PROTOCOL_ACTIONS = {"hand_hygiene"}


def _keys(items, field, label, errors):
    """Collects the keys of a list and reports missing or repeated ones."""
    seen = set()
    for i, item in enumerate(items):
        key = item.get(field)
        if not key:
            errors.append(f"{label}[{i}]: missing {field}")
        elif key in seen:
            errors.append(f"{label}: duplicate {field} '{key}'")
        seen.add(key)
    return seen


def _check_signs(signs, where, errors):
    if not isinstance(signs, list):
        errors.append(f"{where}: signs must be a list")
        return
    colours = 0
    for s in signs:
        if not isinstance(s, dict):
            errors.append(f"{where}: each sign must be an object")
            continue
        if s.get("type") not in SIGN_TYPES:
            errors.append(f"{where}: unknown sign type '{s.get('type')}'")
        if s.get("severity") not in SEVERITIES:
            errors.append(f"{where}: unknown severity '{s.get('severity')}' "
                          f"for sign '{s.get('type')}'")
        if s.get("type") in COLOUR_SIGNS:
            colours += 1
    if colours > 1:
        errors.append(f"{where}: only one colour sign at a time "
                      f"(pallor, cyanosis, jaundice or erythema)")


def _check_site_setting(site, v, where, errors):
    """قيمة موقع في sites: اسم صوت، أو {"sound"?, "gain"? 0..1} أو {"absent": true}."""
    if isinstance(v, str):
        if v not in AUSCULTATION_SOUNDS:
            errors.append(f"{where}.sites: unknown sound '{v}'")
        return
    if not isinstance(v, dict) or not v:
        errors.append(f"{where}.sites.{site}: must be a sound name or an "
                      f"object with sound, gain or absent")
        return
    for k in v:
        if k not in ("sound", "gain", "absent"):
            errors.append(f"{where}.sites.{site}: unknown field '{k}'")
    if "sound" in v and v["sound"] not in AUSCULTATION_SOUNDS:
        errors.append(f"{where}.sites: unknown sound '{v['sound']}'")
    if "gain" in v:
        g = v["gain"]
        if isinstance(g, bool) or not isinstance(g, (int, float)) \
                or not 0 <= g <= 1:
            errors.append(f"{where}.sites.{site}: gain must be a number "
                          f"from 0 to 1")
    if "absent" in v:
        if v["absent"] is not True:
            errors.append(f"{where}.sites.{site}: absent must be true "
                          f"(leave it out for a normal site)")
        elif "sound" in v or "gain" in v:
            errors.append(f"{where}.sites.{site}: an absent site takes no "
                          f"sound or gain")


def _check_auscultation(cfg, errors):
    """avatar_settings.auscultation = {heart, lungs, sites{site: sound | {...}}}.
    heart_rate لا يُكتب هنا: الخادم يأخذه من نتيجة heart_rate في الحالة."""
    where = "avatar_settings.auscultation"
    if not isinstance(cfg, dict):
        errors.append(f"{where} must be an object")
        return
    for k in cfg:
        if k not in ("heart", "lungs", "sites"):
            errors.append(f"{where}: unknown field '{k}'")
    for k in ("heart", "lungs"):
        if k in cfg and cfg[k] not in AUSCULTATION_SOUNDS:
            errors.append(f"{where}.{k}: unknown sound '{cfg[k]}'")
    sites = cfg.get("sites", {})
    if not isinstance(sites, dict):
        errors.append(f"{where}.sites must be an object")
        return
    for site, value in sites.items():
        if site not in AUSCULTATION_SITES:
            errors.append(f"{where}.sites: unknown site '{site}'")
        _check_site_setting(site, value, where, errors)


def _check_ref(ref, where, facts, findings, interventions, errors):
    """One event reference inside a timing or order rule."""
    if not isinstance(ref, dict):
        errors.append(f"{where}: must be an object")
        return
    kinds = [k for k in REF_KINDS if k in ref]
    if len(kinds) != 1:
        errors.append(f"{where}: needs exactly one of {', '.join(REF_KINDS)}")
        return
    kind, value = kinds[0], ref[kinds[0]]
    if kind == "fact":
        if value not in facts:
            errors.append(f"{where}: fact '{value}' is not in the file")
    elif kind == "intervention":
        if value not in interventions:
            errors.append(f"{where}: intervention '{value}' is not in the file")
    elif kind == "protocol":
        if value not in PROTOCOL_ACTIONS:
            errors.append(f"{where}: unknown protocol action '{value}'")
    elif kind == "first_exam":
        if value is not True:
            errors.append(f"{where}: first_exam must be true")
    elif kind == "any_finding":
        if not isinstance(value, list) or not value:
            errors.append(f"{where}: any_finding needs a non-empty list")
        else:
            for k in value:
                if k not in findings:
                    errors.append(f"{where}: finding '{k}' is not in the file")
    elif kind == "any_intervention":
        if not isinstance(value, list) or not value:
            errors.append(f"{where}: any_intervention needs a non-empty list")
        else:
            for k in value:
                if k not in interventions:
                    errors.append(f"{where}: intervention '{k}' is not in the file")
    elif value not in findings:  # viewed / finding
        errors.append(f"{where}: finding '{value}' is not in the file")


def _check_list(rule, field, known, kind, where, errors):
    keys = rule.get(field)
    if not isinstance(keys, list) or not keys:
        errors.append(f"{where}: '{field}' needs a non-empty list")
        return
    for k in keys:
        if k not in known:
            errors.append(f"{where}: {kind} '{k}' is not in the file")
    if rule.get("match", "any") not in ("any", "all"):
        errors.append(f"{where}: match must be 'any' or 'all'")
    mc = rule.get("min_count")
    if mc is not None and not (isinstance(mc, int) and 1 <= mc <= len(keys)):
        errors.append(f"{where}: min_count {mc} does not fit {len(keys)} keys")


def _check_words(words, where, errors):
    if not isinstance(words, list) or not words or \
            not all(isinstance(w, str) and w.strip() for w in words):
        errors.append(f"{where}: needs a non-empty list of words")


def _check_rule(item, facts, findings, interventions, time_limit_s, errors):
    key = item.get("criterion_key")
    where = f"rubric '{key}'"
    et = item.get("evidence_type")
    rule = item.get("evidence_rule")
    if et not in EVIDENCE_TYPES:
        errors.append(f"{where}: unknown evidence_type '{et}'")
        return
    if not isinstance(rule, dict):
        errors.append(f"{where}: evidence_rule must be an object")
        return
    if rule.get("type") != et:
        errors.append(f"{where}: evidence_rule.type '{rule.get('type')}' "
                      f"differs from evidence_type '{et}'")

    if et == "llm":
        if not str(rule.get("definition") or "").strip():
            errors.append(f"{where}: llm rule needs a definition")

    elif et == "question":
        _check_list(rule, "facts", facts, "fact", where, errors)

    elif et == "action":
        sources = [s for s in ("findings", "interventions", "auscultation")
                   if s in rule]
        if len(sources) != 1:
            errors.append(f"{where}: action rule needs exactly one of findings, "
                          f"interventions, auscultation")
        elif "auscultation" in rule:
            _check_list(rule, "auscultation", AUSCULTATION_SITES,
                        "auscultation site", where, errors)
        elif "interventions" in rule:
            _check_list(rule, "interventions", interventions, "intervention",
                        where, errors)
        else:
            _check_list(rule, "findings", findings, "finding", where, errors)
        if "before" in rule:   # «... قبل كذا»: تُحسب الأفعال التي سبقت هذا الحدث فقط
            _check_ref(rule.get("before"), f"{where} before", facts, findings,
                       interventions, errors)

    elif et == "timing":
        within = rule.get("within_seconds")
        if not isinstance(within, (int, float)) or within <= 0:
            errors.append(f"{where}: within_seconds must be a positive number")
        elif time_limit_s and within > time_limit_s:
            errors.append(f"{where}: within_seconds {within} is longer than "
                          f"the station ({time_limit_s} s)")
        if "action" in rule or "after" in rule:
            _check_ref(rule.get("action"), f"{where} action", facts, findings,
                       interventions, errors)
            _check_ref(rule.get("after"), f"{where} after", facts, findings,
                       interventions, errors)
        elif "intervention" in rule:
            if rule["intervention"] not in interventions:
                errors.append(f"{where}: intervention '{rule['intervention']}' "
                              f"is not in the file")
        elif rule.get("finding") not in findings:
            errors.append(f"{where}: finding '{rule.get('finding')}' "
                          f"is not in the file")

    elif et == "order":
        _check_ref(rule.get("first"), f"{where} first", facts, findings,
                   interventions, errors)
        _check_ref(rule.get("then"), f"{where} then", facts, findings,
                   interventions, errors)

    elif et == "absence":
        if rule.get("intervention") not in interventions:
            errors.append(f"{where}: intervention '{rule.get('intervention')}' "
                          f"is not in the file")

    elif et == "submission":
        if rule.get("field") not in SUBMISSION_FIELDS:
            errors.append(f"{where}: unknown submission field "
                          f"'{rule.get('field')}'")
        # accept / reject: أسماء كاملة الكلمات لبند التشخيص فقط (proposed_diagnosis).
        lists = {}
        for name in ("accept", "reject"):
            if name not in rule:
                continue
            words = rule[name]
            if rule.get("field") != DIAGNOSIS_FIELD:
                errors.append(f"{where}: '{name}' belongs to a proposed_diagnosis item only")
            if not isinstance(words, list) or \
                    not all(isinstance(w, str) and w.strip() for w in words):
                errors.append(f"{where}: '{name}' needs a list of words (may be empty)")
            else:
                lists[name] = {" ".join(w.lower().split()) for w in words}
        both = lists.get("accept", set()) & lists.get("reject", set())
        if both:
            errors.append(f"{where}: in accept and in reject: {', '.join(sorted(both))}")
        shapes = [s for s in ("synonyms", "any", "groups") if s in rule]
        if len(shapes) != 1:
            errors.append(f"{where}: submission rule needs exactly one of "
                          f"synonyms, any, groups")
        elif shapes[0] == "synonyms":
            _check_words(rule["synonyms"], f"{where} synonyms", errors)
        elif shapes[0] == "any":
            _check_words(rule["any"], f"{where} any", errors)
            if "and_any" in rule:
                _check_words(rule["and_any"], f"{where} and_any", errors)
        else:
            groups = rule["groups"]
            if not isinstance(groups, dict) or not groups:
                errors.append(f"{where}: groups must be a non-empty object")
            else:
                for name, words in groups.items():
                    _check_words(words, f"{where} group '{name}'", errors)
                need = rule.get("min_groups", 1)
                if not (isinstance(need, int) and 1 <= need <= len(groups)):
                    errors.append(f"{where}: min_groups {need} does not fit "
                                  f"{len(groups)} groups")


MAX_QUOTE_WORDS = 15


def _check_source(item, where, errors, strict):
    """Item-level provenance: "source" = {url, title, section, quote} or a list of them.

    Always: shape of every source present, https url, non-empty fields.
    strict: every fact, finding and intervention must carry a source or
    "authored": true, and every quote is at most MAX_QUOTE_WORDS words.
    """
    src = item.get("source")
    if "authored" in item and not isinstance(item["authored"], bool):
        errors.append(f"{where}: authored must be true or false")
    if src is None:
        if strict and not item.get("authored"):
            errors.append(f"{where}: needs a source or \"authored\": true")
        return
    sources = src if isinstance(src, list) else [src]
    if not sources:
        errors.append(f"{where}: source list is empty")
    for s in sources:
        if not isinstance(s, dict):
            errors.append(f"{where}: each source must be an object")
            continue
        for field in ("url", "title", "section", "quote"):
            if not str(s.get(field) or "").strip():
                errors.append(f"{where}: source {field} is empty")
        if not str(s.get("url") or "").startswith("https://"):
            errors.append(f"{where}: source url must start with https://")
        if strict and len(str(s.get("quote") or "").split()) > MAX_QUOTE_WORDS:
            errors.append(f"{where}: source quote longer than {MAX_QUOTE_WORDS} words")


def _check_review(review, errors):
    """review = {needs_review: bool, items: [{key, why}, ...]} (doctor's review block)."""
    if not isinstance(review, dict):
        errors.append("review must be an object")
        return
    if not isinstance(review.get("needs_review"), bool):
        errors.append("review.needs_review must be true or false")
    items = review.get("items")
    if not isinstance(items, list):
        errors.append("review.items must be a list")
        return
    for i, it in enumerate(items):
        if not isinstance(it, dict) or not str(it.get("key") or "").strip() \
                or not str(it.get("why") or "").strip():
            errors.append(f"review.items[{i}]: needs a key and a why")


PROBE_SHAPES = ("synonyms", "any", "groups")
MIN_KEY_POINTS, MAX_KEY_POINTS = 2, 6


def _probe_words(kp):
    """Every word a key point can match, whatever its rule shape."""
    words = []
    for name in ("synonyms", "any", "and_any"):
        if isinstance(kp.get(name), list):
            words += kp[name]
    if isinstance(kp.get("groups"), dict):
        for group in kp["groups"].values():
            if isinstance(group, list):
                words += group
    return [w for w in words if isinstance(w, str)]


def _check_key_point(kp, where, errors):
    """One key point = one submission-style rule without "field". Returns True if usable."""
    before = len(errors)
    if not str(kp.get("label") or "").strip():
        errors.append(f"{where}: label is empty")
    shapes = [s for s in PROBE_SHAPES if s in kp]
    if len(shapes) != 1:
        errors.append(f"{where}: needs exactly one of synonyms, any, groups")
        return False
    if "and_any" in kp and shapes[0] != "any":
        errors.append(f"{where}: and_any goes with any only")
    if shapes[0] == "synonyms":
        _check_words(kp["synonyms"], f"{where} synonyms", errors)
    elif shapes[0] == "any":
        _check_words(kp["any"], f"{where} any", errors)
        if "and_any" in kp:
            _check_words(kp["and_any"], f"{where} and_any", errors)
    else:
        groups = kp["groups"]
        if not isinstance(groups, dict) or not groups:
            errors.append(f"{where}: groups must be a non-empty object")
        else:
            for name, words in groups.items():
                _check_words(words, f"{where} group '{name}'", errors)
            need = kp.get("min_groups", 1)
            if not (isinstance(need, int) and 1 <= need <= len(groups)):
                errors.append(f"{where}: min_groups {need} does not fit "
                              f"{len(groups)} groups")
    for w in _probe_words(kp):
        if probe.word_size(w) < probe.MIN_WORD_CHARS:
            errors.append(f"{where}: '{w}' is shorter than {probe.MIN_WORD_CHARS} "
                          f"letters (it would match inside other words)")
    return len(errors) == before


def _check_post_encounter(block, settings, avatars_dir, errors):
    """post_encounter = the examiner's oral questions after submit (optional block).

    {examiner_avatar?, seconds_per_question?, questions: [3 x {question_key, domain,
     prompt{ar,en}, key_points[2..6], model_answer, source, needs_review}]}
    One question on diagnosis, one on investigations, one on management or safety.
    A question must not be leading: its own wording may not hit any of its key points.
    """
    where = "post_encounter"
    if not isinstance(block, dict):
        errors.append(f"{where} must be an object")
        return
    for k in block:
        if k not in ("examiner_avatar", "seconds_per_question", "questions"):
            errors.append(f"{where}: unknown field '{k}'")
    examiner = block.get("examiner_avatar")
    if examiner is not None:
        if not isinstance(examiner, str) or not examiner.strip():
            errors.append(f"{where}.examiner_avatar must be a file name without .glb")
        else:
            if examiner == settings.get("avatar"):
                errors.append(f"{where}.examiner_avatar must differ from the "
                              f"patient's avatar '{examiner}'")
            if os.path.isdir(avatars_dir) and not os.path.isfile(
                    os.path.join(avatars_dir, examiner + ".glb")):
                errors.append(f"{where}.examiner_avatar '{examiner}' has no "
                              f"{examiner}.glb in the avatars folder")
    seconds = block.get("seconds_per_question")
    if seconds is not None and not (
            isinstance(seconds, int) and not isinstance(seconds, bool)
            and probe.MIN_SECONDS <= seconds <= probe.MAX_SECONDS):
        errors.append(f"{where}.seconds_per_question must be a whole number "
                      f"{probe.MIN_SECONDS}-{probe.MAX_SECONDS}")

    questions = block.get("questions")
    if not isinstance(questions, list) or len(questions) != probe.QUESTION_COUNT \
            or not all(isinstance(q, dict) for q in questions):
        errors.append(f"{where}.questions must be a list of exactly "
                      f"{probe.QUESTION_COUNT} questions")
        return
    _keys(questions, "question_key", f"{where}.questions", errors)
    domains = [q.get("domain") for q in questions]
    if "diagnosis" not in domains or "investigations" not in domains \
            or not ({"management", "safety"} & set(domains)):
        errors.append(f"{where}.questions: needs one diagnosis, one investigations "
                      f"and one management or safety question")
    for q in questions:
        k = q.get("question_key")
        qw = f"{where} '{k}'"
        if not isinstance(k, str) or not CASE_KEY_RE.match(k) or len(k) > 100:
            errors.append(f"{qw}: question_key must be lower_snake_case")
        if q.get("domain") not in probe.DOMAINS:
            errors.append(f"{qw}: domain '{q.get('domain')}' is not allowed")
        prompt = q.get("prompt")
        if not isinstance(prompt, dict) or not str(prompt.get("ar") or "").strip() \
                or not str(prompt.get("en") or "").strip():
            errors.append(f"{qw}: prompt needs both ar and en")
            prompt = {}
        if not str(q.get("model_answer") or "").strip():
            errors.append(f"{qw}: model_answer is empty")
        if not isinstance(q.get("needs_review"), bool):
            errors.append(f"{qw}: needs_review must be true or false")
        if q.get("source") is None:
            errors.append(f"{qw}: needs a source (url, title, section, quote)")
        else:
            _check_source(q, qw, errors, strict=True)

        points = q.get("key_points")
        if not isinstance(points, list) \
                or not MIN_KEY_POINTS <= len(points) <= MAX_KEY_POINTS \
                or not all(isinstance(p, dict) for p in points):
            errors.append(f"{qw}: key_points must be a list of "
                          f"{MIN_KEY_POINTS}-{MAX_KEY_POINTS} key points")
            continue
        _keys(points, "key", f"{qw} key_points", errors)
        usable = [p for p in points
                  if _check_key_point(p, f"{qw} key point '{p.get('key')}'", errors)]
        asked = f"{prompt.get('ar') or ''} {prompt.get('en') or ''}"
        for hit in probe.score_answer(asked, usable)["hits"]:
            if hit["hit"]:
                errors.append(f"{qw}: the question is leading - its own wording "
                              f"already gives key point '{hit['key']}'")


CASE_KEY_RE = re.compile(r"^[a-z0-9]+(?:_[a-z0-9]+)*$")
PREP_LESSON_RE = re.compile(r"^[a-z0-9]+(?:[.\-][a-z0-9]+)*$")
# دروس OSCE Prep (في المستودع؛ غير موجودة في صورة الـapi ⇒ الفحص بالملف يُتخطّى هناك).
PREP_LESSONS_DIR = os.path.normpath(os.path.join(
    SEEDS_DIR, "..", "..", "mobile", "assets", "osce_prep", "lessons"))
TITLE_DASH = " – "


def _check_display(case, v, errors):
    """case_key: stable id (seed file name). display_title: what students see before
    submit; it must not give the diagnosis away."""
    key = case.get("case_key")
    if not isinstance(key, str) or not CASE_KEY_RE.match(key) or len(key) > 100:
        errors.append("case.case_key must be lower_snake_case (the file name without .json)")
    lesson = case.get("prep_lesson")
    if lesson is not None and (not isinstance(lesson, str) or not PREP_LESSON_RE.match(lesson)):
        errors.append("case.prep_lesson must be a lesson id like im.cvs.chest-pain")
    shown = str(case.get("display_title") or "").strip()
    if not shown:
        errors.append("case.display_title is empty (presenting complaint, no diagnosis)")
        return
    if len(shown) > 200:
        errors.append("case.display_title is longer than 200 characters")
    if TITLE_DASH.strip() in shown:
        errors.append("case.display_title must not contain '–' (it is the complaint only)")
    low = shown.lower()
    title = str(case.get("title") or "")
    diagnosis = title.split(TITLE_DASH, 1)[1].strip().lower() if TITLE_DASH in title else ""
    expected = str(v.get("expected_diagnosis") or "").strip().lower()
    for label, text in (("title diagnosis", diagnosis), ("expected_diagnosis", expected)):
        if text and (text in low or low in text):
            errors.append(f"case.display_title gives the diagnosis away ({label})")


def validate_case(data, avatars_dir=AVATARS_DIR, strict_sources=False):
    """Returns the list of problems found in one case (empty = valid).

    strict_sources=True adds the item-level provenance rules of the newer cases
    (every fact / finding / intervention sourced or authored; quotes <= 15 words).
    """
    errors = []
    for part in ("case", "version", "facts", "findings", "interventions",
                 "rubric", "sources"):
        if part not in data:
            errors.append(f"missing top-level '{part}'")
    if errors:
        return errors

    case, v = data["case"], data["version"]
    for f in ("title", "specialty"):
        if not str(case.get(f) or "").strip():
            errors.append(f"case.{f} is empty")
    if case.get("difficulty", "medium") not in DIFFICULTIES:
        errors.append(f"case.difficulty '{case.get('difficulty')}' is not allowed")
    _check_display(case, v, errors)

    for f in ("patient_name", "chief_complaint", "expected_diagnosis",
              "student_instructions"):
        if not str(v.get(f) or "").strip():
            errors.append(f"version.{f} is empty")
    if not isinstance(v.get("patient_age"), int) or not 0 <= v["patient_age"] <= 120:
        errors.append("version.patient_age must be a whole number 0-120")
    if v.get("patient_sex") not in SEXES:
        errors.append(f"version.patient_sex '{v.get('patient_sex')}' is not allowed")
    limit = v.get("time_limit_minutes")
    if limit is not None and not (isinstance(limit, int) and limit > 0):
        errors.append("version.time_limit_minutes must be a positive whole number")
        limit = None
    time_limit_s = limit * 60 if limit else None
    # مدة وضع الاختبار (اختيارية؛ بلا قيمة = 8 دقائق في الـAPI).
    exam = v.get("exam_minutes")
    if exam is not None and not (isinstance(exam, int) and not isinstance(exam, bool)
                                 and 1 <= exam <= 120):
        errors.append("version.exam_minutes must be a whole number 1-120")

    # ---- avatar and visible signs ----
    settings = v.get("avatar_settings", {})
    if not isinstance(settings, dict):
        errors.append("version.avatar_settings must be an object")
        settings = {}
    if "signs" in settings:
        _check_signs(settings["signs"], "avatar_settings", errors)
    if "auscultation" in settings:
        _check_auscultation(settings["auscultation"], errors)
    if not isinstance(settings.get("dynamic_signs", False), bool):
        errors.append("avatar_settings.dynamic_signs must be true or false")
    if not isinstance(settings.get("show_auscultation_guides", True), bool):
        errors.append(
            "avatar_settings.show_auscultation_guides must be true or false")
    avatar = settings.get("avatar")
    if avatar is not None:
        if not isinstance(avatar, str) or not avatar.strip():
            errors.append("avatar_settings.avatar must be a file name without .glb")
        elif os.path.isdir(avatars_dir) and not os.path.isfile(
                os.path.join(avatars_dir, avatar + ".glb")):
            errors.append(f"avatar_settings.avatar '{avatar}' has no "
                          f"{avatar}.glb in the avatars folder")

    if "review" in data:
        _check_review(data["review"], errors)
    if "post_encounter" in data:
        _check_post_encounter(data["post_encounter"], settings, avatars_dir, errors)

    # ---- facts ----
    facts = _keys(data["facts"], "fact_key", "facts", errors)
    for f in data["facts"]:
        k = f.get("fact_key")
        _check_source(f, f"fact '{k}'", errors, strict_sources)
        if f.get("category") not in FACT_CATEGORIES:
            errors.append(f"fact '{k}': category '{f.get('category')}' is not allowed")
        if not str(f.get("fact_value") or "").strip():
            errors.append(f"fact '{k}': fact_value is empty")
        if not str(f.get("patient_answer") or "").strip():
            errors.append(f"fact '{k}': patient_answer is empty")
    if "presenting_complaint" not in facts:
        errors.append("facts: 'presenting_complaint' is missing "
                      "(the patient's opening line)")

    # ---- findings ----
    findings = _keys(data["findings"], "finding_key", "findings", errors)
    for f in data["findings"]:
        k = f.get("finding_key")
        _check_source(f, f"finding '{k}'", errors, strict_sources)
        if f.get("finding_type") not in FINDING_TYPES:
            errors.append(f"finding '{k}': finding_type "
                          f"'{f.get('finding_type')}' is not allowed")
        if f.get("availability", "on_request") not in AVAILABILITY:
            errors.append(f"finding '{k}': availability "
                          f"'{f.get('availability')}' is not allowed")
        if (f.get("finding_type") == "physical_exam" and "auscultation" in
                f"{k} {f.get('finding_name')}".lower()):
            errors.append(f"finding '{k}': no text auscultation findings - "
                          "the student listens with the stethoscope "
                          "(avatar_settings.auscultation)")
        for field in ("finding_name", "result_text"):
            if not str(f.get(field) or "").strip():
                errors.append(f"finding '{k}': {field} is empty")
        delay = f.get("result_delay_seconds", 0)
        if not isinstance(delay, int) or delay < 0:
            errors.append(f"finding '{k}': result_delay_seconds must be 0 or more")

    # ---- interventions ----
    interventions = _keys(data["interventions"], "intervention_key",
                          "interventions", errors)
    for it in data["interventions"]:
        k = it.get("intervention_key")
        _check_source(it, f"intervention '{k}'", errors, strict_sources)
        if it.get("category") not in INTERVENTION_CATEGORIES:
            errors.append(f"intervention '{k}': category "
                          f"'{it.get('category')}' is not allowed")
        for field in ("label", "response_text"):
            if not str(it.get(field) or "").strip():
                errors.append(f"intervention '{k}': {field} is empty")
        effect = it.get("effect", {})
        if not isinstance(effect, dict):
            errors.append(f"intervention '{k}': effect must be an object")
        elif "signs" in effect:
            _check_signs(effect["signs"], f"intervention '{k}' effect", errors)
        cls = it.get("treatment_class")
        if cls is not None and cls not in TREATMENT_CLASSES:
            errors.append(f"intervention '{k}': treatment_class '{cls}' is not one of "
                          f"{', '.join(TREATMENT_CLASSES)}")
        if cls in DEDUCTED_CLASSES and not str(it.get("class_reason") or "").strip():
            errors.append(f"intervention '{k}': a {cls} treatment needs class_reason "
                          f"(one short sentence from this file, shown in the report)")
        if "class_unsure" in it and not isinstance(it["class_unsure"], bool):
            errors.append(f"intervention '{k}': class_unsure must be true or false")
        opposes = it.get("opposes")
        if opposes is not None:
            rubric_keys = {r.get("criterion_key") for r in data["rubric"]}
            if not isinstance(opposes, list) or not opposes:
                errors.append(f"intervention '{k}': opposes needs a non-empty list")
            else:
                for key in opposes:
                    if key not in rubric_keys:
                        errors.append(f"intervention '{k}': opposes '{key}' is not "
                                      f"a rubric item of the file")
            if cls not in DEDUCTED_CLASSES:
                errors.append(f"intervention '{k}': opposes is only for a wrong or "
                              f"harmful treatment")
    classes = {it.get("intervention_key"): it.get("treatment_class")
               for it in data["interventions"]}

    # ---- rubric ----
    _keys(data["rubric"], "criterion_key", "rubric", errors)
    total = 0
    for item in data["rubric"]:
        k = item.get("criterion_key")
        # rubric items may be unsourced (communication, standard history items)
        _check_source(item, f"rubric '{k}'", errors, strict=False)
        if strict_sources and item.get("source") is not None:
            _check_source(item, f"rubric '{k}'", errors, strict=True)
        if item.get("section") not in SECTIONS:
            errors.append(f"rubric '{k}': section '{item.get('section')}' "
                          f"is not allowed")
        if not str(item.get("criterion_text") or "").strip():
            errors.append(f"rubric '{k}': criterion_text is empty")
        score = item.get("max_score", 1)
        if not isinstance(score, (int, float)) or score <= 0:
            errors.append(f"rubric '{k}': max_score must be more than 0")
        else:
            total += score
        _check_rule(item, facts, findings, interventions, time_limit_s, errors)
        # A treatment's class must agree with the rubric: an item that gives marks
        # for a treatment cannot name a wrong/harmful one, and an item that takes a
        # mark for giving a treatment cannot name the right one.
        rule = item.get("evidence_rule") if isinstance(item.get("evidence_rule"), dict) else {}
        if item.get("evidence_type") == "action":
            for key in rule.get("interventions") or []:
                if classes.get(key) in DEDUCTED_CLASSES:
                    errors.append(f"rubric '{k}': gives marks for '{key}', which is "
                                  f"classed {classes[key]}")
        elif item.get("evidence_type") == "absence":
            if classes.get(rule.get("intervention")) == "right":
                errors.append(f"rubric '{k}': takes a mark for "
                              f"'{rule.get('intervention')}', which is classed right")
    if not data["rubric"]:
        errors.append("rubric is empty")
    pass_mark = v.get("pass_mark")
    if pass_mark is not None and not 0 < pass_mark <= total:
        errors.append(f"version.pass_mark {pass_mark} must be between 1 and "
                      f"the rubric total ({total})")

    # ---- sources ----
    for i, s in enumerate(data["sources"]):
        if not str(s.get("title") or "").strip():
            errors.append(f"sources[{i}]: title is empty")
        if s.get("source_type") not in SOURCE_TYPES:
            errors.append(f"sources[{i}]: source_type "
                          f"'{s.get('source_type')}' is not allowed")
        if not str(s.get("url") or "").startswith("https://"):
            errors.append(f"sources[{i}]: url must start with https://")
        if not str(s.get("used_for") or "").strip():
            errors.append(f"sources[{i}]: used_for is empty")
    return errors


def validate_file(path, strict_sources=False):
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    errors = validate_case(data, strict_sources=strict_sources)
    # The app finds a case by this key (OSCE Prep "practise in the station").
    stem = os.path.splitext(os.path.basename(path))[0]
    case = (data.get("case") or {}) if isinstance(data, dict) else {}
    key = case.get("case_key")
    if key and key != stem:
        errors.append(f"case.case_key '{key}' must equal the file name '{stem}'")
    errors += _check_prep_lesson_file(case.get("prep_lesson"), key)
    return errors


def _check_prep_lesson_file(lesson, key):
    """The report links a missed item to this lesson: the lesson must exist and its
    practice block must point back at this case (same case_key)."""
    if lesson is None or not os.path.isdir(PREP_LESSONS_DIR):
        return []
    path = os.path.join(PREP_LESSONS_DIR, f"{lesson}.json")
    if not os.path.isfile(path):
        return [f"case.prep_lesson '{lesson}' has no lesson file"]
    with open(path, "r", encoding="utf-8") as f:
        practice = (json.load(f).get("practice") or {})
    if practice.get("case_key") != key:
        return [f"case.prep_lesson '{lesson}' practises '{practice.get('case_key')}', not '{key}'"]
    return []


def main(argv):
    strict = "--strict-sources" in argv
    argv = [a for a in argv if a != "--strict-sources"]
    paths = argv or sorted(glob.glob(os.path.join(SEEDS_DIR, "*.json")))
    if not paths:
        print("no case files found")
        return 1
    bad = 0
    for path in paths:
        errors = validate_file(path, strict_sources=strict)
        name = os.path.basename(path)
        if errors:
            bad += 1
            print(f"FAIL {name}: {len(errors)} problem(s)")
            for e in errors:
                print(f"   - {e}")
        else:
            print(f"OK   {name}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
