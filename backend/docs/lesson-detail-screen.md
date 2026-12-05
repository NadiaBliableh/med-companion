# شاشة تفاصيل الدرس (Lesson Detail) — تسليم لنادية

هذا الملف يشرح **ماذا يوجد داخل الدرس الأول (Heart Chambers)** وكيف تبنين الشاشة التي
تعرضه. مكمّل لـ [learn-api.md](./learn-api.md) — اقرئي ذاك أولًا للسياق العام (المواد
والوحدات والحالة).

الشاشتان السابقتان (Learn Home و Subject Outline) جاهزتان. الناقص هو **شاشة ثالثة**:
عند الضغط على درس متاح في Subject Outline → نفتح `LessonDetailScreen` التي تعرض محتوى
الدرس. حاليًا الضغط يعرض فقط «شاشة الدرس قيد التطوير» — هذه الشاشة تلغي تلك الرسالة.

---

## 0) نقطة مهمة قبل أن تبدئي: قفل الإتاحة

الدرس الأول الآن **`is_available = false`** (يظهر «Coming soon» والبلاطة معطّلة في
Subject Outline). السبب: العمود `is_content_ready = false` في قاعدة البيانات، أي أن
المحتوى موجود لكنه لم يُعلَن "جاهزًا" رسميًا بعد.

- **`can_open`** (منشور + له محتوى فعلي): حاليًا `true` — الدرس قابل للفتح تقنيًا.
- **`is_available`** (جاهزية معلَنة): حاليًا `false` — يُستبعَد من continue_learning
  والتقدّم، والبلاطة معطّلة.

**للتجربة الفعلية**، نحتاج أحد أمرين (قرار على طرف الباك إند، لولو تقرّره):
1. ضبط `is_content_ready = true` للدرس → يصبح `is_available = true` والبلاطة تُفتح
   عاديًا. **أو**
2. تبنين الشاشة وتجرّبينها بالملاحة المباشرة إلى `LessonDetailScreen(lessonId: 13)`
   مؤقتًا دون المرور بالبلاطة (للتطوير فقط).

ابني منطق الشاشة بحيث يفتح أي درس `can_open == true`؛ قرار "هل البلاطة مفعّلة" يبقى
على `is_available` كما هو الآن.

---

## 1) نقطة النهاية

```
GET /learning/lessons/{lesson_id}
Authorization: Bearer <session_token>
```

- **200**: جسم الاستجابة (القسم 2). `Cache-Control: no-store`.
- **401**: لا جلسة / جلسة منتهية.
- **403**: المستخدم ليس طالبًا (student فقط).
- **404**: الدرس غير منشور **أو** لا محتوى له (`can_open=false`). أي: إذا رجع 404
  فلا تفتحي الشاشة — اعرضي «الدرس غير متاح».

`lesson_id` يأتي من ردّ `/outline` (`topic.lessons[].id`) — **لا تثبّتي رقمًا**
(رقم الدرس الحالي 13 لكنه قد يتغيّر).

### الخدمة (Dart)
أضيفي إلى `LearnService`:

```dart
/// GET /learning/lessons/{id}
Future<LessonDetail> getLesson(int lessonId) async {
  final json = await api.getJson(
    '/learning/lessons/$lessonId',
    notFoundMessage: tr('الدرس غير متاح.', 'Lesson not available.'),
  ) as Map<String, dynamic>;
  return LessonDetail.fromJson(json);
}
```

---

## 2) شكل الاستجابة (المستوى الأعلى)

```jsonc
{
  "id": 13,
  "title": "Heart Chambers",
  "description": "Identify the four chambers and understand their basic roles.",
  "can_open": true,
  "is_available": false,
  "status": "not_started",          // not_started | in_progress | completed
  "sections": [ ... ],              // أقسام مرتّبة بـ display_order
  "terms": [ ... ],                 // مسرد على مستوى الدرس (glossary)
  "sources": [ ... ]                // المصادر
}
```

- **رتّبي** `sections` تصاعديًا بـ `display_order`، و**داخل كل قسم** رتّبي `blocks`
  بـ `display_order`.
- العناوين كلها **إنجليزية دائمًا** (المحتوى الطبي إنجليزي). نصوص الواجهة (أزرار،
  رسائل) تبقى ثنائية اللغة عبر `tr(...)`.

---

## 3) أقسام الدرس الأول ومحتواها

الدرس الأول فيه **قسمان** بالترتيب:

| display_order | key            | المعنى                         |
|---------------|----------------|--------------------------------|
| 1             | `overview`     | مقدّمة + أهداف التعلّم          |
| 3             | `core_anatomy` | التشريح الأساسي للحجرات الأربع  |

> لاحظي أن `display_order` ليس متتاليًا (1 ثم 3) — هذا متعمّد لإتاحة إدراج أقسام
> لاحقة. **اعتمدي الترتيب لا الأرقام الحرفية.**

اعرضي كل قسم بعنوان قسم (اختياري: من `key` بصياغة بشرية، مثل Overview / Core Anatomy)،
ثم بلوكاته.

---

## 4) أنواع البلوكات وكيف تُعرَض (`content_type`)

كل بلوك يحمل حقل **`content_type`** الذي يحدّد طريقة العرض. الحقول غير المستخدمة لنوعٍ
ما تأتي `null` — اعتمدي `content_type` للتفريع. الأنواع في هذا الدرس:

### 4.1 `text` — نص بسيط (قسم overview)
بلوكان:
- `overview_intro`: `title` + `text` (فقرة واحدة).
- `overview_objectives`: `title="Learning objectives"` و `text` فيه **أهداف مفصولة
  بأسطر `\n`** → اعرضيها **قائمة نقطية** (قسّمي على `\n`).

```jsonc
{ "content_type": "text", "title": "Heart Chambers",
  "text": "Explore the four chambers of the heart and how they work together." }
{ "content_type": "text", "title": "Learning objectives",
  "text": "Name the four chambers of the heart.\nLocate each chamber on a labelled diagram and a 3D model.\nDistinguish the roles of the atria and ventricles." }
```

### 4.2 `intro` — مقدّمة القسم مع نص غنيّ
`title` + نص مبنيّ من **`segments`** (القسم 5) يتيح روابط المسرد.

### 4.3 `chamber` — بطاقة حجرة (أهمّ نوع، 4 بطاقات)
اعرضيها **بطاقة** تحوي:
- `title` (مثل "Right Atrium") + **شارة** `abbreviation` ("RA").
- النص الغنيّ من `segments` (روابط مسرد قابلة للنقر).
- **`key_point`**: اعرضيه في صندوق/تنبيه مميّز (نقطة مفتاحية).
- **`structure_key`** (مثل `right_atrium`): **لا يُعرَض**؛ احتفظي به — سيُستخدم لاحقًا
  لربط البطاقة بالنموذج ثلاثي الأبعاد (Heart Explorer). الأربعة:
  `right_atrium` · `right_ventricle` · `left_atrium` · `left_ventricle`.

### 4.4 `comparison` — جدول مقارنة
```jsonc
"comparison": {
  "columns": ["Chamber", "Receives blood from", "Sends blood to"],
  "rows": [
    ["Right atrium", "Venae cavae and coronary sinus", "Right ventricle"],
    ["Right ventricle", "Right atrium", "Pulmonary trunk → lungs"],
    ["Left atrium", "Pulmonary veins", "Left ventricle"],
    ["Left ventricle", "Left atrium", "Aorta → systemic circulation"]
  ]
}
```
اعرضيه جدولًا (صفّ رؤوس من `columns` ثم `rows`). اجعليه قابلًا للتمرير أفقيًا على
الموبايل.

### 4.5 `think_reveal` — نشاط تذكّر (اسألي ثم اكشفي)
```jsonc
"think_reveal": {
  "prompt": "Why is the wall of the left ventricle thicker than that of the right ventricle?",
  "explanation": "The left ventricle generates higher pressure ..."
}
```
اعرضي `prompt` وزرًّا «أظهر الإجابة / Reveal»، والإجابة (`explanation`) مخفيّة حتى
الضغط. (طريقة تدريس: Active recall — لا تعرضي الإجابة مباشرة.)

### 4.6 `glossary` — المسرد
بلوك الـglossary **لا يُعرَض كبلوك**؛ محتواه مرفوع إلى **`terms[]`** على مستوى الدرس
(القسم 6). استخدمي `terms` لعرض قائمة المسرد في نهاية الدرس، ولتعريف الكلمات المرتبطة
في `segments`.

> اعتمدي **`content_type`** دائمًا. لو وصلك `content_type` جديد لا تعرفينه مستقبلًا،
> اعرضي `title` + `text` كنص افتراضي (fallback) بدل أن تتعطّل الشاشة.

---

## 5) نموذج `segments` — النص الغنيّ مع روابط المسرد

بعض البلوكات (`intro`, `chamber`) تحمل `segments`: قائمة أجزاء نصّية. ضمان مهم:
**دمج كل `segment.text` بالترتيب = النص الكامل `text`** (دون فراغات زائدة). الجزء الذي
يحمل **`term_id`** هو مصطلح قابل للنقر يفتح تعريفه من `terms`.

```jsonc
"segments": [
  { "text": "The heart has two " },
  { "text": "atria", "term_id": "atrium" },
  { "text": " and two " },
  { "text": "ventricles", "term_id": "ventricle" },
  { "text": ". ... supplies the " },
  { "text": "systemic circulation", "term_id": "systemic_circulation" },
  { "text": "." }
]
```

**العرض:** ابني `RichText`/`Text.rich` من `segments`: جزء بلا `term_id` نصّ عادي؛ جزء
بـ `term_id` نصّ مميّز (لون/تسطير) + `TapGestureRecognizer` يفتح تعريف المصطلح
(من `terms` حيث `term.id == segment.termId`) في `bottom sheet` أو `tooltip`.

**احتياط:** إذا كان `segments == null` اعرضي `text` كما هو (نصّ عادي).

---

## 6) `terms[]` — المسرد

```jsonc
{ "id": "atrium", "plural": "atria",
  "definition": "A heart chamber that receives returning blood." }
```
- `id`: مفتاح الربط مع `segment.term_id`.
- `definition`: التعريف.
- `plural`: اختياري (قد يكون `null`) — صيغة الجمع لعرضها عند اللزوم.

اعرضي قائمة المسرد في قسم «Glossary» أسفل الدرس، واستخدميها لتعريفات الروابط.

## 7) `sources[]` — المصادر

```jsonc
{ "title": "NIH / NHLBI — What the Heart Looks Like",
  "url": "https://www.nhlbi.nih.gov/health/heart/anatomy" }
```
اعرضيها قسم «Sources» بروابط قابلة للفتح (`url_launcher`). لا تضيفي شارات مثل
"Medically reviewed" — اعرضي العنوان والرابط فقط.

---

## 8) نماذج Dart المقترحة

```dart
class LessonDetail {
  final int id;
  final String title;
  final String? description;
  final bool canOpen;
  final bool isAvailable;
  final String status;              // not_started | in_progress | completed
  final List<LessonSection> sections;
  final List<GlossaryTerm> terms;
  final List<LessonSource> sources;

  factory LessonDetail.fromJson(Map<String, dynamic> j) => LessonDetail(
    id: j['id'] as int,
    title: j['title'] as String,
    description: j['description'] as String?,
    canOpen: j['can_open'] as bool? ?? false,
    isAvailable: j['is_available'] as bool? ?? false,
    status: j['status'] as String? ?? 'not_started',
    sections: ((j['sections'] as List?) ?? const [])
        .map((e) => LessonSection.fromJson(e)).toList()
      ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder)),
    terms: ((j['terms'] as List?) ?? const [])
        .map((e) => GlossaryTerm.fromJson(e)).toList(),
    sources: ((j['sources'] as List?) ?? const [])
        .map((e) => LessonSource.fromJson(e)).toList(),
  );
}

class LessonSection {
  final String key;                 // overview | core_anatomy | ...
  final int displayOrder;
  final List<LessonBlock> blocks;   // رتّبيها بـ displayOrder
}

class LessonBlock {
  final String contentType;         // text|intro|chamber|comparison|think_reveal|glossary
  final String? blockKey;
  final int displayOrder;
  final String? title;
  final String? text;
  final List<Segment>? segments;
  final String? structureKey;       // للحجرات — للربط بالـ3D لاحقًا
  final String? abbreviation;       // RA/RV/LA/LV
  final String? keyPoint;
  final Comparison? comparison;
  final ThinkReveal? thinkReveal;
  final String? resourceUrl;        // قد يأتي لاحقًا (صور/وسائط) — غير مستخدم الآن
  final String? alternativeText;
}

class Segment { final String text; final String? termId; }
class Comparison { final List<String> columns; final List<List<String>> rows; }
class ThinkReveal { final String prompt; final String explanation; }
class GlossaryTerm { final String id; final String definition; final String? plural; }
class LessonSource { final String title; final String url; }
```

> ملاحظة أسماء الحقول: JSON بـ `snake_case` (`content_type`, `key_point`,
> `structure_key`, `think_reveal`, `can_open`, `is_available`) — حوّليها في `fromJson`.

---

## 9) ترتيب العرض على الشاشة (ملخّص)

1. رأس: `title` + `description`.
2. لكل `section` (مرتّبة):
   - عنوان القسم (اختياري من `key`).
   - لكل `block` (مرتّب): فرّعي على `content_type` حسب القسم 4.
3. قسم **Glossary** من `terms`.
4. قسم **Sources** من `sources`.

**خريطة طرق التدريس** (للتوضيح، ليست حقولًا):
- `overview` = تأطير + أهداف واضحة.
- `chamber` cards = عرض منظّم لكل حجرة + نقطة مفتاحية.
- `comparison` = مقارنة/تباين.
- `think_reveal` = **استرجاع نشِط** (سؤال قبل الإجابة).
- `glossary` + روابط `segments` = بناء المصطلحات.
- `sources` = إسناد علمي.

---

## 10) ما **لا** يجب فعله الآن
- لا تعرضي `structure_key` للمستخدم (حقل ربط داخلي).
- لا تفترضي وجود صور/فيديو — `resource_url` غير مستخدم في هذا الدرس (قد يأتي لاحقًا).
- لا تثبّتي `lesson_id`.
- لا شارات "Doctor approved"/"Medically reviewed".

---

## 11) مرجع كامل: JSON الفعلي للدرس 13
المحتوى الحقيقي كما تستقبلينه موجود في [learn-api.md](./learn-api.md) (قسم Heart
Chambers) — استخدميه لبناء الواجهة والاختبار دون تشغيل الباك إند.
