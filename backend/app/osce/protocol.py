"""أفعال البروتوكول في المحطة (غير الأسئلة والفحوصات والعلاجات).

كل فعل يُسجَّل في session_actions كـ note_added وتفاصيله
{"kind": "protocol", "action": <الاسم>}، ويُشار له في قواعد التقييم بمرجع
{"protocol": <الاسم>}. القائمة نفسها في seeds/validate_case.py.
"""

HAND_HYGIENE = "hand_hygiene"   # تعقيم اليدين (عبوة المعقّم قرب السرير)

ACTIONS = (HAND_HYGIENE,)

# أنواع الفحوصات التي تُعدّ «فحصًا للمريض» في المرجع {"first_exam": true}
# (مع أي استخدام للسماعة): لمس المريض يبدأ من هنا.
EXAM_FINDING_TYPES = ("physical_exam", "vital_sign")
