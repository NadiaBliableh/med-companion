import 'package:flutter/material.dart';

import '../profile/profile_theme.dart';
import 'anatomy/valve_review_session.dart';
import 'circulation_lesson_lab.dart';

typedef HeartQuestion = (
  String id,
  String prompt,
  List<String> options,
  String explanation,
);

const chamberQuestions = <HeartQuestion>[
  (
    'ra-return',
    'Which chamber receives systemic venous return?',
    ['Right atrium', 'Right ventricle', 'Left atrium'],
    'The superior and inferior venae cavae empty into the right atrium.',
  ),
  (
    'rv-pump',
    'Which chamber ejects blood toward the lungs?',
    ['Right ventricle', 'Left ventricle', 'Right atrium'],
    'The right ventricle ejects into the pulmonary trunk.',
  ),
  (
    'la-return',
    'Which chamber receives blood returning from the lungs?',
    ['Left atrium', 'Right atrium', 'Left ventricle'],
    'Pulmonary veins deliver oxygen-rich blood to the left atrium.',
  ),
  (
    'lv-pump',
    'Which chamber supplies the systemic circulation?',
    ['Left ventricle', 'Right ventricle', 'Left atrium'],
    'The left ventricle sends blood through the aorta to systemic arteries.',
  ),
  (
    'right-inlet',
    'What connects the right atrium to the right ventricle?',
    ['Tricuspid valve', 'Mitral valve', 'Pulmonary valve'],
    'The tricuspid valve is the right atrioventricular valve.',
  ),
  (
    'left-inlet',
    'What connects the left atrium to the left ventricle?',
    ['Mitral valve', 'Aortic valve', 'Tricuspid valve'],
    'The mitral valve is the left atrioventricular valve.',
  ),
  (
    'oxygen',
    'How does blood entering the left atrium compare with systemic venous blood?',
    [
      'It is richer in oxygen',
      'It is poorer in oxygen',
      'It contains no oxygen',
    ],
    'Gas exchange in the lungs raises the oxygen content of pulmonary venous blood.',
  ),
  (
    'thickness',
    'Why is the left ventricular wall thicker?',
    [
      'It generates higher pressure for systemic flow',
      'It pumps directly into the lungs',
      'It receives blood directly from the venae cavae',
    ],
    'Systemic circulation requires a greater pressure rise than pulmonary circulation.',
  ),
  (
    'septum',
    'What normally separates the two ventricular cavities?',
    ['Interventricular septum', 'Mitral valve', 'Left atrial wall'],
    'The interventricular septum is the wall between the ventricles.',
  ),
  (
    'path',
    'A blood cell leaves the right ventricle. Where does it pass before entering the left atrium?',
    [
      'Pulmonary circulation',
      'Systemic circulation',
      'Left ventricular cavity',
    ],
    'Blood crosses the lungs before returning through the pulmonary veins.',
  ),
  (
    'direct',
    'Which vessel receives blood directly from the left ventricle?',
    ['Aorta', 'Pulmonary trunk', 'Inferior vena cava'],
    'The aortic valve opens into the aorta.',
  ),
  (
    'pressure',
    'A chamber just received blood through the mitral valve. Where can that chamber send it next?',
    ['Into the aorta', 'Into the pulmonary trunk', 'Into the vena cava'],
    'Blood crossing the mitral valve enters the left ventricle, which ejects into the aorta.',
  ),
];

const cycleQuestions = <HeartQuestion>[
  (
    'phase',
    'Which phase follows ventricular ejection?',
    ['Isovolumetric relaxation', 'Atrial systole', 'Isovolumetric contraction'],
    'Outflow valves close while ventricular pressure falls, before filling resumes.',
  ),
  (
    'active',
    'Which chambers actively contract to complete ventricular filling?',
    ['Both atria', 'Both ventricles', 'Only the left ventricle'],
    'Atrial systole supplies the final portion of ventricular filling.',
  ),
  (
    'inlets',
    'Which valves are open during passive ventricular filling?',
    ['Mitral and tricuspid', 'Aortic and pulmonary', 'All four valves'],
    'Atrial pressure exceeds ventricular pressure and opens the AV valves.',
  ),
  (
    'outlets',
    'Which valves are open during ventricular ejection?',
    ['Aortic and pulmonary', 'Mitral and tricuspid', 'All four valves'],
    'Ventricular pressure exceeds pressure in the respective outflow arteries.',
  ),
  (
    'gradient',
    'What opens the aortic valve?',
    [
      'LV pressure exceeds aortic pressure',
      'Aortic pressure exceeds LV pressure',
      'Left atrial pressure exceeds LV pressure',
    ],
    'A forward pressure gradient pushes the leaflets open.',
  ),
  (
    'iso-high',
    'When is ventricular volume constant at EDV?',
    [
      'Isovolumetric contraction',
      'Ventricular ejection',
      'Isovolumetric relaxation',
    ],
    'The ventricle has filled, but both inlet and outlet are closed.',
  ),
  (
    'iso-low',
    'When is ventricular volume constant at ESV?',
    ['Isovolumetric relaxation', 'Atrial systole', 'Isovolumetric contraction'],
    'Ejection has ended and the inlet has yet to open.',
  ),
  (
    'volume',
    'What happens to LV volume during ejection?',
    ['It decreases', 'It increases', 'It stays at EDV'],
    'Blood leaves the ventricle through the open aortic valve.',
  ),
  (
    'ecg',
    'What does the QRS complex represent?',
    [
      'Ventricular depolarization',
      'Atrial depolarization',
      'Ventricular repolarization',
    ],
    'Ventricular depolarization precedes the mechanical rise in pressure.',
  ),
  (
    's1',
    'Which event is associated with S1?',
    ['AV valve closure', 'Semilunar valve closure', 'Semilunar valve opening'],
    'AV valve closure occurs near the onset of ventricular systole.',
  ),
  (
    's2',
    'Which event is associated with S2?',
    ['Semilunar valve closure', 'AV valve closure', 'AV valve opening'],
    'Semilunar valve closure marks the transition from ejection to relaxation.',
  ),
  // needs_review: cardiac_review_exercises (see simulations/number_review.dart)
  (
    'sv',
    'EDV is 120 mL and ESV is 50 mL. What is stroke volume?',
    ['70 mL', '50 mL', '170 mL'],
    'Subtract ESV from EDV to obtain 70 mL per beat.',
  ),
  (
    'co',
    'Heart rate is 80 bpm and stroke volume is 75 mL. What is output?',
    ['6.0 L/min', '0.6 L/min', '8.0 L/min'],
    '80 × 75 = 6000 mL/min, or 6.0 L/min.',
  ),
  (
    'ef',
    'EDV is 150 mL and stroke volume is 90 mL. What is ejection fraction?',
    ['60%', '40%', '90%'],
    'Divide stroke volume by EDV and multiply by 100.',
  ),
  (
    'tachy',
    'Why can a very fast rate limit ventricular filling?',
    [
      'Diastolic filling time shortens',
      'Each cycle becomes longer',
      'The AV valves remain open in ejection',
    ],
    'A shorter diastolic interval can limit filling, so stroke volume need not stay fixed.',
  ),
];

class CardiacReview extends StatefulWidget {
  const CardiacReview({
    super.key,
    required this.questions,
    this.title = 'Review',
  });
  final List<HeartQuestion> questions;
  final String title;

  @override
  State<CardiacReview> createState() => _CardiacReviewState();
}

class _CardiacReviewState extends State<CardiacReview> {
  late final session = ValveReviewSession({
    for (final question in widget.questions) question.$1: '${question.$1}-0',
  });
  late final order = {
    for (final question in widget.questions)
      question.$1: List.generate(question.$3.length, (i) => i)..shuffle(),
  };
  String? selected;

  HeartQuestion question(String id) =>
      widget.questions.firstWhere((item) => item.$1 == id);

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: session.finished ? _results() : _question(),
    ),
  );

  Widget _results() => flowPanel([
    flowHeading('Score ${session.score} / ${session.length}'),
    Wrap(
      spacing: 24,
      runSpacing: 8,
      children: [
        Text('Correct answers · ${session.score}'),
        Text('Incorrect answers · ${session.length - session.score}'),
      ],
    ),
    for (final id in session.missed)
      ExpansionTile(
        title: Text(question(id).$2),
        children: [Text(question(id).$4)],
      ),
    if (session.missed.isNotEmpty)
      FilledButton(
        onPressed: () => setState(() {
          session.retryMissed();
          selected = null;
        }),
        child: const Text('Retry Missed Questions'),
      ),
  ]);

  Widget _question() {
    final id = session.currentId!;
    final item = question(id);
    final checked = session.submittedAnswer != null;
    const green = Color(0xff59e29e), red = Color(0xffff8585);
    return flowPanel([
      flowHeading(
        '${widget.title} · ${session.position + 1} / ${session.length}',
      ),
      LinearProgressIndicator(
        value: (session.position + (checked ? 1 : 0)) / session.length,
        color: pTeal,
      ),
      Text(item.$2, style: const TextStyle(fontSize: 18)),
      for (final index in order[id]!)
        Semantics(
          selected: selected == '$id-$index',
          child: OutlinedButton(
            key: ValueKey('$id-$index'),
            style: OutlinedButton.styleFrom(
              side: BorderSide(
                color: checked && index == 0
                    ? green
                    : selected == '$id-$index'
                    ? (checked ? red : pTeal)
                    : pCardBorder,
              ),
              disabledForegroundColor: index == 0
                  ? green
                  : selected == '$id-$index'
                  ? red
                  : pMuted,
            ),
            onPressed: checked
                ? null
                : () => setState(() => selected = '$id-$index'),
            child: Text(item.$3[index]),
          ),
        ),
      if (!checked)
        FilledButton(
          onPressed: selected == null
              ? null
              : () => setState(() => session.submit(id, selected!)),
          child: const Text('Check Answer'),
        )
      else ...[
        Semantics(
          liveRegion: true,
          child: Text(
            session.currentCorrect ? 'Correct' : 'Incorrect',
            style: TextStyle(color: session.currentCorrect ? green : red),
          ),
        ),
        Text(item.$4),
        FilledButton(
          onPressed: () => setState(() {
            session.next(id);
            selected = null;
          }),
          child: Text(
            session.position + 1 == session.length
                ? 'See Results'
                : 'Next Question',
          ),
        ),
      ],
    ]);
  }
}
