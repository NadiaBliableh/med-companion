from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator


class CaseListItem(BaseModel):
    id: int
    title: str
    specialty: str
    difficulty: Literal["easy", "medium", "hard"]
    # من أحدث نسخة غير مؤرشفة — لعرض بطاقة الحالة (الشكوى + المريض) في الواجهة.
    chief_complaint: str | None = None
    patient_age: int | None = None
    patient_sex: str | None = None


class CaseListResponse(BaseModel):
    cases: list[CaseListItem]


class CreateSessionRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    case_id: int


class CreateSessionResponse(BaseModel):
    session_id: int
    student_instructions: str
    patient_name: str
    patient_age: int
    time_limit_minutes: int | None
    opening_line: str
    presentation: dict = {}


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


class AudioMessageResponse(BaseModel):
    transcript: str
    reply: str
    matched_fact_keys: list[str]
    patient_message_id: int


class WordTiming(BaseModel):
    word: str
    start: float
    end: float


class AlignResponse(BaseModel):
    words: list[WordTiming]


# ----------------------------- لوحة الفحوصات/الإجراءات -----------------------------
class PanelItem(BaseModel):
    key: str
    label: str
    state: Literal["not_requested", "pending", "ready", "given"]
    ready_in_seconds: int | None = None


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
class ScoreItem(BaseModel):
    key: str
    section: str
    is_critical: bool
    max_score: float
    status: Literal["earned", "pending", "lost", "deferred"]
    points: float
    evidence_message_id: int | None = None
    evidence_action_id: int | None = None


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


class FinalReportResponse(BaseModel):
    current_score: float
    max_possible: float
    total: float
    pass_mark: int | None
    passed: bool
    critical_failed: list[str]
    sections: list[ScoreSection]
    evaluation_id: int
