"""قواعد «رحلة المدن» كلها من data.json، نفس الملف الذي تقرؤه الصفحة.

المسار من JOURNEY_DIR (داخل Docker: /app/journey)، وإن غاب فمجلد الصفحة في المستودع
mobile/web/city_journey. لا رقم من القواعد مكتوب هنا.
"""

import json
import os
from functools import lru_cache
from pathlib import Path

from app.config import BASE_DIR


# الفئات المسموح وقوفها على الطريق (كما في journey.js).
ROAD_CATEGORIES = ("people", "move")


class LayoutError(ValueError):
    """تخطيط مرفوض. code: رمز ثابت للتطبيق."""

    def __init__(self, code):
        super().__init__(code)
        self.code = code


class JourneyRules:
    def __init__(self, data):
        self.cities = data["cities"]
        self.items = {item["id"]: item for item in data["items"]}
        self.city_index = {c["id"]: i for i, c in enumerate(self.cities)}
        self.seconds_per_city = round(data["hours_per_city"] * 3600)
        self.max_items = data["max_items_per_city"]
        self.grid = data["grid"]

    # ---------------- الساعات ----------------

    @staticmethod
    def item_seconds(item):
        return round(item["hours"] * 3600)

    def open_count(self, seconds):
        return min(len(self.cities), 1 + seconds // self.seconds_per_city)

    def next_city(self, seconds):
        n = self.open_count(seconds)
        if n >= len(self.cities):
            return None
        return _named(self.cities[n],
                      seconds_left=n * self.seconds_per_city - seconds)

    def next_item(self, seconds):
        """أقرب عنصر مقفل: عام، أو خاص بآخر مدينة مفتوحة (كما تعرضه الصفحة)."""
        current = self.cities[self.open_count(seconds) - 1]["id"]
        locked = [
            i for i in self.items.values()
            if self.item_seconds(i) > seconds
            and i.get("city") in (None, current)
        ]
        if not locked:
            return None
        item = min(locked, key=self.item_seconds)   # عند التساوي: ترتيب الملف
        return _named(item, seconds_left=self.item_seconds(item) - seconds)

    def unlocked_between(self, before, after):
        items = sorted(
            (i for i in self.items.values()
             if before < self.item_seconds(i) <= after),
            key=self.item_seconds)
        cities = self.cities[self.open_count(before):self.open_count(after)]
        return ([_named(i, city=i.get("city")) for i in items],
                [_named(c) for c in cities])

    # ---------------- التخطيط ----------------

    def _size(self, item, r):
        w, d = item["w"], item["d"]
        return (d, w) if r % 2 else (w, d)

    def check_layout(self, city_id, placed, seconds):
        """يرمي LayoutError عند أول مخالفة. placed: قائمة {item, x, z, r}."""
        index = self.city_index.get(city_id)
        if index is None:
            raise LayoutError("journey_unknown_city")
        if index >= self.open_count(seconds):
            raise LayoutError("journey_locked_city")
        if len(placed) > self.max_items:
            raise LayoutError("journey_too_many_items")

        g = self.grid
        road_first, road_last = g["road_z"][0], g["road_z"][1]
        boxes = []
        for p in placed:
            item = self.items.get(p["item"])
            if item is None:
                raise LayoutError("journey_unknown_item")
            if self.item_seconds(item) > seconds:
                raise LayoutError("journey_locked_item")
            if item.get("city") not in (None, city_id):
                raise LayoutError("journey_wrong_city")
            w, d = self._size(item, p["r"])
            x0, z0, x1, z1 = p["x"], p["z"], p["x"] + w, p["z"] + d
            if (x0 < g["x_min"] or x1 > g["x_max"]
                    or z0 < g["z_min"] or z1 > g["z_max"]):
                raise LayoutError("journey_out_of_grid")
            on_road = z0 <= road_last and z1 > road_first
            if on_road and item["cat"] not in ROAD_CATEGORIES:
                raise LayoutError("journey_on_road")
            if any(x0 < bx1 and bx0 < x1 and z0 < bz1 and bz0 < z1
                   for bx0, bz0, bx1, bz1 in boxes):
                raise LayoutError("journey_items_overlap")
            boxes.append((x0, z0, x1, z1))


def _named(entry, **extra):
    return {"id": entry["id"], "name_ar": entry["ar"], "name_en": entry["en"],
            **extra}


def rules_path():
    configured = os.environ.get("JOURNEY_DIR", "").strip()
    folder = (Path(configured) if configured
              else BASE_DIR.parent / "mobile" / "web" / "city_journey")
    return folder / "data.json"


@lru_cache(maxsize=1)
def get_rules():
    return JourneyRules(json.loads(rules_path().read_text(encoding="utf-8")))


def unlocked_between(before, after):
    """(عناصر، مدن) فُتحت بين مجموعَي وقت. غياب الملف لا يُسقط حفظ الجلسة."""
    try:
        rules = get_rules()
    except (OSError, ValueError, KeyError):
        return [], []
    return rules.unlocked_between(before, after)
