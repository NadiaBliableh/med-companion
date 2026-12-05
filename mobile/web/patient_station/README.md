# Patient Station — المريض الافتراضي (OSCE)

واجهة ويب لمحطة OSCE: أفاتار ثلاثي الأبعاد لمريض يتكلّم بالعربي، مربوط بباك-إند
`med-companion`. الطالب يحكي/يكتب للمريض، يطلب فحوصات ويعطي علاجات من لوحة، وبالنهاية
يسلّم تشخيصه فيطلع تقرير تقييم.

> منقولة من مجلد التطوير `Downloads/TalkingHead-main/demo-local`. المجلد القديم
> لم يُحذف. هذه النسخة مستقلّة وتعمل من داخل المشروع.

## التشغيل
1. **الباك-إند** (من `backend/`):
   ```
   uvicorn app.main:app --host 127.0.0.1 --port 8000
   ```
   تأكّد أن `.env` فيه: `GROQ_API_KEY`, `GROQ_PATIENT_VOICE`, `GROQ_STT_MODEL`,
   `GROQ_CLASSIFIER_MODEL`, `GROQ_PATIENT_MODEL`, و`CORS_ORIGINS` يغطّي أصل الصفحة.
2. **الصفحة**: تُقدَّم من خادم Flutter web على المنفذ 3000:
   `http://localhost:3000/patient_station/`
   (أو أي خادم ملفات ثابت؛ three.js يُحمَّل من CDN).
3. سجّلي دخول بحساب طالب موجود (نقطة `/auth/login` — لا بيانات اعتماد في الصفحة).

## الإعداد (ثابت واحد أعلى الملف)
- `API_BASE` في `index.html` = `http://127.0.0.1:8000` (المنفذ الافتراضي للباك-إند).
- `USE_WHISPER_TIMINGS` = `false` (خيار مزامنة شفاه دقيقة اختياري عبر Whisper).

## خريطة الملفات
```
patient_station/
  index.html            الصفحة: دخول + محادثة + صوت + لوحة فحوصات + تقييم + مزامنة شفاه
  lib/
    talkinghead.mjs     مكتبة الأفاتار (three.js) — MIT، Mika Suominen
    retargeter.mjs      تابع لـtalkinghead
    dynamicbones.mjs    تابع لـtalkinghead
    lipsync-ar.mjs      مزامنة الشفاه العربية (من تطويرنا: grapheme-to-viseme)
  avatars/
    elderly-patient.glb الأفاتار (≈11.5MB، ARKit + Oculus visemes)
  LICENSE-TalkingHead   رخصة مكتبة TalkingHead (MIT)
  README.md
```
three.js لا يُنسخ — يُحمَّل من CDN (`cdn.jsdelivr.net/npm/three@0.186.1`).

## ماذا تستدعي الصفحة من الباك-إند (كلها تحت `/osce`، محميّة بتوكن الطالب)
| النقطة | الوظيفة |
|---|---|
| `POST /auth/login` | تسجيل الدخول (لم نلمس auth) |
| `GET /osce/cases` · `POST /osce/sessions` | قائمة الحالات وبدء جلسة (ترجّع `presentation`) |
| `POST /osce/sessions/{id}/messages` | سؤال نصّي → ردّ المريض + `patient_message_id` |
| `POST /osce/sessions/{id}/audio` | سؤال صوتي (Whisper STT) → نفس التدفّق |
| `GET  .../messages/{mid}/audio` | صوت المريض (Groq TTS Orpheus، WAV) |
| `GET  .../panel` · `POST .../actions` · `GET .../results/{key}` | لوحة الفحوصات/العلاجات |
| `GET  .../live-score` · `POST .../submit` | التقييم المباشر والتقرير النهائي |
| `POST .../align` | (اختياري) أزمنة كلمات لمزامنة الشفاه الدقيقة |

## قاعدة البيانات (migrations المطلوبة في `backend/sql/`)
`005_osce_station.sql` · `006_osce_case_fit.sql` · `007_intervention_effect.sql`
+ البذرة `backend/seeds/abu_ahmad_stemi.json` عبر `backend/seeds/seed_case.py`.
(مطبّقة على قاعدة التطوير وقاعدة الاختبار.)

## الاختبارات (الباك-إند، على `med_companion_test`)
`backend/tests/test_osce_*.py` — محادثة، صوت/STT، لوحة، تقييم، تسليم، عرض المريض.
ومزامنة الشفاه: `Downloads/TalkingHead-main/TalkingHead-main/modules/lipsync-ar.test.mjs`
(`node`). نسخة الوحدة العاملة هنا: `lib/lipsync-ar.mjs`.

## الرخصة ومصدر الأفاتار
- **مكتبة TalkingHead**: رخصة **MIT**، Copyright (c) 2023-2024 Mika Suominen
  (انظر `LICENSE-TalkingHead`). الاستعمال والنسخ مسموحان مع إبقاء الرخصة.
- **`lib/lipsync-ar.mjs`**: من تطويرنا.
- **`elderly-patient.glb`**: أفاتار **مُصطنَع (غير شخص حقيقي)** بوجه مُولَّد، مجهّز
  بكامل تعابير ARKit + Oculus visemes (نمط Avaturn/RPM). لا يستخدم صورة أي شخص حقيقي.
