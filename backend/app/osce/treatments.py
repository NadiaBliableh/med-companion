"""Treatment classes of an OSCE case, read from its case file.

Each treatment or escalation option in `seeds/<case_key>.json` may carry:

    "treatment_class": "right" | "acceptable" | "wrong" | "harmful",
    "class_reason":    one short sentence taken from the same case file,
    "class_unsure":    true when a doctor still has to confirm the class,
    "opposes":         rubric items this option is the opposite of (report note only).

    right      = the correct treatment here.
    acceptable = not needed, does no harm: no deduction.
    wrong      = not indicated here.
    harmful    = can hurt this patient.

Only `wrong` and `harmful` cost marks (settings OSCE_WRONG_TREATMENT_MARKS and
OSCE_HARMFUL_TREATMENT_MARKS). An option with no class is `acceptable`.

The classes are read from the file, not from the database: there is no column for
them (no migration). The image ships `seeds/` beside the app. They are used once,
when a station is submitted; the deductions are then saved with the result, so a
later change of a class never changes a finished station.
"""

import json
import re
from functools import lru_cache

from app.config import BASE_DIR

CLASSES = ("right", "acceptable", "wrong", "harmful")
DEFAULT_CLASS = "acceptable"
SEEDS_DIR = BASE_DIR / "seeds"
_KEY_RE = re.compile(r"^[a-z0-9_]{1,100}$")


def _first_source_title(item):
    src = item.get("source")
    if isinstance(src, dict):
        src = [src]
    for s in src if isinstance(src, list) else []:
        if isinstance(s, dict) and s.get("title"):
            return s["title"]
    return None


def from_case_data(data):
    """{intervention_key: {"class", "reason", "source"}} from a loaded case file."""
    out = {}
    for it in (data or {}).get("interventions") or []:
        key = it.get("intervention_key")
        if not key:
            continue
        cls = it.get("treatment_class")
        out[key] = {
            "class": cls if cls in CLASSES else DEFAULT_CLASS,
            "reason": (it.get("class_reason") or None),
            "source": _first_source_title(it),
            "opposes": [k for k in (it.get("opposes") or []) if isinstance(k, str)],
        }
    return out


@lru_cache(maxsize=64)
def _from_file(case_key):
    if not case_key or not _KEY_RE.match(case_key):
        return {}
    path = SEEDS_DIR / f"{case_key}.json"
    try:
        with open(path, "r", encoding="utf-8") as f:
            return from_case_data(json.load(f))
    except (OSError, ValueError):
        return {}      # no file (or unreadable): every option is acceptable


def classes_for(case_key):
    """Classes of the case's options; {} when the case has no file."""
    return {key: dict(info) for key, info in _from_file(case_key).items()}
