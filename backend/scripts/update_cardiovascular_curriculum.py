"""Idempotently publish interactive cardiovascular lessons 02–05.

Run only against a local development database after migrations 003, 004 and 014
(take a pg_dump backup first), or against med_companion_test.
Each lesson gets its stable lesson_key (migration 014), used by the app and the
AI tutor instead of DB ids or English titles.
Existing lesson IDs and all learner data are preserved. The operation only
inserts/updates the named curriculum lessons, their keyed content blocks, and
their readiness flag.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from psycopg.types.json import Jsonb  # noqa: E402

from app.database import get_connection  # noqa: E402


SUBJECT = "Cardiovascular System"
TOPIC = "Heart Structure & Blood Flow"
LESSONS = [
    {
        "title": "Heart Valves & Great Vessels",
        "key": "cv_valves_great_vessels",
        "order": 2,
        "ar": "صمامات القلب والأوعية الكبرى",
        "summary": "Relate valve locations and pressure-driven one-way flow to the great vessels connected to the heart.",
        "blocks": [
            ("overview", "intro", "Valves and great vessels", "Four valves promote one-way flow by opening and closing in response to pressure differences. The venae cavae return systemic blood, pulmonary vessels connect the heart and lungs, and the aorta distributes systemic output.", {}),
            ("valves", "valve", "Tricuspid valve", "Located between the right atrium and right ventricle. It permits forward flow into the right ventricle and limits regurgitation during ventricular contraction.", {"key_point":"Right atrioventricular valve."}),
            ("valves", "valve", "Pulmonary valve", "A semilunar valve between the right ventricle and pulmonary trunk. It opens during ejection and limits return to the right ventricle.", {"key_point":"Leads from RV to pulmonary trunk."}),
            ("valves", "valve", "Mitral valve", "Located between the left atrium and left ventricle. It permits filling of the left ventricle and limits backward flow during contraction.", {"key_point":"Left atrioventricular valve."}),
            ("valves", "valve", "Aortic valve", "A semilunar valve between the left ventricle and aorta. It opens during ejection and limits return to the left ventricle.", {"key_point":"Leads from LV to aorta."}),
            ("vessels", "text", "Great vessels and oxygenation", "The superior and inferior venae cavae carry oxygen-poor blood to the right atrium. Pulmonary arteries carry oxygen-poor blood from the right ventricle to the lungs. Pulmonary veins return oxygen-rich blood to the left atrium. The aorta carries oxygen-rich blood from the left ventricle to systemic tissues.", {}),
            ("recall", "think_reveal", "Active recall", "Which valve separates the left atrium and left ventricle?", {"think_reveal":{"prompt":"Which valve separates the left atrium and left ventricle?","explanation":"The mitral (bicuspid) valve is the left atrioventricular valve."}}),
        ],
    },
    {
        "title": "Blood Flow Through the Heart",
        "key": "cv_blood_flow",
        "order": 3,
        "ar": "تدفق الدم عبر القلب",
        "summary": "Trace blood through pulmonary and systemic circulations in the correct anatomical sequence.",
        "blocks": [
            ("overview", "intro", "Two connected circuits", "Pulmonary circulation carries blood from the right ventricle to the lungs and back to the left atrium. Systemic circulation carries blood from the left ventricle to body tissues and back to the right atrium.", {}),
            ("pathway", "pathway", "Right heart to lungs", "Body tissues → superior and inferior venae cavae → right atrium → tricuspid valve → right ventricle → pulmonary valve → pulmonary trunk and pulmonary arteries → lungs. Gas exchange oxygenates blood in pulmonary capillaries.", {"sequence":["Body tissues","Venae cavae","Right atrium","Tricuspid valve","Right ventricle","Pulmonary valve","Pulmonary arteries","Lungs"]}),
            ("pathway", "pathway", "Lungs to left heart and body", "Lungs → pulmonary veins → left atrium → mitral valve → left ventricle → aortic valve → aorta → body tissues. Arteries carry blood away from the heart; veins return blood to it.", {"sequence":["Lungs","Pulmonary veins","Left atrium","Mitral valve","Left ventricle","Aortic valve","Aorta","Body tissues"]}),
            ("recall", "think_reveal", "Active recall", "Which chamber pumps blood toward the lungs?", {"think_reveal":{"prompt":"Which chamber pumps blood toward the lungs?","explanation":"The right ventricle pumps through the pulmonary valve into the pulmonary trunk."}}),
        ],
    },
    {
        "title": "Cardiac Cycle",
        "key": "cv_cardiac_cycle",
        "order": 4,
        "ar": "الدورة القلبية",
        "summary": "Explain cardiac filling and ejection through chamber activity, pressure changes, and valve states.",
        "blocks": [
            ("overview", "intro", "Filling and ejection", "The cardiac cycle coordinates relaxation (diastole) and contraction (systole). Pressure gradients govern valve motion. During isovolumetric phases all valves are closed and chamber volume is momentarily constant.", {}),
            ("phases", "phase", "Ventricular filling", "Ventricles are relaxed. Atrioventricular (AV) valves are open and semilunar valves are closed; blood flows from atria into ventricles.", {"av_valves":"open","semilunar_valves":"closed"}),
            ("phases", "phase", "Atrial systole", "Atria contract and complete ventricular filling. AV valves remain open and semilunar valves remain closed.", {"av_valves":"open","semilunar_valves":"closed"}),
            ("phases", "phase", "Isovolumetric ventricular contraction", "Ventricular pressure rises after AV valve closure. All valves are closed until ventricular pressure exceeds arterial pressure.", {"av_valves":"closed","semilunar_valves":"closed"}),
            ("phases", "phase", "Ventricular ejection", "Ventricular pressure opens the semilunar valves; blood is ejected into the pulmonary trunk and aorta. AV valves remain closed.", {"av_valves":"closed","semilunar_valves":"open"}),
            ("phases", "phase", "Isovolumetric ventricular relaxation", "Ventricles relax after semilunar valve closure. All valves are briefly closed until ventricular pressure falls below atrial pressure.", {"av_valves":"closed","semilunar_valves":"closed"}),
            ("sounds", "text", "Heart sounds", "S1 is associated with closure of the mitral and tricuspid (AV) valves. S2 is associated with closure of the aortic and pulmonary (semilunar) valves.", {}),
            ("recall", "think_reveal", "Active recall", "Which valves are open during ventricular ejection?", {"think_reveal":{"prompt":"Which valves are open during ventricular ejection?","explanation":"The aortic and pulmonary semilunar valves are open; the AV valves are closed."}}),
        ],
    },
    {
        "title": "Cardiac Conduction System",
        "key": "cv_conduction_system",
        "order": 5,
        "ar": "جهاز التوصيل القلبي",
        "summary": "Describe the normal electrical activation pathway and its relationship to coordinated contraction and the ECG.",
        "blocks": [
            ("overview", "intro", "Electrical activation", "Coordinated electrical activation initiates and times the heartbeat. The pathway below is a simplified account of normal conduction, not a diagnostic interpretation.", {}),
            ("pathway", "conduction", "SA node and atrial conduction", "The sinoatrial (SA) node in the right atrium normally initiates the impulse. It spreads through atrial myocardium, producing atrial depolarization and contraction.", {"sequence":["SA node","Atrial conduction"]}),
            ("pathway", "conduction", "AV node and Bundle of His", "The impulse reaches the atrioventricular (AV) node, where conduction slows briefly to allow ventricular filling, then enters the AV bundle (Bundle of His).", {"sequence":["AV node","Bundle of His"]}),
            ("pathway", "conduction", "Bundle branches and Purkinje fibers", "Right and left bundle branches conduct through the interventricular septum toward the apex. Purkinje fibers rapidly distribute activation through ventricular myocardium.", {"sequence":["Right and left bundle branches","Purkinje fibers","Ventricular activation"]}),
            ("ecg", "text", "Basic ECG relationship", "On a schematic ECG, the P wave represents atrial depolarization, the QRS complex ventricular depolarization, and the T wave ventricular repolarization. These descriptions do not diagnose an individual tracing.", {}),
            ("recall", "think_reveal", "Active recall", "Why is conduction delayed at the AV node?", {"think_reveal":{"prompt":"Why is conduction delayed at the AV node?","explanation":"The brief delay allows atrial contraction to contribute to ventricular filling before ventricular activation."}}),
        ],
    },
]

SOURCES = [
    ("NHLBI — What the Heart Looks Like", "https://www.nhlbi.nih.gov/health/heart/anatomy"),
    ("NHLBI — How Blood Flows through the Heart", "https://www.nhlbi.nih.gov/health/heart/blood-flow"),
    ("OpenStax Anatomy & Physiology 2e — Heart chapter objectives", "https://openstax.org/books/anatomy-and-physiology-2e/pages/19-introduction"),
    ("OpenStax Anatomy & Physiology — Cardiac cycle", "https://openstax.org/books/anatomy-and-physiology/pages/19-3-cardiac-cycle"),
    ("OpenStax Anatomy & Physiology 2e — Cardiac muscle and electrical activity", "https://openstax.org/books/anatomy-and-physiology-2e/pages/19-2-cardiac-muscle-and-electrical-activity"),
]


def update_curriculum():
    with get_connection() as conn:
        subject = conn.execute(
            "SELECT id FROM public.subjects WHERE name_en=%s", (SUBJECT,)
        ).fetchone()
        if not subject:
            raise RuntimeError(f"Subject not found: {SUBJECT}; run the existing Learn seed first")
        topic = conn.execute(
            "SELECT id FROM public.topics WHERE subject_id=%s AND name_en=%s",
            (subject["id"], TOPIC),
        ).fetchone()
        if not topic:
            raise RuntimeError(f"Unit not found: {TOPIC}; run the existing Learn seed first")

        ids = []
        for lesson in LESSONS:
            order = lesson["order"]
            row = conn.execute(
                "SELECT id FROM public.lessons WHERE topic_id=%s AND title_en=%s",
                (topic["id"], lesson["title"]),
            ).fetchone()
            if row:
                lesson_id = row["id"]
                conn.execute(
                    "UPDATE public.lessons SET title_ar=%s, summary=%s, display_order=%s, status='published', lesson_key=%s WHERE id=%s",
                    (lesson["ar"], lesson["summary"], order, lesson["key"], lesson_id),
                )
            else:
                lesson_id = conn.execute(
                    "INSERT INTO public.lessons (topic_id,title_ar,title_en,summary,display_order,status,lesson_key) VALUES (%s,%s,%s,%s,%s,'published',%s) RETURNING id",
                    (topic["id"], lesson["ar"], lesson["title"], lesson["summary"], order, lesson["key"]),
                ).fetchone()["id"]
            ids.append(lesson_id)
            for block_order, (section, kind, title, body, data) in enumerate(lesson["blocks"], 1):
                key = f"cv_{order}_{block_order}"
                conn.execute(
                    """INSERT INTO public.lesson_blocks
                       (lesson_id,section,block_type,content_type,block_key,title,text_content,data,display_order)
                       VALUES (%s,%s,'text',%s,%s,%s,%s,%s,%s)
                       ON CONFLICT (lesson_id,block_key) WHERE block_key IS NOT NULL
                       DO UPDATE SET section=EXCLUDED.section,content_type=EXCLUDED.content_type,
                         title=EXCLUDED.title,text_content=EXCLUDED.text_content,data=EXCLUDED.data,
                         display_order=EXCLUDED.display_order""",
                    (lesson_id, section, kind, key, title, body, Jsonb(data), 100 + block_order),
                )

        # Add verified, primary educational references idempotently.
        source_ids = []
        for title, url in SOURCES:
            source = conn.execute(
                "SELECT id FROM public.source_documents WHERE source_url=%s ORDER BY id LIMIT 1",
                (url,),
            ).fetchone()
            source_id = source["id"] if source else conn.execute(
                "INSERT INTO public.source_documents (title,source_type,source_url) VALUES (%s,'website',%s) RETURNING id",
                (title, url),
            ).fetchone()["id"]
            source_ids.append(source_id)
        for lesson_id in ids:
            for source_id in source_ids:
                conn.execute(
                    "INSERT INTO public.lesson_sources (lesson_id,source_document_id) VALUES (%s,%s) ON CONFLICT (lesson_id,source_document_id) DO NOTHING",
                    (lesson_id, source_id),
                )

        # Readiness is switched on only after every lesson has non-empty keyed content.
        conn.execute(
            """UPDATE public.lessons l SET is_content_ready=TRUE
               WHERE l.id = ANY(%s) AND l.status='published'
                 AND EXISTS (SELECT 1 FROM public.lesson_blocks b
                             WHERE b.lesson_id=l.id AND b.block_key IS NOT NULL
                               AND NULLIF(BTRIM(b.text_content),'') IS NOT NULL)""",
            (ids,),
        )
        print("Curriculum lessons 02–05 updated (existing lesson IDs preserved):")
        for lesson, lesson_id in zip(LESSONS, ids):
            print(f"  {lesson_id}: {lesson['title']} — published and ready")


if __name__ == "__main__":
    update_curriculum()
