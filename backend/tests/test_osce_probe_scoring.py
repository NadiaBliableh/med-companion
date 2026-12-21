"""Post-Encounter Probe: pure scoring tests (no database, no network).

Run:  .\\.venv\\Scripts\\python.exe tests\\test_osce_probe_scoring.py
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.osce import probe  # noqa: E402
from app.osce.scoring import _normalize  # noqa: E402

SEED = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                    "seeds", "abu_ahmad_stemi.json")
_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label, ("- " + str(extra)) if extra else "")


def hit_keys(text, key_points):
    return [h["key"] for h in probe.score_answer(text, key_points)["hits"] if h["hit"]]


KP = [
    {"key": "syn", "label": "Synonyms", "synonyms": ["aspirin", "أسبرين"]},
    {"key": "both", "label": "Any + and_any", "any": ["oxygen", "أكسجين"],
     "and_any": ["below 90", "أقل من 90"]},
    {"key": "grp", "label": "Groups", "min_groups": 2,
     "groups": {"a": ["fbc"], "b": ["glucose"], "c": ["lipid"]}},
]


def test_rule_shapes():
    check("synonyms: any one word hits", hit_keys("give Aspirin now", KP) == ["syn"])
    check("any without and_any word: no hit", "both" not in hit_keys("oxygen for all", KP))
    check("any + and_any: hit", "both" in hit_keys("oxygen only if below 90", KP))
    check("groups: one group is not enough", "grp" not in hit_keys("send FBC", KP))
    check("groups: two groups hit", "grp" in hit_keys("FBC and glucose", KP))
    res = probe.score_answer("aspirin, oxygen if below 90, FBC, lipids", KP)
    check("score = key points hit / total",
          (res["points_hit"], res["points_total"]) == (3, 3), res)
    check("hit rows keep key and label",
          res["hits"][0] == {"key": "syn", "label": "Synonyms", "hit": True}, res["hits"][0])


def test_arabic_and_digits():
    check("hamza and diacritics are normalised", hit_keys("نعطي الأَسْبِرين فورًا", KP) == ["syn"])
    check("Arabic-Indic digits match ASCII digits",
          "both" in hit_keys("أكسجين فقط إذا التشبع أقل من ٩٠", KP))
    check("punctuation between words is ignored",
          "both" in hit_keys("Oxygen: below-90 only.", KP))
    check("prepare() output is stable under _normalize",
          _normalize(probe.prepare("ST-elevation، V1–V4 (٣٠٠)!"))
          == probe.prepare("ST-elevation، V1–V4 (٣٠٠)!") == "st elevation v1 v4 300")
    check("word_size counts letters and digits only",
          probe.word_size("U&E") == 2 and probe.word_size(" v1 – v4 ") == 4)


def test_edge_cases():
    res = probe.score_answer("", KP)
    check("empty answer: 0 of N", (res["points_hit"], res["points_total"]) == (0, 3), res)
    check("None answer: 0 of N", probe.score_answer(None, KP)["points_hit"] == 0)
    check("no key points: 0 of 0",
          probe.score_answer("anything", [])
          == {"hits": [], "points_hit": 0, "points_total": 0})
    check("a key point counts once however often it is said",
          probe.score_answer("aspirin aspirin أسبرين", KP)["points_hit"] == 1)
    check("key point without a rule shape never hits",
          hit_keys("anything", [{"key": "x", "label": "X"}]) == [])
    # Documented limit of deterministic matching: negation is not understood.
    check("negation still hits (documented limit)",
          hit_keys("I would not give aspirin", KP) == ["syn"])


def test_examiner_avatar():
    ea = probe.examiner_avatar
    check("case choice wins", ea({"examiner_avatar": "female_old"}, {"avatar": "male_mid"}, "male")
          == "female_old")
    check("default: male patient -> female_mid", ea(None, {"avatar": "male_mid"}, "male") == "female_mid")
    check("default: female patient -> male_mid", ea({}, {"avatar": "female_old"}, "female") == "male_mid")
    check("never the patient's own avatar (choice ignored)",
          ea({"examiner_avatar": "male_mid"}, {"avatar": "male_mid"}, "male") == "female_mid")
    check("never the patient's own avatar (default swapped)",
          ea(None, {"avatar": "female_mid"}, "male") == "male_mid")
    check("unknown sex falls back", ea(None, {}, "unknown") == "female_mid")
    check("seconds: default 45, case value, bad value ignored",
          (probe.seconds_per_question(None), probe.seconds_per_question({"seconds_per_question": 60}),
           probe.seconds_per_question({"seconds_per_question": 5})) == (45, 60, 45))


def test_stemi_content():
    """The real abu_ahmad block: model answers hit every key point; the wording of a
    question hits none (not leading); a bilingual spoken-style answer is understood."""
    with open(SEED, "r", encoding="utf-8") as f:
        block = json.load(f)["post_encounter"]
    qs = {q["question_key"]: q for q in block["questions"]}
    check("three questions", len(qs) == 3, list(qs))
    for key, q in qs.items():
        res = probe.score_answer(q["model_answer"], q["key_points"])
        missed = [h["key"] for h in res["hits"] if not h["hit"]]
        asked = q["prompt"]["ar"] + " " + q["prompt"]["en"]
        check(f"{key}: the question's wording hits nothing",
              probe.score_answer(asked, q["key_points"])["points_hit"] == 0)
        check(f"{key}: model answer hits every key point", not missed, missed)
    spoken = "احتشاء أمامي، في ارتفاع ST في V1 to V4 مع reciprocal changes، والشريان هو LAD"
    check("code-switched answer: 4 of 4 on the diagnosis question",
          probe.score_answer(spoken, qs["pep_dx_evidence"]["key_points"])["points_hit"] == 4,
          hit_keys(spoken, qs["pep_dx_evidence"]["key_points"]))
    mx = "نتأكد من الحساسية، أسبرين ٣٠٠، قسطرة فورية، مورفين، وأكسجين فقط إذا التشبع أقل من ٩٠"
    check("Arabic management answer: 5 of 5",
          probe.score_answer(mx, qs["pep_mx_immediate"]["key_points"])["points_hit"] == 5,
          hit_keys(mx, qs["pep_mx_immediate"]["key_points"]))
    check("unrelated answer: 0 hits on every question",
          all(probe.score_answer("لا أعرف", q["key_points"])["points_hit"] == 0
              for q in qs.values()))


def run():
    test_rule_shapes()
    test_arabic_and_digits()
    test_edge_cases()
    test_examiner_avatar()
    test_stemi_content()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
