import '../l10n/app_language.dart';
import 'simulations/circulation_model.dart';

typedef FlowText = (String, String);
String flowText(FlowText text) => tr(text.$2, text.$1);

String flowName(CirculationNode node) => switch (node.id) {
  'body' => tr('الأنسجة الجهازية', 'Systemic tissues'),
  'lungs' => tr(
    'الشعيرات الرئوية وتبادل الغازات',
    'Pulmonary capillaries and gas exchange',
  ),
  'pulmonary_arteries' => tr(
    'الجذع والشرايين الرئوية',
    'Pulmonary trunk and arteries',
  ),
  'aorta' => tr('الأبهر والشرايين الجهازية', 'Aorta and systemic arteries'),
  _ => tr(node.ar, node.en),
};

const flowFacts = <String, FlowText>{
  'body': (
    'Systemic capillaries deliver oxygen to tissues and take up carbon dioxide. Blood returns through systemic veins.',
    'تسلّم الشعيرات الجهازية الأكسجين للأنسجة وتتلقى ثاني أكسيد الكربون. يعود الدم عبر الأوردة الجهازية.',
  ),
  'venae_cavae': (
    'The superior and inferior venae cavae return systemic venous blood. Only the superior vena cava is modeled.',
    'يعيد الوريدان الأجوفان الدم الوريدي. الوريد الأجوف العلوي فقط ممثل في المجسم.',
  ),
  'right_atrium': (
    'Receives systemic venous return and empties through the tricuspid valve.',
    'يستقبل العود الوريدي الجهازي ويفرغ عبر الصمام ثلاثي الشرفات.',
  ),
  'tricuspid': (
    'The right atrioventricular valve permits filling of the right ventricle. Two leaflets are modeled.',
    'يسمح الصمام الأذيني البطيني الأيمن بامتلاء البطين الأيمن. شرفتان ممثلتان.',
  ),
  'right_ventricle': (
    'Ejects blood through the pulmonary valve toward the lungs.',
    'يقذف الدم عبر الصمام الرئوي نحو الرئتين.',
  ),
  'pulmonary_valve': (
    'The right ventricular outlet valve opens toward the pulmonary trunk.',
    'يفتح صمام مخرج البطين الأيمن نحو الجذع الرئوي.',
  ),
  'pulmonary_arteries': (
    'Carry oxygen-poor blood away from the heart. The GLB includes the trunk and its bifurcation.',
    'تحمل الدم الفقير بالأكسجين بعيداً عن القلب. يتضمن المجسم الجذع وتشعبه.',
  ),
  'lungs': (
    'Pulmonary capillaries take up oxygen from the alveoli and release carbon dioxide. The lungs are outside the GLB.',
    'تلتقط الشعيرات الرئوية الأكسجين من الحويصلات وتطرح ثاني أكسيد الكربون. الرئتان خارج المجسم.',
  ),
  'pulmonary_veins': (
    'Carry oxygen-rich blood back from the lungs to the left atrium.',
    'تعيد الدم الغني بالأكسجين من الرئتين إلى الأذين الأيسر.',
  ),
  'left_atrium': (
    'Receives pulmonary venous return and empties through the mitral valve.',
    'يستقبل العود الوريدي الرئوي ويفرغ عبر الصمام التاجي.',
  ),
  'mitral': (
    'Permits left ventricular filling. Only the posterior leaflet is modeled.',
    'يسمح بامتلاء البطين الأيسر. الشرفة الخلفية فقط ممثلة.',
  ),
  'left_ventricle': (
    'Ejects oxygen-rich blood through the aortic valve into the systemic circuit.',
    'يقذف الدم الغني بالأكسجين عبر الصمام الأبهري إلى الدورة الجهازية.',
  ),
  'aortic_valve': (
    'The left ventricular outlet valve permits flow into the aorta during ejection.',
    'يسمح صمام مخرج البطين الأيسر بالجريان إلى الأبهر أثناء القذف.',
  ),
  'aorta': (
    'Distributes oxygen-rich blood to systemic arteries and tissue capillaries.',
    'يوزع الدم الغني بالأكسجين إلى الشرايين الجهازية وشعيرات الأنسجة.',
  ),
};

const flowReferences = {
  'NHLBI · Blood flow': 'https://www.nhlbi.nih.gov/health/heart/blood-flow',
  'NHLBI · Heart anatomy': 'https://www.nhlbi.nih.gov/health/heart/anatomy',
  'OpenStax · Heart anatomy':
      'https://openstax.org/books/anatomy-and-physiology-2e/pages/19-1-heart-anatomy',
  'OpenStax · Cardiac cycle':
      'https://openstax.org/books/anatomy-and-physiology-2e/pages/19-3-cardiac-cycle',
};

String circuitName(CirculationCircuit circuit) => switch (circuit) {
  CirculationCircuit.full => tr('كاملة', 'Full circulation'),
  CirculationCircuit.pulmonary => tr('رئوية', 'Pulmonary circulation'),
  CirculationCircuit.systemic => tr('جهازية', 'Systemic circulation'),
};
