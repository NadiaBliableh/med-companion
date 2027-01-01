"""How the patient's reply is built (app/osce/patient_reply.py). Pure: no database, no
network, no model. The model's answer is given by hand.

Run:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_patient_reply.py
"""

import glob
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.osce import patient_reply as pr  # noqa: E402

SEEDS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                     "seeds")
_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if extra and not cond else "")
    return bool(cond)


FACTS = [
    {"fact_key": "identity_name", "category": "other", "patient_answer": "أنا فلان."},
    {"fact_key": "pain_site", "category": "presenting_history", "patient_answer": "هون."},
    {"fact_key": "cough", "category": "associated_symptoms", "patient_answer": "لا."},
    {"fact_key": "fever", "category": "associated_symptoms", "patient_answer": "لا."},
    {"fact_key": "smoking", "category": "social_history", "patient_answer": "بدخّن."},
    {"fact_key": "alcohol", "category": "social_history", "patient_answer": "ما بشرب."},
    {"fact_key": "drug_allergy", "category": "allergies", "patient_answer": "ما عندي حساسية."},
    {"fact_key": "food_allergy", "category": "allergies", "patient_answer": "من الفستق."},
    {"fact_key": "empty", "category": "other", "patient_answer": ""},
]
A = {f["fact_key"]: f["patient_answer"] for f in FACTS}


def d(message, keys, label, facts=FACTS):
    return pr.decide(message, keys, label, facts)


def test_parse():
    check("parse: keys in order, each once, strings only",
          pr.parse('{"fact_keys": ["b", "a", "b", 3, null, "a"], "label": "fact"}')
          == (["b", "a"], "fact"))
    check("parse: the old field name and old labels still work",
          pr.parse('{"fact_keys": [], "kind": "greeting"}') == ([], "greeting")
          and pr.parse('{"fact_keys": [], "kind": "small_talk"}') == ([], "off_topic")
          and pr.parse('{"fact_keys": [], "kind": "unknown"}') == ([], "unclear"))
    check("parse: an unknown or missing label is 'unclear'",
          pr.parse('{"fact_keys": [], "label": "banana"}')[1] == "unclear"
          and pr.parse('{}') == ([], "unclear")
          and pr.parse('{"fact_keys": "pain_site", "label": "fact"}') == ([], "fact"))
    for bad in ("not json", "[1, 2]", '"text"'):
        try:
            pr.parse(bad)
            check(f"parse: {bad!r} is refused", False)
        except ValueError:
            check(f"parse: {bad!r} is refused", True)


def test_join_word_for_word():
    one = d("س", ["pain_site"], "fact")
    check("one fact -> its stored answer, unchanged",
          one.reply == A["pain_site"] and one.parts == [A["pain_site"]]
          and one.matched == ["pain_site"] and one.label == "fact", one)
    two = d("س", ["smoking", "pain_site"], "fact")
    check("two facts -> joined by one space, in the order asked, nothing added",
          two.reply == "بدخّن. هون." and two.parts == ["بدخّن.", "هون."], two.reply)
    many = d("س", ["smoking", "pain_site", "alcohol", "drug_allergy"], "fact")
    check("three answers at most; a fourth is neither said nor saved",
          many.parts == [A["smoking"], A["pain_site"], A["alcohol"]]
          and many.matched == ["smoking", "pain_site", "alcohol"], many)
    rep = d("س", ["pain_site", "pain_site", "ghost", "empty", "pain_site"], "fact")
    check("repeated keys, unknown keys and keys without an answer are dropped",
          rep.reply == A["pain_site"] and rep.matched == ["pain_site"], rep)
    same = d("س", ["cough", "fever", "smoking"], "fact")
    check("two facts with the same words: said once, both counted",
          same.reply == "لا. بدخّن." and same.matched == ["cough", "fever", "smoking"],
          same)
    check("every part is a stored answer or a fixed reply (nothing written here)",
          all(p in A.values() for x in (one, two, many, rep, same) for p in x.parts))
    kept = d("س", ["pain_site"], "greeting")
    check("a question with a greeting is answered as the question",
          kept.label == "fact" and kept.reply == A["pain_site"], kept)


def test_labels():
    for label, text in pr.FIXED_REPLIES.items():
        out = d("رسالة", [], label)
        if not (out.reply == text and out.matched == [] and out.label == label
                and out.parts == [text]):
            check(f"label {label}: fixed reply", False, out)
            break
    else:
        check("every label without a fact gives its fixed reply and records nothing",
              True)
    tell = d("يعني بتدخّن والوجع هون، صح؟", ["smoking", "pain_site"], "telling")
    check("telling: facts named in a summary are not recorded",
          tell.reply == "ماشي." and tell.matched == [] and tell.label == "telling", tell)
    nokey = d("س", ["ghost"], "fact")
    check("'fact' with no key of this case -> unclear (no invented answer)",
          nokey.reply == pr.FIXED_REPLIES["unclear"] and nokey.label == "unclear"
          and nokey.model_label == "fact", nokey)
    check("an unknown label is treated as unclear",
          d("س", [], "banana").reply == pr.FIXED_REPLIES["unclear"])
    check("medical_no_answer is 'I don't know', never a denial",
          d("عندك سكري؟", [], "medical_no_answer").reply == "والله ما بعرف.")

    wn = d("يا أبو فلان", ["identity_name"], "wrong_name")
    check("wrong_name: the stored name, identity_name not counted",
          wn.reply == A["identity_name"] and wn.matched == []
          and wn.label == "wrong_name", wn)
    wq = d("يا أبو فلان", ["pain_site", "smoking", "alcohol"], "wrong_name")
    check("wrong_name with questions: the name first, three parts in all",
          wq.parts == [A["identity_name"], A["pain_site"], A["smoking"]]
          and wq.matched == ["pain_site", "smoking"], wq)
    noname = [f for f in FACTS if f["fact_key"] != "identity_name"]
    check("wrong_name in a case with no stored name -> greeting reply",
          d("يا أبو فلان", [], "wrong_name", noname).reply == pr.FIXED_REPLIES["greeting"]
          and d("يا أبو فلان", ["pain_site"], "wrong_name", noname).reply == A["pain_site"])


def test_allergy_words():
    yes = ["عندك حساسية من أي دوا؟", "عندك حساسيه؟", "بتتحسّس من البنسلين؟",
           "في تحسس من أدوية؟", "حسّاس من إشي؟", "حساس عالأسبرين؟", "Any allergies?",
           "are you ALLERGIC to aspirin", "عندك أليرجي؟", "allergy?"]
    no = ["وين الوجع؟", "بتعمل الرجيم؟", "الجرح حساس؟", "عندك سكري؟", "", None]
    check("allergy words found (Arabic with or without marks, English)",
          [t for t in yes if not pr.has_allergy_word(t)] == [],
          [t for t in yes if not pr.has_allergy_word(t)])
    check("no allergy word in other messages",
          [t for t in no if pr.has_allergy_word(t)] == [],
          [t for t in no if pr.has_allergy_word(t)])


def test_allergy_net():
    q = "عندك حساسية؟"
    net = d(q, [], "medical_no_answer")
    check("net: allergy word + no allergy fact + not telling -> drug_allergy",
          net.matched == ["drug_allergy"] and net.reply == A["drug_allergy"]
          and net.allergy_net and net.label == "fact", net)
    check("net: also after 'unclear', 'off_topic' and 'greeting'",
          all(d(q, [], lab).matched == ["drug_allergy"]
              for lab in ("unclear", "off_topic", "greeting")))
    add = d("بتدخّن وعندك حساسية؟", ["smoking"], "fact")
    check("net: added after the facts the classifier found",
          add.matched == ["smoking", "drug_allergy"] and add.allergy_net, add)
    full = d("... وحساسية؟", ["smoking", "pain_site", "alcohol"], "fact")
    check("net: with three facts already, the allergy answer still gets in",
          full.matched == ["smoking", "pain_site", "drug_allergy"]
          and len(full.parts) == 3, full)
    for keys in (["drug_allergy"], ["food_allergy"], ["smoking", "drug_allergy"]):
        got = d(q, keys, "fact")
        if got.allergy_net or got.matched != keys:
            check("net: nothing added when an allergy fact was returned", False, got)
            break
    else:
        check("net: nothing added when the classifier returned an allergy fact "
              "(by key or by category)", True)
    tell = d("منيح، ما عندك حساسية، رح أعطيك أسبرين", [], "telling")
    check("net: not for a statement (telling)",
          tell.matched == [] and not tell.allergy_net and tell.reply == "ماشي.", tell)
    check("net: not without an allergy word",
          d("بتاخذ أدوية؟", [], "medical_no_answer").matched == [])
    none = [f for f in FACTS if f["fact_key"] != "drug_allergy"]
    check("net: a case with no drug_allergy fact gets nothing added",
          d(q, [], "medical_no_answer", none).reply == pr.FIXED_REPLIES["medical_no_answer"])
    wn = d("يا أبو فلان عندك حساسية؟", [], "wrong_name")
    check("net: works together with a wrong name",
          wn.parts == [A["identity_name"], A["drug_allergy"]]
          and wn.matched == ["drug_allergy"], wn)


def test_prompt():
    pairs = [("identity_name", "Name: X"), ("pain_site", "Central chest"),
             ("drug_allergy", "No known drug allergies")]
    system, user = [m["content"] for m in pr.build_messages(
        "من متى؟", pairs, previous=("وين الوجع؟", "هون."), patient_name="فلان")]
    check("prompt: every label is explained", all(lab in system for lab in pr.LABELS),
          [lab for lab in pr.LABELS if lab not in system])
    check("prompt: the model chooses, the JSON shape is given",
          '{"fact_keys": [..], "label": "<one label>"}' in system
          and "never write the patient's answer" in system)
    check("prompt: facts as key: value, then context, then the new message last",
          "- pain_site: Central chest" in user and "Patient's name: فلان" in user
          and "Student: وين الوجع؟\nPatient: هون." in user
          and user.endswith("New student message:\nمن متى؟"), user)
    check("prompt: no stored Arabic answer and no fixed reply is sent",
          not any(t in system + user for t in pr.FIXED_REPLIES.values()))
    plain = pr.build_messages("مرحبا", [("identity_name", "Name: X")])
    check("prompt: key examples only for keys the case has; no context block when none",
          "pain_site" not in plain[0]["content"]
          and "drug_allergy" not in plain[0]["content"]
          and "Previous exchange" not in plain[1]["content"]
          and "pain_site" in system and "drug_allergy" in system)
    long = pr.build_messages("س", pairs, previous=("ك" * 900, "ر" * 900))[1]["content"]
    check("prompt: a long previous exchange is cut", len(long) < 900, len(long))


def test_all_cases():
    """The fixed replies and the net must work for every case file."""
    files = sorted(glob.glob(os.path.join(SEEDS, "*.json")))
    bad = []
    for path in files:
        data = json.load(open(path, encoding="utf-8"))
        facts, name = data["facts"], os.path.basename(path)
        answers = {f["fact_key"]: f["patient_answer"] for f in facts}
        if "identity_name" not in answers or "drug_allergy" not in answers:
            bad.append((name, "no identity_name or drug_allergy"))
        if d("يا فلان", [], "wrong_name", facts).reply != answers.get("identity_name"):
            bad.append((name, "wrong_name"))
        if d("عندك حساسية؟", [], "unclear", facts).matched != ["drug_allergy"]:
            bad.append((name, "net"))
        for f in facts:                 # the net stays quiet for any allergy fact
            if f["category"] == "allergies" and d(
                    "عندك حساسية؟", [f["fact_key"]], "fact", facts).allergy_net:
                bad.append((name, f["fact_key"]))
    check(f"all {len(files)} cases: name correction and allergy net behave", bad == [],
          bad)
    check("16 case files", len(files) == 16, len(files))


def run():
    test_parse()
    test_join_word_for_word()
    test_labels()
    test_allergy_words()
    test_allergy_net()
    test_prompt()
    test_all_cases()
    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
