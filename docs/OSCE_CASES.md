# حالات OSCE: الملفات، القواعد، الفحص والزرع

كل حالة ملف JSON واحد في `backend/seeds/`. الحالة التي ليس لها ملف لا تظهر في
التطبيق ولا في المحطة.

| الملف | المريض | الحالة | التخصص | الأفاتار | العلامات | البنود الحرجة |
|---|---|---|---|---|---|---|
| `abu_ahmad_stemi.json` | أبو أحمد، 57 | Anterior STEMI | Cardiology | `male_mid` | شحوب متوسط + تعرّق | سبعة بنود (ECG مبكر، أسبرين، تصعيد…) |
| `abu_jihad_copd.json` | أبو جهاد، 58 | نوبة COPD التهابية | Respiratory | `male_mid` | زرقة خفيفة | أكسجين مضبوط بهدف 88–92% |
| `um_omar_ugib.json` | أم عمر، 70 | نزيف هضمي علوي (NSAIDs) | Gastroenterology | `female_old` | شحوب شديد + تعرّق | خطّان وريديان، سوائل، Glasgow-Blatchford |
| `dana_anaphylaxis.json` | دانا، 20 | تحسس حاد بعد الأكل | Emergency | `female_young` | احمرار متوسط | أدرينالين بالعضل، فورًا، وقبل أي فحوصات |

## شكل الملف

```
case          title, specialty, difficulty
version       patient_name, patient_age, patient_sex, chief_complaint,
              expected_diagnosis, student_instructions, time_limit_minutes,
              pass_mark, avatar_settings
facts[]       category, fact_key, fact_value (إنجليزي، للمصنّف),
              patient_answer (جواب المريض باللهجة)
findings[]    finding_key, finding_type, finding_name, result_text, unit,
              reference_range, availability, result_delay_seconds, display_order
interventions[]  intervention_key, category, label, response_text,
              display_order, effect (اختياري)
rubric[]      criterion_key, section, criterion_text, scoring_guidance,
              max_score, is_critical, evidence_type, evidence_rule, display_order
sources[]     title, source_type, url, used_for
```

- لازم يكون في `facts` مفتاح `presenting_complaint`: هو أول جملة يقولها المريض.
- `finding_type` يحدّد تبويب اللوحة: `vital_sign` ← Vitals، `physical_exam` ← Exam،
  `procedure` ← Bedside، `laboratory` ← Bloods، `imaging` ← Imaging.
- `category` للتدخّل: `medication` و`oxygen` و`procedure` ← Treatment،
  `escalation` ← Escalate.
- `avatar_settings`: الأفاتار والعلامات الظاهرة، مشروحة في `docs/AVATAR_SIGNS.md`.
- `pass_mark` في الحالات الجديدة = 60% من مجموع الدرجات (مثل أبو أحمد).

## أنواع القواعد السبعة (`evidence_type`)

| النوع | الشكل | متى يتحقّق |
|---|---|---|
| `llm` | `definition` | يُقيَّم بعد التسليم من نص المحادثة |
| `question` | `facts[]`, `match` any/all, `min_count` | الطالب سأل عن المعلومة |
| `action` | `findings[]` أو `interventions[]`, `match`, `min_count` | طُلب الفحص أو أُعطي العلاج |
| `timing` | `finding` أو `intervention` + `within_seconds` | الفعل خلال المدة من بداية المحطة |
| `timing` | `action{…}`, `after{…}`, `within_seconds` | الفعل خلال المدة بعد حدث مرجعي |
| `order` | `first{…}`, `then{…}`, `then_optional` | الأول حصل قبل الثاني |
| `absence` | `intervention`, `only_if_any_intervention` | العلاج الممنوع لم يُعطَ |
| `submission` | `field` + (`synonyms` أو `any`/`and_any` أو `groups`/`min_groups`) | كلمات في إجابة التسليم |

مرجع الحدث `{…}` واحد من: `{"fact": key}`، `{"intervention": key}`،
`{"finding": key}` (طلب الفحص)، `{"viewed": key}` (فتح النتيجة)،
`{"any_finding": [keys]}` (أول طلب لأي فحص من القائمة).

شكلان أضيفا مع الحالات الجديدة، لبند دانا «أدرينالين فورًا قبل أي فحوصات»:

```json
{ "type": "timing", "intervention": "adrenaline_im", "within_seconds": 180 }

{ "type": "order",
  "first": { "intervention": "adrenaline_im" },
  "then":  { "any_finding": ["ecg_12_lead", "abg", "fbc"] },
  "then_optional": true }
```

## الفحص الآلي

`backend/seeds/validate_case.py` يفحص الملف بدون قاعدة بيانات:

- كل قاعدة تشير إلى معلومة أو فحص أو تدخّل **موجود في نفس الملف**.
- نوع القاعدة وشكلها صحيحان، و`within_seconds` لا يتجاوز مدة المحطة.
- القيم المقيّدة في القاعدة (الفئات، الأنواع، الأقسام، الجنس، الصعوبة).
- المفاتيح غير مكرّرة، وكل معلومة لها جواب مريض، و`presenting_complaint` موجود.
- العلامات والأفاتار صحيحة، و`pass_mark` لا يتجاوز مجموع الدرجات، وروابط المصادر https.

```powershell
cd backend
.\.venv\Scripts\python.exe seeds\validate_case.py          # كل الملفات
.\.venv\Scripts\python.exe seeds\validate_case.py seeds\dana_anaphylaxis.json
```

يطبع `OK` أو قائمة الأخطاء، ويخرج بالرمز 1 عند وجود خطأ.

## الزرع

`seed_case.py` يفحص الملف أولًا بـ`validate_case` ويرفض زرع ملف فيه خطأ. كل ملف
معاملة مستقلة، والمطابقة بالعنوان ثم بالمفاتيح، فزرع حالة لا يمسّ صفوف حالة أخرى،
وإعادة الزرع تحدّث ولا تكرّر.

```powershell
cd backend
# قاعدة الاختبار
$env:DB_NAME="med_companion_test"
.\.venv\Scripts\python.exe seeds\seed_case.py seeds\abu_jihad_copd.json seeds\um_omar_ugib.json seeds\dana_anaphylaxis.json
```

على الخادم: `bash scripts/seed.sh` يزرع كل ملفات `backend/seeds/*.json` (بعد إعادة
بناء صورة الـapi).

## الاختبارات

`backend/tests/test_osce_cases.py` (على `med_companion_test` فقط، بمعاملة تُلغى):
كل الملفات صالحة وفيها الأنواع السبعة والأقسام السبعة، الأخطاء المقصودة تُكتشف،
زرع الحالات الجديدة لا يغيّر صفوف أبو أحمد، وإعادة الزرع لا تكرّر.
`backend/tests/test_osce_scoring.py` يغطي الشكلين الجديدين للقواعد.

## إضافة حالة جديدة

1. انسخ ملف حالة قريبة وعدّل المحتوى. الحقائق من مصادر موثوقة، والنصوص بكلماتنا.
2. شغّل `validate_case.py` حتى يطبع `OK`.
3. ازرعها على قاعدة الاختبار وجرّبها في المحطة.
4. المحتوى الطبي يحتاج مراجعة سريرية قبل استخدامه مع الطلاب.

## حدود معروفة

- صوت المريض واحد لكل الحالات (`GROQ_PATIENT_VOICE`)؛ حقل `voice_id` في
  `avatars.json` غير موصول بعد، فالمريضات يتكلمن بنفس الصوت الحالي.
- مطابقة `submission` بالكلمات، فقد تفوّت صياغة غير متوقعة أو تقبل كلمة في سياق آخر.
- نتيجة Glasgow-Blatchford تظهر محسوبة عند طلبها من تبويب Bedside؛ الطالب لا يحسبها
  بنفسه داخل المحطة.
