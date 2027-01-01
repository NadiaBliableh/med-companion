from pathlib import Path
from typing import Literal

from pydantic import AliasChoices, Field, SecretStr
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

    # TURN لمكالمة الجلسة المشتركة (Cloudflare Realtime). اختياريان: إن غابا تعمل
    # المكالمة بـSTUN فقط (نفس الشبكة/شبكات منزلية). من .env فقط:
    # CLOUDFLARE_TURN_KEY_ID و CLOUDFLARE_TURN_API_TOKEN. لا يصلان للمتصفح أبدًا.
    cloudflare_turn_key_id: SecretStr | None = None
    cloudflare_turn_api_token: SecretStr | None = None

    # ---------------- المدرّس الذكي (AI tutor) ----------------
    # المزوّد (TUTOR_PROVIDER): openai (الافتراضي) أو groq. المفتاح من .env فقط:
    # OPENAI_API_KEY لـopenai، و GROQ_API_KEY (نفس مفتاح المريض) لـgroq.
    # لا يصل أي مفتاح للتطبيق أو المتصفح. غياب المفتاح ⇒ /ai-tutor/chat يُرجع 503.
    tutor_provider: Literal["openai", "groq"] = "openai"
    openai_api_key: SecretStr | None = None
    # موديل كل مزوّد (TUTOR_OPENAI_MODEL / TUTOR_GROQ_MODEL).
    # الاسم القديم OPENAI_MODEL ما زال مقبولًا لموديل OpenAI.
    tutor_openai_model: str = Field(
        default="gpt-4o-mini",
        validation_alias=AliasChoices("tutor_openai_model", "openai_model"),
    )
    tutor_groq_model: str = "openai/gpt-oss-20b"
    # أقصى عدد أسئلة للطالب الواحد في الساعة (TUTOR_MAX_PER_HOUR). 0 = بلا حدّ.
    tutor_max_per_hour: int = Field(default=30, ge=0)
    # مهلة طلب المزوّد بالثواني (TUTOR_TIMEOUT_SECONDS).
    tutor_timeout_seconds: int = Field(default=45, ge=5, le=120)

    # أقصى عدد أحداث نشاط جديدة للطالب في الساعة (ACTIVITY_MAX_PER_HOUR)،
    # POST /students/me/activity. 0 = بلا حدّ.
    activity_max_per_hour: int = Field(default=120, ge=0)

    # أسئلة الفاحص بعد التسليم (Post-Encounter Probe): أقصى عدد تفريغات صوتية للطالب
    # في الساعة (PROBE_TRANSCRIBE_MAX_PER_HOUR)، POST /osce/sessions/{id}/probe/transcribe.
    # 0 = بلا حدّ.
    probe_transcribe_max_per_hour: int = Field(default=30, ge=0)

    # اقتراح الذكاء الاصطناعي لبنود الممتحن وإجابات أسئلة الفاحص (migration 021).
    # تدريبي وخارج الدرجة الآلية؛ وضع التدريب فقط. مطفأ افتراضيًا (AI_GRADER_ENABLED).
    # الموديل على Groq بنفس GROQ_API_KEY (AI_GRADER_MODEL): الافتراضي
    # openai/gpt-oss-120b، والبديل openai/gpt-oss-20b. المهلة بالثواني
    # (AI_GRADER_TIMEOUT_SECONDS)؛ أي فشل أو تجاوز للحدّ ⇒ التقرير يبقى كما هو ويكتب
    # «غير متاح».
    ai_grader_enabled: bool = False
    ai_grader_model: str = "openai/gpt-oss-120b"
    ai_grader_timeout_seconds: int = Field(default=20, ge=5, le=60)

    # ---------------- قواعد تصحيح محطات OSCE (كلها هنا في مكان واحد) ----------------
    # البنود الحرجة (OSCE_CRITICAL_ITEMS). مطفأة افتراضيًا: الجامعة أبلغت الفريق أن
    # تصحيح الـOSCE عندها بلا بنود حرجة، فالنجاح بالعلامة وحدها (60% من المجموع،
    # مقرّبة للأعلى). البند المعلَّم is_critical يحتفظ بعلامته ونصّه، ولا يمنع النجاح
    # ولا تظهر له نجمة. true يعيد القاعدة السابقة للمحطات التي تُسلَّم بعد التغيير.
    # المحطات المنتهية لا تتأثر: نتيجتها محفوظة وقت التسليم.
    osce_critical_items: bool = False
    # خصم العلاج الخاطئ (قرار الفريق): wrong = غير مستطبّ هنا، harmful = قد يؤذي هذا
    # المريض. التصنيف في ملف الحالة (interventions[].treatment_class). الخصم من
    # المجموع، مرة واحدة لكل علاج، ولا ينزل المجموع تحت الصفر. 0 = بلا خصم.
    # (OSCE_WRONG_TREATMENT_MARKS / OSCE_HARMFUL_TREATMENT_MARKS)
    osce_wrong_treatment_marks: int = Field(default=2, ge=0, le=20)
    osce_harmful_treatment_marks: int = Field(default=3, ge=0, le=20)

    # ---------------- الحسابات (التسجيل والدخول) ----------------
    # نطاقات الإيميل المسموحة للتسجيل، مفصولة بفواصل (ALLOWED_EMAIL_DOMAINS).
    # فارغ = أي إيميل مسموح.
    allowed_email_domains: str = ""

    # فحص كلمة السر في تسريبات معروفة (Have I Been Pwned، يُرسَل 5 محارف من
    # SHA-1 فقط). PASSWORD_PWNED_CHECK=false يطفئه (خادم بلا إنترنت خارجي).
    password_pwned_check: bool = True

    # أقصى عدد طلبات إنشاء حساب في الساعة من عنوان IP واحد
    # (SIGNUP_MAX_PER_HOUR_PER_IP). 0 = بلا حدّ.
    signup_max_per_hour_per_ip: int = Field(default=30, ge=0)

    # أقصى عدد محاولات دخول خاطئة خلال 15 دقيقة من عنوان IP واحد على أي حسابات
    # (LOGIN_MAX_FAILED_PER_IP، ضد تجربة كلمة سر واحدة على حسابات كثيرة). 0 = بلا حدّ.
    # حدّ الحساب الواحد (5 خلال 15 دقيقة لنفس الحساب + IP) ثابت.
    login_max_failed_per_ip: int = Field(default=30, ge=0)

    # أقصى عدد طلبات «نسيت كلمة السر» في الساعة من عنوان IP واحد
    # (FORGOT_MAX_PER_HOUR_PER_IP). 0 = بلا حدّ.
    forgot_max_per_hour_per_ip: int = Field(default=30, ge=0)

    # أقصى عدد طلبات «كود ربط جهاز» في الساعة من عنوان IP واحد
    # (DEVICE_CODE_MAX_PER_HOUR_PER_IP). المسار بلا دخول، فالحدّ يمنع ملء الجدول.
    # 0 = بلا حدّ.
    device_code_max_per_hour_per_ip: int = Field(default=30, ge=0)

    # نسخة الشروط والخصوصية التي يوافق عليها المسجّل (تُحفَظ مع تاريخ الموافقة).
    terms_version: str = "2026-12"

    # إرسال الإيميلات (EMAIL_BACKEND):
    #   smtp    = الإرسال الحقيقي (الافتراضي). إن لم تُضبط قيم SMTP يفشل الطلب
    #             بخطأ واضح — لا طباعة ولا تجاهل.
    #   console = للتطوير على جهازك فقط: يطبع الرسالة (وفيها الكود) في الطرفية.
    #             لا يُستعمل على الخادم أبدًا.
    email_backend: Literal["smtp", "console"] = "smtp"
    smtp_host: str | None = None
    smtp_port: int = Field(default=587, ge=1, le=65535)
    smtp_user: str | None = None
    smtp_password: SecretStr | None = None
    email_from: str | None = None

    # الرسائل النصية (SMS_PROVIDER): none = مطفأة (تأكيد الجوال غير مفعّل بعد).
    sms_provider: Literal["none"] = "none"

    @property
    def allowed_email_domains_list(self) -> list[str]:
        return [d.strip().lower().lstrip("@")
                for d in self.allowed_email_domains.split(",") if d.strip()]

    # أصول CORS المسموح بها، مفصولة بفواصل، من .env (CORS_ORIGINS).
    # الافتراضي يغطّي واجهة React (3000) وصفحة TalkingHead المحلّية (8001).
    cors_origins: str = (
        "http://localhost:3000,http://127.0.0.1:3000,"
        "http://localhost:8001,http://127.0.0.1:8001"
    )

    # أصول التطوير على نفس الجهاز بأي منفذ (flutter run -d chrome يختار منفذاً
    # عشوائياً). http فقط ولـlocalhost/127.0.0.1 فقط، فلا يطابق أي موقع على
    # الإنترنت. من .env (CORS_ORIGIN_REGEX)؛ قيمة فارغة تعطّله.
    cors_origin_regex: str = r"http://(localhost|127\.0\.0\.1)(:\d+)?"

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
