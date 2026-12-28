# حالات OSCE: الملفات، القواعد، الفحص والزرع

كل حالة ملف JSON واحد في `backend/seeds/`. الحالة التي ليس لها ملف لا تظهر في
التطبيق ولا في المحطة.

| الملف | المريض | الحالة | التخصص | الأفاتار | العلامات | البنود الحرجة |
|---|---|---|---|---|---|---|
| `abu_ahmad_stemi.json` | أبو أحمد، 57 | Anterior STEMI | Cardiology | `male_mid` | شحوب متوسط + تعرّق | سبعة بنود (ECG مبكر، أسبرين، تصعيد…) |
| `abu_jihad_copd.json` | أبو جهاد، 58 | نوبة COPD التهابية | Respiratory | `male_mid` | زرقة خفيفة | أكسجين مضبوط بهدف 88–92% |
| `um_omar_ugib.json` | أم عمر، 70 | نزيف هضمي علوي (NSAIDs) | Gastroenterology | `female_old` | شحوب شديد + تعرّق | خطّان وريديان، سوائل، Glasgow-Blatchford |
| `dana_anaphylaxis.json` | دانا، 20 | تحسس حاد بعد الأكل | Emergency | `female_young` | احمرار متوسط | أدرينالين بالعضل، فورًا، وقبل أي فحوصات |
| `abu_salim_as.json` | أبو سليم، 72 | تضيّق الصمام الأبهري الشديد مع أعراض | Cardiology | `male_old` | بلا علامات لون | تحويل عاجل لفريق القلب، وبلا فحص جهد |
| `um_jamil_af.json` | أم جميل، 72 | رجفان أذيني (> 48 ساعة) | Cardiology | `female_old` | بلا علامات لون | تخطيط قلب، بلا صدمة كهربائية الآن، مميّع |
| `abu_yousef_cirrhosis.json` | أبو يوسف، 55 | تشمّع كبد (التهاب كبد B) مع استسقاء وSBP | Gastroenterology | `male_mid` | اصفرار متوسط | بزل تشخيصي، مضاد حيوي بالوريد |
| `saja_asthma.json` | سجى، 24 | نوبة ربو حادة شديدة | Respiratory | `female_young` | بلا علامات لون | قياس PEF، سالبوتامول، كورتيزون |
| `abu_mahmoud_cap.json` | Abu Mahmoud, 68 | Severe community-acquired pneumonia | Respiratory | `male_old` | Pneumonia | Antibiotics after allergy check |
| `majd_dka.json` | Majd, 21 | Severe diabetic ketoacidosis | Endocrinology | `male_young` | ? | Fluids and potassium before insulin |
| `qusai_pneumothorax.json` | Qusai, 22 | Primary spontaneous pneumothorax | Respiratory | `male_young` | ? | Imaging before aspiration |
| `um_yazan_pe.json` | Um Yazan, 45 | Acute pulmonary embolism | Respiratory | `female_mid` | ? | Assess bleeding risk before anticoagulation |
| `abu_nidal_sbo.json` | Abu Nidal, 67 | Adhesive small bowel obstruction | General Surgery | `male_old` | ? | NG decompression, fluids, surgical review |
| `nisreen_appendicitis.json` | Nisreen, 26 | Acute appendicitis | General Surgery | `female_young` | ? | Pregnancy test and surgical referral |
| `rana_sah.json` | Rana, 49 | Aneurysmal subarachnoid haemorrhage | Neurology | `female_mid` | ? | Nimodipine and urgent neurosurgical transfer |
| `um_rami_cholecystitis.json` | Um Rami, 46 | Acute calculous cholecystitis | General Surgery | `female_mid` | ? | Antibiotics and early surgery |

## شكل الملف

```
case          title, specialty, difficulty
version       patient_name, patient_age, patient_sex, chief_complaint,
              expected_diagnosis, student_instructions, time_limit_minutes,
              pass_mark, avatar_settings, exam_minutes (اختياري)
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
- `pass_mark` في الحالات الجديدة = 60% من مجموع الدرجات مقرّبة لفوق: `ceil(total × 0.60)` (مثل أبو أحمد).
- وضع المحطة: يختاره الطالب عند فتح الحالة. **تدريب**: نقاط الإرشاد وأسماء المواقع
  ظاهرة، بلا حدّ زمني (عدّاد تصاعدي للمعلومة). **اختبار**: بلا إرشاد، عدّاد تنازلي
  مدته `exam_minutes` (بلا قيمة = 8 دقائق)، وعند انتهائه ينتقل لنموذج التسليم.
  الخادم يُغلق جلسة الاختبار تلقائيًا عند `time_limit_minutes` أو بعد `exam_minutes` + دقيقتين،
  أيّهما أبعد؛ جلسة التدريب لا تُغلق تلقائيًا. التقييم نفسه لا يتغيّر بالوضع.
- `review` (اختياري، لا يُزرع): `needs_review` وقائمة البنود التي تحتاج مراجعة الطبيب
  مع السبب. موجود في الحالات الأربع الأخيرة.

## أنواع القواعد السبعة (`evidence_type`)

| النوع | الشكل | متى يتحقّق |
|---|---|---|
| `llm` | `definition` | يُقيَّم بعد التسليم من نص المحادثة |
| `question` | `facts[]`, `match` any/all, `min_count` | الطالب سأل عن المعلومة |
| `action` | `findings[]` أو `interventions[]` أو `auscultation[]`, `match`, `min_count` | طُلب الفحص، أُعطي العلاج، أو وُضعت السماعة على الموقع |
| `timing` | `finding` أو `intervention` + `within_seconds` | الفعل خلال المدة من بداية المحطة (غير مستخدم، انظر الملاحظة) |
| `timing` | `action{…}`, `after{…}`, `within_seconds` | الفعل خلال المدة بعد حدث مرجعي (غير مستخدم، انظر الملاحظة) |
| `order` | `first{…}`, `then{…}`, `then_optional` | الأول حصل قبل الثاني |
| `absence` | `intervention`, `only_if_any_intervention` | العلاج الممنوع لم يُعطَ |
| `submission` | `field` + (`synonyms` أو `any`/`and_any` أو `groups`/`min_groups`) | كلمات في إجابة التسليم |

مرجع الحدث `{…}` واحد من: `{"fact": key}`، `{"intervention": key}`،
`{"finding": key}` (طلب الفحص)، `{"viewed": key}` (فتح النتيجة)،
`{"any_finding": [keys]}` (أول طلب لأي فحص من القائمة)،
`{"any_intervention": [keys]}` (أول تدخّل من القائمة؛ مثل «ECG قبل أي علاج»)،
`{"protocol": "hand_hygiene"}` (فعل بروتوكول: تعقيم اليدين من عبوة المعقّم)،
`{"first_exam": true}` (أول فحص للمريض: أي طلب من تبويب Vitals أو Exam، أو أي استخدام
للسماعة).

**ملاحظة (قرار 2026-12-16): لا درجات على الوقت.** أُزيلت كل بنود `timing` من الحالات
الاثنتي عشرة؛ المحرّك ما زال يدعم النوع، لكن أوقات الأفعال تُسجَّل في الجلسة وتُعرض كمعلومة
فقط. ما كان توقيتًا حرجًا صار قاعدة ترتيب (`order`)، مثل:

```json
{ "type": "order",
  "first": { "intervention": "adrenaline_im" },
  "then":  { "any_finding": ["ecg_12_lead", "abg", "fbc"] },
  "then_optional": true }

{ "type": "order",
  "first": { "finding": "ecg_12_lead" },
  "then":  { "any_intervention": ["aspirin_300", "oxygen", "call_cardiology_ppci"] },
  "then_optional": true }
```

(دانا: أدرينالين قبل أي فحوصات؛ أبو أحمد: ECG قبل أي علاج، والاتصال بالـPPCI قبل فتح
التروبونين المكرّر.) `then_optional: true` يعني أن البند يُكسب بمجرد وقوع الأول ما دام
الثاني لم يسبقه. عند إعادة الزرع، البند الذي اختفى من الملف يُحذف من القاعدة إن لم
يُقيَّم به أحد، وإلا يوضع له `retired_at` (migration 014) فلا يُحسب بعدها.

## السماعة (`avatar_settings.auscultation`)

```json
"auscultation": { "heart": "normal", "lungs": "wheeze", "sites": { "mitral": "s41" } }
```

- `heart` صوت مواقع القلب الأربعة (الافتراضي `normal`)، `lungs` صوت مواقع الرئة
  الثمانية (الافتراضي `vesicular`، تنفس طبيعي)، و`sites` يغيّر موقعًا بعينه. الحقل كله اختياري.
- مواقع القلب: `aortic`, `pulmonary`, `tricuspid`, `mitral`.
  مواقع الرئة: `lung_front_upper_right/left`, `lung_front_lower_right/left`,
  `lung_back_upper_right/left`, `lung_back_lower_right/left`.
- الأصوات: `normal`, `s31`, `s41`, `as-early`, `ms`, `mr`, `ar`, `ps`, `asd`, `vsd`,
  `rub2`, `splits21`, `vesicular`, `b_breath` (قصبي), `wheeze`, `crackles`, `pleuralr`
  (ملفات mp3 في `mobile/web/patient_station/sounds/auscultation/`).
- القائمتان معرّفتان في `backend/app/osce/auscultation.py` وفي
  `mobile/web/patient_station/lib/auscultation.mjs`، واختبار يتأكّد أنهما متطابقتان.
- التسجيل: الصفحة ترسل `POST /osce/sessions/{id}/auscultation` بـ`{site, seconds}`
  عند كل استخدام. يُحفظ صفًّا في `session_actions` من نوع `note_added` وتفاصيله
  `{"kind": "auscultation", "site", "seconds"}` (بدون migration جديد).
- الموقع يُحسب «مفحوصًا» عندما يصل مجموع زمن الاستماع عليه إلى ثانيتين.
- `avatar_settings.show_auscultation_guides` (افتراضيًا `true`): نقاط إرشاد على مواقع
  التسمّع مع أسمائها، والكبس على نقطة يضع السماعة عليها. عند `false` تختفي النقاط
  ويختفي اسم الموقع من سطر الحالة (لوضع الامتحان لاحقًا). `?guides=0` في رابط المحطة
  يطفئها للتجربة.
- لا نضع بنود تسمّع نصّية في تبويب Exam (مثل «Heart auscultation» أو «Lung
  auscultation»): الطالب يسمع بالسماعة فقط. `validate_case` يرفض أي فحص
  `physical_exam` في مفتاحه أو اسمه كلمة auscultation.
- بند التقييم:

```json
{ "type": "action",
  "auscultation": ["lung_front_upper_right", "lung_front_upper_left", "…"],
  "match": "any", "min_count": 4 }
```

## تعقيم اليدين (بروتوكول الافتتاحية)

- عبوة معقّم قرب السرير في كل الحالات. الضغط عليها يرسل
  `POST /osce/sessions/{id}/protocol` بـ`{"action": "hand_hygiene"}`، ويُحفظ صفًّا في
  `session_actions` من نوع `note_added` وتفاصيله `{"kind": "protocol", "action": "hand_hygiene"}`.
- الأفعال المعروفة في `backend/app/osce/protocol.py` (ونفسها في `validate_case.py`).
- بند التقييم في الحالات الأربع (`comm_hand_hygiene`، قسم communication، درجة واحدة، غير حرج):

```json
{ "type": "order",
  "first": { "protocol": "hand_hygiene" },
  "then":  { "first_exam": true },
  "then_optional": true }
```

  مكتسب إذا عُقّمت اليدان قبل أول فحص (أو بلا فحص)، ومفقود إذا بدأ الفحص قبل التعقيم.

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
وإعادة الزرع تحدّث ولا تكرّر. فحص حُذف من الملف يُسحب من القاعدة عند إعادة الزرع:
يُحذف إن لم يُستعمل في أي جلسة، وإلا يبقى لسجلّ الجلسات القديمة بنوع `other` الذي لا
يظهر في أي تبويب.

```powershell
cd backend
# قاعدة الاختبار
$env:DB_NAME="med_companion_test"
.\.venv\Scripts\python.exe seeds\seed_case.py seeds\abu_jihad_copd.json seeds\um_omar_ugib.json seeds\dana_anaphylaxis.json
.\.venv\Scripts\python.exe seeds\seed_case.py seeds\abu_salim_as.json seeds\um_jamil_af.json seeds\abu_yousef_cirrhosis.json seeds\saja_asthma.json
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

## Sources and review

Case items may include `source` metadata (`https` URL, title, section, and a short quote) or `authored: true` for scenario details written for the case. `validate_case.py --strict-sources <case.json>` checks required item provenance and limits source quotes to 15 words. The optional top-level `review` block records clinical items that need clinician review; it is metadata and is not seeded into scoring.
