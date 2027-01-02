from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


class CaseListItem(BaseModel):
    id: int
    # العنوان المعروض قبل التسليم: الشكوى فقط (clinical_cases.display_title)، بلا تشخيص.
    title: str
    # مفتاح ثابت = اسم ملف الحالة في seeds (رقم id يختلف بين خادم وآخر).
    case_key: str | None = None
    specialty: str
    difficulty: Literal["easy", "medium", "hard"]
    # من أحدث نسخة غير مؤرشفة — لعرض بطاقة الحالة (الشكوى + المريض) في الواجهة.
    chief_complaint: str | None = None
    patient_name: str | None = None
    patient_age: int | None = None
    patient_sex: str | None = None


class CaseListResponse(BaseModel):
    cases: list[CaseListItem]


# وضع المحطة: تدريب (إرشاد ظاهر، بلا حدّ زمني) أو اختبار (بلا إرشاد، عدّاد تنازلي).
StationMode = Literal["practice", "exam"]


class CreateSessionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    case_id: int
    # يختاره صاحب الجلسة ويسري على كل المشاركين. بلا قيمة = تدريب.
    mode: StationMode = "practice"


class CreateSessionResponse(BaseModel):
    session_id: int
    # كود يعطيه صاحب الجلسة لزملائه ليدخلوا على نفس المريض.
    join_code: str | None = None
    student_instructions: str
    patient_name: str
    patient_age: int
    time_limit_minutes: int | None
    opening_line: str
    presentation: dict = {}
    mode: StationMode = "practice"
    # مدة وضع الاختبار (دقائق) لهذه الحالة؛ تُعرض كعدّاد تنازلي في الاختبار فقط.
    exam_minutes: int
    # False = بطاقة تعليمات المرشّح أولًا؛ الساعة تبدأ عند POST .../begin.
    begun: bool = False


class BeginSessionResponse(BaseModel):
    begun: bool
    started: bool            # True = هذا الطلب هو الذي بدأ الساعة
    elapsed_seconds: int


# ----------------------------- الجلسة المشتركة -----------------------------
class JoinSessionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: str

    @field_validator("code")
    @classmethod
    def clean_code(cls, value):
        # يُقبَل كما يكتبه الطالب: "abc-def" أو "ABC DEF" أو "abcdef".
        value = "".join(ch for ch in value if ch not in "- \t").upper()
        if not 6 <= len(value) <= 8 or not value.isascii() or not value.isalnum():
            raise ValueError("code must be 6-8 letters and digits.")
        return value


class SessionMessageItem(BaseModel):
    id: int
    speaker: Literal["student", "patient"]
    text: str
    actor_student_id: int | None = None


class SessionParticipant(BaseModel):
    student_id: int
    full_name: str
    role: Literal["host", "member"]


class SessionStateResponse(BaseModel):
    session_id: int
    status: Literal["in_progress", "completed", "abandoned"]
    join_code: str | None = None
    you: int
    student_instructions: str
    patient_name: str
    patient_age: int
    time_limit_minutes: int | None
    elapsed_seconds: int
    presentation: dict = {}
    mode: StationMode = "practice"
    exam_minutes: int
    begun: bool = True
    messages: list[SessionMessageItem]
    participants: list[SessionParticipant]


class PostMessageRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    text: str

    @field_validator("text")
    @classmethod
    def clean_text(cls, value):
        value = value.strip()
        if not 1 <= len(value) <= 1000:
            raise ValueError("text must be between 1 and 1000 characters.")
        return value


class PostMessageResponse(BaseModel):
    reply: str
    matched_fact_keys: list[str]
    patient_message_id: int
    # تسمية رسالة الطالب (app/osce/patient_reply.py LABELS). المحطة تعرض سطرًا
    # إرشاديًا عند exam_request و result_request.
    label: str | None = None


class AudioMessageResponse(BaseModel):
    transcript: str
    reply: str
    matched_fact_keys: list[str]
    patient_message_id: int
    label: str | None = None


class PatientVoiceTiming(BaseModel):
    # توقيت الفم المقاس لملف مسجَّل واحد (من lipsync.json). كل الأزمنة بالميلي ثانية.
    duration: float
    speech_start: float
    speech_end: float
    pauses: list[list[float]] = []
    visemes: list[str]       # أسماء Oculus (aa, PP, FF, ...)
    vtimes: list[float]
    vdurations: list[float]


class PatientVoicePart(BaseModel):
    text: str                # النصّ المنطوق في هذا الجزء (لحركة الشفاه)
    # None = لا توقيت مقاس لهذا الملف ⇒ الصفحة تخمّن حركة الفم من النصّ والصوت.
    timing: PatientVoiceTiming | None = None


class PatientVoiceResponse(BaseModel):
    # recorded = ملفات مسجَّلة تُشغَّل بالترتيب من .../voice/{part}؛
    # generated = الصوت المولَّد للردّ كله من .../audio (كما كان).
    source: Literal["recorded", "generated"]
    gap_ms: int = 0          # الوقفة بين جزء وآخر
    parts: list[PatientVoicePart] = []


# ----------------------------- لوحة الفحوصات/الإجراءات -----------------------------
class PanelItem(BaseModel):
    key: str
    label: str
    state: Literal["not_requested", "pending", "ready", "given"]
    ready_in_seconds: int | None = None
    # من طلب الفحص / أعطى العلاج (للجلسة المشتركة). None = لم يُنفَّذ أو صفّ قديم.
    by: int | None = None


class PanelTab(BaseModel):
    key: str
    label: str
    kind: Literal["finding", "intervention"]
    items: list[PanelItem]


class PanelResponse(BaseModel):
    tabs: list[PanelTab]


class ActionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    kind: Literal["finding", "intervention"]
    key: str = Field(min_length=1, max_length=100)


class AuscultationRequest(BaseModel):
    """استخدام واحد للسماعة: الموقع ومدة الاستماع بالثواني."""
    model_config = ConfigDict(extra="forbid")
    site: str = Field(min_length=1, max_length=40)
    seconds: float = Field(gt=0, le=3600)


class AuscultationResponse(BaseModel):
    status: Literal["logged"]
    site: str
    seconds: float


class ProtocolActionRequest(BaseModel):
    """فعل بروتوكول في المحطة، مثل تعقيم اليدين."""
    model_config = ConfigDict(extra="forbid")
    action: str = Field(min_length=1, max_length=40)


class ProtocolActionResponse(BaseModel):
    status: Literal["logged"]
    action: str


class ActionResponse(BaseModel):
    status: Literal["not_requested", "pending", "ready", "given", "already_given"]
    ready_in_seconds: int | None = None
    response_text: str | None = None
    action_type: str | None = None
    presentation: dict | None = None


class ResultResponse(BaseModel):
    status: Literal["pending", "ready"]
    ready_in_seconds: int | None = None
    result_text: str | None = None
    unit: str | None = None
    reference_range: str | None = None
    resource_url: str | None = None


# ----------------------------- التقييم المباشر -----------------------------
class EvidenceView(BaseModel):
    """دليل البند مقروءًا: ما قاله الطالب (اقتباس قصير) أو اسم الفعل، والوقت."""
    kind: Literal["message", "finding", "viewed", "intervention", "escalation",
                  "protocol", "auscultation"]
    key: str | None = None
    text: str | None = None
    t_seconds: int | None = None


class WhyView(BaseModel):
    """«لماذا يهم» لبند لم يتحقق: اقتباس من مصدر البند في ملف الحالة (بلا اختراع)."""
    quote: str | None = None
    source: str | None = None
    url: str | None = None


class ScoreItem(BaseModel):
    key: str
    section: str
    is_critical: bool
    max_score: float
    status: Literal["earned", "pending", "lost", "deferred"]
    points: float
    evidence_message_id: int | None = None
    evidence_action_id: int | None = None
    # التقرير النهائي فقط (عرض). التقييم المباشر يتركها فارغة. لا درجات جزئية:
    # done / not_done، وexaminer = بند يقيّمه الممتحن (خارج المجموع الآلي).
    label: str | None = None
    evidence_type: str | None = None
    outcome: Literal["done", "not_done", "examiner"] | None = None
    evidence: EvidenceView | None = None
    why: WhyView | None = None


class ScoreSection(BaseModel):
    section: str
    items: list[ScoreItem]


class LiveScoreResponse(BaseModel):
    current_score: float
    max_possible: float
    total: float
    critical_failed: list[str]
    sections: list[ScoreSection]


class SubmitRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    proposed_diagnosis: str = Field(default="", max_length=2000)
    differential_diagnosis: str = Field(default="", max_length=2000)
    diagnostic_reasoning: str = Field(default="", max_length=4000)
    management_plan: str = Field(default="", max_length=4000)


class Contribution(BaseModel):
    """مساهمة طالب واحد في الجلسة (التقييم نفسه جماعي)."""
    student_id: int
    full_name: str
    role: Literal["host", "member"]
    questions: int
    findings_requested: int
    results_opened: int
    interventions: int
    # نقاط البنود المكتسبة التي كان دليلها سؤالًا أو فعلًا من هذا الطالب.
    points_from_evidence: float


class TimelineItem(BaseModel):
    """فعل مهم وتوقيته من بداية الجلسة (للمعلومة فقط — لا يدخل في الدرجة)."""
    t_seconds: int
    kind: Literal["finding", "intervention", "escalation", "protocol", "auscultation"]
    key: str
    label: str
    by: int | None = None


class DomainTotal(BaseModel):
    section: str
    points: float
    max_score: float


class CriticalMissed(BaseModel):
    key: str
    label: str | None = None         # بند معلَّم حرجًا في ملف الحالة ولم يتحقق


class TreatmentDeduction(BaseModel):
    """خصم علاج خاطئ، سطر واحد في التقرير (يظهر بعد التسليم فقط)."""
    key: str
    label: str | None = None         # اسم العلاج كما في القائمة
    treatment_class: Literal["wrong", "harmful"]
    marks: float                     # الخسارة الكلية لهذا العلاج (2 أو 3)
    item_marks: float = 0.0          # منها ما خسره في بند «تجنّب هذا العلاج»
    item_keys: list[str] = []
    deducted: float                  # ما خُصم من المجموع فوق ذلك البند
    reason: str | None = None        # جملة قصيرة من ملف الحالة
    source: str | None = None
    opposes: list[str] = []          # بنود تحققت ويعاكسها هذا العلاج (تنبيه فقط)


class ExaminerSummary(BaseModel):
    count: int = 0
    points: float = 0.0


# ---------------------------------------------------------------------------
# أسئلة الفاحص بعد التسليم (Post-Encounter Probe) — تدريبي، لا يدخل في الدرجة.
# ---------------------------------------------------------------------------
ProbeDomain = Literal["diagnosis", "investigations", "management", "safety"]
ProbeInput = Literal["speech", "text"]


class ProbeQuestion(BaseModel):
    """سؤال كما يراه الطالب قبل الإجابة: بلا نقاط أساسية وبلا إجابة نموذجية."""
    key: str
    order: int
    domain: ProbeDomain
    prompt_ar: str
    prompt_en: str | None = None
    answered: bool = False


class ProbeResponse(BaseModel):
    examiner_avatar: str             # اسم ملف الأفاتار بلا امتداد (غير أفاتار المريض)
    seconds_per_question: int
    questions: list[ProbeQuestion]


class ProbeTranscribeResponse(BaseModel):
    transcript: str


class ProbeAnswerRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    question_key: str = Field(min_length=1, max_length=100, pattern=r"^[a-z0-9_]+$")
    answer_text: str = Field(default="", max_length=1500)
    input_method: ProbeInput = "text"
    # ما أرجعه التفريغ قبل تعديل الطالب (للإجابة الصوتية فقط).
    transcript_raw: str | None = Field(default=None, max_length=4000)
    answer_seconds: int | None = Field(default=None, ge=0, le=3600)
    timed_out: bool = False
    client_answer_id: str | None = Field(
        default=None,
        pattern=r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")


class ProbeHit(BaseModel):
    key: str | None = None
    label: str | None = None
    hit: bool


class ProbeSource(BaseModel):
    title: str | None = None
    section: str | None = None
    quote: str | None = None
    url: str | None = None


class ProbeAnswerView(BaseModel):
    question_key: str
    domain: ProbeDomain
    prompt_ar: str
    prompt_en: str | None = None
    answer_text: str
    input_method: ProbeInput
    timed_out: bool = False
    hits: list[ProbeHit]
    points_hit: int
    points_total: int
    model_answer: str
    sources: list[ProbeSource] = []
    # «قلتها بصياغة ثانية»: نقاط لم تُحتسب أرسلها الطالب للمراجعة (لا تغيّر الدرجة).
    flagged_keys: list[str] = []
    # الإجابة «لا أعلم» أو فارغة: لا مطابقة ولا ذكاء اصطناعي؛ تُعرض النقاط والإجابة النموذجية.
    dont_know: bool = False


class ProbeAnswerResponse(ProbeAnswerView):
    created: bool                    # False = إجابة سابقة لنفس السؤال (لم تتغيّر)


class ProbeFlagRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    key_point: str = Field(min_length=1, max_length=100, pattern=r"^[a-z0-9_]+$")


class ProbeFlagResponse(BaseModel):
    question_key: str
    key_point: str
    created: bool                    # False = أُرسلت سابقًا (لا تكرار)
    flagged_keys: list[str]


class ProbeReport(BaseModel):
    points_hit: int
    points_total: int
    items: list[ProbeAnswerView]


# ---------------------------------------------------------------------------
# اقتراح الذكاء الاصطناعي (migration 021): قسم مستقل في التقرير، تدريبي وخارج
# الدرجة الآلية وحدّ النجاح. الموديل لا يعطي علامات: حكم + اقتباس من كلام الطالب،
# والكود يتحقق من الاقتباس ثم قاعدة ثابتة تُخرج الاقتراح. قرار الممتحن يظهر بجانبه.
# ---------------------------------------------------------------------------
AiSuggestion = Literal["met", "not_met", "needs_examiner"]
ExaminerDecisionValue = Literal["met", "not_met"]


class AiQuote(BaseModel):
    """كلام الطالب كما قاله (مقطوع إن طال). by = من قاله في الجلسة المشتركة."""
    text: str
    by: int | None = None
    t_seconds: int | None = None


class ExaminerDecision(BaseModel):
    decision: ExaminerDecisionValue
    note: str | None = None


class AiRubricItem(BaseModel):
    key: str
    label: str | None = None
    max_score: float                 # علامة البند القصوى (للعرض؛ لا تُضاف لأي مجموع)
    is_critical: bool = False
    suggestion: AiSuggestion | None = None   # None = لا اقتراح (قيد التحضير/غير متاح)
    reason: str | None = None
    quotes: list[AiQuote] = []
    examiner: ExaminerDecision | None = None


class AiRubricReview(BaseModel):
    status: Literal["ready", "pending", "unavailable"]
    skipped_messages: int = 0        # رسائل لم تُرسل للموديل (موجّهة للمصحّح)
    items: list[AiRubricItem] = []


class AiProbeItem(BaseModel):
    question_key: str
    key_point: str
    label: str | None = None
    keyword_hit: bool                # نتيجة مطابقة الكلمات كما حُفظت (العدّاد عليها)
    suggestion: AiSuggestion | None = None
    reason: str | None = None
    quotes: list[AiQuote] = []
    examiner: ExaminerDecision | None = None


class AiProbeReview(BaseModel):
    # incomplete = لم تُجَب كل الأسئلة بعد (النداء بعد آخر إجابة).
    status: Literal["ready", "pending", "unavailable", "incomplete"]
    items: list[AiProbeItem] = []


class AiReview(BaseModel):
    rubric: AiRubricReview | None = None
    probe: AiProbeReview | None = None


class ExaminerOverrideRequest(BaseModel):
    """قرار الممتحن (role = reviewer) على بند ممتحن أو على نقطة أساسية من إجابة طالب."""
    model_config = ConfigDict(extra="forbid")
    target: Literal["rubric_item", "key_point"]
    criterion_key: str | None = Field(default=None, min_length=1, max_length=100,
                                      pattern=r"^[a-z0-9_]+$")
    student_id: int | None = Field(default=None, ge=1)
    question_key: str | None = Field(default=None, min_length=1, max_length=100,
                                     pattern=r"^[a-z0-9_]+$")
    key_point: str | None = Field(default=None, min_length=1, max_length=100,
                                  pattern=r"^[a-z0-9_]+$")
    decision: ExaminerDecisionValue
    note: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _target_fields(self):
        probe_fields = (self.student_id, self.question_key, self.key_point)
        if self.target == "rubric_item":
            if self.criterion_key is None or any(v is not None for v in probe_fields):
                raise ValueError("rubric_item needs criterion_key only")
        elif self.criterion_key is not None or any(v is None for v in probe_fields):
            raise ValueError("key_point needs student_id, question_key and key_point")
        return self


class ExaminerOverrideResponse(BaseModel):
    override_id: int
    target: Literal["rubric_item", "key_point"]
    criterion_key: str | None = None
    student_id: int | None = None
    question_key: str | None = None
    key_point: str | None = None
    decision: ExaminerDecisionValue
    note: str | None = None
    created_at: str


class HistoryHeading(BaseModel):
    id: str
    asked: bool


class HistoryReview(BaseModel):
    headings: list[HistoryHeading] = []


class FinalReportResponse(BaseModel):
    # الدرجة الآلية: البنود الآلية فقط (بنود الممتحن خارجها حتى يوجد مصحّح لها).
    current_score: float
    max_possible: float
    total: float                     # مجموع البنود الآلية
    pass_mark: int | None            # حدّ النجاح بنفس نسبة الحالة من المجموع الآلي
    passed: bool
    # فارغة دائمًا ما دامت البنود الحرجة مطفأة (OSCE_CRITICAL_ITEMS=false).
    critical_failed: list[str]
    sections: list[ScoreSection]     # البنود الآلية فقط
    # نسخة قواعد التصحيح التي صُحّحت بها هذه المحطة (osce-rules-v1 = القاعدة السابقة).
    rules_version: str | None = None
    # True فقط لمحطة سُلّمت والبنود الحرجة مفعّلة: عندها تظهر النجمة وقاعدتها.
    critical_items: bool = False
    # خصم العلاج الخاطئ: current_score = items_score - deduction_total (لا تحت الصفر).
    items_score: float | None = None
    deduction_total: float = 0.0
    deductions: list[TreatmentDeduction] = []
    full_total: float | None = None  # مجموع كل البنود (مع بنود الممتحن)
    case_pass_mark: int | None = None  # حدّ نجاح الحالة من ملفها (على full_total)
    examiner_items: list[ScoreItem] = []  # يقيّمها الممتحن: علامتها القصوى، غير محسوبة
    evaluation_id: int
    contributions: list[Contribution] = []
    # معلومات فقط (لا تغيّر الدرجة): الوضع، مدة الجلسة، وتوقيت الأفعال المهمة.
    mode: StationMode = "practice"
    duration_seconds: int | None = None
    timeline: list[TimelineItem] = []
    # معلومة فقط: الإجابة سُلّمت بعد انقضاء وقت الاختبار بهذه الثواني (None = في الوقت،
    # أو وضع التدريب). الإجابة محفوظة ومصحَّحة كأي تسليم آخر.
    late_seconds: int | None = None
    # الكشف بعد التسليم فقط: العنوان الكامل للحالة والتشخيص المتوقّع.
    case_title: str | None = None
    expected_diagnosis: str | None = None
    # عرض التقرير: مجاميع الأقسام الآلية، البنود الحرجة التي لم تتحقق بأسمائها،
    # بنود الممتحن، ودرس OSCE Prep الذي يغطي الحالة.
    domains: list[DomainTotal] = []
    critical_missed: list[CriticalMissed] = []
    # بلا أثر على النتيجة: بنود سلامة المريض التي فاتت («للتذكّر من أجل سلامة المريض»).
    safety_reminders: list[CriticalMissed] = []
    # محطة قديمة رسبت بالقاعدة السابقة: البنود المطلوبة وقتها ولم تتحقق.
    earlier_rule_missed: list[CriticalMissed] = []
    examiner: ExaminerSummary = ExaminerSummary()
    prep_lesson_id: str | None = None
    # أسئلة الفاحص (تدريبي، خارج الدرجة): هل هي متاحة لهذه الجلسة، وإجابات
    # الطالب صاحب الطلب إن وُجدت (GET /report فقط).
    probe_available: bool = False
    probe: ProbeReport | None = None
    # "Inside the patient" view: only whether one exists for this submitted practice
    # session. The view itself comes from GET /sessions/{id}/inside-patient.
    inside_patient_available: bool = False
    # "What did I forget to ask?": history headings, asked or not asked. Feedback only
    # (no part in the score). None unless the session is submitted and in practice mode.
    history_review: HistoryReview | None = None
    # اقتراح الذكاء الاصطناعي (خارج الدرجة): None حين الخاصية مطفأة، أو الجلسة
    # ليست تدريبًا، أو لا يوجد ما يُقترح عليه. جزء الإجابات في GET /report فقط.
    ai_review: AiReview | None = None


class IceServer(BaseModel):
    urls: list[str]
    username: str | None = None
    credential: str | None = None


class IceServersResponse(BaseModel):
    ice_servers: list[IceServer]
    ttl: int
