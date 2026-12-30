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
  avatars.json          سجلّ الأفاتارات: الجنس، العمر، الفئة العمرية، الملف، الصوت
  avatars/              ستة أفاتارات (11.6–13.9MB لكلٍّ، ARKit + Oculus visemes)
    male_young.glb  male_mid.glb  male_old.glb
    female_young.glb  female_mid.glb  female_old.glb
    signs/              صور العلامات الظاهرة (شحوب، زرقة، اصفرار، احمرار) + signs.json
  lib/avatar-signs.mjs  تطبيق العلامات والتعرّق على الأفاتار (انظر docs/AVATAR_SIGNS.md)
  lib/auscultation.mjs  السماعة: مواقع القلب والرئة على الجسم + الصوت حسب القرب (Web Audio)
  lib/talk-control.mjs  زر الكلام: ضغطة تبدأ التسجيل، ضغطة ثانية تنهيه وترسله (المريض وأسئلة الفاحص،
                        الصفحة و VR). لا كشف سكوت. الحدود في vr-layout.json ‏(mic.maxSeconds / warnSeconds).
                        ‏?lang=en للنصوص الإنجليزية. الاختبار: node --test tools/station_tests/talk_control.test.mjs
  lib/inside-view.mjs   «داخل جسم المريض» بعد التسليم (وضع التدريب فقط): النصوص، الخطوات، مكان المجسّم واللوحة،
                        ورسائل صفحة الجسم (‎/body/?mode=case ثم case.load). منطق فقط بلا three.js.
  lib/inside-vr.mjs     العرض داخل VR: مجسّم أمام الطالب ولوحة بجانبه (السابق/التالي/إغلاق)، ويتخلّص من كل شيء عند الإغلاق.
  lib/inside-vr-entry.mjs  زر «شوفه بالـVR» في التقرير (يظهر فقط إن دعم الجهاز immersive-vr): ضغطة واحدة تدخل VR
                        وتفتح العرض مباشرة بلا محطة ولا مؤقّت ولا ميكروفون؛ الإغلاق أو الخروج من VR يرجع للتقرير.
  lib/inside-patient-3d.mjs  بناء المجسّم وخطواته من ملف العرض (نسخة كما هي من مشروع الجسم؛ أسماء الأجزاء محايدة).
                        بيانات العرض والـGLB ليست هنا: يقدّمها الخادم من مجلد خاص بعد التسليم فقط
                        ‏(GET /osce/sessions/{id}/inside-patient و ‎…/inside-patient/model).
                        الاختبار: node --test tools/station_tests/inside_view.test.mjs
  inside_preview.html   صفحة تطوير: عرض VR على شاشة عادية (‎?view=…&model=…) بلا أي بيانات حالة داخلها
  sounds/auscultation/  ملفات أصوات السماعة (mp3) — الأسماء المتوقعة في README داخله
  signs_preview.html    صفحة تطوير: كل علامة بجانب الطبيعي
  LICENSE-TalkingHead   رخصة مكتبة TalkingHead (MIT)
  README.md
```

### الأفاتارات (`avatars.json`)
| id | الملف | العمر | `age_group` | `voice_id` |
|---|---|---|---|---|
| `man-25` | `male_young.glb` | 25 | young | fahad |
| `man-mid` (الافتراضي) | `male_mid.glb` | 57 | mid | sultan |
| `man-65` | `male_old.glb` | 65 | old | sultan |
| `woman-30` | `female_young.glb` | 30 | young | noura |
| `woman-45` | `female_mid.glb` | 45 | mid | lulwa |
| `woman-72` | `female_old.glb` | 72 | old | lulwa |

- `voice_id` يقرؤه الخادم (`backend/app/osce/voices.py`): صوت المريض هو صوت أفاتار
  الحالة (`avatar_settings.avatar`). إذا لم تسمِّ الحالة أفاتارًا، أو لم يوجد في هذا
  الملف، يُستعمل `GROQ_PATIENT_VOICE`. تعديل الملف يُقرأ بدون إعادة تشغيل الخادم.
- الوجه والجسم والعيون بصور منفصلة (`Head` و`Body` و`Eyes`، 1024×1024)، وخريطة الـUV
  لها متطابقة في الأفاتارات الستة.
- ملاحظة أداء (غير منفَّذة): معظم حجم الملف هندسة (72 morph target للوجه)، وصور كل
  أفاتار تأخذ نحو 75–99MB من ذاكرة الـGPU بعد فكّها. إن لزم التخفيف على النظارة:
  Meshopt للهندسة (Draco لا يضغط الـmorph targets) وKTX2 للصور، وكلاهما يحتاج تجهيز
  الـloader في الصفحة.
three.js لا يُنسخ — يُحمَّل من CDN (`cdn.jsdelivr.net/npm/three@0.186.1`).

## داخل المحطة
- **السماعة ونقاط الإرشاد:** نقطة على كل موقع تسمّع مع اسمه؛ تضوي عند اقتراب السماعة أو
  المؤشّر، والكبس عليها يضع السماعة على الموقع (ويب: نقرة، VR: الشعاع + الزناد). الإعداد
  `show_auscultation_guides` في ملف الحالة (افتراضيًا مفعّل)، و`?guides=0` يطفئها للتجربة.
  للتطوير: `?devausc=1` (أو `?dev=1`) يكتب في الكونسول اسم الملف مع كل وضعة سماعة،
  مثل `[auscultation] playing wheeze.mp3 @ left lower zone (back)`.
  أصوات الحالة تُحمَّل مسبقًا، ومصدر صوت واحد فعّال في كل لحظة.
- **المعقّم:** عبوة على حامل قرب السرير (`sanitizer` في `vr-layout.json`)؛ الضغط عليها يسجّل
  تعقيم اليدين.
- **عرض متكيّف:** على الويب (بلا جلسة WebXR) الضغط على شاشة داخل الغرفة (المونيتور أو لوحة المحادثة) يفتح نسختها 2D فوق المشهد،
  والنتيجة الجديدة تُفتح بنفس اللوحة. داخل النظارة كل شيء 3D. `?panel=2d` يبقى كما كان.

## مكتبة الحالات
بعد الدخول، إذا لم يكن في الرابط `?case=<id>` ولا `?join=<code>`، تظهر مكتبة الحالات:
بطاقة كبيرة لكل حالة (اسم المريض وعمره، الشكوى، التخصص، الصعوبة) من `GET /osce/cases`.
عنوان الحالة لا يُعرض لأنه يذكر التشخيص. بعد التقييم زر «رجوع للمكتبة»، وفي المكتبة زر
«تسجيل الخروج». عند الفتح من التطبيق (`#token=`) لا يظهر زر الخروج: التوكن يخصّ التطبيق.

شاشة الدخول والمكتبة محايدتان: خلفية بلا مريض ولا غرفة، ولا يُحمَّل أي ملف GLB أو صوت قبل
فتح حالة. الأفاتار والغرفة يُحمَّلان عند دخول الجلسة مع مؤشّر تحميل، وبعد تسجيل الخروج
يُغطّى المشهد من جديد. أدوات التطوير (`?avatar=`، `?devmon=1`، `?demo=`) تحمّل فورًا كما كانت.

## ماذا تستدعي الصفحة من الباك-إند (كلها تحت `/osce`، محميّة بتوكن الطالب)
| النقطة | الوظيفة |
|---|---|
| `POST /auth/login` · `POST /auth/logout` | تسجيل الدخول، وزر «تسجيل الخروج» في مكتبة الحالات (يلغي توكن المحطة) |
| `GET /osce/cases` · `POST /osce/sessions` | قائمة الحالات وبدء جلسة (ترجّع `presentation`) |
| `POST /osce/sessions/{id}/messages` | سؤال نصّي → ردّ المريض + `patient_message_id` |
| `POST /osce/sessions/{id}/audio` | سؤال صوتي (Whisper STT) → نفس التدفّق |
| `GET  .../messages/{mid}/audio` | صوت المريض (Groq TTS Orpheus، WAV) |
| `GET  .../panel` · `POST .../actions` · `GET .../results/{key}` | لوحة الفحوصات/العلاجات |
| `POST .../auscultation` | تسجيل استخدام السماعة (`site` + `seconds`) |
| `POST .../protocol` | تسجيل فعل بروتوكول (`hand_hygiene`: عبوة المعقّم قرب السرير) |
| `GET  .../live-score` · `POST .../submit` | التقييم المباشر والتقرير النهائي |
| `POST .../align` | (اختياري) أزمنة كلمات لمزامنة الشفاه الدقيقة |

## قاعدة البيانات (migrations المطلوبة في `backend/sql/`)
`005_osce_station.sql` · `006_osce_case_fit.sql` · `007_intervention_effect.sql`
+ بذور الحالات `backend/seeds/*.json` عبر `backend/seeds/seed_case.py` (انظر `docs/OSCE_CASES.md`).
(مطبّقة على قاعدة التطوير وقاعدة الاختبار.)

## الاختبارات (الباك-إند، على `med_companion_test`)
`backend/tests/test_osce_*.py` — محادثة، صوت/STT، لوحة، تقييم، تسليم، عرض المريض.
ومزامنة الشفاه: `Downloads/TalkingHead-main/TalkingHead-main/modules/lipsync-ar.test.mjs`
(`node`). نسخة الوحدة العاملة هنا: `lib/lipsync-ar.mjs`.

## الرخصة ومصدر الأفاتار
- **مكتبة TalkingHead**: رخصة **MIT**، Copyright (c) 2023-2024 Mika Suominen
  (انظر `LICENSE-TalkingHead`). الاستعمال والنسخ مسموحان مع إبقاء الرخصة.
- **`lib/lipsync-ar.mjs`**: من تطويرنا.
- **الأفاتارات الستة في `avatars/`**: أفاتارات **مُصطنَعة (غير أشخاص حقيقيين)** بوجوه
  مُولَّدة، مجهّزة بكامل تعابير ARKit + Oculus visemes (Avaturn.me، مصدَّرة عبر Blender).
  لا تستخدم صورة أي شخص حقيقي.
