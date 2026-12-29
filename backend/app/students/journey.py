"""«رحلة المدن»: مكافأة بصرية لساعات الدراسة. لا تقفل أي محتوى ولا تمسّ أي علامة.

GET  /students/me/journey                    الحالة: الساعات والمدن المحفوظة.
POST /students/me/journey/cities/{city_id}   حفظ تخطيط مدينة واحدة (يستبدل السابق).

الساعات من نفس مجموع «وقت الدراسة» في الملف الشخصي (service.total_study_seconds).
"""

from psycopg.types.json import Jsonb

from app.database import get_connection
from app.students.focus import student_error
from app.students.journey_rules import LayoutError, get_rules
from app.students.service import total_study_seconds


JOURNEY_MESSAGES = {
    "journey_unknown_city": (
        404, "هذه المدينة غير موجودة.", "This city does not exist."),
    "journey_locked_city": (
        422, "هذه المدينة لم تُفتح بعد.", "This city is not open yet."),
    "journey_unknown_item": (
        422, "عنصر غير معروف.", "Unknown item."),
    "journey_locked_item": (
        422, "هذا العنصر لم يُفتح بعد.", "This item is not unlocked yet."),
    "journey_wrong_city": (
        422, "هذا العنصر خاص بمدينة أخرى.", "This item belongs to another city."),
    "journey_too_many_items": (
        422, "عدد العناصر أكبر من المسموح في المدينة.",
        "There are too many items in this city."),
    "journey_out_of_grid": (
        422, "عنصر خارج حدود المدينة.", "An item is outside the city."),
    "journey_items_overlap": (
        422, "عنصران في المكان نفسه.", "Two items are in the same place."),
    "journey_on_road": (
        422, "الطريق للناس والمركبات فقط.",
        "Only people and vehicles can be on the road."),
}


def get_journey(student_id):
    rules = get_rules()
    with get_connection() as connection:
        total = total_study_seconds(connection, student_id)
        rows = connection.execute(
            "SELECT city_id, layout FROM public.city_layouts "
            "WHERE student_id = %s;",
            (student_id,),
        ).fetchall()
    saved = {r["city_id"]: r["layout"] for r in rows}
    n = rules.open_count(total)
    current = rules.cities[n - 1]
    return {
        "total_study_seconds": total,
        # للأسفل دائمًا: الصفحة لا تفتح عنصرًا يرفضه الخادم.
        "hours": total * 10000 // 3600 / 10000,
        "current_city": {"id": current["id"], "name_ar": current["ar"],
                         "name_en": current["en"]},
        "open_cities": [c["id"] for c in rules.cities[:n]],
        # صورة البطاقة قد تكون لمدينة أقدم من الحالية، فيلزم اسمها.
        "open_city_names": [
            {"id": c["id"], "name_ar": c["ar"], "name_en": c["en"]}
            for c in rules.cities[:n]
        ],
        "next_city": rules.next_city(total),
        "next_item": rules.next_item(total),
        "cities": {c["id"]: saved.get(c["id"], []) for c in rules.cities},
    }


def save_city_layout(student_id, city_id, items, lang="en"):
    placed = [i.model_dump() for i in items]
    with get_connection() as connection:
        total = total_study_seconds(connection, student_id)
        try:
            get_rules().check_layout(city_id, placed, total)
        except LayoutError as error:
            raise student_error(JOURNEY_MESSAGES, error.code, lang) from None
        row = connection.execute(
            """
            INSERT INTO public.city_layouts (student_id, city_id, layout)
            VALUES (%s, %s, %s)
            ON CONFLICT (student_id, city_id) DO UPDATE
                SET layout = EXCLUDED.layout, updated_at = CURRENT_TIMESTAMP
            RETURNING updated_at;
            """,
            (student_id, city_id, Jsonb(placed)),
        ).fetchone()
    return {"city": city_id, "items": placed, "updated_at": row["updated_at"]}
