"""Seed one OSCE case from a JSON file into the database, in ONE transaction.

idempotent: آمن للتشغيل أكثر من مرة دون تكرار صفوف. يَستعمل مفاتيح طبيعية:
  - clinical_cases.title
  - case_versions (case_id, version_number)           [UNIQUE]
  - case_facts/findings/interventions/rubric: *_key per case_version  [UNIQUE]
  - source_documents.title + source_type (بحث ثم إدراج عند الغياب)
  - case_sources (case_version_id, source_document_id) [UNIQUE]

يُدرج كل شيء داخل اتصال واحد (معاملة واحدة): إمّا أن ينجح كله أو لا شيء.

يستهدف القاعدة المحدّدة في الإعدادات (DB_NAME). للتشغيل على قاعدة الاختبار:
    $env:DB_NAME="med_companion_test"; .\\.venv\\Scripts\\python.exe seeds\\seed_case.py
على ملف آخر (أو عدّة ملفات):
    .\\.venv\\Scripts\\python.exe seeds\\seed_case.py path\\to\\case.json
    .\\.venv\\Scripts\\python.exe seeds\\seed_case.py seeds\\a.json seeds\\b.json

الفحوصات (findings) التي حُذفت من الملف تُسحب من القاعدة أيضاً: تُحذف إن لم
تُستعمل في أي جلسة، وإلا تُخفى من اللوحة (finding_type='other').

كل ملف يُفحص أولاً بـ validate_case (كل قاعدة تقييم تشير إلى معلومة أو فحص أو
تدخّل موجود في الملف)، والملف الذي فيه أخطاء لا يُزرع. كل ملف معاملة مستقلة
ولا يمسّ صفوف الحالات الأخرى.
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from psycopg.types.json import Json  # noqa: E402

from app.database import get_connection  # noqa: E402
from seeds.validate_case import validate_case  # noqa: E402

DEFAULT_SEED = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "abu_ahmad_stemi.json")

# source_documents.source_type مقيّد بـ CHECK (book/article/guideline/website/
# other). نُطابِق قيم الملف غير المطابقة إلى القيم المسموحة بدل إسقاطها.
SOURCE_TYPE_MAP = {
    "book": "book",
    "article": "article",
    "guideline": "guideline",
    "website": "website",
    "other": "other",
    "educational_website": "website",
    "reference": "other",
    "reference_range": "other",
}


def _load(path):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def _upsert_case(conn, case):
    # المفتاح الثابت case_key (اسم ملف الحالة) أولًا؛ وإلا العنوان (صفوف زُرعت قبل 016).
    # لا قيد فريد على العنوان؛ نبحث ثم ندرج عند الغياب. display_title = الشكوى فقط
    # (بلا تشخيص) لكل ما يراه الطالب قبل التسليم.
    key = case.get("case_key")
    row = None
    if key:
        row = conn.execute(
            "SELECT id FROM public.clinical_cases WHERE case_key = %s;", (key,),
        ).fetchone()
    if row is None:
        row = conn.execute(
            "SELECT id FROM public.clinical_cases WHERE title = %s "
            "AND (case_key IS NULL OR case_key = %s) ORDER BY id LIMIT 1;",
            (case["title"], key),
        ).fetchone()
    if row:
        conn.execute(
            "UPDATE public.clinical_cases SET title=%s, specialty=%s, difficulty=%s, "
            "description=%s, case_key=%s, display_title=%s, prep_lesson_id=%s WHERE id=%s;",
            (case["title"], case["specialty"], case.get("difficulty", "medium"),
             case.get("description"), key, case.get("display_title"),
             case.get("prep_lesson"), row["id"]),
        )
        return row["id"]
    return conn.execute(
        "INSERT INTO public.clinical_cases (title, specialty, difficulty, "
        "description, case_key, display_title, prep_lesson_id) "
        "VALUES (%s, %s, %s, %s, %s, %s, %s) RETURNING id;",
        (case["title"], case["specialty"], case.get("difficulty", "medium"),
         case.get("description"), key, case.get("display_title"),
         case.get("prep_lesson")),
    ).fetchone()["id"]


def _upsert_version(conn, case_id, v):
    return conn.execute(
        """
        INSERT INTO public.case_versions
            (case_id, version_number, language, student_instructions,
             time_limit_minutes, patient_name, patient_age, patient_sex,
             chief_complaint, expected_diagnosis, avatar_model_path,
             avatar_settings, status, pass_mark, exam_minutes)
        VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
        ON CONFLICT (case_id, version_number) DO UPDATE SET
            language=EXCLUDED.language,
            student_instructions=EXCLUDED.student_instructions,
            time_limit_minutes=EXCLUDED.time_limit_minutes,
            patient_name=EXCLUDED.patient_name,
            patient_age=EXCLUDED.patient_age,
            patient_sex=EXCLUDED.patient_sex,
            chief_complaint=EXCLUDED.chief_complaint,
            expected_diagnosis=EXCLUDED.expected_diagnosis,
            avatar_model_path=EXCLUDED.avatar_model_path,
            avatar_settings=EXCLUDED.avatar_settings,
            status=EXCLUDED.status,
            pass_mark=EXCLUDED.pass_mark,
            exam_minutes=EXCLUDED.exam_minutes
        RETURNING id;
        """,
        (case_id, v.get("version_number", 1), v.get("language", "ar"),
         v["student_instructions"], v.get("time_limit_minutes"),
         v["patient_name"], v["patient_age"], v["patient_sex"],
         v["chief_complaint"], v["expected_diagnosis"],
         v.get("avatar_model_path"), Json(v.get("avatar_settings", {})),
         v.get("status", "draft"), v.get("pass_mark"), v.get("exam_minutes")),
    ).fetchone()["id"]


def _upsert_facts(conn, vid, facts):
    for f in facts:
        conn.execute(
            """
            INSERT INTO public.case_facts
                (case_version_id, category, fact_key, fact_value, patient_answer)
            VALUES (%s,%s,%s,%s,%s)
            ON CONFLICT (case_version_id, fact_key) DO UPDATE SET
                category=EXCLUDED.category,
                fact_value=EXCLUDED.fact_value,
                patient_answer=EXCLUDED.patient_answer;
            """,
            (vid, f["category"], f["fact_key"], f["fact_value"],
             f.get("patient_answer")),
        )


def _retire_facts(conn, vid, facts):
    """معلومات موجودة بالقاعدة لهذه النسخة وليست بالملف: تُحذف، فلا يجيب عنها المريض
    بعد الآن. لا شيء يشير إلى الصفّ نفسه: session_messages.matched_fact_keys يحفظ
    المفاتيح لا الأرقام، فسجلّ الجلسات القديمة يبقى كما هو."""
    keep = [f["fact_key"] for f in facts]
    rows = conn.execute(
        "DELETE FROM public.case_facts "
        "WHERE case_version_id=%s AND NOT (fact_key = ANY(%s)) "
        "RETURNING fact_key;", (vid, keep)).fetchall()
    for row in sorted(rows, key=lambda r: r["fact_key"]):
        print(f"  removed fact '{row['fact_key']}'")


def _upsert_findings(conn, vid, findings):
    for f in findings:
        conn.execute(
            """
            INSERT INTO public.case_findings
                (case_version_id, finding_key, finding_type, finding_name,
                 result_text, unit, reference_range, resource_url, availability,
                 display_order, result_delay_seconds)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
            ON CONFLICT (case_version_id, finding_key) DO UPDATE SET
                finding_type=EXCLUDED.finding_type,
                finding_name=EXCLUDED.finding_name,
                result_text=EXCLUDED.result_text,
                unit=EXCLUDED.unit,
                reference_range=EXCLUDED.reference_range,
                resource_url=EXCLUDED.resource_url,
                availability=EXCLUDED.availability,
                display_order=EXCLUDED.display_order,
                result_delay_seconds=EXCLUDED.result_delay_seconds;
            """,
            (vid, f["finding_key"], f["finding_type"], f["finding_name"],
             f["result_text"], f.get("unit"), f.get("reference_range"),
             f.get("resource_url"), f.get("availability", "on_request"),
             f.get("display_order", 0), f.get("result_delay_seconds", 0)),
        )


def _retire_findings(conn, vid, findings):
    """فحوصات موجودة بالقاعدة لهذه النسخة وليست بالملف: تُحذف إن لم يُشر إليها
    أي سجلّ جلسة، وإلا يُغيَّر نوعها إلى 'other' (لا يظهر بأي تبويب في اللوحة)
    فيبقى سجلّ الجلسات القديمة سليماً."""
    keep = [f["finding_key"] for f in findings]
    rows = conn.execute(
        "SELECT id, finding_key FROM public.case_findings "
        "WHERE case_version_id=%s AND NOT (finding_key = ANY(%s));",
        (vid, keep)).fetchall()
    for row in rows:
        used = conn.execute(
            "SELECT 1 FROM public.session_actions WHERE finding_id=%s LIMIT 1;",
            (row["id"],)).fetchone()
        if used:
            conn.execute(
                "UPDATE public.case_findings SET finding_type='other' "
                "WHERE id=%s;", (row["id"],))
            print(f"  retired finding '{row['finding_key']}' (kept for old "
                  f"sessions, hidden from the panel)")
        else:
            conn.execute(
                "DELETE FROM public.case_findings WHERE id=%s;", (row["id"],))
            print(f"  removed finding '{row['finding_key']}'")


def _upsert_interventions(conn, vid, interventions):
    for it in interventions:
        conn.execute(
            """
            INSERT INTO public.case_interventions
                (case_version_id, intervention_key, category, label,
                 response_text, display_order, effect)
            VALUES (%s,%s,%s,%s,%s,%s,%s)
            ON CONFLICT (case_version_id, intervention_key) DO UPDATE SET
                category=EXCLUDED.category,
                label=EXCLUDED.label,
                response_text=EXCLUDED.response_text,
                display_order=EXCLUDED.display_order,
                effect=EXCLUDED.effect;
            """,
            (vid, it["intervention_key"], it["category"], it["label"],
             it["response_text"], it.get("display_order", 0),
             Json(it.get("effect", {}))),
        )


RETIRED_EFFECT = {"retired": True}


def _retire_interventions(conn, vid, interventions):
    """علاجات/تصعيدات موجودة بالقاعدة لهذه النسخة وليست بالملف: تُحذف إن لم يُشر
    إليها أي سجلّ جلسة، وإلا تبقى مع effect = {"retired": true} (لا تظهر في اللوحة ولا
    تُعطى، وتقرير الجلسات القديمة يبقى يقرأ اسمها). علاج عاد إلى الملف يرجع عاديًا في
    الزرع التالي: _upsert_interventions يكتب effect من الملف."""
    keep = [it["intervention_key"] for it in interventions]
    rows = conn.execute(
        "SELECT id, intervention_key, effect FROM public.case_interventions "
        "WHERE case_version_id=%s AND NOT (intervention_key = ANY(%s)) "
        "ORDER BY intervention_key;",
        (vid, keep)).fetchall()
    for row in rows:
        used = conn.execute(
            "SELECT 1 FROM public.session_actions WHERE case_intervention_id=%s "
            "LIMIT 1;", (row["id"],)).fetchone()
        if used:
            if row["effect"] != RETIRED_EFFECT:
                conn.execute(
                    "UPDATE public.case_interventions SET effect=%s WHERE id=%s;",
                    (Json(RETIRED_EFFECT), row["id"]))
            print(f"  retired intervention '{row['intervention_key']}' (kept for "
                  f"old sessions, hidden from the panel)")
        else:
            conn.execute(
                "DELETE FROM public.case_interventions WHERE id=%s;", (row["id"],))
            print(f"  removed intervention '{row['intervention_key']}'")


def _item_sources(r):
    """مصادر البند كما في الملف (قائمة أو عنصر واحد) ⇒ JSON لعرض «لماذا يهم» في
    التقرير. بلا مصدر ⇒ NULL (التقرير لا يعرض شيئًا ولا يخترع نصًّا)."""
    src = r.get("source")
    if isinstance(src, dict):
        src = [src]
    if not isinstance(src, list):
        return None
    keep = [{k: s.get(k) for k in ("title", "section", "quote", "url")}
            for s in src if isinstance(s, dict) and (s.get("quote") or s.get("title"))]
    return Json(keep) if keep else None


def _upsert_rubric(conn, vid, rubric):
    for r in rubric:
        conn.execute(
            """
            INSERT INTO public.rubric_items
                (case_version_id, criterion_key, section, criterion_text,
                 scoring_guidance, max_score, is_critical, display_order,
                 evidence_type, evidence_rule, item_sources)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
            ON CONFLICT (case_version_id, criterion_key) DO UPDATE SET
                section=EXCLUDED.section,
                criterion_text=EXCLUDED.criterion_text,
                scoring_guidance=EXCLUDED.scoring_guidance,
                max_score=EXCLUDED.max_score,
                is_critical=EXCLUDED.is_critical,
                display_order=EXCLUDED.display_order,
                evidence_type=EXCLUDED.evidence_type,
                evidence_rule=EXCLUDED.evidence_rule,
                item_sources=EXCLUDED.item_sources,
                retired_at=NULL;
            """,
            (vid, r["criterion_key"], r["section"], r["criterion_text"],
             r["scoring_guidance"], r.get("max_score", 1),
             r.get("is_critical", False), r.get("display_order", 0),
             r.get("evidence_type"), Json(r.get("evidence_rule", {})),
             _item_sources(r)),
        )


def _retire_rubric(conn, vid, rubric):
    """بنود تقييم موجودة بالقاعدة لهذه النسخة وليست بالملف: تُحذف إن لم يُشر إليها
    أي تقييم قديم، وإلا يوضع retired_at (migration 014) فيتجاهلها التقييم وتبقى
    تقارير الجلسات القديمة سليمة."""
    keep = [r["criterion_key"] for r in rubric]
    rows = conn.execute(
        "SELECT id, criterion_key FROM public.rubric_items "
        "WHERE case_version_id=%s AND retired_at IS NULL "
        "AND NOT (criterion_key = ANY(%s));",
        (vid, keep)).fetchall()
    for row in rows:
        used = conn.execute(
            "SELECT 1 FROM public.evaluation_items WHERE rubric_item_id=%s LIMIT 1;",
            (row["id"],)).fetchone()
        if used:
            conn.execute(
                "UPDATE public.rubric_items SET retired_at=now() WHERE id=%s;",
                (row["id"],))
            print(f"  retired rubric item '{row['criterion_key']}' (kept for old "
                  f"evaluations, no longer scored)")
        else:
            conn.execute(
                "DELETE FROM public.rubric_items WHERE id=%s;", (row["id"],))
            print(f"  removed rubric item '{row['criterion_key']}'")


def _source_list(item):
    """"source" of a case-file item (one object or a list) as a clean list, or None."""
    src = item.get("source")
    if isinstance(src, dict):
        src = [src]
    if not isinstance(src, list):
        return None
    keep = [{k: s.get(k) for k in ("title", "section", "quote", "url")}
            for s in src if isinstance(s, dict) and (s.get("quote") or s.get("title"))]
    return keep or None


def _upsert_probe(conn, vid, block):
    """Post-Encounter Probe (migration 019): settings on the version + its questions.
    No block in the file => probe_settings NULL and no questions (button hidden)."""
    block = block if isinstance(block, dict) else {}
    settings = {k: block[k] for k in ("examiner_avatar", "seconds_per_question")
                if block.get(k) is not None}
    conn.execute(
        "UPDATE public.case_versions SET probe_settings=%s WHERE id=%s;",
        (Json(settings) if block else None, vid))
    for order, q in enumerate(block.get("questions") or [], start=1):
        sources = _source_list(q)
        conn.execute(
            """
            INSERT INTO public.case_probe_questions
                (case_version_id, question_key, domain, display_order, prompt_ar,
                 prompt_en, key_points, model_answer, sources, needs_review)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
            ON CONFLICT (case_version_id, question_key) DO UPDATE SET
                domain=EXCLUDED.domain,
                display_order=EXCLUDED.display_order,
                prompt_ar=EXCLUDED.prompt_ar,
                prompt_en=EXCLUDED.prompt_en,
                key_points=EXCLUDED.key_points,
                model_answer=EXCLUDED.model_answer,
                sources=EXCLUDED.sources,
                needs_review=EXCLUDED.needs_review,
                retired_at=NULL;
            """,
            (vid, q["question_key"], q["domain"], order, q["prompt"]["ar"],
             q["prompt"].get("en"), Json(q["key_points"]), q["model_answer"],
             Json(sources) if sources else None, q.get("needs_review", True)),
        )


def _retire_probe(conn, vid, block):
    """Questions in the database for this version that are no longer in the file:
    deleted if nobody answered them, otherwise retired_at is set (old reports stay)."""
    block = block if isinstance(block, dict) else {}
    keep = [q["question_key"] for q in block.get("questions") or []]
    rows = conn.execute(
        "SELECT id, question_key FROM public.case_probe_questions "
        "WHERE case_version_id=%s AND retired_at IS NULL "
        "AND NOT (question_key = ANY(%s));",
        (vid, keep)).fetchall()
    for row in rows:
        used = conn.execute(
            "SELECT 1 FROM public.session_probe_answers WHERE question_id=%s LIMIT 1;",
            (row["id"],)).fetchone()
        if used:
            conn.execute(
                "UPDATE public.case_probe_questions SET retired_at=now() WHERE id=%s;",
                (row["id"],))
            print(f"  retired examiner question '{row['question_key']}' (kept for "
                  f"old answers, no longer asked)")
        else:
            conn.execute(
                "DELETE FROM public.case_probe_questions WHERE id=%s;", (row["id"],))
            print(f"  removed examiner question '{row['question_key']}'")


def _map_source_type(raw):
    """يطابق source_type من الملف إلى القيم المسموحة في القاعدة."""
    mapped = SOURCE_TYPE_MAP.get(raw)
    if mapped is None:
        print(f"  warn: unknown source_type '{raw}' -> 'other'")
        mapped = "other"
    return mapped


def _find_or_create_document(conn, title, source_type, source_url):
    row = conn.execute(
        "SELECT id FROM public.source_documents "
        "WHERE title=%s AND source_type=%s;",
        (title, source_type),
    ).fetchone()
    if row:
        # حدّث الرابط إن تغيّر
        conn.execute(
            "UPDATE public.source_documents SET source_url=%s WHERE id=%s;",
            (source_url, row["id"]),
        )
        return row["id"]
    return conn.execute(
        "INSERT INTO public.source_documents (title, source_type, source_url) "
        "VALUES (%s,%s,%s) RETURNING id;",
        (title, source_type, source_url),
    ).fetchone()["id"]


def _upsert_sources(conn, vid, sources):
    # شكل الملف المسطّح: {title, source_type, url, used_for}.
    #   url      -> source_documents.source_url
    #   used_for -> case_sources.evidence_note (العمود NOT NULL)
    for s in sources:
        stype = _map_source_type(s.get("source_type"))
        doc_id = _find_or_create_document(conn, s["title"], stype, s.get("url"))
        conn.execute(
            """
            INSERT INTO public.case_sources
                (case_version_id, source_document_id, page_reference,
                 chapter_reference, evidence_note)
            VALUES (%s,%s,%s,%s,%s)
            ON CONFLICT (case_version_id, source_document_id) DO UPDATE SET
                page_reference=EXCLUDED.page_reference,
                chapter_reference=EXCLUDED.chapter_reference,
                evidence_note=EXCLUDED.evidence_note;
            """,
            (vid, doc_id, s.get("page_reference"), s.get("chapter_reference"),
             s.get("used_for")),
        )


def seed_case(path=DEFAULT_SEED):
    """يزرع الحالة من ملف JSON داخل معاملة واحدة. يُرجع (case_id, version_id)."""
    data = _load(path)
    problems = validate_case(data)
    if problems:
        raise ValueError(
            f"{os.path.basename(path)} is not valid:\n  - "
            + "\n  - ".join(problems))
    with get_connection() as conn:
        case_id = _upsert_case(conn, data["case"])
        version_id = _upsert_version(conn, case_id, data["version"])
        _upsert_facts(conn, version_id, data.get("facts", []))
        _retire_facts(conn, version_id, data.get("facts", []))
        _upsert_findings(conn, version_id, data.get("findings", []))
        _retire_findings(conn, version_id, data.get("findings", []))
        _upsert_interventions(conn, version_id, data.get("interventions", []))
        _retire_interventions(conn, version_id, data.get("interventions", []))
        _upsert_rubric(conn, version_id, data.get("rubric", []))
        _retire_rubric(conn, version_id, data.get("rubric", []))
        _upsert_sources(conn, version_id, data.get("sources", []))
        _upsert_probe(conn, version_id, data.get("post_encounter"))
        _retire_probe(conn, version_id, data.get("post_encounter"))
        print(f"seeded case_id={case_id} version_id={version_id} "
              f"from {os.path.basename(path)}")
        return case_id, version_id


if __name__ == "__main__":
    for seed_path in (sys.argv[1:] or [DEFAULT_SEED]):
        seed_case(seed_path)
