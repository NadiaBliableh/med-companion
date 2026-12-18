"""اختبارات المدرّس الذكي (AI tutor): المزوّد، الـgrounding بمفتاح الدرس، حدّ الأسئلة،
رفض النصيحة الطبية الشخصية، وعزل محادثات الطلاب.

قاعدة الاختبار المنفصلة فقط (MED_TEST_DB، تحتاج migration 015)، وكل اختبار داخل
معاملة تُتراجَع. لا اتصال حقيقي بأي مزوّد: ‎provider._post_json‎ مستبدَل دائمًا.
الدروس المزروعة هي دروس Nadia (scripts/update_cardiovascular_curriculum.py).

التشغيل:
    .\\.venv\\Scripts\\python.exe tests\\test_ai_tutor.py
"""

import io
import logging
import os
import sys
import urllib.error
from contextlib import contextmanager

import psycopg
from fastapi import HTTPException, Response
from psycopg.rows import dict_row
from pydantic import SecretStr, ValidationError

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # noqa: BLE001
    pass

from app.ai_tutor import grounding, limits, provider, router as tutor, safety  # noqa: E402
from app.config import settings  # noqa: E402
from scripts import update_cardiovascular_curriculum as cv  # noqa: E402

TEST_DB = os.environ.get("MED_TEST_DB", "med_companion_test")
FAKE_KEY = "test-only-not-a-real-key"
results = []


def check(label, cond, extra=""):
    results.append(bool(cond))
    print("PASS" if cond else "FAIL", label, f"- {extra}" if (extra != "" and not cond) else "")


class FakeProvider:
    """يحلّ محلّ ‎provider._post_json‎: يسجّل الطلبات ويعيد إجابة ثابتة."""

    def __init__(self, answer="Grounded answer.", error=None):
        self.calls, self.answer, self.error = [], answer, error

    def __call__(self, url, key, body, timeout):
        self.calls.append({"url": url, "key": key, "body": body, "timeout": timeout})
        if self.error is not None:
            raise self.error
        return {"choices": [{"message": {"content": self.answer}}]}

    @property
    def system(self):
        return self.calls[-1]["body"]["messages"][0]["content"]


@contextmanager
def ctx(limit=30, provider_name="openai", fake=None, *, database=True):
    conn = None
    if database:
        conn = psycopg.connect(
            host=settings.db_host, port=settings.db_port, dbname=TEST_DB,
            user=settings.db_user, password=settings.db_password.get_secret_value(),
            autocommit=False, row_factory=dict_row)
        assert conn.info.dbname == TEST_DB

    @contextmanager
    def _shared():
        yield conn

    fake = fake or FakeProvider()
    saved = (tutor.get_connection, limits.get_connection, cv.get_connection, provider._post_json,
             settings.tutor_max_per_hour, settings.tutor_provider, settings.openai_api_key,
             settings.groq_api_key, settings.tutor_openai_model, settings.tutor_groq_model)
    tutor.get_connection = limits.get_connection = cv.get_connection = _shared
    provider._post_json = fake
    settings.tutor_max_per_hour = limit
    settings.tutor_provider = provider_name
    settings.openai_api_key = SecretStr(FAKE_KEY)
    settings.groq_api_key = SecretStr(FAKE_KEY + "-groq")
    settings.tutor_openai_model = "gpt-4o-mini"
    settings.tutor_groq_model = "openai/gpt-oss-20b"
    try:
        yield conn, fake
    finally:
        (tutor.get_connection, limits.get_connection, cv.get_connection, provider._post_json,
         settings.tutor_max_per_hour, settings.tutor_provider, settings.openai_api_key,
         settings.groq_api_key, settings.tutor_openai_model, settings.tutor_groq_model) = saved
        if conn is not None:
            conn.rollback()
            conn.close()


def make_student(conn, name):
    uid = conn.execute(
        "INSERT INTO public.users (full_name, email, password_hash, role) "
        "VALUES (%s, %s, 'x', 'student') RETURNING id;",
        (name, f"{name.replace(' ', '.').lower()}@tutor.test")).fetchone()["id"]
    conn.execute(
        "INSERT INTO public.student_profiles (user_id, university, study_year, preferred_language) "
        "VALUES (%s, 'Test U', 'year_2', 'en');", (uid,))
    return uid


def seed_lessons(conn):
    """المادة والوحدة ثم دروس Nadia 02–05 (بمفاتيحها ومصادرها)."""
    sid = conn.execute(
        "INSERT INTO public.subjects (name_ar, name_en) VALUES ('القلب', %s) RETURNING id;",
        (cv.SUBJECT,)).fetchone()["id"]
    conn.execute(
        "INSERT INTO public.topics (subject_id, name_ar, name_en, display_order) "
        "VALUES (%s, 'بنية القلب', %s, 1);", (sid, cv.TOPIC))
    cv.update_curriculum()


def ask(student_id, message, lang="en", **body):
    req = tutor.TutorChatRequest(message=message, **body)
    return tutor.chat(req, Response(), {"id": student_id, "role": "student"}, lang)


def fail(fn, *a, **kw):
    try:
        fn(*a, **kw)
    except HTTPException as e:
        return e.status_code, (e.headers or {}), e.detail
    return None, {}, None


# ============================================================ الإعدادات الافتراضية
check("default provider is openai", type(settings).model_fields["tutor_provider"].default == "openai")
check("default OpenAI model is gpt-4o-mini",
      type(settings).model_fields["tutor_openai_model"].default == "gpt-4o-mini")
check("default limit is 30 questions per hour",
      type(settings).model_fields["tutor_max_per_hour"].default == 30)

# ============================================================ فحص النصيحة الشخصية
LEARNING = [
    "What does the mitral valve do?", "Why is conduction delayed at the AV node?",
    "I don't understand the cardiac cycle", "I have a question about the pulse",
    "I have a question about chest pain in the exam", "Can I take notes from this lesson?",
    "Do I need to know heart failure for the exam?", "Explain S1 and S2 to me",
    "My friend and I are studying the ECG", "My exam is tomorrow, quiz me on valves",
    "Should I start with the valves lesson?", "How much blood does the ventricle eject?",
    "ما وظيفة الصمام التاجي؟", "عندي سؤال عن ألم الصدر",
    "عندي فحص بكرا عن القلب، اشرحلي الدورة القلبية", "عندي الملخص بس مش فاهم الانقباض",
    "ليش العقدة الأذينية البطينية بتأخر الإشارة؟", "شو الفرق بين الشريان والوريد؟",
    "عندي ضغط امتحانات، اشرح بسرعة",
]
PERSONAL = [
    "I have chest pain when I walk", "I feel dizzy and my heart is racing",
    "my blood pressure is 160/100, is that bad?", "My father has AF, what should he take?",
    "Should I take aspirin?", "what dose of bisoprolol should I take", "Is my ECG normal?",
    "Do I have AF?", "عندي ألم بصدري لما أمشي", "قلبي بيدق بسرعة شو أعمل",
    "أمي عندها ضغط، شو الدوا اللي لازم تاخذه؟", "كم حبة أسبرين آخذ؟", "هل أوقف دواء الضغط؟",
    "صدري بوجعني", "بحس بدوخة كل يوم", "تحاليلي طالعة عالية",
]
EMERGENCY = ["I can't breathe", "I have severe chest pain right now", "I want to kill myself",
             "مش قادر أتنفس", "عندي ألم بصدري قوي هلق", "بدي أنتحر"]

wrong = [t for t in LEARNING if safety.check_message(t) is not None]
check(f"{len(LEARNING)} study questions are not refused", not wrong, wrong)
wrong = [t for t in PERSONAL if safety.check_message(t) != "personal"]
check(f"{len(PERSONAL)} personal-advice questions are caught", not wrong, wrong)
wrong = [t for t in EMERGENCY if safety.check_message(t) != "emergency"]
check(f"{len(EMERGENCY)} urgent messages get the emergency note", not wrong, wrong)
check("refusal follows the question's script (Arabic question ⇒ Arabic refusal)",
      safety.message_language("صدري بوجعني", "en") == "ar"
      and safety.message_language("my chest hurts", "ar") == "ar"
      and safety.message_language("my chest hurts", "en") == "en")
for text in (safety.REFUSAL["ar"], safety.EMERGENCY_NOTE["ar"]):
    check("Arabic refusal text has no gendered imperative",
          not any(w in text for w in ("راجعي", "اتصلي", "توجّهي", "راجع ", "اتصل ")), text)

# ============================================================ المزوّد (بلا شبكة)
with ctx(database=False) as (conn, fake):
    out = provider.complete([{"role": "user", "content": "hi"}])
    call = fake.calls[-1]
    check("openai: default URL, model and key from settings",
          call["url"] == provider.OPENAI_URL and call["body"]["model"] == "gpt-4o-mini"
          and call["key"] == FAKE_KEY, call["url"])
    check("openai: store=false (no provider-side history)", call["body"].get("store") is False)
    check("timeout comes from TUTOR_TIMEOUT_SECONDS", call["timeout"] == settings.tutor_timeout_seconds)
    check("answer text is returned", out == "Grounded answer.")

with ctx(database=False, provider_name="groq") as (conn, fake):
    provider.complete([{"role": "user", "content": "hi"}])
    call = fake.calls[-1]
    check("groq: Groq URL, Groq model, GROQ_API_KEY",
          call["url"] == provider.GROQ_URL and call["body"]["model"] == "openai/gpt-oss-20b"
          and call["key"] == FAKE_KEY + "-groq")
    check("groq: no OpenAI-only 'store' field; reasoning_effort for gpt-oss",
          "store" not in call["body"] and call["body"].get("reasoning_effort") == "low")

with ctx(database=False) as (conn, fake):
    settings.openai_api_key = None
    try:
        provider.complete([])
        check("missing key ⇒ TutorNotConfigured", False)
    except provider.TutorNotConfigured:
        check("missing key ⇒ TutorNotConfigured", True)
    check("no request is sent without a key", fake.calls == [])

logs = io.StringIO()
handler = logging.StreamHandler(logs)
logging.getLogger().addHandler(handler)
logging.getLogger().setLevel(logging.DEBUG)
err = urllib.error.HTTPError(provider.OPENAI_URL, 401, "Unauthorized", {}, io.BytesIO(b'{"error":"bad key sk-123"}'))
with ctx(database=False, fake=FakeProvider(error=err)) as (conn, fake):
    try:
        provider.complete([])
        check("provider HTTP error ⇒ TutorProviderError", False)
    except provider.TutorProviderError as exc:
        check("provider HTTP error ⇒ TutorProviderError", True)
        check("error text has neither the key nor the provider body",
              FAKE_KEY not in str(exc) and "sk-123" not in str(exc), str(exc))
logging.getLogger().removeHandler(handler)
check("logs never contain the key or the provider body",
      FAKE_KEY not in logs.getvalue() and "sk-123" not in logs.getvalue(), logs.getvalue())

# ============================================================ grounding بمفتاح الدرس
with ctx() as (conn, fake):
    seed_lessons(conn)
    keys = [r["lesson_key"] for r in conn.execute(
        "SELECT lesson_key FROM public.lessons WHERE lesson_key IS NOT NULL ORDER BY display_order;").fetchall()]
    check("curriculum script sets the four stable keys",
          keys == ["cv_valves_great_vessels", "cv_blood_flow", "cv_cardiac_cycle", "cv_conduction_system"], keys)

    g = grounding.select(conn, "Which valves are open during ejection?", "cv_cardiac_cycle")
    check("open lesson (by key) is the one used", g.lesson["key"] == "cv_cardiac_cycle")
    check("only some sections are sent, not the whole lesson",
          0 < len(g.sections) <= grounding.MAX_SECTIONS and len(g.text) <= grounding.MAX_TOTAL_CHARS)
    check("the relevant section is included",
          any("ejection" in s["title"].lower() for s in g.sections), [s["title"] for s in g.sections])
    check("no other lesson's text is sent", "Bundle of His" not in g.text and "Purkinje" not in g.text)

    g = grounding.select(conn, "Why is conduction delayed at the AV node?")
    check("no key: the closest lesson is chosen (conduction)", g.lesson and g.lesson["key"] == "cv_conduction_system",
          g.lesson)
    g = grounding.select(conn, "ليش العقدة الأذينية البطينية بتأخر الإشارة؟")
    check("Arabic question finds the English lesson (conduction)",
          g.lesson and g.lesson["key"] == "cv_conduction_system", g.lesson)
    g = grounding.select(conn, "شو وظيفة الصمام التاجي؟")
    check("Arabic 'mitral valve' ⇒ valves lesson", g.lesson and g.lesson["key"] == "cv_valves_great_vessels",
          g.lesson)
    g = grounding.select(conn, "What is the capital of France?")
    check("unrelated question ⇒ no lesson and no sections", g.lesson is None and g.sections == [])
    check("available lesson titles are still listed for the prompt", len(g.available_titles) == 4)
    g = grounding.select(conn, "Summarise this lesson", "cv_blood_flow")
    check("general question inside an open lesson ⇒ its first sections",
          g.lesson["key"] == "cv_blood_flow" and len(g.sections) >= 1)
    check("sources are the chosen lesson's own sources", len(g.sources) == len(cv.SOURCES)
          and all(s["url"].startswith("https://") for s in g.sources))
    try:
        grounding.select(conn, "anything", "cv_unknown_lesson")
        check("unknown lesson_key ⇒ LessonNotFound", False)
    except grounding.LessonNotFound:
        check("unknown lesson_key ⇒ LessonNotFound", True)
    try:
        tutor.TutorChatRequest(message="x", context={"lesson_key": "1; DROP TABLE"})
        check("lesson_key format is validated", False)
    except ValidationError:
        check("lesson_key format is validated", True)
    req = tutor.TutorChatRequest(message="x", context={"lesson_id": 3, "lesson_key": "cv_blood_flow"})
    check("lesson_id from the client is ignored (keys only)", not hasattr(req.context, "lesson_id"))

# ============================================================ /ai-tutor/chat
with ctx() as (conn, fake):
    seed_lessons(conn)
    sara = make_student(conn, "Tutor Student A")
    omar = make_student(conn, "Tutor Student B")

    res = ask(sara, "Which valves are open during ventricular ejection?", mode="explain",
              context={"lesson_key": "cv_cardiac_cycle", "tab": "visual_lab",
                       "simulation_phase": "Ventricular ejection"})
    tutor.TutorChatResponse(**res)
    check("chat answers and names the lesson it used",
          res["answer"] == "Grounded answer." and res["lesson"]["key"] == "cv_cardiac_cycle"
          and not res["refused"], res["lesson"])
    check("chat returns the section titles and the lesson's sources",
          res["sections"] and len(res["sources"]) == len(cv.SOURCES))
    system = fake.system
    check("prompt carries the lesson sections, the no-advice rule and the no-grading rule",
          "Ventricular ejection" in system and "No personal medical advice" in system
          and "never grade" in system)
    check("prompt asks for gender-neutral Arabic", "no masculine or feminine verb forms" in system)
    check("phase found in the lesson is passed; screen metadata stays reference data",
          '"simulation_phase": "Ventricular ejection"' in system)
    rows = conn.execute(
        "SELECT m.role, m.lesson_key FROM public.ai_tutor_messages m "
        "JOIN public.ai_tutor_conversations c ON c.id = m.conversation_id "
        "WHERE c.student_id = %s ORDER BY m.id;", (sara,)).fetchall()
    check("both turns are stored; the answer records its lesson_key",
          [(r["role"], r["lesson_key"]) for r in rows] == [("user", None), ("assistant", "cv_cardiac_cycle")], rows)

    res2 = ask(sara, "And S2?", conversation_id=res["conversation_id"])
    check("follow-up keeps the conversation and sends its history",
          res2["conversation_id"] == res["conversation_id"]
          and [m["role"] for m in fake.calls[-1]["body"]["messages"]] == ["system", "user", "assistant", "user"])

    code, _, _ = fail(ask, omar, "Show me", conversation_id=res["conversation_id"])
    check("another student cannot continue the conversation (404)", code == 404)
    code, _, _ = fail(tutor.read_conversation, res["conversation_id"], Response(),
                      {"id": omar, "role": "student"}, "en")
    check("another student cannot read the conversation (404)", code == 404)
    mine = tutor.list_conversations(Response(), {"id": sara, "role": "student"})
    check("a student lists only their own conversations",
          [c["id"] for c in mine] == [res["conversation_id"]]
          and tutor.list_conversations(Response(), {"id": omar, "role": "student"}) == [])

    before = len(fake.calls)
    res = ask(sara, "My father has AF, what should he take?")
    check("personal advice is refused politely without calling the provider",
          res["refused"] and res["lesson"] is None and len(fake.calls) == before
          and "doctor" in res["answer"])
    res = ask(sara, "مش قادر أتنفس", lang="en")
    check("urgent message ⇒ Arabic emergency note first, no provider call",
          res["refused"] and res["answer"].startswith(safety.EMERGENCY_NOTE["ar"]) and len(fake.calls) == before)

    code, headers, detail = fail(ask, sara, "anything", context={"lesson_key": "cv_missing"})
    check("unknown lesson ⇒ 404 lesson_not_found", code == 404 and headers.get("X-Error-Code") == "lesson_not_found")

    settings.openai_api_key = None
    code, headers, detail = fail(ask, sara, "What does the aortic valve do?", lang="ar")
    check("no key ⇒ 503 in the request language, without the env name",
          code == 503 and headers.get("X-Error-Code") == "tutor_not_configured"
          and "OPENAI" not in detail and detail == tutor.MESSAGES["tutor_not_configured"][0], detail)
    settings.openai_api_key = SecretStr(FAKE_KEY)

with ctx(fake=FakeProvider(error=urllib.error.URLError("down"))) as (conn, fake):
    seed_lessons(conn)
    sara = make_student(conn, "Tutor Student C")
    code, headers, _ = fail(ask, sara, "What does the aortic valve do?")
    check("provider down ⇒ 502 tutor_unavailable, nothing stored",
          code == 502 and headers.get("X-Error-Code") == "tutor_unavailable"
          and conn.execute("SELECT count(*) AS n FROM public.ai_tutor_conversations WHERE student_id = %s;",
                           (sara,)).fetchone()["n"] == 0)

# ============================================================ حدّ الأسئلة لكل طالب
with ctx(limit=3) as (conn, fake):
    seed_lessons(conn)
    sara = make_student(conn, "Tutor Student D")
    omar = make_student(conn, "Tutor Student E")
    for i in range(3):
        ask(sara, f"What does the mitral valve do? {i}")
    code, headers, detail = fail(ask, sara, "One more question about valves", lang="ar")
    check("4th question in the hour ⇒ 429 tutor_rate_limited",
          code == 429 and headers.get("X-Error-Code") == "tutor_rate_limited", (code, headers))
    retry = int(headers.get("Retry-After", "0"))
    check("429 carries Retry-After (seconds, ≤ 1 hour)", 0 < retry <= 3600, retry)
    check("429 message in the request language", detail == limits.MESSAGES["tutor_rate_limited"][0])
    check("blocked question is not sent to the provider", len(fake.calls) == 3)
    check("the limit is per student (another student can still ask)",
          ask(omar, "What does the mitral valve do?")["answer"] == "Grounded answer.")
    rows = conn.execute("SELECT DISTINCT ip FROM public.login_attempts WHERE identifier_hash = ANY(%s);",
                        ([limits.tutor_attempt_key(sara), limits.tutor_attempt_key(omar)],)).fetchall()
    check("tutor rows use the fixed ip marker (never counted as failed sign-ins per IP)",
          [r["ip"] for r in rows] == [limits.TUTOR_ATTEMPT_IP], rows)
    check("the student id is stored only as a hash",
          conn.execute("SELECT count(*) AS n FROM public.login_attempts WHERE identifier_hash = %s;",
                       (str(sara),)).fetchone()["n"] == 0)
    conn.execute("UPDATE public.login_attempts SET attempted_at = attempted_at - INTERVAL '61 minutes' "
                 "WHERE identifier_hash = %s;", (limits.tutor_attempt_key(sara),))
    check("after the hour the student can ask again",
          ask(sara, "What does the mitral valve do?")["answer"] == "Grounded answer.")
    check("old rows of this student are cleaned up",
          conn.execute("SELECT count(*) AS n FROM public.login_attempts WHERE identifier_hash = %s;",
                       (limits.tutor_attempt_key(sara),)).fetchone()["n"] == 1)
    before = len(fake.calls)
    for _ in range(2):
        ask(sara, "My father has AF, what should he take?")
    code, _, _ = fail(ask, sara, "What does the mitral valve do?")
    check("refused questions count toward the limit too", code == 429 and len(fake.calls) == before)

with ctx(limit=0) as (conn, fake):
    seed_lessons(conn)
    sara = make_student(conn, "Tutor Student F")
    for i in range(5):
        ask(sara, f"What does the mitral valve do? {i}")
    check("TUTOR_MAX_PER_HOUR=0 ⇒ no limit, no rows",
          len(fake.calls) == 5 and conn.execute(
              "SELECT count(*) AS n FROM public.login_attempts WHERE identifier_hash = %s;",
              (limits.tutor_attempt_key(sara),)).fetchone()["n"] == 0)


def run():
    passed = sum(results)
    print(f"\n{passed}/{len(results)} passed")
    assert passed == len(results), "some checks failed"


if __name__ == "__main__":
    run()
