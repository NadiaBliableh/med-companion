import 'package:flutter/material.dart';

import '../l10n/app_language.dart';

const _teal = Color(0xff58e1d5);
const _panel = Color(0xff10242c);
const _muted = Color(0xffa9bec5);

/// Compact lesson-specific visual teaching aids; diagrams are labeled schematics.
class CardiovascularVisualLab extends StatefulWidget {
  const CardiovascularVisualLab({super.key, required this.lessonId});
  final int lessonId;

  @override
  State<CardiovascularVisualLab> createState() =>
      _CardiovascularVisualLabState();
}

class _CardiovascularVisualLabState extends State<CardiovascularVisualLab> {
  int _selected = 0;
  bool get _en => isEnglish;
  String t(String ar, String en) => tr(ar, en);

  static const _valves = [
    ('Tricuspid', 'الصمام ثلاثي الشرفات', 'Right atrium → right ventricle'),
    ('Pulmonary', 'الصمام الرئوي', 'Right ventricle → pulmonary trunk'),
    ('Mitral', 'الصمام التاجي', 'Left atrium → left ventricle'),
    ('Aortic', 'الصمام الأبهري', 'Left ventricle → aorta'),
  ];
  static const _flow = [
    ('Body', 'الجسم'),
    ('Venae cavae', 'الوريدان الأجوفان'),
    ('Right atrium', 'الأذين الأيمن'),
    ('Right ventricle', 'البطين الأيمن'),
    ('Lungs', 'الرئتان'),
    ('Left atrium', 'الأذين الأيسر'),
    ('Left ventricle', 'البطين الأيسر'),
    ('Aorta', 'الأبهر'),
  ];
  static const _cycle = [
    ('Ventricular filling', 'امتلاء البطينين', 'AV open · semilunar closed'),
    ('Atrial systole', 'الانقباض الأذيني', 'AV open · final filling'),
    ('Isovolumetric contraction', 'الانقباض متساوي الحجم', 'All valves closed'),
    ('Ventricular ejection', 'قذف البطينين', 'Semilunar open · volume falls'),
    ('Isovolumetric relaxation', 'الارتخاء متساوي الحجم', 'All valves closed'),
  ];
  static const _conduction = [
    ('SA node', 'العقدة الجيبية الأذينية', 'P wave'),
    ('Atrial activation', 'تنشيط الأذينين', 'P wave'),
    ('AV node delay', 'تأخر العقدة الأذينية البطينية', 'PR segment'),
    ('Bundle of His', 'حزمة هِس', 'QRS begins'),
    ('Bundle branches', 'فرعا الحزمة', 'QRS complex'),
    ('Purkinje fibers', 'ألياف بوركنجي', 'Ventricular activation'),
  ];

  @override
  Widget build(BuildContext context) {
    final steps = switch (widget.lessonId) {
      2 => _valves.map((e) => (e.$1, e.$2, e.$3)).toList(),
      3 => _flow.map((e) => (e.$1, e.$2, '')).toList(),
      4 => _cycle.map((e) => (e.$1, e.$2, e.$3)).toList(),
      _ => _conduction.map((e) => (e.$1, e.$2, e.$3)).toList(),
    };
    final current = steps[_selected.clamp(0, steps.length - 1).toInt()];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t('مخطط تعليمي تفاعلي', 'Interactive teaching diagram'),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                t('اختر مرحلة لعرض مسارها وعلاقتها الوظيفية. هذا مخطط تعليمي وليس تصويراً سريرياً.',
                    'Select a stage to inspect its sequence and functional relationship. This is a teaching schematic, not clinical imaging.'),
                style: const TextStyle(color: _muted, height: 1.45),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _card(
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < steps.length; i++) ...[
                ChoiceChip(
                  selected: _selected == i,
                  label: Text(_en ? steps[i].$1 : steps[i].$2),
                  onSelected: (_) => setState(() => _selected = i),
                ),
                if (i < steps.length - 1)
                  const Icon(Icons.arrow_forward, color: _teal, size: 17),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_en ? current.$1 : current.$2,
                  style: const TextStyle(
                      color: _teal,
                      fontSize: 20,
                      fontWeight: FontWeight.w700)),
              if (current.$3.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(current.$3,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(color: Colors.white, height: 1.5)),
              ],
              if (widget.lessonId == 3) ...[
                const SizedBox(height: 10),
                Text(
                  _selected >= 4
                      ? t('الدم يصبح غنياً بالأكسجين في الرئتين، ثم يعود إلى القلب الأيسر.',
                          'Oxygenation increases across the lungs before blood returns to the left heart.')
                      : t('الدم في هذا الجزء من المسار قليل الأكسجين حتى يصل إلى الدوران الرئوي.',
                          'Blood remains oxygen-poor along this part of the route until pulmonary gas exchange.'),
                  style: const TextStyle(color: _muted, height: 1.45),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _card(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _panel,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xff28505a)),
    ),
    child: child,
  );
}

class _ReviewQuestion {
  const _ReviewQuestion(this.prompt, this.promptAr, this.options, this.optionsAr,
      this.answer, this.explanation, this.explanationAr);
  final String prompt, promptAr;
  final List<String> options, optionsAr;
  final int answer;
  final String explanation, explanationAr;
}

/// Independent retrieval practice with immediate, explanatory feedback.
class CardiovascularReviewPanel extends StatefulWidget {
  const CardiovascularReviewPanel({super.key, required this.lessonId});
  final int lessonId;

  @override
  State<CardiovascularReviewPanel> createState() =>
      _CardiovascularReviewPanelState();
}

class _CardiovascularReviewPanelState extends State<CardiovascularReviewPanel> {
  int _index = 0;
  int? _answer;
  bool get _en => isEnglish;
  String t(String ar, String en) => tr(ar, en);

  List<_ReviewQuestion> get _questions => switch (widget.lessonId) {
    2 => const [
      _ReviewQuestion('During ventricular ejection, which pressure relationship opens the aortic valve?', 'أثناء قذف البطين، أي علاقة ضغط تفتح الصمام الأبهري؟', ['Aortic pressure exceeds LV pressure', 'LV pressure exceeds aortic pressure', 'Atrial pressure exceeds LV pressure'], ['ضغط الأبهر أعلى من البطين الأيسر', 'ضغط البطين الأيسر أعلى من الأبهر', 'ضغط الأذين أعلى من البطين الأيسر'], 1, 'Forward flow begins when left ventricular pressure exceeds aortic pressure; the valve closes when the gradient reverses.', 'يبدأ التدفق الأمامي عندما يتجاوز ضغط البطين الأيسر ضغط الأبهر؛ ويغلق الصمام عندما ينعكس فرق الضغط.'),
      _ReviewQuestion('Which valve prevents backflow from the right ventricle toward the right atrium?', 'أي صمام يمنع رجوع الدم من البطين الأيمن إلى الأذين الأيمن؟', ['Mitral', 'Pulmonary', 'Tricuspid'], ['التاجي', 'الرئوي', 'ثلاثي الشرفات'], 2, 'The tricuspid valve is the right atrioventricular valve.', 'الصمام ثلاثي الشرفات هو الصمام الأذيني البطيني الأيمن.'),
    ],
    3 => const [
      _ReviewQuestion('Order the route immediately after the right ventricle.', 'رتّب المسار مباشرة بعد البطين الأيمن.', ['Pulmonary trunk → lungs → pulmonary veins', 'Aorta → body → venae cavae', 'Pulmonary veins → lungs → pulmonary trunk'], ['الجذع الرئوي ← الرئتان ← الأوردة الرئوية', 'الأبهر ← الجسم ← الوريدان الأجوفان', 'الأوردة الرئوية ← الرئتان ← الجذع الرئوي'], 0, 'The right ventricle ejects through the pulmonary valve into the pulmonary trunk; blood returns from the lungs through pulmonary veins.', 'يقذف البطين الأيمن الدم عبر الصمام الرئوي إلى الجذع الرئوي؛ ويعود الدم من الرئتين عبر الأوردة الرئوية.'),
      _ReviewQuestion('Where does blood gain oxygen in the normal postnatal circuit?', 'أين يكتسب الدم الأكسجين في الدورة الطبيعية بعد الولادة؟', ['Systemic arteries', 'Pulmonary capillaries', 'Right atrium'], ['الشرايين الجهازية', 'الشعيرات الرئوية', 'الأذين الأيمن'], 1, 'Gas exchange occurs across pulmonary capillaries in the lungs.', 'يحدث تبادل الغازات عبر الشعيرات الرئوية في الرئتين.'),
    ],
    4 => const [
      _ReviewQuestion('What happens to valve state during isovolumetric contraction?', 'ماذا يحدث لحالة الصمامات أثناء الانقباض متساوي الحجم؟', ['All four valves are closed', 'AV valves are open', 'Semilunar valves are open'], ['تكون الصمامات الأربعة مغلقة', 'تكون الصمامات الأذينية البطينية مفتوحة', 'تكون الصمامات الهلالية مفتوحة'], 0, 'Ventricular pressure rises while all valves are closed, so volume remains essentially constant before ejection.', 'يرتفع ضغط البطينين مع إغلاق جميع الصمامات، لذلك يبقى الحجم ثابتاً تقريباً قبل القذف.'),
      _ReviewQuestion('How is stroke volume estimated from EDV and ESV?', 'كيف يقدّر حجم الضربة من EDV وESV؟', ['ESV − EDV', 'EDV − ESV', 'EDV × heart rate'], ['ESV − EDV', 'EDV − ESV', 'EDV × معدل القلب'], 1, 'Stroke volume is the end-diastolic volume minus the end-systolic volume.', 'حجم الضربة هو حجم نهاية الانبساط ناقص حجم نهاية الانقباض.'),
    ],
    _ => const [
      _ReviewQuestion('Which ECG wave is associated with atrial depolarization?', 'أي موجة في تخطيط القلب ترتبط بإزالة استقطاب الأذينين؟', ['P wave', 'QRS complex', 'T wave'], ['موجة P', 'مركب QRS', 'موجة T'], 0, 'The P wave represents atrial depolarization; the QRS complex represents ventricular depolarization.', 'تمثل موجة P إزالة استقطاب الأذينين؛ ويمثل مركب QRS إزالة استقطاب البطينين.'),
      _ReviewQuestion('Why is conduction briefly delayed at the AV node?', 'لماذا يتأخر التوصيل لفترة وجيزة في العقدة الأذينية البطينية؟', ['To allow ventricular filling after atrial contraction', 'To prevent the SA node from firing', 'To create the T wave'], ['للسماح بامتلاء البطينين بعد انقباض الأذينين', 'لمنع العقدة الجيبية من إطلاق النبضات', 'لإنشاء موجة T'], 0, 'The AV nodal delay allows atrial contraction to contribute to ventricular filling before ventricular activation.', 'يسمح تأخر العقدة الأذينية البطينية بانقباض الأذينين والمساهمة في امتلاء البطينين قبل تنشيطهما.'),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final question = _questions[_index];
    final isCorrect = _answer == question.answer;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xff28505a)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(t('مراجعة واسترجاع', 'Review and retrieval practice'),
              style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('${_index + 1} / ${_questions.length}', style: const TextStyle(color: _teal)),
          const SizedBox(height: 10),
          Text(_en ? question.prompt : question.promptAr,
              style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.4)),
          const SizedBox(height: 12),
          for (var i = 0; i < question.options.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                onPressed: _answer == null ? () => setState(() => _answer = i) : null,
                style: OutlinedButton.styleFrom(
                  alignment: AlignmentDirectional.centerStart,
                  foregroundColor: Colors.white,
                  side: BorderSide(color: _answer == i ? _teal : const Color(0xff35555d)),
                  padding: const EdgeInsets.all(12),
                ),
                child: Text(_en ? question.options[i] : question.optionsAr[i]),
              ),
            ),
          if (_answer != null) ...[
            const SizedBox(height: 5),
            Text(
              '${isCorrect ? t('إجابة صحيحة', 'Correct') : t('راجع الإجابة', 'Review the answer')}. ${_en ? question.explanation : question.explanationAr}',
              style: TextStyle(color: isCorrect ? _teal : const Color(0xffffbd75), height: 1.45),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton.icon(
                onPressed: () => setState(() {
                  _index = (_index + 1) % _questions.length;
                  _answer = null;
                }),
                icon: const Icon(Icons.arrow_forward),
                label: Text(t('السؤال التالي', 'Next question')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
