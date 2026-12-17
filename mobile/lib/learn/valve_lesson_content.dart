import '../l10n/app_language.dart';

typedef ValveText = (String, String);

String valveText(ValveText value) => tr(value.$2, value.$1);

const valveNames = <String, ValveText>{
  'tricuspid': ('Tricuspid valve', 'الصمام ثلاثي الشرفات'),
  'pulmonary_valve': ('Pulmonary valve', 'الصمام الرئوي'),
  'mitral': ('Mitral valve', 'الصمام التاجي'),
  'aortic_valve': ('Aortic valve', 'الصمام الأبهري'),
  'aorta': ('Aorta', 'الأبهر'),
  'pulmonary_arteries': (
    'Pulmonary trunk and arteries',
    'الجذع والشرايين الرئوية',
  ),
  'pulmonary_veins': ('Pulmonary veins', 'الأوردة الرئوية'),
  'venae_cavae': ('Superior vena cava', 'الوريد الأجوف العلوي'),
  'inferior_vena_cava': ('Inferior vena cava', 'الوريد الأجوف السفلي'),
  'right_atrium': ('Right atrium', 'الأذين الأيمن'),
  'right_ventricle': ('Right ventricle', 'البطين الأيمن'),
  'left_atrium': ('Left atrium', 'الأذين الأيسر'),
  'left_ventricle': ('Left ventricle', 'البطين الأيسر'),
};

String valveName(String id) => valveText(valveNames[id]!);

const valveFacts = <String, ValveText>{
  'tricuspid': (
    'Right atrioventricular valve. Its three leaflets are tethered by chordae to papillary muscles, which help prevent prolapse during ventricular contraction.',
    'صمام أذيني بطيني أيمن بثلاث شرفات تثبتها الحبال الوترية والعضلات الحليمية لتحد من التدلي أثناء الانقباض.',
  ),
  'pulmonary_valve': (
    'Three semilunar cusps open toward the pulmonary trunk during right ventricular ejection. The valve blocks return to the right ventricle during relaxation.',
    'ثلاث شرفات هلالية تفتح نحو الجذع الرئوي أثناء القذف وتمنع العودة إلى البطين الأيمن أثناء الارتخاء.',
  ),
  'mitral': (
    'Left atrioventricular valve. Two leaflets allow ventricular filling. Chordae and papillary muscles help keep the leaflets from prolapsing into the left atrium.',
    'صمام أذيني بطيني أيسر بشرفتين يسمح بامتلاء البطين. تحد الحبال الوترية والعضلات الحليمية من تدلي الشرفات نحو الأذين الأيسر.',
  ),
  'aortic_valve': (
    'Three semilunar cusps open into the aorta during left ventricular ejection and close when aortic pressure exceeds ventricular pressure.',
    'ثلاث شرفات هلالية تفتح نحو الأبهر أثناء القذف وتغلق عندما يتجاوز ضغط الأبهر ضغط البطين الأيسر.',
  ),
  'aorta': (
    'Carries oxygen-rich blood from the left ventricle to the systemic tissues through its branches.',
    'ينقل الدم الغني بالأكسجين من البطين الأيسر إلى أنسجة الجسم عبر فروعه.',
  ),
  'pulmonary_arteries': (
    'Carry oxygen-poor blood away from the right ventricle. The pulmonary trunk divides into right and left arteries leading toward the lungs.',
    'تنقل الدم الفقير بالأكسجين من البطين الأيمن. ينقسم الجذع الرئوي إلى شريانين نحو الرئتين.',
  ),
  'pulmonary_veins': (
    'Return oxygen-rich blood from the lungs to the left atrium. Pulmonary arteries carry blood in the opposite circuit direction.',
    'تعيد الدم الغني بالأكسجين من الرئتين إلى الأذين الأيسر. تحمل الشرايين الرئوية الدم في الاتجاه الآخر من الدورة.',
  ),
  'venae_cavae': (
    'Returns oxygen-poor blood from the upper body to the right atrium.',
    'يعيد الدم الفقير بالأكسجين من الجزء العلوي من الجسم إلى الأذين الأيمن.',
  ),
  'inferior_vena_cava': (
    'Returns oxygen-poor blood from the lower body to the right atrium. This vessel is absent from the 3D model.',
    'يعيد الدم الفقير بالأكسجين من الجزء السفلي من الجسم إلى الأذين الأيمن. هذا الوعاء غير موجود في نموذج الأبعاد الثلاثة.',
  ),
};

const valveGeometry = <String, ValveText>{
  'tricuspid': (
    'Two modeled leaflets show the valve region.',
    'شرفتان ممثلتان تحددان منطقة الصمام.',
  ),
  'mitral': (
    'Only the posterior leaflet is modeled.',
    'الشرفة الخلفية فقط ممثلة.',
  ),
  'pulmonary_arteries': (
    'The trunk and its bifurcation are modeled. The lungs are outside the model.',
    'الجذع وتشعبه ممثلان، والرئتان خارج النموذج.',
  ),
  'inferior_vena_cava': ('3D geometry unavailable.', 'المجسم غير متاح.'),
};

const valveGlossary = <ValveText, ValveText>{
  ('Atrioventricular valve', 'صمام أذيني بطيني'): (
    'Valve between an atrium and ventricle.',
    'صمام بين أذين وبطين.',
  ),
  ('Semilunar valve', 'صمام هلالي'): (
    'Valve between a ventricle and its outflow artery.',
    'صمام بين بطين وشريان خروجه.',
  ),
  ('Leaflet', 'شرفة'): ('A flap of valve tissue.', 'جزء متحرك من نسيج الصمام.'),
  ('Cusp', 'شرفة هلالية'): (
    'One of the flaps of a semilunar valve.',
    'إحدى شرفات الصمام الهلالي.',
  ),
  ('Chordae tendineae', 'الحبال الوترية'): (
    'Tethers linking AV leaflets to papillary muscles.',
    'حبال تربط شرفات الصمام بالعضلات الحليمية.',
  ),
  ('Papillary muscle', 'عضلة حليمية'): (
    'Ventricular muscle that tensions chordae during contraction.',
    'عضلة بطينية تشد الحبال أثناء الانقباض.',
  ),
  ('Pressure gradient', 'فرق الضغط'): (
    'Upstream pressure minus downstream pressure in this lab.',
    'ضغط المنبع ناقص ضغط المصب في هذا المختبر.',
  ),
  ('Ventricular systole', 'الانقباض البطيني'): (
    'The period of ventricular contraction.',
    'فترة انقباض البطينين.',
  ),
  ('Ventricular diastole', 'الانبساط البطيني'): (
    'The period of ventricular relaxation and filling.',
    'فترة ارتخاء البطينين وامتلائهما.',
  ),
  ('Stenosis', 'تضيق'): (
    'Restricted valve opening that increases resistance to forward flow.',
    'تقييد فتح الصمام يزيد مقاومة الجريان الأمامي.',
  ),
  ('Regurgitation', 'قلس'): (
    'Backward leakage through an incompletely closed valve.',
    'تسرب للخلف عبر صمام لا ينغلق تماماً.',
  ),
  ('Aorta', 'الأبهر'): (
    'Main artery supplying systemic circulation.',
    'الشريان الرئيسي للدورة الجهازية.',
  ),
  ('Pulmonary trunk', 'الجذع الرئوي'): (
    'Outlet from the right ventricle that divides into the pulmonary arteries.',
    'مخرج البطين الأيمن الذي ينقسم إلى الشريانين الرئويين.',
  ),
  ('Pulmonary arteries', 'الشرايين الرئوية'): (
    'Vessels carrying blood from the heart toward the lungs.',
    'أوعية تحمل الدم من القلب نحو الرئتين.',
  ),
  ('Pulmonary veins', 'الأوردة الرئوية'): (
    'Vessels carrying blood from the lungs to the left atrium.',
    'أوعية تحمل الدم من الرئتين إلى الأذين الأيسر.',
  ),
  ('Venae cavae', 'الوريدان الأجوفان'): (
    'Major veins returning systemic blood to the right atrium.',
    'وريدان رئيسيان يعيدان الدم من الجسم إلى الأذين الأيمن.',
  ),
};
