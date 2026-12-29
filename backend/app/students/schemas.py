import re
from datetime import date, datetime
from typing import Literal
from uuid import UUID

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    StrictInt,
    field_validator,
    model_validator,
)


# السنة الدراسية: قيم نصية ثابتة (نفس قيد CHECK في القاعدة، migration 009).
# الواجهات تعرضها مترجمة (سنة أولى… امتياز / Year 1… Intern).
# الجامعة الافتراضية عند التسجيل وعند ترك الخانة فارغة.
DEFAULT_UNIVERSITY = "An-Najah National University"

StudyYear = Literal[
    "year_1", "year_2", "year_3", "year_4", "year_5", "year_6", "intern"
]


class StudentProfileResponse(BaseModel):
    id: int
    full_name: str
    email: str
    university: str | None
    study_year: StudyYear | None
    preferred_language: Literal["ar", "en"]


class StudentProfileUpdate(BaseModel):
    # نرفض أي حقل غير مسموح (id, user_id, email, role, password, progress, ...)
    model_config = ConfigDict(extra="forbid")

    # القيمة الافتراضية None تجعل الحقل اختياريًا للتحديث الجزئي.
    # لا تُشغَّل دوال التحقق على هذه القيمة الافتراضية إلا إذا أُرسل الحقل فعلًا،
    # لذلك "الحقل غير المرسل" يبقى كما هو، بينما "null" المُرسَل يصل إلى التحقق.
    full_name: str | None = None
    university: str | None = None
    study_year: StudyYear | None = None
    preferred_language: Literal["ar", "en"] | None = None

    @field_validator("full_name")
    @classmethod
    def clean_full_name(cls, value):
        if value is None:
            raise ValueError("full_name cannot be null.")
        # كما في التسجيل: تُضغَط الفراغات المتتالية وتُحذف الطرفية.
        value = " ".join(value.split())
        if not 1 <= len(value) <= 150:
            raise ValueError(
                "full_name must be between 1 and 150 characters."
            )
        return value

    @field_validator("university")
    @classmethod
    def clean_university(cls, value):
        # كما في التسجيل: null أو نص فارغ ⇒ الجامعة الافتراضية.
        if value is None:
            return DEFAULT_UNIVERSITY
        value = value.strip()
        if value == "":
            return DEFAULT_UNIVERSITY
        if len(value) > 200:
            raise ValueError("university must be at most 200 characters.")
        return value

    @field_validator("study_year")
    @classmethod
    def check_study_year(cls, value):
        # كما في التسجيل: السنة الدراسية مطلوبة، فلا تُمسَح بعد تحديدها.
        if value is None:
            raise ValueError("study_year cannot be null.")
        return value

    @field_validator("preferred_language")
    @classmethod
    def check_preferred_language(cls, value):
        if value is None:
            raise ValueError("preferred_language cannot be null.")
        return value

    @model_validator(mode="after")
    def require_at_least_one_field(self):
        # الطلب الفارغ {} غير مقبول.
        if not self.model_fields_set:
            raise ValueError(
                "At least one field must be provided to update."
            )
        return self


# ---------------------------------------------------------------------------
# نماذج استجابة شاشة البروفايل (GET /students/me/profile-overview).
# كلها للقراءة فقط؛ القيم تُحسب لحظيًا في الـservice ولا تُخزَّن.
# ---------------------------------------------------------------------------


class OverviewProfile(BaseModel):
    full_name: str
    avatar_url: str | None  # غير مخزَّن؛ تولّد الواجهة الأحرف الأولى من الاسم.
    study_year: StudyYear | None
    preferred_language: Literal["ar", "en"]


class OverviewStats(BaseModel):
    current_streak_days: int
    total_study_seconds: int
    # النسبة = completed_lessons ÷ published_lessons (المنشورة والجاهزة فقط).
    overall_progress_percentage: float
    completed_lessons: int
    published_lessons: int


class ContinueLearning(BaseModel):
    subject_id: int
    subject_title: str
    topic_id: int
    topic_title: str
    lesson_id: int
    lesson_title: str
    lesson_order: int
    # عدد الدروس المنشورة والمتاحة في نفس الـtopic (مقام تقدّم الـtopic).
    lessons_count: int
    # حالة الدرس وفق lesson_progress: not_started (لا صف) أو in_progress.
    # درس المتابعة لا يكون completed أبدًا (الاختيار يستبعد المكتمل).
    # لا يوجد استئناف من موضع داخل محتوى الدرس (لا تتبّع على مستوى blocks).
    status: Literal["not_started", "in_progress"]
    # تقدّم على مستوى الـtopic: دروس منشورة أكملها الطالب في هذا الـtopic.
    completed_lessons_in_topic: int
    # completed_lessons_in_topic / lessons_count × 100 (مقرّبة).
    topic_progress_percentage: float
    thumbnail_url: str | None  # غير مخزَّن في lessons؛ يبقى null حاليًا.


class WeeklyActivityItem(BaseModel):
    date: date
    # وقت جلسات التركيز فقط (كما كان).
    study_seconds: int
    # يوم دراسة بنفس تعريف الـstreak: أيّ نشاط (تركيز، درس، محطة OSCE، ECG...).
    studied: bool = False


class ProfileOverviewResponse(BaseModel):
    profile: OverviewProfile
    stats: OverviewStats
    continue_learning: ContinueLearning | None
    weekly_activity: list[WeeklyActivityItem]
    saved_lessons_count: int


# ---------------------------------------------------------------------------
# POST /students/me/activity — حدث نشاط دراسي من التطبيق (للـstreak فقط).
# ---------------------------------------------------------------------------

# 'osce_session' مسموح في الجدول لكن لا يُقبل من التطبيق: جلسة المحطة
# المسلَّمة تُحتسب على الخادم وحدها (لا حاجة لطلب، ولا تُزوَّر من العميل).
ActivityKind = Literal[
    "ecg_exercise", "abg_case", "osce_prep_lesson", "osce_prep_activity",
    "lesson",
]

# معرّفات ثابتة من ملفات المحتوى (ptbxl-00003، L2-12345، im.cvs.chest-pain:viva).
_REF_RE = re.compile(r"^[A-Za-z0-9._:\-]{1,120}$")


class ActivityEventCreate(BaseModel):
    # student_id وأي حقل آخر مرفوض: الطالب من الجلسة فقط.
    model_config = ConfigDict(extra="forbid")

    kind: ActivityKind
    ref: str
    client_event_id: UUID
    occurred_at: datetime | None = None

    @field_validator("ref")
    @classmethod
    def check_ref(cls, value):
        value = value.strip()
        if not _REF_RE.match(value):
            raise ValueError(
                "ref must be 1-120 characters: letters, digits, . _ : -"
            )
        return value

    @field_validator("occurred_at")
    @classmethod
    def require_timezone(cls, value):
        # وقت بلا منطقة زمنية غامض (محلي أم UTC؟) ⇒ مرفوض.
        if value is not None and value.utcoffset() is None:
            raise ValueError("occurred_at must include a timezone offset.")
        return value


class ActivityEventResponse(BaseModel):
    # recorded: صفّ جديد. duplicate: نفس client_event_id أُرسل من قبل (بلا تغيير).
    status: Literal["recorded", "duplicate"]
    occurred_at: datetime


# GET /students/me/weak-areas: evidence rows only (no free text from the student).
class WeakAreaEvidence(BaseModel):
    source: Literal["osce_rubric", "osce_probe"]
    session_id: int
    case_key: str | None = None
    prep_lesson_id: str | None = None
    specialty: str
    section: str  # rubric section, or probe domain
    key: str  # criterion_key, or "<question_key>:<key point>"
    label: str | None = None  # case-file label, never the student's answer
    critical: bool
    flagged: bool
    occurred_at: datetime


class WeakAreasResponse(BaseModel):
    days: int
    items: list[WeakAreaEvidence]
    truncated: bool


# ---------------------------------------------------------------------------
# POST /students/me/focus-sessions — جلسة تركيز منتهية (migration 022).
# ---------------------------------------------------------------------------

FOCUS_MIN_SECONDS = 60              # أقل من دقيقة لا يُحفَظ
FOCUS_MIN_GOAL_SECONDS = 5 * 60
FOCUS_MAX_SECONDS = 3 * 60 * 60     # حدّ الجلسة الواحدة، وأكبر هدف


class FocusSessionCreate(BaseModel):
    # student_id وأي حقل آخر مرفوض: الطالب من الجلسة فقط.
    model_config = ConfigDict(extra="forbid")

    client_id: UUID
    # كل الجلسات تُحفظ in_app. القيم الأخرى وactivity مقبولة فقط لجلسات بقيت في
    # طابور نسخة أقدم من التطبيق (لا تضيع دقائقها)، ولا تُخزَّن.
    kind: Literal["in_app", "outside"] = "in_app"
    activity: Literal["plan", "lesson", "cards", "quiz", "body", "outside"] | None = None
    # الهدف الاختياري. الوقت قد يتجاوزه: المؤقّت يكمل بعده.
    planned_seconds: StrictInt | None = Field(
        default=None, ge=FOCUS_MIN_GOAL_SECONDS, le=FOCUS_MAX_SECONDS)
    active_seconds: StrictInt = Field(
        ge=FOCUS_MIN_SECONDS, le=FOCUS_MAX_SECONDS)
    started_at: datetime
    ended_at: datetime

    @field_validator("started_at", "ended_at")
    @classmethod
    def require_timezone(cls, value):
        if value.utcoffset() is None:
            raise ValueError("The time must include a timezone offset.")
        return value


class JourneyName(BaseModel):
    id: str
    name_ar: str
    name_en: str


class JourneyNewItem(JourneyName):
    city: str | None = None  # عنصر خاص بمدينة، أو null = لكل المدن


class JourneyNext(JourneyName):
    seconds_left: int


class FocusSessionResponse(BaseModel):
    # duplicate: نفس client_id أُرسل من قبل (بلا تغيير).
    status: Literal["recorded", "duplicate"]
    active_seconds: int
    total_study_seconds: int
    new_items: list[JourneyNewItem]
    new_cities: list[JourneyName]


# ---------------------------------------------------------------------------
# رحلة المدن: GET /students/me/journey و POST /students/me/journey/cities/{id}
# (القواعد كلها من data.json، انظر journey_rules.py).
# ---------------------------------------------------------------------------

class PlacedItem(BaseModel):
    model_config = ConfigDict(extra="forbid")

    item: str = Field(min_length=1, max_length=40)
    x: StrictInt = Field(ge=-1000, le=1000)
    z: StrictInt = Field(ge=-1000, le=1000)
    r: StrictInt = Field(ge=0, le=3)


class CityLayoutSave(BaseModel):
    model_config = ConfigDict(extra="forbid")

    # الحدّ الفعلي (80) من data.json؛ هذا سقف لحجم الطلب فقط.
    items: list[PlacedItem] = Field(max_length=500)


class CityLayoutResponse(BaseModel):
    city: str
    items: list[PlacedItem]
    updated_at: datetime


class JourneyResponse(BaseModel):
    total_study_seconds: int
    hours: float
    current_city: JourneyName
    open_cities: list[str]
    open_city_names: list[JourneyName]
    next_city: JourneyNext | None
    next_item: JourneyNext | None
    cities: dict[str, list[PlacedItem]]
