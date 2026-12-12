from datetime import datetime
from typing import Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    field_validator,
    model_validator,
)

from app.students.schemas import StudyYear


class LoginRequest(BaseModel):
    """الدخول بخانة واحدة: identifier = إيميل أو رقم جوال. الحقل القديم email
    ما زال مقبولًا (نسخ أقدم من التطبيق والمحطة). client يحدّد مدة الجلسة."""

    identifier: str | None = Field(default=None, max_length=254)
    email: str | None = Field(default=None, max_length=254)
    password: str = Field(min_length=1, max_length=128)
    client: Literal["app", "station"] = "app"

    @model_validator(mode="after")
    def _one_identifier(self):
        value = (self.identifier or self.email or "").strip()
        if not value:
            raise ValueError("identifier is required")
        self.identifier = value
        return self


class UserResponse(BaseModel):
    id: int
    full_name: str
    email: str
    role: str


class LoginResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_at: datetime
    user: UserResponse


class PasswordForgotRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: str = Field(min_length=3, max_length=254)


class PasswordForgotResponse(BaseModel):
    """الردّ نفسه دائمًا، وُجد الحساب أم لا."""
    status: Literal["code_sent_if_registered"] = "code_sent_if_registered"
    code_ttl_seconds: int
    resend_after_seconds: int


class PasswordResetRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: str = Field(min_length=3, max_length=254)
    code: str = Field(min_length=1, max_length=16)
    new_password: str = Field(min_length=1, max_length=1024)


class PasswordResetResponse(BaseModel):
    status: Literal["password_changed"] = "password_changed"


class AccountResponse(BaseModel):
    email: str
    email_verified: bool
    phone: str | None
    phone_verified: bool


class DeviceSession(BaseModel):
    """جلسة دخول فعّالة كما تظهر في «الأجهزة المتصلة»."""

    id: int
    device_label: str
    client: Literal["app", "station"]
    created_at: datetime
    last_seen_at: datetime
    current: bool


class DeviceSessionsResponse(BaseModel):
    sessions: list[DeviceSession]


class SessionsRevokedResponse(BaseModel):
    revoked: int


class DeviceCodeResponse(BaseModel):
    """RFC 8628 §3.2. device_code يبقى في الجهاز؛ user_code يُعرَض للطالب."""

    device_code: str
    user_code: str
    expires_in: int
    interval: int


class DeviceTokenRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    device_code: str = Field(min_length=1, max_length=200)


class DeviceUserCodeRequest(BaseModel):
    """ما يكتبه الطالب في التطبيق (الشرطة والمسافات وحالة الأحرف لا تهمّ)."""

    model_config = ConfigDict(extra="forbid")

    user_code: str = Field(min_length=1, max_length=32)


class DeviceRequestInfo(BaseModel):
    user_code: str
    device_label: str
    requested_at: datetime
    expires_in: int


class DeviceDecisionResponse(DeviceRequestInfo):
    status: Literal["approved", "denied"]


class PasswordChangeRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    current_password: str = Field(min_length=1, max_length=1024)
    new_password: str = Field(min_length=1, max_length=1024)


class EmailChangeRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    current_password: str = Field(min_length=1, max_length=1024)
    new_email: str = Field(min_length=3, max_length=254)


class EmailChangeVerifyRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=1, max_length=16)


class PhoneChangeRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    current_password: str = Field(min_length=1, max_length=1024)
    phone: str = Field(min_length=3, max_length=32)


class PhoneVerifyRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=1, max_length=16)


class PhoneCodeSentResponse(BaseModel):
    status: Literal["pending_verification"] = "pending_verification"
    code_ttl_seconds: int
    resend_after_seconds: int


class SignupRequest(BaseModel):
    """بيانات إنشاء الحساب. الفحوص الدلالية (صيغة الإيميل والجوال، سياسة كلمة
    السر، الموافقة) تتم في الخدمة لتعود برسائل عربية واضحة."""
    model_config = ConfigDict(extra="forbid")

    full_name: str = Field(min_length=1, max_length=150)
    email: str = Field(min_length=3, max_length=254)
    phone: str = Field(min_length=3, max_length=32)
    password: str = Field(min_length=1, max_length=1024)
    study_year: StudyYear
    university: str | None = Field(default=None, max_length=200)
    preferred_language: Literal["ar", "en"] = "ar"
    accept_terms: bool
    research_consent: bool = False

    @field_validator("full_name", mode="before")
    @classmethod
    def clean_full_name(cls, value):
        if isinstance(value, str):
            return " ".join(value.split())
        return value

    @field_validator("university", mode="before")
    @classmethod
    def clean_university(cls, value):
        if isinstance(value, str):
            return value.strip() or None
        return value


class SignupPendingResponse(BaseModel):
    status: Literal["pending_verification"]
    email: str
    code_ttl_seconds: int
    resend_after_seconds: int


class SignupVerifyRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: str = Field(min_length=3, max_length=254)
    code: str = Field(min_length=1, max_length=16)
    # قديم ومُهمَل: اللغة تؤخذ من ترويسة Accept-Language. يُقبَل حتى لا ترفض
    # النسخ الأقدم من التطبيق.
    lang: Literal["ar", "en"] | None = None


class SignupResendRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: str = Field(min_length=3, max_length=254)
    # قديم ومُهمَل: اللغة تؤخذ من ترويسة Accept-Language. يُقبَل حتى لا ترفض
    # النسخ الأقدم من التطبيق.
    lang: Literal["ar", "en"] | None = None
