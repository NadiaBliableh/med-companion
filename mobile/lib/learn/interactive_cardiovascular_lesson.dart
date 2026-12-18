import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_language.dart';
import 'anatomy/interactive_heart_view.dart';
import 'simulations/valve_pressure_model.dart';
import 'simulations/simulation_lab_view.dart';

/// Shared interactive content for the cardiovascular lessons after Heart Chambers.
/// State is intentionally local to the screen; no progress or score is recorded.
class InteractiveCardiovascularLesson extends StatefulWidget {
  const InteractiveCardiovascularLesson({
    super.key,
    required this.lessonId,
    required this.title,
  });
  final int lessonId;
  final String title;

  @override
  State<InteractiveCardiovascularLesson> createState() =>
      _InteractiveCardiovascularLessonState();
}

class _CardioStep {
  const _CardioStep(
    this.en,
    this.ar,
    this.bodyEn,
    this.bodyAr,
    this.keyEn,
    this.keyAr,
  );
  final String en, ar, bodyEn, bodyAr, keyEn, keyAr;
}

class _Recall {
  const _Recall(this.en, this.ar, this.answerEn, this.answerAr);
  final String en, ar, answerEn, answerAr;
}

class _InteractiveCardiovascularLessonState
    extends State<InteractiveCardiovascularLesson> {
  static const _bg = Color(0xff071116),
      _panel = Color(0xff10242c),
      _accent = Color(0xff58e1d5),
      _border = Color(0xff28505a);
  int _step = 0;
  int _tab = 0;
  final Set<int> _revealed = {};
  bool _sourcesOpen = false;
  // needs_review: slider_ranges (see simulations/number_review.dart)
  double _upstreamPressure = 90;
  double _downstreamPressure = 80;
  bool get _en => isEnglish;
  String _t(String ar, String en) => tr(ar, en);

  List<_CardioStep> get _steps => switch (widget.lessonId) {
    2 => const [
      _CardioStep(
        'Tricuspid valve',
        'الصمام ثلاثي الشرفات',
        'Between the right atrium and right ventricle. It permits forward flow into the ventricle and limits backward flow during contraction.',
        'بين الأذين الأيمن والبطين الأيمن. يسمح بالتدفق إلى البطين ويحد من رجوع الدم أثناء الانقباض.',
        'Right atrioventricular valve.',
        'الصمام الأذيني البطيني الأيمن.',
      ),
      _CardioStep(
        'Pulmonary valve',
        'الصمام الرئوي',
        'A semilunar valve between the right ventricle and pulmonary trunk. It opens during ejection toward the lungs.',
        'صمام هلالي بين البطين الأيمن والجذع الرئوي. يفتح أثناء قذف الدم باتجاه الرئتين.',
        'Carries RV output toward the lungs.',
        'يمرر نتاج البطين الأيمن باتجاه الرئتين.',
      ),
      _CardioStep(
        'Mitral valve',
        'الصمام التاجي',
        'Between the left atrium and left ventricle. It permits ventricular filling and limits backward flow during contraction.',
        'بين الأذين الأيسر والبطين الأيسر. يسمح بامتلاء البطين ويحد من رجوع الدم أثناء الانقباض.',
        'Also called the bicuspid valve.',
        'يسمى أيضاً الصمام ثنائي الشرفات.',
      ),
      _CardioStep(
        'Aortic valve',
        'الصمام الأبهري',
        'A semilunar valve between the left ventricle and aorta. It opens during systemic ejection.',
        'صمام هلالي بين البطين الأيسر والأبهر. يفتح أثناء القذف إلى الدورة الجهازية.',
        'Carries LV output into the aorta.',
        'يمرر نتاج البطين الأيسر إلى الأبهر.',
      ),
      _CardioStep(
        'Great vessels',
        'الأوعية الكبرى',
        'The venae cavae return oxygen-poor blood. Pulmonary arteries carry it to the lungs; pulmonary veins return oxygen-rich blood. The aorta distributes it to the body.',
        'يعيد الوريدان الأجوفان الدم قليل الأكسجين. تنقله الشرايين الرئوية للرئتين وتعيد الأوردة الرئوية الدم الغني بالأكسجين، ثم يوزعه الأبهر إلى الجسم.',
        'Pulmonary arteries are oxygen-poor; pulmonary veins are oxygen-rich in normal postnatal circulation.',
        'الشرايين الرئوية قليلة الأكسجين والأوردة الرئوية غنية به في الدوران الطبيعي بعد الولادة.',
      ),
    ],
    3 => const [
      _CardioStep(
        'Body tissues',
        'أنسجة الجسم',
        'Tissues use oxygen and nutrients. Venous return carries oxygen-poor blood back toward the heart.',
        'تستهلك الأنسجة الأكسجين والمغذيات، ويعيد الدم الوريدي قليل الأكسجين باتجاه القلب.',
        'Systemic circulation returns blood to the right heart.',
        'تعيد الدورة الجهازية الدم إلى القلب الأيمن.',
      ),
      _CardioStep(
        'Venae cavae',
        'الوريدان الأجوفان',
        'The superior and inferior venae cavae deliver systemic venous blood into the right atrium.',
        'ينقل الوريدان الأجوفان العلوي والسفلي الدم الوريدي من الجسم إلى الأذين الأيمن.',
        'Veins return blood to the heart.',
        'تعيد الأوردة الدم إلى القلب.',
      ),
      _CardioStep(
        'Right atrium',
        'الأذين الأيمن',
        'Receives venous return and passes blood through the tricuspid valve to the right ventricle.',
        'يستقبل الدم الوريدي ويمرره عبر الصمام ثلاثي الشرفات إلى البطين الأيمن.',
        'The coronary sinus also drains into this chamber.',
        'يفرغ الجيب التاجي أيضاً في هذه الحجرة.',
      ),
      _CardioStep(
        'Tricuspid valve',
        'الصمام ثلاثي الشرفات',
        'Blood crosses the right atrioventricular valve into the right ventricle.',
        'يعبر الدم الصمام الأذيني البطيني الأيمن إلى البطين الأيمن.',
        'One-way flow follows pressure gradients.',
        'يتبع التدفق أحادي الاتجاه فروق الضغط.',
      ),
      _CardioStep(
        'Right ventricle',
        'البطين الأيمن',
        'The right ventricle pumps oxygen-poor blood toward the lungs.',
        'يضخ البطين الأيمن الدم قليل الأكسجين باتجاه الرئتين.',
        'It is the pump of pulmonary circulation.',
        'هو مضخة الدورة الرئوية.',
      ),
      _CardioStep(
        'Pulmonary valve',
        'الصمام الرئوي',
        'Blood passes through this semilunar valve into the pulmonary trunk.',
        'يمر الدم عبر هذا الصمام الهلالي إلى الجذع الرئوي.',
        'Opens when ventricular pressure exceeds arterial pressure.',
        'يفتح عندما يتجاوز ضغط البطين ضغط الشريان.',
      ),
      _CardioStep(
        'Pulmonary arteries',
        'الشرايين الرئوية',
        'The pulmonary trunk divides into arteries that carry oxygen-poor blood to the lungs.',
        'ينقسم الجذع الرئوي إلى شرايين تنقل الدم قليل الأكسجين إلى الرئتين.',
        'Arteries are defined by flow away from the heart.',
        'تُعرّف الشرايين باتجاه جريان الدم بعيداً عن القلب.',
      ),
      _CardioStep(
        'Lungs',
        'الرئتان',
        'Gas exchange adds oxygen to blood and removes carbon dioxide in pulmonary capillaries.',
        'تضيف مبادلة الغازات الأكسجين إلى الدم وتزيل ثاني أكسيد الكربون في الشعيرات الرئوية.',
        'Blood becomes oxygen-rich in the lungs.',
        'يصبح الدم غنياً بالأكسجين في الرئتين.',
      ),
      _CardioStep(
        'Pulmonary veins',
        'الأوردة الرئوية',
        'Pulmonary veins return oxygen-rich blood from the lungs to the left atrium.',
        'تعيد الأوردة الرئوية الدم الغني بالأكسجين من الرئتين إلى الأذين الأيسر.',
        'Veins are defined by flow toward the heart.',
        'تُعرّف الأوردة باتجاه جريان الدم نحو القلب.',
      ),
      _CardioStep(
        'Left atrium',
        'الأذين الأيسر',
        'Receives pulmonary venous blood and passes it through the mitral valve to the left ventricle.',
        'يستقبل الدم الوريدي الرئوي ويمرره عبر الصمام التاجي إلى البطين الأيسر.',
        'Receives blood from the lungs.',
        'يستقبل الدم من الرئتين.',
      ),
      _CardioStep(
        'Mitral valve',
        'الصمام التاجي',
        'Blood crosses the left atrioventricular valve into the left ventricle.',
        'يعبر الدم الصمام الأذيني البطيني الأيسر إلى البطين الأيسر.',
        'Also called the bicuspid valve.',
        'يسمى أيضاً الصمام ثنائي الشرفات.',
      ),
      _CardioStep(
        'Left ventricle',
        'البطين الأيسر',
        'The left ventricle pumps oxygen-rich blood into the systemic circulation.',
        'يضخ البطين الأيسر الدم الغني بالأكسجين إلى الدورة الجهازية.',
        'Its thicker wall generates higher systemic pressure.',
        'يولد جداره الأثخن ضغطاً جهازياً أعلى.',
      ),
      _CardioStep(
        'Aortic valve',
        'الصمام الأبهري',
        'Blood crosses the aortic semilunar valve into the aorta.',
        'يعبر الدم الصمام الأبهري الهلالي إلى الأبهر.',
        'Opens during ventricular ejection.',
        'يفتح أثناء قذف البطين.',
      ),
      _CardioStep(
        'Aorta',
        'الأبهر',
        'The aorta distributes oxygen-rich blood from the left ventricle to body tissues.',
        'يوزع الأبهر الدم الغني بالأكسجين من البطين الأيسر إلى أنسجة الجسم.',
        'The largest systemic artery.',
        'أكبر شريان في الدورة الجهازية.',
      ),
    ],
    4 => const [
      _CardioStep(
        'Ventricular filling',
        'امتلاء البطينين',
        'Ventricles are relaxed. AV valves are open, semilunar valves are closed, and blood flows into the ventricles.',
        'البطينان مرتخيان. الصمامات الأذينية البطينية مفتوحة والهلالية مغلقة ويتدفق الدم إلى البطينين.',
        'Most filling is passive.',
        'معظم الامتلاء سلبي.',
      ),
      _CardioStep(
        'Atrial systole',
        'انقباض الأذينين',
        'Atrial contraction tops up ventricular filling. AV valves stay open; semilunar valves stay closed.',
        'يكمل انقباض الأذينين امتلاء البطينين. تبقى الصمامات الأذينية البطينية مفتوحة والهلالية مغلقة.',
        'Atrial systole occurs near the end of ventricular diastole.',
        'يحدث انقباض الأذينين قرب نهاية انبساط البطينين.',
      ),
      _CardioStep(
        'Isovolumetric ventricular contraction',
        'الانقباض البطيني متساوي الحجم',
        'Ventricles contract after AV valve closure. All valves are closed while pressure rises and volume remains momentarily constant.',
        'ينقبض البطينان بعد إغلاق الصمامات الأذينية البطينية. تكون جميع الصمامات مغلقة ويرتفع الضغط بينما يبقى الحجم ثابتاً مؤقتاً.',
        'Pressure rises before ejection begins.',
        'يرتفع الضغط قبل بدء القذف.',
      ),
      _CardioStep(
        'Ventricular ejection',
        'قذف البطينين',
        'When ventricular pressure exceeds arterial pressure, semilunar valves open and blood is ejected. AV valves remain closed.',
        'عندما يتجاوز ضغط البطينين ضغط الشرايين تفتح الصمامات الهلالية ويقذف الدم. تبقى الصمامات الأذينية البطينية مغلقة.',
        'Pulmonary and aortic valves are open.',
        'الصمامان الرئوي والأبهري مفتوحان.',
      ),
      _CardioStep(
        'Isovolumetric ventricular relaxation',
        'الارتخاء البطيني متساوي الحجم',
        'Ventricles relax after semilunar valve closure. All valves are briefly closed until ventricular pressure falls below atrial pressure.',
        'يرتخي البطينان بعد إغلاق الصمامات الهلالية. تغلق جميع الصمامات مؤقتاً حتى ينخفض ضغط البطين عن ضغط الأذين.',
        'S2 is associated with semilunar valve closure.',
        'يرتبط الصوت S2 بإغلاق الصمامات الهلالية.',
      ),
    ],
    _ => const [
      _CardioStep(
        'SA node',
        'العقدة الجيبية SA',
        'The sinoatrial node in the right atrium normally initiates the heartbeat and sets the pace.',
        'تبدأ العقدة الجيبية الأذينية في الأذين الأيمن النبضة عادةً وتحدد إيقاعها.',
        'Normal primary pacemaker.',
        'منظم النبض الأساسي الطبيعي.',
      ),
      _CardioStep(
        'Atrial conduction',
        'التوصيل الأذيني',
        'The impulse spreads through atrial myocardium, producing atrial depolarization and coordinated contraction.',
        'تنتشر النبضة عبر عضلة الأذينين مسببة إزالة الاستقطاب والانقباض المنسق.',
        'P wave corresponds to atrial depolarization.',
        'تمثل موجة P إزالة استقطاب الأذينين.',
      ),
      _CardioStep(
        'AV node',
        'العقدة الأذينية البطينية AV',
        'The AV node delays conduction briefly so atrial contraction can contribute to ventricular filling.',
        'تؤخر العقدة AV التوصيل لفترة وجيزة لتساهم تقلصات الأذينين في ملء البطينين.',
        'The delay supports sequential filling and contraction.',
        'يدعم التأخير الامتلاء والانقباض المتتابعين.',
      ),
      _CardioStep(
        'Bundle of His',
        'حزمة هِس',
        'The atrioventricular bundle carries the impulse from the AV node into the interventricular septum.',
        'تنقل الحزمة الأذينية البطينية النبضة من العقدة AV إلى الحاجز بين البطينين.',
        'The normal electrical bridge through the fibrous skeleton.',
        'الممر الكهربائي الطبيعي عبر الهيكل الليفي.',
      ),
      _CardioStep(
        'Right and left bundle branches',
        'فرعا الحزمة الأيمن والأيسر',
        'Bundle branches conduct the impulse through the septum toward the apex.',
        'يوصل فرعا الحزمة النبضة عبر الحاجز باتجاه قمة القلب.',
        'They distribute activation to both ventricles.',
        'يوزعان التنشيط على البطينين.',
      ),
      _CardioStep(
        'Purkinje fibers',
        'ألياف بوركنجي',
        'Purkinje fibers rapidly distribute activation through ventricular myocardium.',
        'توزع ألياف بوركنجي التنشيط سريعاً عبر عضلة البطينين.',
        'Supports coordinated ventricular depolarization.',
        'تدعم إزالة استقطاب البطينين بصورة منسقة.',
      ),
      _CardioStep(
        'Ventricular activation',
        'تنشيط البطينين',
        'Coordinated ventricular depolarization produces contraction. On a schematic ECG, QRS represents ventricular depolarization and T ventricular repolarization.',
        'تسبب إزالة استقطاب البطينين المنسقة انقباضهما. في تخطيط ECG تخطيطي تمثل QRS إزالة استقطاب البطينين وT إعادة استقطابهما.',
        'ECG descriptions here are educational, not diagnostic.',
        'شرح ECG هنا تعليمي وليس تشخيصياً.',
      ),
    ],
  };

  List<_Recall> get _questions => switch (widget.lessonId) {
    2 => const [
      _Recall(
        'Which valve separates the left atrium and left ventricle?',
        'ما الصمام الذي يفصل الأذين الأيسر عن البطين الأيسر؟',
        'The mitral (bicuspid) valve.',
        'الصمام التاجي (ثنائي الشرفات).',
      ),
      _Recall(
        'What is the pulmonary valve’s role?',
        'ما وظيفة الصمام الرئوي؟',
        'It permits ejection from the right ventricle into the pulmonary trunk and limits backflow.',
        'يسمح بالقذف من البطين الأيمن إلى الجذع الرئوي ويحد من رجوع الدم.',
      ),
      _Recall(
        'Why do valves support one-way flow?',
        'كيف تدعم الصمامات التدفق أحادي الاتجاه؟',
        'Pressure differences open and close the valves; closure limits backward flow.',
        'تفتح فروق الضغط الصمامات وتغلقها؛ ويحد الإغلاق من رجوع الدم.',
      ),
    ],
    3 => const [
      _Recall(
        'Which chamber pumps blood toward the lungs?',
        'أي حجرة تضخ الدم نحو الرئتين؟',
        'The right ventricle.',
        'البطين الأيمن.',
      ),
      _Recall(
        'Where does blood become oxygenated?',
        'أين يصبح الدم غنياً بالأكسجين؟',
        'Across pulmonary capillaries in the lungs.',
        'عبر الشعيرات الرئوية في الرئتين.',
      ),
      _Recall(
        'Which vessel carries blood from the left ventricle toward the body?',
        'ما الوعاء الذي ينقل الدم من البطين الأيسر إلى الجسم؟',
        'The aorta.',
        'الأبهر.',
      ),
    ],
    4 => const [
      _Recall(
        'Why does ventricular pressure rise during isovolumetric contraction?',
        'لماذا يرتفع ضغط البطين أثناء الانقباض متساوي الحجم؟',
        'The contracting ventricles are closed by all valves, so pressure rises before ejection.',
        'تكون جميع الصمامات مغلقة أثناء انقباض البطينين، فيرتفع الضغط قبل القذف.',
      ),
      _Recall(
        'Which valves are open during ventricular ejection?',
        'ما الصمامات المفتوحة أثناء قذف البطينين؟',
        'The pulmonary and aortic semilunar valves.',
        'الصمامان الهلاليان الرئوي والأبهري.',
      ),
      _Recall(
        'What causes S1 and S2?',
        'ما سبب الصوتين S1 وS2؟',
        'S1 is associated with AV valve closure; S2 with semilunar valve closure.',
        'يرتبط S1 بإغلاق الصمامات الأذينية البطينية وS2 بإغلاق الصمامات الهلالية.',
      ),
    ],
    _ => const [
      _Recall(
        'Why is the SA node called the natural pacemaker?',
        'لماذا تسمى العقدة SA منظم النبض الطبيعي؟',
        'It normally initiates spontaneous impulses that set the heart rhythm.',
        'تبدأ عادةً النبضات التلقائية التي تحدد إيقاع القلب.',
      ),
      _Recall(
        'Why is conduction delayed at the AV node?',
        'لماذا يتأخر التوصيل عند العقدة AV؟',
        'The delay allows atrial contraction to contribute to ventricular filling.',
        'يتيح التأخير لانقباض الأذينين المساهمة في ملء البطينين.',
      ),
      _Recall(
        'What does the QRS complex represent?',
        'ماذا يمثل مركب QRS؟',
        'Ventricular depolarization.',
        'إزالة استقطاب البطينين.',
      ),
    ],
  };

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_languageChanged);
  }

  @override
  void dispose() {
    appLanguage.removeListener(_languageChanged);
    super.dispose();
  }

  void _languageChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: appTextDirection,
    child: Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1440),
            child: Column(
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(Icons.arrow_back, color: _accent),
                    label: Text(
                      _t('الدروس', 'Lessons'),
                      style: const TextStyle(color: _accent),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(20, 4, 20, 12),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      _lessonTitle,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 27,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    _tabButton(0, _t('نظرة عامة', 'Overview')),
                    _tabButton(
                      1,
                      _t('المحتوى التفاعلي', 'Interactive content'),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: _tab == 0 ? _overview() : _content(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _tabButton(int index, String label) => Expanded(
    child: InkWell(
      onTap: () => setState(() => _tab = index),
      child: Container(
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: _tab == index ? _accent : _border,
              width: _tab == index ? 2.5 : 1,
            ),
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          softWrap: true,
          maxLines: 2,
          style: TextStyle(
            color: _tab == index ? _accent : Colors.white70,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
  );

  List<Widget> _overview() => [
    _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _t('أهداف التعلم', 'Learning objectives'),
            style: const TextStyle(
              color: _accent,
              fontSize: 19,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _overviewText(),
            style: const TextStyle(
              color: Colors.white,
              height: 1.55,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _t(
              'تعلم البنى ووظائفها وتسلسلها الطبيعي. استخدم الأقسام والشرح المخفي لاختبار استدعائك.',
              'Learn the structures, their functions, and their normal sequence. Use the sections and hidden explanations to check your recall.',
            ),
            style: const TextStyle(color: Colors.white70, height: 1.5),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () => setState(() => _tab = 1),
            icon: const Icon(Icons.play_arrow),
            label: Text(_t('ابدأ الدرس', 'Start lesson')),
            style: FilledButton.styleFrom(
              backgroundColor: _accent,
              foregroundColor: _bg,
            ),
          ),
        ],
      ),
    ),
    const SizedBox(height: 14),
    if (widget.lessonId == 3) _circulationDiagram(),
    if (widget.lessonId == 4) _cycleDiagram(),
    if (widget.lessonId == 5) _conductionDiagram(),
    if (widget.lessonId == 2) _valveDiagram(),
    const SizedBox(height: 14),
    _sources(),
  ];

  List<Widget> _content() => [
    SimulationLabView(
      key: ValueKey('advanced-lab-${widget.lessonId}'),
      lessonId: widget.lessonId,
    ),
    const SizedBox(height: 14),
    _stepCard(),
    const SizedBox(height: 14),
    if (widget.lessonId == 2 || widget.lessonId == 4) _comparison(),
    if (widget.lessonId == 2 || widget.lessonId == 4)
      const SizedBox(height: 14),
    _glossary(),
    const SizedBox(height: 14),
    _recallCard(),
    const SizedBox(height: 14),
    _sources(),
  ];

  Widget _stepCard() {
    final item = _steps[_step];
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _t('القسم التفاعلي', 'Interactive section'),
            style: const TextStyle(
              color: _accent,
              fontSize: 19,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          if (widget.lessonId == 2)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(
                  _steps.length,
                  (i) => ChoiceChip(
                    label: Text(_en ? _steps[i].en : _steps[i].ar),
                    selected: i == _step,
                    onSelected: (_) => setState(() => _step = i),
                    selectedColor: _accent,
                  ),
                ),
              ),
            ),
          if (widget.lessonId != 2)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < _steps.length; i++)
                    if (i == _step || i == _step - 1 || i == _step + 1)
                      ActionChip(
                        label: Text(_en ? _steps[i].en : _steps[i].ar),
                        onPressed: () => setState(() => _step = i),
                      ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text(
            '${_step + 1} / ${_steps.length}',
            key: const ValueKey('lesson-step-indicator'),
            style: const TextStyle(color: _accent, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            _en ? item.en : item.ar,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 21,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _en ? item.bodyEn : item.bodyAr,
            style: const TextStyle(
              color: Colors.white,
              height: 1.55,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 12),
          _keyPanel(_en ? item.keyEn : item.keyAr),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 8,
            children: [
              TextButton(
                key: const ValueKey('lesson-previous'),
                onPressed: _step == 0 ? null : () => setState(() => _step--),
                child: Text(_t('السابق', 'Previous')),
              ),
              TextButton(
                key: const ValueKey('lesson-restart'),
                onPressed: () => setState(() => _step = 0),
                child: Text(_t('إعادة المسار', 'Restart')),
              ),
              FilledButton(
                key: const ValueKey('lesson-next'),
                onPressed: _step == _steps.length - 1
                    ? null
                    : () => setState(() => _step++),
                child: Text(_t('التالي', 'Next')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _recallCard() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t('استدعاء نشط', 'Active recall'),
          style: const TextStyle(
            color: _accent,
            fontSize: 19,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < _questions.length; i++) ...[
          if (i > 0) const Divider(color: _border),
          Text(
            _en ? _questions[i].en : _questions[i].ar,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextButton(
            key: ValueKey('recall-toggle-$i'),
            onPressed: () => setState(
              () => _revealed.contains(i)
                  ? _revealed.remove(i)
                  : _revealed.add(i),
            ),
            child: Text(
              _revealed.contains(i)
                  ? _t('إخفاء الشرح', 'Hide explanation')
                  : _t('إظهار الشرح', 'Reveal explanation'),
            ),
          ),
          if (_revealed.contains(i))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                _en ? _questions[i].answerEn : _questions[i].answerAr,
                style: const TextStyle(color: Colors.white70, height: 1.5),
              ),
            ),
        ],
      ],
    ),
  );

  Widget _circulationDiagram() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t('مسار الدوران', 'Circulation pathway'),
          style: const TextStyle(
            color: _accent,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 12),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 7,
            runSpacing: 8,
            children: [
              _flowNode(_t('الجسم', 'Body'), const Color(0xff4aa3ff)),
              _arrow(),
              _flowNode(
                _t('القلب الأيمن', 'Right heart'),
                const Color(0xff4aa3ff),
              ),
              _arrow(),
              _flowNode(_t('الرئتان', 'Lungs'), const Color(0xffbe7bff)),
              _arrow(),
              _flowNode(
                _t('القلب الأيسر', 'Left heart'),
                const Color(0xffff6b6b),
              ),
              _arrow(),
              _flowNode(_t('الجسم', 'Body'), const Color(0xffff6b6b)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _t(
            'الأزرق يرمز تعليمياً إلى دم أقل أكسجيناً، والأحمر إلى دم أغنى بالأكسجين؛ هذه ألوان توضيحية وليست اللون الحقيقي للدم. اتجاه التسلسل لا يتغير مع لغة الواجهة.',
            'Blue and red are educational conventions for lower and higher oxygen content; they are not the actual colors of blood. The flow sequence stays the same in either interface direction.',
          ),
          style: const TextStyle(color: Colors.white70, height: 1.45),
        ),
      ],
    ),
  );

  Widget _valveDiagram() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t(
            'مخطط تعليمي مبسط للقلب',
            'Simplified educational heart schematic',
          ),
          style: const TextStyle(
            color: _accent,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _t(
            'اختر صماماً لإبراز موقعه التقريبي. المخطط ليس تصويراً سريرياً.',
            'Tap a structure directly on the simplified cutaway. Anterior view: anatomical right is on the viewer’s left. This is an educational schematic, not clinical imaging.',
          ),
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 12),
        const InteractiveHeartView(),
        const SizedBox(height: 10),
        Text(
          _t(
            'تجربة فرق الضغط التعليمية المبسطة',
            'Simplified educational pressure experiment',
          ),
          style: const TextStyle(color: _accent, fontWeight: FontWeight.bold),
        ),
        Text(
          '${_t('الضغط قبل الصمام', 'Upstream pressure')}: ${_upstreamPressure.round()} mmHg',
          style: const TextStyle(color: Colors.white70),
        ),
        Slider(
          value: _upstreamPressure,
          min: 0,
          max: 140,
          divisions: 28,
          label: '${_upstreamPressure.round()} mmHg',
          onChanged: (value) => setState(() => _upstreamPressure = value),
        ),
        Text(
          '${_t('الضغط بعد الصمام', 'Downstream pressure')}: ${_downstreamPressure.round()} mmHg',
          style: const TextStyle(color: Colors.white70),
        ),
        Slider(
          value: _downstreamPressure,
          min: 0,
          max: 140,
          divisions: 28,
          label: '${_downstreamPressure.round()} mmHg',
          onChanged: (value) => setState(() => _downstreamPressure = value),
        ),
        Text(
          '${_t('فرق الضغط', 'Pressure difference')}: ${ValvePressureModel(upstream: _upstreamPressure, downstream: _downstreamPressure).gradient.toStringAsFixed(0)} mmHg · ${ValvePressureModel(upstream: _upstreamPressure, downstream: _downstreamPressure).permitsForwardFlow ? _t('النموذج يتنبأ بفتح الصمام وتدفق أمامي', 'idealized model predicts open valve and forward flow') : _t('النموذج يتنبأ بإغلاق الصمام ومنع الرجوع', 'idealized model predicts closure to limit backflow')}',
          style: const TextStyle(color: Colors.white),
        ),
        Text(
          _t(
            'هذا نموذج تعليمي لصمام أحادي الاتجاه؛ لا يمثل ميكانيكا الصمام أو فسيولوجيا الضغط كاملة.',
            'This ideal one-way valve model is an educational simplification, not a complete model of valve mechanics or cardiovascular pressure.',
          ),
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    ),
  );

  Widget _cycleDiagram() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t('مخطط مبسط للدورة القلبية', 'Simplified cardiac cycle diagram'),
          style: const TextStyle(
            color: _accent,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 10),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _steps.length; i++)
                ChoiceChip(
                  label: Text(_en ? _steps[i].en : _steps[i].ar),
                  selected: i == _step,
                  onSelected: (_) => setState(() => _step = i),
                  selectedColor: _accent,
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _t('الحجرة النشطة: ', 'Current phase: ') +
              (_en ? _steps[_step].en : _steps[_step].ar),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          _en ? _steps[_step].bodyEn : _steps[_step].bodyAr,
          style: const TextStyle(color: Colors.white70, height: 1.45),
        ),
      ],
    ),
  );

  Widget _conductionDiagram() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t('مسار التوصيل الطبيعي', 'Normal conduction pathway'),
          style: const TextStyle(
            color: _accent,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < _steps.length; i++)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i == _step ? _accent : const Color(0xff172d36),
                      border: Border.all(color: i == _step ? _accent : _border),
                    ),
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(color: i == _step ? _bg : Colors.white),
                    ),
                  ),
                  if (i < _steps.length - 1)
                    Container(width: 2, height: 26, color: _border),
                ],
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextButton(
                  onPressed: () => setState(() => _step = i),
                  style: TextButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  child: Text(
                    _en ? _steps[i].en : _steps[i].ar,
                    style: TextStyle(
                      color: i == _step ? _accent : Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        Text(
          _t(
            'رسم تخطيطي تعليمي، وليس أداة تشخيصية.',
            'Educational schematic, not a diagnostic tool.',
          ),
          style: const TextStyle(color: Colors.white60),
        ),
      ],
    ),
  );

  Widget _comparison() {
    final rows = widget.lessonId == 2
        ? [
            [
              _t('ثلاثي الشرفات', 'Tricuspid'),
              'RA → RV',
              _t('أذيني بطيني', 'Atrioventricular'),
            ],
            [_t('رئوي', 'Pulmonary'), 'RV → trunk', _t('هلالي', 'Semilunar')],
            [
              _t('تاجي', 'Mitral'),
              'LA → LV',
              _t('أذيني بطيني', 'Atrioventricular'),
            ],
            [_t('أبهري', 'Aortic'), 'LV → aorta', _t('هلالي', 'Semilunar')],
          ]
        : [
            [
              _t('امتلاء البطينين', 'Ventricular filling'),
              _t('ساكنان', 'Relaxed'),
              _t('AV مفتوح؛ هلالي مغلق', 'AV open; semilunar closed'),
            ],
            [
              _t('انقباض الأذينين', 'Atrial systole'),
              _t('الأذينان ينقبضان', 'Atria contract'),
              _t('AV مفتوح؛ هلالي مغلق', 'AV open; semilunar closed'),
            ],
            [
              _t('انقباض متساوي الحجم', 'Isovolumetric contraction'),
              _t('البطينان ينقبضان', 'Ventricles contract'),
              _t('الكل مغلق', 'All closed'),
            ],
            [
              _t('القذف', 'Ejection'),
              _t('البطينان ينقبضان', 'Ventricles contract'),
              _t('AV مغلق؛ هلالي مفتوح', 'AV closed; semilunar open'),
            ],
            [
              _t('ارتخاء متساوي الحجم', 'Isovolumetric relaxation'),
              _t('البطينان يرتخيان', 'Ventricles relax'),
              _t('الكل مغلق مؤقتاً', 'All briefly closed'),
            ],
          ];
    final headings = widget.lessonId == 2
        ? [
            _t('الصمام', 'Valve'),
            _t('الموقع/الاتجاه', 'Location/flow'),
            _t('النوع', 'Type'),
          ]
        : [
            _t('المرحلة', 'Phase'),
            _t('نشاط الحجرات', 'Chamber activity'),
            _t('حالة الصمامات', 'Valve state'),
          ];
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _t('مقارنة سريعة', 'Quick comparison'),
            style: const TextStyle(
              color: _accent,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
          const SizedBox(height: 8),
          for (final row in [headings, ...rows])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  for (var i = 0; i < row.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Text(
                          row[i],
                          style: TextStyle(
                            color: row == headings ? _accent : Colors.white,
                            fontWeight: row == headings
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _glossary() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t('مصطلحات طبية', 'Medical terms'),
          style: const TextStyle(
            color: _accent,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final term in _relevantTerms)
              ActionChip(
                key: ValueKey('glossary-$term'),
                label: Text(_en ? term : _termDefs[term]![0]),
                onPressed: () => _showDefinition(term),
              ),
          ],
        ),
      ],
    ),
  );

  static const _termDefs = <String, List<String>>{
    'Tricuspid valve': [
      'الصمام ثلاثي الشرفات',
      'Right atrioventricular valve between the right atrium and right ventricle.',
      'صمام أذيني بطيني أيمن بين الأذين الأيمن والبطين الأيمن.',
    ],
    'Mitral valve': [
      'الصمام التاجي',
      'Left atrioventricular valve between the left atrium and left ventricle.',
      'صمام أذيني بطيني أيسر بين الأذين الأيسر والبطين الأيسر.',
    ],
    'Pulmonary valve': [
      'الصمام الرئوي',
      'Semilunar valve between the right ventricle and pulmonary trunk.',
      'صمام هلالي بين البطين الأيمن والجذع الرئوي.',
    ],
    'Aortic valve': [
      'الصمام الأبهري',
      'Semilunar valve between the left ventricle and aorta.',
      'صمام هلالي بين البطين الأيسر والأبهر.',
    ],
    'Stroke volume': [
      'حجم الضربة',
      'Volume of blood ejected by a ventricle per beat; the illustrative relation is EDV minus ESV.',
      'حجم الدم الذي يقذفه البطين في كل ضربة؛ والعلاقة التوضيحية هي EDV ناقص ESV.',
    ],
    'Cardiac output': [
      'النتاج القلبي',
      'Blood volume pumped per minute; the simplified calculation is heart rate multiplied by stroke volume.',
      'حجم الدم المضخوخ في الدقيقة؛ والحساب المبسط هو معدل القلب مضروبًا في حجم الضربة.',
    ],
    'AV node': [
      'العقدة الأذينية البطينية',
      'A small region of specialized tissue that conducts impulses from atria toward ventricles and delays conduction briefly.',
      'نسيج متخصص يوصل النبضات من الأذينين نحو البطينين ويؤخر التوصيل لفترة وجيزة.',
    ],
    'SA node': [
      'العقدة الجيبية الأذينية',
      'The normal primary pacemaker region in the right atrium.',
      'منطقة منظم النبض الأساسي الطبيعي في الأذين الأيمن.',
    ],
    'Semilunar valve': [
      'صمام هلالي',
      'The pulmonary or aortic outflow valve between a ventricle and its artery.',
      'الصمام الرئوي أو الأبهري الواقع بين البطين والشريان الخارج منه.',
    ],
    'Depolarization': [
      'إزالة الاستقطاب',
      'A change in cell membrane electrical state associated with activation.',
      'تغير في الحالة الكهربائية لغشاء الخلية ويرتبط بالتنشيط.',
    ],
    'Pulmonary circulation': [
      'الدورة الرئوية',
      'Blood flow from the right ventricle through the lungs and back to the left atrium.',
      'تدفق الدم من البطين الأيمن عبر الرئتين عائداً إلى الأذين الأيسر.',
    ],
    'Systemic circulation': [
      'الدورة الجهازية',
      'Blood flow from the left ventricle through body tissues and back to the right atrium.',
      'تدفق الدم من البطين الأيسر عبر أنسجة الجسم عائداً إلى الأذين الأيمن.',
    ],
  };

  List<String> get _relevantTerms => switch (widget.lessonId) {
    2 => const [
      'Tricuspid valve',
      'Mitral valve',
      'Pulmonary valve',
      'Aortic valve',
      'Semilunar valve',
    ],
    3 => const ['Pulmonary circulation', 'Systemic circulation'],
    4 => const [
      'Stroke volume',
      'Cardiac output',
      'Semilunar valve',
      'SA node',
    ],
    _ => const ['SA node', 'AV node', 'Depolarization'],
  };

  void _showDefinition(String term) {
    final definition = _termDefs[term]!;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        decoration: const BoxDecoration(
          color: Color(0xff172d36),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: IconButton(
                  tooltip: _t('إغلاق', 'Close'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white70),
                ),
              ),
              Text(
                _en ? term : definition[0],
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _en ? definition[1] : definition[2],
                style: const TextStyle(
                  color: Colors.white,
                  height: 1.55,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: _bg,
                  ),
                  child: Text(_t('تم', 'Done')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sources() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _sourcesOpen = !_sourcesOpen),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _t('المصادر العلمية', 'Scientific sources'),
                  style: const TextStyle(
                    color: _accent,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ),
              Icon(
                _sourcesOpen ? Icons.expand_less : Icons.expand_more,
                color: _accent,
              ),
            ],
          ),
        ),
        if (_sourcesOpen) ...[
          const SizedBox(height: 8),
          _sourceLink(
            'NHLBI — What the Heart Looks Like',
            'https://www.nhlbi.nih.gov/health/heart/anatomy',
          ),
          _sourceLink(
            'NHLBI — How Blood Flows through the Heart',
            'https://www.nhlbi.nih.gov/health/heart/blood-flow',
          ),
          _sourceLink(
            'OpenStax A&P 2e — Heart chapter',
            'https://openstax.org/books/anatomy-and-physiology-2e/pages/19-introduction',
          ),
          _sourceLink(
            'OpenStax — Cardiac cycle',
            'https://openstax.org/books/anatomy-and-physiology/pages/19-3-cardiac-cycle',
          ),
          _sourceLink(
            'OpenStax A&P 2e — Cardiac electrical activity',
            'https://openstax.org/books/anatomy-and-physiology-2e/pages/19-2-cardiac-muscle-and-electrical-activity',
          ),
        ],
      ],
    ),
  );

  Widget _sourceLink(String label, String url) => TextButton.icon(
    onPressed: () async {
      final uri = Uri.parse(url);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
          mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_t('تعذر فتح الرابط', 'Could not open source')),
          ),
        );
      }
    },
    icon: const Icon(Icons.open_in_new, size: 17, color: _accent),
    label: Text(label, textAlign: TextAlign.start),
    style: TextButton.styleFrom(
      foregroundColor: _accent,
      alignment: AlignmentDirectional.centerStart,
    ),
  );

  String _overviewText() => switch (widget.lessonId) {
    2 => _t(
      'تحافظ الصمامات على التدفق أحادي الاتجاه وتفتح أو تغلق استجابة لفروق الضغط. تصل الأوعية الكبرى القلب بالدورتين الرئوية والجهازية. الشرايين الرئوية تحمل دماً قليل الأكسجين والأوردة الرئوية دماً غنياً به في الدوران الطبيعي بعد الولادة.',
      'Heart valves maintain one-way flow by opening or closing in response to pressure differences. Great vessels connect the heart to pulmonary and systemic circuits. Pulmonary arteries carry oxygen-poor blood and pulmonary veins oxygen-rich blood in normal postnatal circulation.',
    ),
    3 => _t(
      'تصل الدورة الرئوية القلب الأيمن بالرئتين لإجراء تبادل الغازات ثم تعيد الدم إلى القلب الأيسر. تنقل الدورة الجهازية الدم من القلب الأيسر إلى أنسجة الجسم وتعيده إلى القلب الأيمن.',
      'Pulmonary circulation connects the right heart with the lungs for gas exchange and returns blood to the left heart. Systemic circulation carries blood from the left heart to body tissues and returns it to the right heart.',
    ),
    4 => _t(
      'تتناوب الدورة القلبية بين الامتلاء والقذف. يحدد تغير الضغط حالة الصمامات واتجاه الدم. يرتبط S1 بإغلاق الصمامات الأذينية البطينية وS2 بإغلاق الصمامات الهلالية.',
      'The cardiac cycle alternates filling and ejection. Pressure changes determine valve state and blood direction. S1 is associated with AV valve closure; S2 with semilunar valve closure.',
    ),
    5 => _t(
      'ينسق النشاط الكهربائي توقيت ضربات القلب. يبدأ المسار الطبيعي بالعقدة SA ثم ينتشر عبر الأذينين والعقدة AV وحزمة هِس وفرعيها وألياف بوركنجي إلى البطينين.',
      'Coordinated electrical activity controls heartbeat timing. The normal pathway starts at the SA node, then travels through atria, AV node, Bundle of His and branches, and Purkinje fibers to the ventricles.',
    ),
    _ => '',
  };

  String get _lessonTitle => switch (widget.lessonId) {
    2 => _t('صمامات القلب والأوعية الكبرى', 'Heart Valves & Great Vessels'),
    3 => _t('تدفق الدم عبر القلب', 'Blood Flow Through the Heart'),
    4 => _t('الدورة القلبية', 'Cardiac Cycle'),
    5 => _t('جهاز التوصيل القلبي', 'Cardiac Conduction System'),
    _ => widget.title,
  };

  Widget _flowNode(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color),
      color: color.withValues(alpha: .14),
    ),
    child: Text(
      label,
      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
    ),
  );
  Widget _arrow() =>
      const Icon(Icons.arrow_forward, color: Colors.white70, size: 18);
  Widget _keyPanel(String text) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xff17353c),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _border),
    ),
    child: Text(
      _t('نقطة أساسية: ', 'Key point: ') + text,
      style: const TextStyle(
        color: _accent,
        height: 1.4,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
  Widget _card(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _panel,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _border),
    ),
    child: child,
  );
}
