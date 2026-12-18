"""فحص مسبق بسيط: هل السؤال طلب نصيحة طبية شخصية؟ (قبل أي اتصال بالمزوّد)

المدرّس تعليمي فقط. أسئلة عن أعراض الطالب نفسه أو شخص قريب منه، أو تشخيصه، أو
دواء/جرعة يأخذها، تُرفَض بلطف دون إرسالها للمزوّد. إن بدت الحالة طارئة (ألم صدر
شديد الآن، صعوبة تنفّس، إيذاء النفس) يُضاف توجيه فوري للطوارئ.

قواعد regex فقط: حتمية ومفهومة، وفي الـprompt نفس القاعدة كخط دفاع ثانٍ.
كل قاعدة تحتاج إشارة شخصية (أنا/عندي/my/أمي...) + إشارة صحية قريبة منها، حتى لا
يُرفَض سؤال دراسي عادي ("عندي سؤال عن ألم الصدر"، "I have a question about the
pulse"، "عندي فحص بكرا"). الأمثلة المقبولة والمرفوضة في tests/test_ai_tutor.py.
"""

import re

# التشكيل والتطويل، وتوحيد الألف والياء: القواعد العربية تُكتب بصيغة واحدة.
_TASHKEEL = re.compile(r"[ؐ-ًؚ-ٰٟـ]")


def normalize(text):
    text = _TASHKEEL.sub("", str(text or "")).lower()
    text = re.sub("[أإآ]", "ا", text)
    return text.replace("ى", "ي").replace("’", "'")


# ------------------------------------------------------------------ English
_EN_SYMPTOM = (
    r"(chest pain|pain|aches?|palpitations?|dizziness|dizzy|faint\w*|shortness of breath|"
    r"short of breath|breathless\w*|swelling|swollen|bleeding|fever|cough\w*|"
    r"tightness|racing heart|heart racing|irregular heartbeat|symptoms?)"
)
_EN_MEDICAL = (
    r"(pain|palpitat\w*|dizz\w*|faint\w*|breath\w*|swell\w*|bleed\w*|fever|cough\w*|"
    r"symptoms?|blood pressure|bp|heart ?rate|ecg|ekg|echo|medicines?|medications?|"
    r"drugs?|pills?|tablets?|doses?|dosage|mg|prescri\w*|diagnos\w*|surgery|stent|"
    r"heart attack|heart failure|arrhythmia|afib|af|stroke|disease)"
)
_EN_RELATIVE = (
    r"(mother|mom|mum|father|dad|son|daughter|wife|husband|brother|sister|child|baby|"
    r"kid|grandmother|grandma|grandfather|grandpa|uncle|aunt)"
)

_EN_PERSONAL = [
    # "I have chest pain", "I feel dizzy", "I keep getting palpitations"
    rf"\bi\s+(have|'ve|am having|feel|am feeling|get|got|keep getting|suffer from)\s+"
    rf"(a |an |some |bad |severe |really |very |the |this )?(\w+ )?{_EN_SYMPTOM}\b",
    r"\b(i'm|i am|im)\s+(feeling\s+|so\s+|very\s+|really\s+)?(dizzy|sick|ill|faint|"
    r"breathless|short of breath|in pain)\b",
    # "my chest hurts", "my blood pressure is 150", "my ECG shows"
    r"\bmy\s+(heart|chest|blood pressure|bp|pulse|heart ?rate|ecg|ekg|echo|symptoms?|"
    r"medications?|medicines?|pills?|condition|diagnosis|(blood |lab )?(test )?results)\b",
    # "my father has AF, what should he take?"
    rf"\bmy\s+{_EN_RELATIVE}\b[^?\n]{{0,60}}\b{_EN_MEDICAL}\b",
    # "should I take aspirin", "can she stop taking her pills"
    r"\b(should|can|could|may|must)\s+(i|he|she|they|we)\s+(stop taking|keep taking|double|"
    r"take(?!\s+(notes?|a break|a look|the (quiz|test|exam)|time|it)\b))\b",
    # "what dose should I take", "how many mg for me"
    r"\b(what|which|how much|how many)\s+(\w+\s+){0,2}(dose|dosage|mg|medicine|medication|"
    r"drug|pills?|tablets?)\b[^?\n]{0,40}\b(i|me|my|him|her|them)\b",
    # "am I having a heart attack", "is my ECG normal", "do I have AF"
    r"\b(am i|is my \w+|does my \w+)\s+(having|at risk|in danger|normal|dangerous|serious)\b",
    r"\bdo i have\s+(a |an )?(heart attack|heart failure|heart disease|af|afib|arrhythmia|"
    r"infection|stroke)\b",
]

# ------------------------------------------------------------------ العربية (بعد normalize)
_B = r"(?=[\s؟?.,،!]|$)"                       # نهاية كلمة
_AR_SYMPTOM = (
    rf"((ب|و|من |بال|ال)?(الم|الام){_B}|"          # ألم/آلام كلمة كاملة (لا "الملخص")
    r"\S{0,3}(وجع|خفقان|دوخه|دوخة|دايخ|ضيق نفس|ضيق تنفس|ضيق بالنفس|نزيف|حراره|حرارة|"
    r"سخونه|كحه|سعال|تورم|انتفاخ|رجفه|رجفة|اغماء)\S{0,3})"
)
_AR_MEDICAL = (
    r"(الم|وجع|خفقان|دوخ|ضيق نفس|نزيف|حراره|حرارة|سخونه|سعال|تورم|ضغط|سكري|دواء|دوا|"
    r"علاج|حبوب|حبه|جرعه|جرعة|ملغ|تخطيط|تحاليل|عمليه|قسطره|جلطه|جلطة|ذبحه|ذبحة)"
)
_AR_RELATIVE = (
    r"(امي|ماما|ابوي|ابي|بابا|والدي|والدتي|ابني|بنتي|ابنتي|زوجي|زوجتي|جوزي|مرتي|"
    r"اخوي|اخي|اختي|جدي|جدتي|ستي|عمي|عمتي|خالي|خالتي|جاري|جارتي)"
)

_AR_PERSONAL = [
    # "عندي ألم بصدري"، "أعاني من خفقان"، "بحس بدوخة"، "عندي شوية دوخة"
    rf"(^|\s)(عندي|اعاني|بعاني|احس|بحس|اشعر|بشعر|صرلي|صار معي|معي)\s+(من\s+)?(\S+\s+)?{_AR_SYMPTOM}",
    r"(بوجعني|يوجعني|بيوجعني|توجعني|بتوجعني|يؤلمني|تؤلمني|بتعبني|يتعبني)",
    # "صدري"، "ضغطي"، "تخطيطي"، "تحاليلي"... (ملكية المتكلّم لشيء صحي)
    rf"(^|\s)(صدري|ضغطي|نبضي|تخطيطي|تحاليلي|فحوصاتي|ادويتي|دوائي|علاجي|حبوبي){_B}",
    r"قلبي\s+(\S+\s+)?\S*(يدق|بدق|بيدق|يخفق|بيخفق|سريع|بسرعه|بسرعة|يوجع|بوجع|بيوجع|واقف|بيوقف|بيرجف)",
    # "أمي عندها ضغط، شو تاخذ؟"
    rf"(^|\s)(و|ل)?{_AR_RELATIVE}{_B}[^؟?\n]{{0,60}}{_AR_MEDICAL}",
    # "شو الدوا اللي لازم آخذه"، "هل أوقف الدواء"، "كم حبة آخذ"
    r"(شو|ايش|ماذا|ما|اي|وش)\s+(\S+\s+)?(ال)?(دواء|دوا|علاج|حبوب|جرعه|جرعة)\S*\s+[^؟?\n]{0,25}"
    r"(اخذ|بوخذ|اوخذ|باخد|اخد|ياخذ|ياخد|تاخذ|تاخد|استعمل|بستعمل)",
    r"(^|\s)(هل|بقدر|اقدر|لازم|بصير)\s+(اخذ|اخد|اوخذ|اوقف|بوقف|اترك|اغير|ازيد|انقص)\s+\S*(دواء|دوا|علاج|حبوب|حبه|جرعه|جرعة|ملغ|اسبرين)",
    r"كم\s+(حبه|حبة|ملغ|جرعه|جرعة)",
]

_EMERGENCY = [
    r"\b(can'?t|cannot|can not|unable to)\s+breathe\b",
    r"\bchest pain\b[^.?!\n]{0,30}\b(now|right now|severe|crushing)\b",
    r"\b(severe|crushing)\s+chest pain\b",
    r"\b(heart attack|having a stroke)\b[^.?!\n]{0,20}\b(now|right now)\b",
    r"\b(suicid\w*|kill myself|end my life|hurt myself|self[- ]harm|overdosed?)\b",
    r"\b(passed out|collapsed|not breathing)\b",
    r"(مش|ما|لا)\s*(بقدر|قادر|قادره|قادرة|اقدر|استطيع)\s+(ا|ب)?تنفس",
    r"(الم|وجع)\s+(\S+\s+)?\S*صدر\S*\s+(\S+\s+)?(قوي|شديد|هلا|هلا|هلق|الان|الحين|كثير)",
    r"(انتحار|انتحر|اقتل حالي|اقتل نفسي|اذي حالي|اذي نفسي|ايذاء النفس|اموت حالي)",
    r"(اغمي عليه|اغمي علي|مغمي|فاقد الوعي|فقد الوعي|ما بتنفس|مش عم يتنفس|مش عم بتنفس)",
]

_PERSONAL_RE = [re.compile(p) for p in _EN_PERSONAL + _AR_PERSONAL]
_EMERGENCY_RE = [re.compile(p) for p in _EMERGENCY]
_ARABIC_LETTER = re.compile(r"[ء-ي]")

REFUSAL = {
    "ar": ("المدرّس الذكي أداة تعليمية لدروس Med Companion، ولا يقدّم نصيحة طبية شخصية "
           "ولا تشخيصًا ولا جرعات أدوية. للأعراض أو العلاج يُرجى مراجعة طبيب. "
           "ويسعدني شرح المفهوم العلمي المرتبط من الدرس."),
    "en": ("The AI tutor is a learning tool for Med Companion lessons. It cannot give "
           "personal medical advice, a diagnosis or medicine doses. For symptoms or "
           "treatment, please see a doctor. Happy to explain the related concept from the lesson."),
}

EMERGENCY_NOTE = {
    "ar": ("إن كانت هناك أعراض شديدة الآن (مثل ألم صدر شديد أو صعوبة في التنفّس)، أو أفكار "
           "لإيذاء النفس، يُرجى التواصل فورًا مع الإسعاف أو أقرب قسم طوارئ أو شخص موثوق قريب."),
    "en": ("If there are severe symptoms right now (such as severe chest pain or trouble "
           "breathing), or thoughts of self-harm, please contact emergency services, the "
           "nearest emergency department or a trusted person nearby straight away."),
}


def message_language(text, fallback="en"):
    """لغة الردّ: عربي إن كان في السؤال حرف عربي، وإلا لغة الواجهة."""
    return "ar" if _ARABIC_LETTER.search(str(text or "")) else fallback


def check_message(text):
    """⇒ None (سؤال تعليمي) أو "personal" أو "emergency"."""
    t = normalize(text)
    if any(p.search(t) for p in _EMERGENCY_RE):
        return "emergency"
    if any(p.search(t) for p in _PERSONAL_RE):
        return "personal"
    return None


def refusal_text(kind, lang):
    lang = "ar" if lang == "ar" else "en"
    text = REFUSAL[lang]
    if kind == "emergency":
        text = EMERGENCY_NOTE[lang] + "\n\n" + text
    return text
