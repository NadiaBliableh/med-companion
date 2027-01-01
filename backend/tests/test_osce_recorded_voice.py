"""Recorded patient voice (app/osce/recorded_voice.py). No network, no voice service.

Part 1 needs no database: the text of every fact and of every fixed reply of
abu_ahmad_stemi must be EXACTLY the text spoken in the recorded file (the voice
manifest). If an answer is reworded in the case file, this test fails until the
line is recorded again and the manifest updated.

Part 2 uses the test database only (MED_TEST_DB, default med_companion_test); every
test seeds inside one transaction that is rolled back.

Run:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_recorded_voice.py
"""

import json
import os
import sys
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.config import settings  # noqa: E402
from app.osce import patient_reply, recorded_voice, schemas  # noqa: E402
from app.osce import service as osce  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
CASE_KEY = "abu_ahmad_stemi"
VOICE = "abu_ahmad"
SEEDS = os.path.dirname(os.path.abspath(seed_mod.__file__))
CASE_FILE = os.path.join(SEEDS, CASE_KEY + ".json")
VOICE_DIR = os.path.join(recorded_voice.VOICE_DIR, VOICE)

_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if extra and not cond else "")
    return bool(cond)


def _load(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def _mp3(path):
    """(is layer III, mono, frames) of an MP3 file, read from its frame headers."""
    data = open(path, "rb").read()
    pos = 0
    if data[:3] == b"ID3":
        pos = 10 + ((data[6] & 127) << 21 | (data[7] & 127) << 14
                    | (data[8] & 127) << 7 | (data[9] & 127))
    head = int.from_bytes(data[pos:pos + 4], "big")
    sync = (head >> 21) == 0x7FF and ((head >> 17) & 3) == 1
    return sync, ((head >> 6) & 3) == 3, len(data)


# ------------------------- Part 1: texts and files -------------------------


def test_manifest_matches_the_case_and_the_fixed_replies():
    manifest = _load(os.path.join(VOICE_DIR, "manifest.json"))
    lines = manifest["lines"]
    spoken = {line["key"]: line["text"] for line in lines}
    facts = {f["fact_key"]: f["patient_answer"] for f in _load(CASE_FILE)["facts"]}

    check("case file maps to this voice",
          recorded_voice.voice_for_case(CASE_KEY) == VOICE
          and manifest.get("case") == CASE_KEY, recorded_voice.voice_for_case(CASE_KEY))
    check("manifest: no key and no text twice",
          len(spoken) == len(lines) and len({l["text"] for l in lines}) == len(lines))

    # every fact of the case: stored text == spoken text
    wrong = sorted(k for k, text in facts.items() if spoken.get(k) != text)
    check("every fact's patient_answer is exactly the spoken text", wrong == [],
          [(k, facts[k], spoken.get(k)) for k in wrong])
    # every fixed reply: stored text == spoken text (reply_<label> in the manifest)
    wrong = sorted(label for label, text in patient_reply.FIXED_REPLIES.items()
                   if spoken.get("reply_" + label) != text)
    check("every fixed reply is exactly the spoken text", wrong == [],
          [(k, patient_reply.FIXED_REPLIES[k], spoken.get("reply_" + k)) for k in wrong])
    # nothing recorded for a text that no longer exists
    known = set(facts) | {"reply_" + label for label in patient_reply.FIXED_REPLIES}
    extra = sorted(set(spoken) - known)
    check("no recorded line without a fact or a fixed reply", extra == [], extra)
    check("78 lines: 68 facts + 10 fixed replies",
          len(lines) == 78 and len(facts) == 68
          and len(patient_reply.FIXED_REPLIES) == 10, (len(lines), len(facts)))

    # every file is there, is an MP3 (layer III) and is mono
    bad = []
    for line in lines:
        path = os.path.join(VOICE_DIR, line["file"])
        if not os.path.isfile(path):
            bad.append((line["file"], "missing"))
            continue
        ok, mono, size = _mp3(path)
        if not (ok and mono and size > 2000):
            bad.append((line["file"], ok, mono, size))
    check("every file exists and is a mono MP3", bad == [], bad)
    on_disk = sorted(f for f in os.listdir(VOICE_DIR) if f.endswith(".mp3"))
    check("no MP3 in the folder that the manifest does not list",
          on_disk == sorted(l["file"] for l in lines),
          set(on_disk) ^ {l["file"] for l in lines})
    check("the loader sees all 78 lines", len(recorded_voice.lines(VOICE)) == 78,
          len(recorded_voice.lines(VOICE)))


def test_every_file_has_its_mouth_timing():
    """lipsync.json beside the manifest: the measured mouth timing of each file."""
    lines = _load(os.path.join(VOICE_DIR, "manifest.json"))["lines"]
    data = _load(os.path.join(VOICE_DIR, "lipsync.json"))
    files = data.get("files") or {}
    check("timing file: times in ms, Oculus shape names",
          data.get("unit") == "ms" and "Oculus" in str(data.get("shapes")), data.get("unit"))
    names = [l["file"] for l in lines]
    check("every manifest file has a timing, and no timing is for another file",
          sorted(files) == sorted(names), set(files) ^ set(names))
    keys = {l["file"]: l["key"] for l in lines}
    check("each timing carries the key of its line",
          all(files[f].get("key") == keys[f] for f in names if f in files))

    uneven, order, late, names_bad, speech = [], [], [], [], []
    for f in names:
        t = files.get(f) or {}
        vis, vt, vd = t.get("visemes") or [], t.get("vtimes") or [], t.get("vdurations") or []
        dur = t.get("duration") or 0
        if not (len(vis) == len(vt) == len(vd) and len(vis) > 0):
            uneven.append((f, len(vis), len(vt), len(vd)))
            continue
        if any(b < a for a, b in zip(vt, vt[1:])) or vt[0] < 0:
            order.append(f)
        if any(d <= 0 for d in vd) or max(a + d for a, d in zip(vt, vd)) > dur:
            late.append((f, dur, max(a + d for a, d in zip(vt, vd))))
        if set(vis) - recorded_voice.VISEMES or "sil" in vis:
            names_bad.append((f, sorted(set(vis) - recorded_voice.VISEMES)))
        ss, se = t.get("speech_start"), t.get("speech_end")
        pauses = t.get("pauses") or []
        # the last sound may fade up to 60 ms after the measured end of speech
        # (6 files, 49 ms at most); it never passes the end of the file (above)
        if not (0 <= ss < se <= dur and vt[0] >= ss - 1 and vt[-1] + vd[-1] <= se + 60
                and all(ss <= a < b <= se for a, b in pauses)
                and all(b <= c for (_, b), (c, _) in zip(pauses, pauses[1:]))):
            speech.append(f)
    check("the three lists of a file have the same length", uneven == [], uneven)
    check("times go up", order == [], order)
    check("nothing ends after the file does", late == [], late)
    check("only known mouth shapes", names_bad == [], names_bad)
    check("speech start, speech end and pauses lie inside the file, shapes within the speech",
          speech == [], speech)

    # the loader gives the same timing, and only for a real file of the voice
    t = recorded_voice.timing(VOICE, "01_presenting_complaint.mp3")
    src = files["01_presenting_complaint.mp3"]
    check("the loader returns the file's timing unchanged",
          t is not None and t["visemes"] == src["visemes"] and t["vtimes"] == src["vtimes"]
          and t["vdurations"] == src["vdurations"] and t["duration"] == src["duration"]
          and "key" not in t, t and sorted(t))
    check("all 78 files pass the loader's own check",
          all(recorded_voice.timing(VOICE, f) is not None for f in names))
    check("no timing for an unknown file, voice or a path",
          recorded_voice.timing(VOICE, "zz_nothing.mp3") is None
          and recorded_voice.timing("nobody", "01_presenting_complaint.mp3") is None
          and recorded_voice.timing("../abu_ahmad", "01_presenting_complaint.mp3") is None
          and recorded_voice.timing(VOICE, "../abu_ahmad/01_presenting_complaint.mp3") is None)

    good = {"duration": 1000, "speech_start": 100, "speech_end": 900, "pauses": [],
            "visemes": ["PP", "aa"], "vtimes": [100, 200], "vdurations": [100, 300]}
    clean = recorded_voice._clean_timing
    bad = [dict(good, vtimes=[200, 100]), dict(good, vdurations=[100]),
           dict(good, visemes=["PP", "xx"]), dict(good, vdurations=[100, 900]),
           dict(good, duration=0), dict(good, vtimes=[100, "200"]), dict(good, visemes=[]),
           dict(good, vtimes=[]), dict(good, vdurations=[100, 0]), None, []]
    check("a timing that does not hold together is dropped, not repaired",
          clean(good) == good and all(clean(b) is None for b in bad),
          [i for i, b in enumerate(bad) if clean(b) is not None])


def test_plan_parts_or_nothing():
    facts = {f["fact_key"]: f["patient_answer"] for f in _load(CASE_FILE)["facts"]}
    join = patient_reply.JOINER.join

    one = recorded_voice.plan(CASE_KEY, facts["pain_site"])
    check("single answer -> its one file",
          [p["file"] for p in one] == ["02_pain_site.mp3"]
          and one[0]["text"] == facts["pain_site"], one)
    keys = ["pain_onset", "sweating", "drug_allergy"]
    three = recorded_voice.plan(CASE_KEY, join(facts[k] for k in keys))
    check("joined reply -> one file per part, in order, texts exactly the stored ones",
          [p["text"] for p in three] == [facts[k] for k in keys]
          and [p["file"] for p in three] == ["03_pain_onset.mp3", "20_sweating.mp3",
                                            "50_drug_allergy.mp3"], three)
    check("each part of a plan carries the timing of its own file",
          one[0]["timing"] == recorded_voice.timing(VOICE, "02_pain_site.mp3")
          and [p["timing"] for p in three] == [
              recorded_voice.timing(VOICE, f) for f in
              ("03_pain_onset.mp3", "20_sweating.mp3", "50_drug_allergy.mp3")]
          and all(p["timing"] for p in three))
    name = recorded_voice.plan(
        CASE_KEY, join([facts["identity_name"], facts["pain_site"]]))
    check("wrong-name reply (name, then an answer) is fully recorded",
          name is not None and len(name) == 2, name)
    for label, text in patient_reply.FIXED_REPLIES.items():
        p = recorded_voice.plan(CASE_KEY, text)
        if not (p and len(p) == 1 and p[0]["text"] == text):
            check(f"fixed reply {label} has its file", False, p)
            break
    else:
        check("every fixed reply has its file", True)

    # any part without a file -> no recorded voice at all for this reply
    mixed = join([facts["pain_site"], "نصّ غير مسجَّل."])
    check("one part without a file -> None (never two voices in one reply)",
          recorded_voice.plan(CASE_KEY, mixed) is None)
    check("changed wording (one letter) -> None",
          recorded_voice.plan(CASE_KEY, facts["pain_site"] + "!") is None
          and recorded_voice.plan(CASE_KEY, "") is None)
    four = join(facts[k] for k in ["pain_onset", "sweating", "drug_allergy", "smoking"])
    check("more parts than a reply can have -> None",
          recorded_voice.plan(CASE_KEY, four) is None)
    check("a case without a recorded voice -> None",
          recorded_voice.plan("abu_jihad_copd", patient_reply.FIXED_REPLIES["greeting"])
          is None and recorded_voice.plan(None, "x") is None)

    # opening line: its own recording, else the presenting_complaint recording
    own = recorded_voice.plan(CASE_KEY, facts["presenting_complaint"], opening=True)
    old = recorded_voice.plan(CASE_KEY, "نصّ افتتاح قديم غير مسجَّل", opening=True)
    check("opening line -> the presenting_complaint recording, also for an old text",
          [p["file"] for p in own] == ["01_presenting_complaint.mp3"]
          and [p["file"] for p in old] == ["01_presenting_complaint.mp3"]
          and old[0]["text"] == facts["presenting_complaint"], (own, old))
    check("a later message with an unrecorded text is not given the opening file",
          recorded_voice.plan(CASE_KEY, "نصّ افتتاح قديم غير مسجَّل") is None)


def test_sharing_a_voice_and_bad_names():
    real = recorded_voice.voice_for_case
    recorded_voice.voice_for_case = lambda key: VOICE if key == "other_case" else real(key)
    try:
        p = recorded_voice.plan("other_case", patient_reply.FIXED_REPLIES["thanks"])
        check("a second case can share the voice (lookup is by text)",
              p is not None and p[0]["file"] == "76_reply_thanks.mp3", p)
    finally:
        recorded_voice.voice_for_case = real
    check("a voice name cannot leave the folder",
          recorded_voice.lines("../abu_ahmad") == []
          and recorded_voice.lines("") == [] and recorded_voice.lines("nope") == [])


# ------------------------- Part 2: through a session -------------------------


def _connect():
    return psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row,
    )


class FakeGroq:
    def __init__(self, classifier):
        self.classifier, self.calls = classifier, 0

    def __call__(self, messages, *, temperature, json_mode, model=None):
        self.calls += 1
        return json.dumps(self.classifier, ensure_ascii=False)


@contextmanager
def ctx(fake):
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn

    def _no_tts(*a, **k):
        raise AssertionError("the voice service must not be called in this test")

    saved = (seed_mod.get_connection, osce.get_connection, osce._groq_chat,
             osce._groq_tts)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._groq_chat = fake
    osce._groq_tts = _no_tts
    try:
        yield conn
    finally:
        (seed_mod.get_connection, osce.get_connection, osce._groq_chat,
         osce._groq_tts) = saved
        conn.rollback()
        conn.close()


def _mk_student(conn, name):
    uid = conn.execute(
        "INSERT INTO public.users (full_name, email, password_hash, role) "
        "VALUES (%s, %s, 'x', 'student') RETURNING id;",
        (name, f"{name.replace(' ', '.').lower()}@test.local"),
    ).fetchone()["id"]
    conn.execute(
        "INSERT INTO public.student_profiles (user_id, university, study_year, "
        "preferred_language) VALUES (%s, 'Test U', 'year_4', 'ar');", (uid,))
    return uid


def _case_id(conn, file=CASE_FILE):
    return seed_mod.seed_case(file)[0]


def _opening_id(conn, session_id):
    return conn.execute(
        "SELECT id FROM public.session_messages WHERE session_id=%s "
        "AND sequence_number=1;", (session_id,)).fetchone()["id"]


def _code(fn, *args):
    try:
        fn(*args)
    except HTTPException as exc:
        return exc.status_code
    return None


def test_voice_of_a_message():
    fake = FakeGroq({"fact_keys": ["pain_site", "sweating"], "label": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Voice One")
        other = _mk_student(conn, "Voice Other")
        sess = osce.create_session(uid, _case_id(conn))
        sid = sess["session_id"]
        files = {l["text"]: l["file"] for l in recorded_voice.lines(VOICE)}

        # the opening line
        oid = _opening_id(conn, sid)
        voice = osce.get_patient_voice(sid, uid, oid)
        check("opening line: recorded, one part, its text is the stored text",
              voice["source"] == "recorded" and voice["gap_ms"] == 300
              and [p["text"] for p in voice["parts"]] == [sess["opening_line"]], voice)
        check("opening line: the measured mouth timing comes with the plan",
              voice["parts"][0]["timing"]
              == recorded_voice.timing(VOICE, "01_presenting_complaint.mp3")
              and schemas.PatientVoiceResponse(**voice).parts[0].timing.visemes
              == voice["parts"][0]["timing"]["visemes"])
        with open(os.path.join(VOICE_DIR, "01_presenting_complaint.mp3"), "rb") as fh:
            check("opening line: part 0 is the presenting_complaint file",
                  osce.get_patient_voice_part(sid, uid, oid, 0) == fh.read())

        # a joined reply
        out = osce.post_message(sid, uid, "وين الوجع وبتعرق؟")
        mid = out["patient_message_id"]
        voice = osce.get_patient_voice(sid, uid, mid)
        texts = [p["text"] for p in voice["parts"]]
        check("joined reply: recorded, two parts, joined they are the reply",
              voice["source"] == "recorded" and len(texts) == 2
              and patient_reply.JOINER.join(texts) == out["reply"], voice)
        same = True
        for i, text in enumerate(texts):
            with open(os.path.join(VOICE_DIR, files[text]), "rb") as fh:
                same = same and osce.get_patient_voice_part(sid, uid, mid, i) == fh.read()
        check("joined reply: each part is the file of its own text", same)
        check("joined reply: each part has the timing of its own file",
              [p["timing"] for p in voice["parts"]]
              == [recorded_voice.timing(VOICE, files[t]) for t in texts]
              and all(p["timing"] for p in voice["parts"]))
        check("part out of range -> 404",
              _code(osce.get_patient_voice_part, sid, uid, mid, 2) == 404)
        check("another student's session -> 404 (plan and part)",
              _code(osce.get_patient_voice, sid, other, mid) == 404
              and _code(osce.get_patient_voice_part, sid, other, mid, 0) == 404)
        check("a student message has no voice -> 404",
              _code(osce.get_patient_voice, sid, uid, mid - 1) == 404)

        # an old opening text (session made before the new wording was seeded)
        conn.execute("UPDATE public.session_messages SET message_text=%s WHERE id=%s;",
                     ("دكتور، صدري موجعني كتير…", oid))
        voice = osce.get_patient_voice(sid, uid, oid)
        check("old opening text -> the presenting_complaint recording and its text",
              voice["source"] == "recorded"
              and [p["text"] for p in voice["parts"]] == [sess["opening_line"]], voice)
        # a reply with a part that is not recorded -> generated voice for all of it
        conn.execute("UPDATE public.session_messages SET message_text=%s WHERE id=%s;",
                     (out["reply"] + " جملة غير مسجَّلة.", mid))
        voice = osce.get_patient_voice(sid, uid, mid)
        check("a part without a file -> the whole reply uses the generated voice",
              voice == {"source": "generated", "gap_ms": 0, "parts": []}, voice)
        check("... and no recorded part is served for it",
              _code(osce.get_patient_voice_part, sid, uid, mid, 0) == 404)
        check("the voice service was never called", fake.calls == 1, fake.calls)


def test_other_cases_keep_the_generated_voice():
    fake = FakeGroq({"fact_keys": [], "label": "greeting"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Voice Two")
        case_id = _case_id(conn, os.path.join(SEEDS, "abu_jihad_copd.json"))
        sess = osce.create_session(uid, case_id)
        sid = sess["session_id"]
        out = osce.post_message(sid, uid, "مرحبا")
        for mid in (_opening_id(conn, sid), out["patient_message_id"]):
            voice = osce.get_patient_voice(sid, uid, mid)
            if voice["source"] != "generated":
                check("a case without recordings uses the generated voice", False, voice)
                break
        else:
            check("a case without recordings uses the generated voice "
                  "(opening line and replies)", True)


def run():
    test_manifest_matches_the_case_and_the_fixed_replies()
    test_every_file_has_its_mouth_timing()
    test_plan_parts_or_nothing()
    test_sharing_a_voice_and_bad_names()
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP database part: cannot reach test DB '{TEST_DB}': {exc}")
    else:
        test_voice_of_a_message()
        test_other_cases_keep_the_generated_voice()

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
