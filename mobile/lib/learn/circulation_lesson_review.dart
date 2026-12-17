import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import 'anatomy/valve_lesson_model.dart';
import 'anatomy/valve_review_session.dart';
import 'circulation_lesson_content.dart';
import 'circulation_lesson_lab.dart';
import 'valve_pressure_visualization.dart';

typedef _Question = (
  String id,
  FlowText prompt,
  FlowText correct,
  FlowText distractor,
  FlowText explanation,
);

const _questions = <_Question>[
  (
    'vena',
    ('What follows the venae cavae?', 'ماذا يلي الوريدين الأجوفين؟'),
    ('Right atrium', 'الأذين الأيمن'),
    ('Left atrium', 'الأذين الأيسر'),
    (
      'Systemic veins empty into the right atrium.',
      'تصب الأوردة الجهازية في الأذين الأيمن.',
    ),
  ),
  (
    'tricuspid',
    (
      'Which valve does a cell leave the right atrium through?',
      'عبر أي صمام تغادر الخلية الأذين الأيمن؟',
    ),
    ('Tricuspid', 'ثلاثي الشرفات'),
    ('Pulmonary', 'الرئوي'),
    (
      'The tricuspid valve is the inlet of the right ventricle.',
      'الصمام ثلاثي الشرفات مدخل البطين الأيمن.',
    ),
  ),
  (
    'pulmonary-out',
    (
      'What lies immediately beyond the pulmonary valve?',
      'ما الذي يلي الصمام الرئوي مباشرة؟',
    ),
    ('Pulmonary trunk', 'الجذع الرئوي'),
    ('Pulmonary veins', 'الأوردة الرئوية'),
    (
      'Right ventricular outflow enters the pulmonary trunk.',
      'يدخل نتاج البطين الأيمن الجذع الرئوي.',
    ),
  ),
  (
    'gas',
    ('Where does a cell gain oxygen?', 'أين تكتسب الخلية الأكسجين؟'),
    ('Pulmonary capillaries', 'الشعيرات الرئوية'),
    ('Right ventricle', 'البطين الأيمن'),
    (
      'Gas exchange takes place across the alveolar-capillary interface.',
      'يحدث تبادل الغازات عبر السطح السنخي الشعيري.',
    ),
  ),
  (
    'pulm-vein',
    (
      'Which vessels return oxygen-rich blood from the lungs?',
      'أي أوعية تعيد الدم الغني بالأكسجين من الرئتين؟',
    ),
    ('Pulmonary veins', 'الأوردة الرئوية'),
    ('Pulmonary arteries', 'الشرايين الرئوية'),
    (
      'Pulmonary veins deliver blood to the left atrium.',
      'تنقل الأوردة الرئوية الدم إلى الأذين الأيسر.',
    ),
  ),
  (
    'mitral',
    (
      'Which valve comes next after the left atrium?',
      'أي صمام يلي الأذين الأيسر؟',
    ),
    ('Mitral', 'التاجي'),
    ('Aortic', 'الأبهري'),
    (
      'The mitral valve leads into the left ventricle.',
      'يؤدي الصمام التاجي إلى البطين الأيسر.',
    ),
  ),
  (
    'aortic',
    (
      'Which valve does left ventricular outflow cross?',
      'عبر أي صمام يقذف البطين الأيسر؟',
    ),
    ('Aortic', 'الأبهري'),
    ('Tricuspid', 'ثلاثي الشرفات'),
    (
      'Systemic outflow passes through the aortic valve.',
      'يمر الجريان الجهازي عبر الصمام الأبهري.',
    ),
  ),
  (
    'body',
    (
      'Why does blood lose oxygen in systemic capillaries?',
      'لماذا يفقد الدم الأكسجين في الشعيرات الجهازية؟',
    ),
    ('Oxygen moves into tissues', 'ينتقل الأكسجين إلى الأنسجة'),
    ('Oxygen enters the blood from tissues', 'يدخل الأكسجين الدم من الأنسجة'),
    (
      'Tissues receive oxygen and release carbon dioxide into the blood.',
      'تتلقى الأنسجة الأكسجين وتعطي الدم ثاني أكسيد الكربون.',
    ),
  ),
  (
    'direction',
    (
      'What makes a pulmonary artery an artery?',
      'لماذا يسمى الوعاء الرئوي شرياناً؟',
    ),
    ('It carries blood away from the heart', 'يحمل الدم بعيداً عن القلب'),
    ('It always carries oxygen-rich blood', 'يحمل دائماً دماً غنياً بالأكسجين'),
    (
      'Arteries are classified by direction relative to the heart.',
      'تصنف الشرايين حسب اتجاهها بالنسبة للقلب.',
    ),
  ),
  (
    'impaired',
    (
      'If lung gas exchange is impaired, what may happen to oxygen pickup?',
      'ماذا قد يحدث لاكتساب الأكسجين إذا ضعف تبادل الغازات؟',
    ),
    ('Less oxygen is picked up', 'يقل اكتساب الأكسجين'),
    ('More oxygen is picked up', 'يزداد اكتساب الأكسجين'),
    (
      'Impaired exchange can limit oxygen transfer from alveoli into blood.',
      'قد يحد ضعف التبادل من انتقال الأكسجين من الحويصلات إلى الدم.',
    ),
  ),
  (
    'stenosis',
    (
      'What happens at a narrowed aortic valve?',
      'ماذا يحدث عند تضيق الصمام الأبهري؟',
    ),
    (
      'Forward outflow meets greater resistance',
      'يواجه الجريان الأمامي مقاومة أكبر',
    ),
    ('Blood crosses more easily', 'يعبر الدم بسهولة أكبر'),
    (
      'A smaller opening increases resistance to ventricular outflow.',
      'تزيد الفتحة الأضيق مقاومة خروج الدم من البطين.',
    ),
  ),
  (
    'leak',
    (
      'Which way does mitral regurgitation flow during ventricular contraction?',
      'ما اتجاه القلس التاجي أثناء انقباض البطين؟',
    ),
    ('Left ventricle to left atrium', 'البطين الأيسر إلى الأذين الأيسر'),
    ('Left ventricle to pulmonary trunk', 'البطين الأيسر إلى الجذع الرئوي'),
    (
      'A reverse gradient drives blood through the incompletely closed mitral valve.',
      'يدفع فرق الضغط العكسي الدم عبر الصمام التاجي غير المغلق تماماً.',
    ),
  ),
];

class FlowReview extends StatefulWidget {
  const FlowReview({super.key});
  @override
  State<FlowReview> createState() => _FlowReviewState();
}

class _FlowReviewState extends State<FlowReview> {
  final session = ValveReviewSession({
    for (final q in _questions) q.$1: 'physiology',
  });
  final options = {
    for (final q in _questions)
      q.$1: [('physiology', q.$3), ('distractor', q.$4)]..shuffle(),
  };
  String? selected;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: _card(),
    ),
  );

  Widget _card() {
    if (session.finished) {
      return flowPanel([
        flowHeading(
          '${tr('النتيجة', 'Score')} ${session.score} / ${session.length}',
        ),
        Wrap(
          spacing: 20,
          runSpacing: 8,
          children: [
            Text(
              '${tr('صحيحة', 'Correct answers')} · ${session.score}',
              style: const TextStyle(color: Color(0xff59e29e)),
            ),
            Text(
              '${tr('غير صحيحة', 'Incorrect answers')} · ${session.length - session.score}',
              style: const TextStyle(color: Color(0xffff8585)),
            ),
          ],
        ),
        for (final id in session.missed)
          Text(flowText(_questions.firstWhere((q) => q.$1 == id).$5)),
        if (session.missed.isNotEmpty)
          FilledButton(
            onPressed: () => setState(() {
              session.retryMissed();
              selected = null;
            }),
            child: Text(tr('أعد الأسئلة الخاطئة', 'Retry Missed Questions')),
          ),
      ]);
    }
    final id = session.currentId!;
    final q = _questions.firstWhere((item) => item.$1 == id);
    final submitted = session.submittedAnswer != null;
    const green = Color(0xff59e29e), red = Color(0xffff8585);
    return flowPanel([
      flowHeading('${session.position + 1} / ${session.length}'),
      LinearProgressIndicator(
        value: (session.position + (submitted ? 1 : 0)) / session.length,
        color: pTeal,
      ),
      Text(
        flowText(q.$2),
        style: const TextStyle(fontSize: 19, color: Colors.white),
      ),
      for (final (option, label) in options[id]!)
        Semantics(
          selected: selected == option,
          child: OutlinedButton(
            key: ValueKey('flow-answer-$option'),
            onPressed: submitted
                ? null
                : () => setState(() => selected = option),
            style: OutlinedButton.styleFrom(
              side: BorderSide(
                color: submitted && option == 'physiology'
                    ? green
                    : selected == option
                    ? (submitted ? red : pTeal)
                    : pCardBorder,
              ),
              disabledForegroundColor: submitted && option == 'physiology'
                  ? green
                  : selected == option
                  ? red
                  : pMuted,
              padding: const EdgeInsets.all(14),
            ),
            child: Text(flowText(label)),
          ),
        ),
      if (!submitted)
        FilledButton(
          onPressed: selected == null
              ? null
              : () => setState(() => session.submit(id, selected!)),
          child: Text(tr('تحقق من الإجابة', 'Check Answer')),
        ),
      if (submitted) ...[
        Text(
          session.currentCorrect
              ? tr('صحيح', 'Correct')
              : tr('غير صحيح', 'Incorrect'),
          style: TextStyle(
            color: session.currentCorrect ? green : red,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(flowText(q.$5)),
        FilledButton(
          onPressed: () => setState(() {
            session.next(id);
            selected = null;
          }),
          child: Text(tr('السؤال التالي', 'Next Question')),
        ),
      ],
    ]);
  }
}

class FlowClinicalCases extends StatefulWidget {
  const FlowClinicalCases({super.key});
  @override
  State<FlowClinicalCases> createState() => _FlowClinicalCasesState();
}

class _FlowClinicalCasesState extends State<FlowClinicalCases> {
  int index = 0;
  bool? result;
  bool? prediction;
  bool compareNormal = false;
  @override
  Widget build(BuildContext context) {
    final q = _questions[9 + index];
    final titles = [
      tr('ضعف تبادل الغازات', 'Impaired lung exchange'),
      tr('تضيق الصمام الأبهري', 'Aortic stenosis'),
      tr('القلس التاجي', 'Mitral regurgitation'),
    ];
    return flowPanel([
      flowHeading(tr('حالات تعليمية', 'Clinical learning cases')),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final (i, title) in titles.indexed)
            ChoiceChip(
              label: Text(title),
              selected: index == i,
              onSelected: (_) => setState(() {
                index = i;
                result = prediction = null;
                compareNormal = false;
              }),
            ),
        ],
      ),
      Text(
        flowText(
          const [
            (
              'A lung condition limits transfer across the alveolar-capillary interface.',
              'حالة رئوية تحد من انتقال الغازات عبر السطح السنخي الشعيري.',
            ),
            (
              'The left ventricle ejects through a narrowed aortic valve.',
              'يقذف البطين الأيسر الدم عبر صمام أبهري متضيق.',
            ),
            (
              'The mitral valve fails to seal while the left ventricle contracts.',
              'لا يغلق الصمام التاجي تماماً أثناء انقباض البطين الأيسر.',
            ),
          ][index],
        ),
      ),
      Text(flowText(q.$2)),
      for (final (correct, label) in [(true, q.$3), (false, q.$4)])
        ChoiceChip(
          selected: prediction == correct,
          onSelected: result != null
              ? null
              : (_) => setState(() => prediction = correct),
          label: Text(flowText(label)),
        ),
      if (result == null)
        FilledButton(
          onPressed: prediction == null
              ? null
              : () => setState(() => result = prediction),
          child: Text(tr('أرسل التوقع', 'Submit prediction')),
        ),
      if (result != null) ...[
        FilterChip(
          label: Text(
            tr('قارن بالدورة الطبيعية', 'Compare with normal circulation'),
          ),
          selected: compareNormal,
          onSelected: (value) => setState(() => compareNormal = value),
        ),
        Text(
          result!
              ? tr('صحيح', 'Correct')
              : tr('راجع التوقع', 'Review your prediction'),
        ),
        if (index == 0)
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(Icons.air, color: pTeal, size: 27),
              Text(tr('الحويصلة الرئوية', 'Alveolus')),
              const Icon(Icons.arrow_forward, color: pTeal),
              Text(
                tr(
                  compareNormal
                      ? 'ينتقل الأكسجين إلى دم الشعيرات الرئوية'
                      : 'انتقال أكسجين أقل إلى الدم',
                  compareNormal
                      ? 'Oxygen moves into pulmonary capillary blood'
                      : 'Less oxygen transferred to blood',
                ),
              ),
            ],
          )
        else if (index == 1)
          ValvePressureVisualization(
            valve: LessonValve.aortic,
            flow: compareNormal ? ValveFlow.forward : ValveFlow.restricted,
            condition: compareNormal
                ? ValveCondition.normal
                : ValveCondition.stenosis,
          )
        else
          ValvePressureVisualization(
            valve: LessonValve.mitral,
            flow: compareNormal ? ValveFlow.none : ValveFlow.backward,
            condition: compareNormal
                ? ValveCondition.normal
                : ValveCondition.regurgitation,
          ),
        Text(flowText(q.$5)),
        Text(tr('تمثيل تعليمي نوعي.', 'Qualitative teaching example.')),
      ],
    ]);
  }
}
