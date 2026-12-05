from pathlib import Path

from pydantic import Field, SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict


BASE_DIR = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    db_host: str = "127.0.0.1"
    db_port: int = Field(default=5432, ge=1, le=65535)
    db_name: str = Field(min_length=1)
    db_user: str = Field(min_length=1)
    db_password: SecretStr

    # مفتاح Groq لعقل المريض الافتراضي (OSCE). اختياري حتى لا يكسر بقية الخدمة؛
    # نقاط OSCE التي تحتاجه تُرجع 503 إن كان غائبًا. يُقرأ من .env فقط (GROQ_API_KEY).
    groq_api_key: SecretStr | None = None

    # موديلات Groq (قابلة للضبط من .env). نفس الافتراضي للاثنين.
    # GROQ_CLASSIFIER_MODEL = المصنّف (JSON mode)، GROQ_PATIENT_MODEL = صياغة ردّ المريض.
    groq_classifier_model: str = "openai/gpt-oss-20b"
    groq_patient_model: str = "openai/gpt-oss-20b"

    # صوت المريض عبر Groq TTS (Orpheus عربي سعودي). يُقرأ من .env (GROQ_PATIENT_VOICE).
    groq_patient_voice: str = "fahad"

    # تفريغ كلام الطالب عبر Groq Whisper. يُقرأ من .env (GROQ_STT_MODEL).
    groq_stt_model: str = "whisper-large-v3"

    # أصول CORS المسموح بها، مفصولة بفواصل، من .env (CORS_ORIGINS).
    # الافتراضي يغطّي واجهة React (3000) وصفحة TalkingHead المحلّية (8001).
    cors_origins: str = (
        "http://localhost:3000,http://127.0.0.1:3000,"
        "http://localhost:8001,http://127.0.0.1:8001"
    )

    # مجلّد صفحة محطة المريض (static) التي يقدّمها الباك-إند على /station من نفس
    # الأصل. اختياري (STATION_DIR): إن غاب يُستعمل mobile/web/patient_station من
    # المستودع إن وُجد (تطوير محلّي)؛ داخل Docker يُضبط على /app/station.
    station_dir: str | None = None

    @property
    def cors_origins_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]

    model_config = SettingsConfigDict(
        env_file=BASE_DIR / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
        hide_input_in_errors=True,
    )


settings = Settings()