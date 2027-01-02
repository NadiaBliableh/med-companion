"""اختبارات محادثة OSCE النصّية (step 1b). Groq مُستبدَل (mock) — لا مكالمات حقيقية.

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB، افتراضيًا med_companion_test). كل
اختبار يزرع داخل معاملة واحدة تُتراجَع في النهاية.

شرط مسبق: المخطط + migrations 005 و006 محمّلة على قاعدة الاختبار.

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_osce_chat.py
"""

import json
import os
import sys
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:  # السماح بطباعة العربية على console بترميز cp1252
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from pydantic import SecretStr  # noqa: E402

from app.config import settings  # noqa: E402
from app.osce import patient_reply  # noqa: E402
from app.osce import service as osce  # noqa: E402
from seeds import seed_case as seed_mod  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
REAL_GROQ_CHAT = osce._groq_chat  # الدالة الحقيقية، لاختبار المهلة (الشبكة مستبدَلة تحتها)
SEED_FILE = seed_mod.DEFAULT_SEED


def _connect():
    return psycopg.connect(
        host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
        user=settings.db_user, password=settings.db_password.get_secret_value(),
        autocommit=False, row_factory=dict_row,
    )


class FakeGroq:
    """بديل _groq_chat: يسجّل المكالمات ويُرجع ردودًا معلّبة حسب json_mode."""

    def __init__(self, classifier=None, phrasing="يا دكتور، بوجعني صدري.",
                 fail=False):
        self.calls = []
        self.classifier = classifier or {"fact_keys": [], "kind": "unknown"}
        self.phrasing = phrasing
        self.fail = fail

    def __call__(self, messages, *, temperature, json_mode, model=None):
        self.calls.append({"messages": messages, "temperature": temperature,
                           "json_mode": json_mode, "model": model})
        if self.fail:
            raise osce.GroqUnavailable("mock failure")
        if json_mode:
            return json.dumps(self.classifier, ensure_ascii=False)
        return self.phrasing

    @property
    def phrasing_calls(self):
        return [c for c in self.calls if not c["json_mode"]]


@contextmanager
def ctx(fake):
    """معاملة مشتركة: يراها seed_case والخدمة؛ و_groq_chat مُستبدَل."""
    conn = _connect()

    @contextmanager
    def _shared():
        yield conn

    s_orig, o_orig, g_orig = (seed_mod.get_connection,
                              osce.get_connection, osce._groq_chat)
    seed_mod.get_connection = _shared
    osce.get_connection = _shared
    osce._groq_chat = fake
    try:
        yield conn
    finally:
        seed_mod.get_connection = s_orig
        osce.get_connection = o_orig
        osce._groq_chat = g_orig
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


def _seqs(conn, session_id):
    return conn.execute(
        "SELECT sequence_number, speaker FROM public.session_messages "
        "WHERE session_id=%s ORDER BY sequence_number;", (session_id,)
    ).fetchall()


_results = []


def check(label, cond, extra=""):
    _results.append((bool(cond), label))
    print(("PASS" if cond else "FAIL"), label,
          ("- " + str(extra)) if extra else "")
    return bool(cond)


# ------------------------------ الاختبارات ------------------------------


def test_unknown_key_dropped():
    fake = FakeGroq(classifier={"fact_keys": ["pain_site", "not_a_real_key"],
                                "kind": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Key Drop")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid, "وين الوجع؟")
        check("unknown classifier key dropped", out["matched_fact_keys"] ==
              ["pain_site"], out["matched_fact_keys"])
        saved = conn.execute(
            "SELECT matched_fact_keys FROM public.session_messages "
            "WHERE session_id=%s AND speaker='student';",
            (sess["session_id"],)).fetchone()["matched_fact_keys"]
        check("saved student matched_fact_keys = [pain_site]",
              saved == ["pain_site"], saved)
        # patient_message_id يطابق صفّ المريض الأخير المحفوظ
        pid = conn.execute(
            "SELECT id FROM public.session_messages WHERE session_id=%s "
            "AND speaker='patient' ORDER BY sequence_number DESC LIMIT 1;",
            (sess["session_id"],)).fetchone()["id"]
        check("post_message returns patient_message_id",
              out.get("patient_message_id") == pid, out.get("patient_message_id"))


def test_unknown_question_fixed_reply():
    fake = FakeGroq(classifier={"fact_keys": [], "kind": "unknown"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Unknown Q")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid, "شو رأيك بالطقس؟")
        check("fixed reply for unknown (old label) = the neutral 'unclear' reply",
              out["reply"] == patient_reply.FIXED_REPLIES["unclear"], out["reply"])
        check("no matched keys", out["matched_fact_keys"] == [],
              out["matched_fact_keys"])
        check("phrasing NOT called", fake.phrasing_calls == [],
              len(fake.phrasing_calls))


def test_single_fact_is_verbatim_no_phrasing():
    # حقيقة واحدة -> إجابتها المخزّنة حرفيًا، بلا أي مكالمة صياغة.
    fake = FakeGroq(classifier={"fact_keys": ["pain_site", "not_a_real_key"],
                                "kind": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Verbatim")
        sess = osce.create_session(uid, _case_id(conn))
        answer = conn.execute(
            "SELECT patient_answer FROM public.case_facts WHERE "
            "case_version_id=(SELECT case_version_id FROM public.osce_sessions "
            "WHERE id=%s) AND fact_key='pain_site';",
            (sess["session_id"],)).fetchone()["patient_answer"]
        out = osce.post_message(sess["session_id"], uid, "وين الوجع بالضبط؟")
        check("single fact -> verbatim stored answer", out["reply"] == answer, out["reply"])
        check("phrasing NOT called for single fact", fake.phrasing_calls == [],
              len(fake.phrasing_calls))


def test_two_facts_joined_no_second_call():
    # حقيقتان -> الإجابتان المخزّنتان حرفيًا بالترتيب، بمكالمة واحدة للموديل فقط.
    fake = FakeGroq(classifier={"fact_keys": ["pain_site", "sweating"],
                                "label": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "No Secrets")
        sess = osce.create_session(uid, _case_id(conn))
        ans = _answers(conn, sess["session_id"])
        out = osce.post_message(sess["session_id"], uid, "وين الوجع وبتعرق؟")
        check("two facts -> stored answers joined word for word, in the order asked",
              out["reply"] == ans["pain_site"] + " " + ans["sweating"], out["reply"])
        check("one model call only (no phrasing call)",
              len(fake.calls) == 1 and fake.phrasing_calls == [], len(fake.calls))
        blob = json.dumps(fake.calls[0]["messages"], ensure_ascii=False)
        check("prompt has no expected_diagnosis",
              "Anterior STEMI (LAD)" not in blob and "STEMI" not in blob, blob[:80])
        rubric_texts = ["Diagnoses anterior STEMI", "Aspirin 300 mg immediately",
                        "Introduces self", "secondary prevention"]
        check("prompt has no rubric text",
              [t for t in rubric_texts if t in blob] == [], "")
        check("prompt has no stored Arabic answer (the model never sees them)",
              ans["pain_site"] not in blob and ans["sweating"] not in blob, "")


def test_join_three_at_most_and_no_duplicates():
    fake = FakeGroq(classifier={"fact_keys": [
        "sweating", "pain_site", "sweating", "not_a_real_key", "smoking",
        "pain_onset", "pain_site"], "label": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Join Three")
        sess = osce.create_session(uid, _case_id(conn))
        ans = _answers(conn, sess["session_id"])
        out = osce.post_message(sess["session_id"], uid, "سؤال طويل")
        check("repeated and unknown keys dropped, three answers at most, order kept",
              out["reply"] == " ".join(
                  [ans["sweating"], ans["pain_site"], ans["smoking"]]), out["reply"])
        check("saved keys = the keys that were answered, and only those",
              out["matched_fact_keys"] == ["sweating", "pain_site", "smoking"]
              and _saved_keys(conn, sess["session_id"]) == out["matched_fact_keys"],
              out["matched_fact_keys"])
        check("every part of the reply is a stored answer of the case",
              all(p in ans.values() for p in (ans["sweating"], ans["pain_site"],
                                              ans["smoking"]))
              and out["reply"].count(ans["sweating"]) == 1, "")


def test_every_label_has_its_fixed_reply():
    expected = {
        "greeting": "أهلين.",
        "introduction": "أهلا وسهلا، ما في مشكلة.",
        "medical_no_answer": "والله ما بعرف.",
        "reassurance": "إن شاء الله خير.",
        "exam_request": "آه، ما في مشكلة.",
        "result_request": "أنا ما معي نتايج.",
        "telling": "ماشي.",
        "thanks": "يعطيكم العافية.",
        "off_topic": "خلّينا نحكي باللي جابني.",
        "unclear": "ما فهمت السؤال.",
    }
    check("fixed replies are exactly the agreed texts",
          patient_reply.FIXED_REPLIES == expected, patient_reply.FIXED_REPLIES)
    check("labels = fact + the ten fixed replies + wrong_name",
          set(patient_reply.LABELS) == set(expected) | {"fact", "wrong_name"},
          patient_reply.LABELS)
    for label, text in expected.items():
        fake = FakeGroq(classifier={"fact_keys": [], "label": label})
        with ctx(fake) as conn:
            uid = _mk_student(conn, "Label " + label)
            sess = osce.create_session(uid, _case_id(conn))
            out = osce.post_message(sess["session_id"], uid, "رسالة")
            note = _reply_notes(conn, sess["session_id"])
            check(f"{label}: fixed reply, nothing recorded as asked, label returned",
                  out["reply"] == text and out["matched_fact_keys"] == []
                  and out["label"] == label, out)
            check(f"{label}: label saved with the student's message",
                  len(note) == 1 and note[0]["label"] == label
                  and note[0]["message_id"] == _student_ids(conn, sess["session_id"])[-1],
                  note)
    check("no fixed reply is a denial (a missing fact never becomes 'no')",
          not any(t.startswith(("لا", "لأ")) for t in expected.values()), "")


def test_medical_no_answer_never_no():
    # سؤال طبي معقول بلا حقيقة مخزّنة: «والله ما بعرف»، ولا يصير «لا».
    fake = FakeGroq(classifier={"fact_keys": ["not_a_real_key"],
                                "label": "medical_no_answer"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "No Answer")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid, "سؤال طبي بلا إجابة مخزّنة")
        check("medical_no_answer -> 'I don't know', no key",
              out["reply"] == "والله ما بعرف." and out["matched_fact_keys"] == [], out)
    # المصنّف قال fact لكن بلا مفتاح من هذه الحالة -> «ما فهمت السؤال» (لا إجابة مخترعة)
    fake = FakeGroq(classifier={"fact_keys": ["not_a_real_key"], "label": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Fact No Key")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid, "سؤال")
        note = _reply_notes(conn, sess["session_id"])[0]
        check("'fact' with no key of this case -> 'unclear' reply",
              out["reply"] == "ما فهمت السؤال." and out["label"] == "unclear"
              and note.get("model_label") == "fact", (out, note))


def test_summary_records_nothing():
    # ملخّص يذكر حقائق: لا تُسجَّل كأسئلة حتى لو أعاد المصنّف مفاتيحها.
    fake = FakeGroq(classifier={"fact_keys": ["pain_onset", "pain_radiation"],
                                "label": "telling"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Summary")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid,
                                "يعني الوجع بلّش قبل ساعة وبروح على الفك، صح؟")
        check("summary -> 'ماشي.' and no fact recorded as asked",
              out["reply"] == "ماشي." and out["matched_fact_keys"] == []
              and _saved_keys(conn, sess["session_id"]) == [], out)
        live = osce.get_live_score(sess["session_id"], uid)
        earned = [i["key"] for i in _live_items(live) if i["status"] == "earned"
                  and i["key"] in ("hx_onset", "hx_radiation")]
        check("summary earns no history mark", earned == [], earned)


def test_wrong_name_says_the_name_not_counted():
    fake = FakeGroq(classifier={"fact_keys": ["identity_name"], "label": "wrong_name"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Wrong Name")
        sess = osce.create_session(uid, _case_id(conn))
        ans = _answers(conn, sess["session_id"])
        out = osce.post_message(sess["session_id"], uid, "كيفك يا أبو محمد؟")
        check("wrong name -> the stored identity_name answer, not counted as asked",
              out["reply"] == ans["identity_name"] and out["matched_fact_keys"] == []
              and out["label"] == "wrong_name", out)
    fake = FakeGroq(classifier={"fact_keys": ["pain_site"], "label": "wrong_name"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Wrong Name Q")
        sess = osce.create_session(uid, _case_id(conn))
        ans = _answers(conn, sess["session_id"])
        out = osce.post_message(sess["session_id"], uid, "يا أبو محمد، وين الوجع؟")
        check("wrong name with a question -> the name, then the answer; only the "
              "question is counted",
              out["reply"] == ans["identity_name"] + " " + ans["pain_site"]
              and out["matched_fact_keys"] == ["pain_site"], out)


def test_allergy_safety_net():
    cases = [
        # (label, keys from the classifier, message, expected saved keys)
        ("medical_no_answer", [], "عندك حساسية من أي دوا؟", ["drug_allergy"]),
        ("unclear", [], "any allergies?", ["drug_allergy"]),
        ("fact", ["current_medications"], "شو أدويتك وبتتحسّس من إشي؟",
         ["current_medications", "drug_allergy"]),
        ("fact", ["pain_site", "sweating", "smoking"], "... وعندك حساسيه؟",
         ["pain_site", "sweating", "drug_allergy"]),
        # المصنّف أعاد حقيقة حساسية: لا إضافة
        ("fact", ["other_allergies"], "عندك حساسية من الأكل؟", ["other_allergies"]),
        ("fact", ["drug_allergy"], "عندك حساسية من الأسبرين؟", ["drug_allergy"]),
        # ليست سؤالًا (ملخّص/خطة): لا إضافة
        ("telling", [], "منيح إنه ما عندك حساسية، رح أعطيك أسبرين", []),
        # بلا كلمة حساسية: لا إضافة
        ("medical_no_answer", [], "بتاخذ فيتامينات؟", []),
    ]
    for label, keys, message, want in cases:
        fake = FakeGroq(classifier={"fact_keys": keys, "label": label})
        with ctx(fake) as conn:
            uid = _mk_student(conn, "Allergy Net")
            sess = osce.create_session(uid, _case_id(conn))
            ans = _answers(conn, sess["session_id"])
            out = osce.post_message(sess["session_id"], uid, message)
            note = _reply_notes(conn, sess["session_id"])[0]
            added = "drug_allergy" in want and "drug_allergy" not in keys
            check(f"allergy net [{label} {keys}] -> {want}",
                  out["matched_fact_keys"] == want
                  and (not want or out["reply"] == " ".join(ans[k] for k in want))
                  and bool(note.get("allergy_net")) == added, (out, note))
    # العنصر الحرج: سؤال الحساسية الذي فات المصنّف يُحتسب قبل الأسبرين
    fake = FakeGroq(classifier={"fact_keys": [], "label": "unclear"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Allergy Before Aspirin")
        sess = osce.create_session(uid, _case_id(conn))
        osce.post_message(sess["session_id"], uid, "في عندك حساسية؟")
        osce.post_action(sess["session_id"], uid, "intervention", "aspirin_300")
        live = osce.get_live_score(sess["session_id"], uid)
        item = [i for i in _live_items(live)
                if i["key"] == "sf_allergy_before_aspirin"]
        check("missed allergy question still earns 'allergy before aspirin'",
              item and item[0]["status"] == "earned", item)


def test_previous_exchange_goes_to_the_classifier():
    fake = FakeGroq(classifier={"fact_keys": ["pain_site"], "label": "fact"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Follow Up")
        sess = osce.create_session(uid, _case_id(conn))
        ans = _answers(conn, sess["session_id"])
        osce.post_message(sess["session_id"], uid, "وين الوجع بالضبط؟")
        first = fake.calls[0]["messages"][1]["content"]
        check("first message: the opening line is the only context",
              "Previous exchange (context only)" in first
              and "Patient: " + ans["presenting_complaint"] in first
              and "Student: " not in first, first[-300:])
        osce.post_message(sess["session_id"], uid, "من متى؟")
        user = fake.calls[1]["messages"][1]["content"]
        check("follow-up: last student message and patient reply are given as context",
              "Student: وين الوجع بالضبط؟" in user
              and "Patient: " + ans["pain_site"] in user
              and user.rstrip().endswith("New student message:\nمن متى؟"), user[-300:])
        check("the patient's name is given (to spot a wrong name)",
              "Patient's name: أبو أحمد" in user, user[:60])
        check("context is the previous exchange only, not the whole conversation",
              ans["presenting_complaint"] not in user, "")


def test_timeout_while_reading_is_503():
    # مهلة أثناء قراءة ردّ Groq (ليست URLError) كانت تخرج 500؛ الآن 503 بلا حفظ.
    class _Resp:
        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

        def read(self):
            raise TimeoutError("The read operation timed out")

    with ctx(FakeGroq()) as conn:
        uid = _mk_student(conn, "Read Timeout")
        sess = osce.create_session(uid, _case_id(conn))
        real_chat, real_open, real_key = (REAL_GROQ_CHAT, osce.urllib.request.urlopen,
                                          settings.groq_api_key)
        osce._groq_chat = real_chat
        osce.urllib.request.urlopen = lambda *a, **k: _Resp()
        settings.groq_api_key = SecretStr("test-key-not-real")
        code = None
        try:
            osce.post_message(sess["session_id"], uid, "وين الوجع؟")
        except HTTPException as e:
            code = e.status_code
        finally:
            osce.urllib.request.urlopen = real_open
            settings.groq_api_key = real_key
        check("timeout while reading the model's answer -> 503", code == 503, code)
        check("nothing saved after the timeout",
              len(_seqs(conn, sess["session_id"])) == 1, "")


def test_greeting_fixed_reply():
    fake = FakeGroq(classifier={"fact_keys": [], "kind": "greeting"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Greeter")
        sess = osce.create_session(uid, _case_id(conn))
        out = osce.post_message(sess["session_id"], uid, "أهلين كيفك؟")
        check("greeting -> fixed greeting reply",
              out["reply"] == patient_reply.FIXED_REPLIES["greeting"], out["reply"])
        check("greeting: no phrasing call", fake.phrasing_calls == [],
              len(fake.phrasing_calls))


def test_other_students_session_404():
    fake = FakeGroq(classifier={"fact_keys": [], "kind": "unknown"})
    with ctx(fake) as conn:
        owner = _mk_student(conn, "Owner A")
        intruder = _mk_student(conn, "Intruder B")
        sess = osce.create_session(owner, _case_id(conn))
        code = None
        try:
            osce.post_message(sess["session_id"], intruder, "مرحبا")
        except HTTPException as e:
            code = e.status_code
        check("other student's session -> 404", code == 404, code)


def test_groq_failure_503_no_save():
    fake = FakeGroq(fail=True)
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Groq Down")
        sess = osce.create_session(uid, _case_id(conn))
        before = len(_seqs(conn, sess["session_id"]))
        code = None
        try:
            osce.post_message(sess["session_id"], uid, "وين الوجع؟")
        except HTTPException as e:
            code = e.status_code
        after = len(_seqs(conn, sess["session_id"]))
        check("Groq failure -> 503", code == 503, code)
        check("no messages saved on failure (still just opening)",
              before == 1 and after == 1, (before, after))


def test_sequence_increments_three_turns():
    fake = FakeGroq(classifier={"fact_keys": [], "kind": "unknown"})
    with ctx(fake) as conn:
        uid = _mk_student(conn, "Seq Count")
        sess = osce.create_session(uid, _case_id(conn))
        for i in range(3):
            osce.post_message(sess["session_id"], uid, f"سؤال {i}")
        rows = _seqs(conn, sess["session_id"])
        nums = [r["sequence_number"] for r in rows]
        speakers = [r["speaker"] for r in rows]
        check("sequence 1..7 contiguous", nums == [1, 2, 3, 4, 5, 6, 7], nums)
        check("speakers: opening patient then (student,patient)x3",
              speakers == ["patient", "student", "patient", "student",
                           "patient", "student", "patient"], speakers)


def test_question_that_finishes_after_submit_is_not_saved():
    """جلسة مشتركة: السؤال عند المصنّف وزميل يسلّم. الردّ يعود بعد نهاية الجلسة ⇒ 409،
    لا يُحفظ شيء، وقسم «ماذا فاتني أن أسأل» في التقرير لا يتغيّر بعد التسليم."""
    fake = FakeGroq()
    with ctx(fake) as conn:
        asker = _mk_student(conn, "Late Asker")
        mate = _mk_student(conn, "Early Submitter")
        sess = osce.create_session(asker, _case_id(conn))      # تدريب: فيه history_review
        sid = sess["session_id"]
        osce.join_session(mate, sess["join_code"])
        before = _seqs(conn, sid)
        notes_before = len(_reply_notes(conn, sid))
        submitted = {}

        def slow_classifier(question, fact_pairs, previous=None, patient_name=None):
            # الزميل يسلّم والسؤال ما زال عند المصنّف
            submitted["report"] = osce.submit_session(sid, mate, {
                "proposed_diagnosis": "x", "differential_diagnosis": "x",
                "diagnostic_reasoning": "x", "management_plan": "x"})
            return ["drug_allergy", "smoking", "family_history_cvd"], "fact"

        original = osce.classify_question
        osce.classify_question = slow_classifier
        code = detail = None
        try:
            osce.post_message(sid, asker, "عندك حساسية؟ بتدخن؟ حدا بالعيلة معه قلب؟")
        except HTTPException as e:
            code, detail = e.status_code, e.detail
        finally:
            osce.classify_question = original

        check("the classifier ran and the teammate's submit went through",
              isinstance(submitted.get("report", {}).get("evaluation_id"), int))
        check("a question that finishes after the submit -> 409",
              code == 409 and detail == "Session is not active.", (code, detail))
        after = _seqs(conn, sid)
        check("no session_messages row was saved", after == before, (len(before), len(after)))
        check("no patient_reply note was saved", len(_reply_notes(conn, sid)) == notes_before)
        late = conn.execute(
            "SELECT count(*) AS n FROM public.session_messages AS m "
            "JOIN public.osce_sessions AS s ON s.id = m.session_id "
            "WHERE m.session_id=%s AND m.created_at > s.ended_at;", (sid,)).fetchone()["n"]
        check("nothing is stored after ended_at", late == 0, late)

        first = osce.get_report(sid, asker)
        second = osce.get_report(sid, mate)
        check("the report has the 'what did I forget to ask' block",
              first.get("history_review") is not None)
        check("history_review is the same on every open after the submit",
              first["history_review"] == second["history_review"]
              == submitted["report"]["history_review"])
        asked = [h for h in _history_headings(first["history_review"]) if h.get("asked")]
        check("nothing counts as asked (the three questions were never saved)",
              asked == [], asked)
        check("the score did not change after the submit",
              first["current_score"] == submitted["report"]["current_score"])

        # والسؤال العادي في جلسة فعّالة ما زال يُحفظ
        other = osce.create_session(asker, _case_id(conn))
        fake.classifier = {"fact_keys": ["drug_allergy"], "kind": "fact"}
        out = osce.post_message(other["session_id"], asker, "عندك حساسية؟")
        check("a question in a live session is still saved",
              out["matched_fact_keys"] == ["drug_allergy"]
              and len(_seqs(conn, other["session_id"])) == 3, out["matched_fact_keys"])


def _history_headings(block):
    """كل عناصر history_review التي تحمل asked، أيًّا كان شكل تجميعها."""
    found = []

    def walk(node):
        if isinstance(node, dict):
            if "asked" in node:
                found.append(node)
            for v in node.values():
                walk(v)
        elif isinstance(node, list):
            for v in node:
                walk(v)
    walk(block)
    return found


def _live_items(live):
    return [i for s in live["sections"] for i in s["items"]]


def _answers(conn, session_id):
    return {r["fact_key"]: r["patient_answer"] for r in conn.execute(
        "SELECT fact_key, patient_answer FROM public.case_facts WHERE "
        "case_version_id=(SELECT case_version_id FROM public.osce_sessions "
        "WHERE id=%s);", (session_id,)).fetchall()}


def _saved_keys(conn, session_id):
    return conn.execute(
        "SELECT matched_fact_keys FROM public.session_messages WHERE session_id=%s "
        "AND speaker='student' ORDER BY sequence_number DESC LIMIT 1;",
        (session_id,)).fetchone()["matched_fact_keys"]


def _student_ids(conn, session_id):
    return [r["id"] for r in conn.execute(
        "SELECT id FROM public.session_messages WHERE session_id=%s "
        "AND speaker='student' ORDER BY sequence_number;", (session_id,)).fetchall()]


def _reply_notes(conn, session_id):
    return [r["action_details"] for r in conn.execute(
        "SELECT action_details FROM public.session_actions WHERE session_id=%s "
        "AND action_type='note_added' AND action_details->>'kind'=%s ORDER BY id;",
        (session_id, osce.REPLY_NOTE)).fetchall()]


def _case_id(conn):
    seed_mod.seed_case(SEED_FILE)
    return conn.execute(
        "SELECT id FROM public.clinical_cases "
        "WHERE title='Chest pain – Anterior STEMI';").fetchone()["id"]


def run():
    try:
        _connect().close()
    except Exception as exc:  # noqa: BLE001
        print(f"SKIP: cannot reach test DB '{TEST_DB}': {exc}")
        return

    test_unknown_key_dropped()
    test_unknown_question_fixed_reply()
    test_single_fact_is_verbatim_no_phrasing()
    test_two_facts_joined_no_second_call()
    test_join_three_at_most_and_no_duplicates()
    test_every_label_has_its_fixed_reply()
    test_medical_no_answer_never_no()
    test_summary_records_nothing()
    test_wrong_name_says_the_name_not_counted()
    test_allergy_safety_net()
    test_previous_exchange_goes_to_the_classifier()
    test_timeout_while_reading_is_503()
    test_greeting_fixed_reply()
    test_other_students_session_404()
    test_groq_failure_503_no_save()
    test_sequence_increments_three_turns()
    test_question_that_finishes_after_submit_is_not_saved()

    passed = sum(1 for ok, _ in _results if ok)
    print(f"\nALL_PASS {passed == len(_results)} ({passed}/{len(_results)})")
    assert passed == len(_results), "some checks failed"


if __name__ == "__main__":
    run()
