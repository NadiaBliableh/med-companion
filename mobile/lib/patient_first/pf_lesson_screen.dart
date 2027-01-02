// شاشة درس «المريض أولًا»: لغز ← استكشاف ← شرح ← «لماذا؟» ← مقارنة ← كويز ← خاتمة.
// النموذج ثلاثي الأبعاد يُحمَّل مرة واحدة ويبقى في مكانه من الشجرة طوال الدرس: بجانب النص على
// العرض الكبير، وفوقه على الهاتف، ومخفيًا في الخطوات التي لا تحتاجه.
// فكرة واحدة في كل شاشة، «السابق»/«التالي»، و«التالي» مقفل حتى تكتمل الخطوة.
// نفس تصميم دروس OSCE Prep (PrepScaffold، بطاقات Learn، PrepQuestionBlock، أزرار التقييم الذاتي).
// المحتوى إنجليزي (PrepContentText)؛ عناوين الواجهة tr() بصياغة محايدة.
// لا تصحيح آلي للنص الحر ولا وقت: اللغز لا يُصحَّح، و«لماذا؟» تقييم ذاتي.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../l10n/app_language.dart';
import '../learn/heart_bridge.dart' show HeartPartTapped;
import '../learn/heart_explorer_view.dart';
import '../learn/heart_webview.dart' show heart3DAvailable;
import '../learn/learn_cards.dart' show LinkOpener, learnBad, learnGood, openInExternalBrowser;
import '../learn/learn_widgets.dart';
import '../learn/lesson_ending.dart';
import '../osce_prep/prep_activities.dart' show VivaRating;
import '../osce_prep/prep_activity_widgets.dart' show PrepRateButton;
import '../osce_prep/prep_content_text.dart';
import '../osce_prep/prep_lesson_link.dart' show isPrepLessonId;
import '../osce_prep/prep_lesson_screen.dart' show PrepQuestionBlock;
import '../osce_prep/prep_progress.dart';
import '../osce_prep/prep_screens.dart' show PrepScaffold;
import '../profile/profile_theme.dart';
import '../services/activity_reporter.dart';
import '../ui/adaptive.dart';
import 'pf_body_view.dart';
import 'pf_journey.dart';
import 'pf_models.dart';

/// نوع حدث الـstreak لدرس عادي (ضمن قائمة الخادم في students/schemas.py).
const String _activityLesson = 'lesson';

const Color _amber = Color(0xFFFFC857);
const Color _ink = Color(0xFF04121A);

const TextStyle _titleStyle = TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700);
const TextStyle _bodyStyle = TextStyle(color: Colors.white, fontSize: 15, height: 1.45);
const TextStyle _detailStyle = TextStyle(color: pMuted, fontSize: 14, height: 1.45);
const TextStyle _hintStyle = TextStyle(color: pMuted, fontSize: 13.5, height: 1.4);
const TextStyle _labelStyle = TextStyle(color: pTeal, fontSize: 13, fontWeight: FontWeight.w700);

final ButtonStyle _primaryButton = ElevatedButton.styleFrom(
  backgroundColor: pTeal,
  foregroundColor: _ink,
  disabledBackgroundColor: pTrack,
  disabledForegroundColor: pMuted,
  minimumSize: const Size.fromHeight(46),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

final ButtonStyle _outlineButton = OutlinedButton.styleFrom(
  foregroundColor: pTeal,
  side: const BorderSide(color: pTeal),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

BoxDecoration _box({Color border = pCardBorder, Color? fill}) => BoxDecoration(
      color: fill ?? pTrack.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: border),
    );

/// يبني عارض القلب ثلاثي الأبعاد للدرس (يُستبدَل في الاختبارات).
typedef PfHeartBuilder = Widget Function({
  required Map<String, Object?> simulationState,
  required HeartPartTapped onPartTapped,
  required VoidCallback onLoadFailed,
  required bool visible,
});

// lessonId: 0 ⇒ وضع التضمين (embed) بلا أي مختبر من مختبرات الدروس 2–4.
Widget _defaultHeart({
  required Map<String, Object?> simulationState,
  required HeartPartTapped onPartTapped,
  required VoidCallback onLoadFailed,
  required bool visible,
}) =>
    heartExplorerView(
      lessonId: 0,
      lesson: true,
      visible: visible,
      simulationState: simulationState,
      onPartTapped: onPartTapped,
      onLoadFailed: onLoadFailed,
    );

/// نموذج الجسم لدرس explore.model = "body": نفس توقيع عارض القلب، فيبقى المشغّل واحدًا.
PfHeartBuilder _bodyBuilder(PfBodyModel body) => ({
      required Map<String, Object?> simulationState,
      required HeartPartTapped onPartTapped,
      required VoidCallback onLoadFailed,
      required bool visible,
    }) =>
        PfBodyView(
          sex: body.sex,
          systems: body.systems,
          highlight: simulationState['structureId'] as String?,
          done: (simulationState['doneIds'] as List?)?.cast<String>(),
          stage: (simulationState['stage'] as Map?)?.cast<String, Object?>(),
          visible: visible,
          onPartTapped: onPartTapped,
          onLoadFailed: onLoadFailed,
        );

class PatientFirstLessonScreen extends StatefulWidget {
  const PatientFirstLessonScreen({
    super.key,
    required this.lessonRef,
    required this.repository,
    this.progressStore,
    this.opener,
    this.stationLibraryBuilder,
    this.heartBuilder,
    this.heartAvailable,
  });
  final PfLessonRef lessonRef;
  final PfRepository repository;
  final PrepProgressStore? progressStore; // null = تخزين الجهاز (نفس مخزن OSCE Prep)
  final LinkOpener? opener; // فتح روابط المصادر (يُستبدَل في الاختبارات)

  /// مكتبة محطات OSCE (تحتاج جلسة). null ⇒ الزر معطَّل مع سطر توضيح.
  final WidgetBuilder? stationLibraryBuilder;
  final PfHeartBuilder? heartBuilder;
  final bool? heartAvailable; // null = حسب المنصة ([heart3DAvailable])

  @override
  State<PatientFirstLessonScreen> createState() => _PatientFirstLessonScreenState();
}

class _PatientFirstLessonScreenState extends State<PatientFirstLessonScreen> {
  late final PrepProgressStore _store = widget.progressStore ?? SecurePrepProgressStore();
  late Future<PfLesson> _future = _load();
  final TextEditingController _why = TextEditingController();

  PrepProgress _all = PrepProgress();
  PrepLessonProgress _p = PrepLessonProgress();
  List<PfStep> _steps = const [];
  int _index = 0;
  int? _pick; // خيار اللغز قبل تثبيته
  bool _heartDown = false; // فشل تحميل النموذج (أو اختيار الرسم) ⇒ الرسم البديل
  bool _heartMounted = false; // حُمّل النموذج في خطوة سابقة ⇒ يبقى حتى نهاية الدرس
  int _heartRound = 0;

  // الاستكشاف: مهمة واحدة في كل مرة. الحالة هنا لا في ودجت الخطوة، فلا تضيع عند الدوران.
  String? _selected; // البنية (المهمة) المحدَّدة
  String? _lit; // معرّف ما يُظلَّل في النموذج (في الجسم: ما ضُغط فعلًا، أو «show»)
  String? _justFound; // وُجدت الآن: يظهر شرحها قبل المهمة التالية
  bool _shown = false; // ظهرت بزر «إظهار» لا بضغطة
  String? _wrongName; // اسم ما ضُغط خطأً (محتوى إنجليزي)
  String? _wrongNode; // اسمه في الملف، لتعليمه في النموذج
  int _tries = 0;

  Future<PfLesson> _load() async {
    final lesson = await widget.repository.lesson(widget.lessonRef);
    final all = await _store.load();
    _all = all;
    _p = all.of(lesson.id);
    _steps = pfJourney(lesson);
    _why.text = _p.texts[pfWhyTextKey] ?? '';
    // محاولة بدأت قبل ترتيب الخيارات (أو درس لم يُفتح بعد): بذرة الآن. سجل موجود يُحفظ فورًا
    // حتى لا يتغيّر ترتيب سؤال ظاهر عند إعادة الفتح؛ درس جديد تُحفظ بذرته مع أول خطوة.
    if (!_p.answers.containsKey(pfOptionSeedKey)) {
      _p.answers[pfOptionSeedKey] = _newOptionSeed();
      if (_p.lastStep != null) _save();
    }
    // لبطاقة «المتابعة» في Learn. يُنتظر الحفظ هنا (والدرس ما زال يُحمَّل) فلا يبقى معلّقًا بعده.
    _p.markOpened();
    await _store.save(all);
    // الاستئناف من آخر شاشة، ولا يتجاوز أول خطوة لم تكتمل. درس انتهى يُفتح من أوله.
    final at = _steps.indexWhere((s) => s.id == _p.lastStep);
    final reach = pfReachable(lesson, _steps, _p);
    _index = at <= 0 || at == _steps.length - 1 ? 0 : (at > reach ? reach : at);
    return lesson;
  }

  @override
  void dispose() {
    _why.dispose();
    super.dispose();
  }

  void _save() => _store.save(_all);

  // ترتيب خيارات الكويز: بذرة لكل محاولة (تُمسح مع الإجابات في «إعادة الدرس»).
  static final math.Random _seedSource = math.Random();
  static int _newOptionSeed() => _seedSource.nextInt(1 << 30);

  void _go(PfLesson lesson, int to) {
    final i = to.clamp(0, _steps.length - 1);
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      if (i != _index) _resetExplore();
      _index = i;
      _p.total = _steps.length;
      if (i > _p.furthest) _p.furthest = i;
      _p.lastStep = _steps[i].id;
      if (_steps[i].kind == PfStepKind.finish) {
        _p.completed = true;
        _p.quizTotal = lesson.quiz.length;
        _p.quizCorrect = pfQuizCorrect(lesson, _p);
        ActivityReporter.record(_activityLesson, lesson.id); // للـstreak، لا يُنتظر
      }
    });
    _save();
  }

  void _restart(PfLesson lesson) {
    setState(() {
      _p.restart();
      _p.answers[pfOptionSeedKey] = _newOptionSeed(); // محاولة جديدة: ترتيب جديد
      _why.clear();
      _pick = null;
      _resetExplore();
    });
    _go(lesson, 0);
  }

  void _resetExplore() {
    _selected = null;
    _lit = null;
    _justFound = null;
    _shown = false;
    _clearWrong();
  }

  void _clearWrong() {
    _wrongName = null;
    _wrongNode = null;
    _tries = 0;
  }

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      maxWidth: PageWidth.panes,
      title: widget.lessonRef.title,
      child: FutureBuilder<PfLesson>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: pTeal));
          }
          final lesson = snap.data;
          if (snap.hasError || lesson == null) {
            return ErrorRetry(
              message: tr('تعذّر تحميل الدرس.', 'Could not load the lesson.'),
              retryLabel: tr('إعادة المحاولة', 'Retry'),
              onRetry: () => setState(() => _future = _load()),
            );
          }
          return _player(lesson);
        },
      ),
    );
  }

  Widget _player(PfLesson lesson) {
    final i = _index.clamp(0, _steps.length - 1);
    final step = _steps[i];
    final last = i == _steps.length - 1;
    final locked = !pfStepDone(lesson, step, _p);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // بعرض النص نفسه، فيمتد الشريط إلى نهاية السطر على العريض.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: math.min(MediaQuery.sizeOf(context).width * .4, 240)),
                    child: Text(_stageLabel(step.kind.stage),
                        key: const ValueKey('pf-stage'),
                        style: const TextStyle(color: pTeal, fontSize: 15, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: _Bar((i + 1) / _steps.length, height: 6)),
                  const SizedBox(width: 10),
                  if (_p.completed) ...[
                    const Icon(Icons.check_circle, key: ValueKey('pf-progress-done'), color: learnGood, size: 18),
                    const SizedBox(width: 6),
                  ],
                  _Badge('${i + 1}/${_steps.length}', key: const ValueKey('pf-progress'), lit: true),
                ],
              ),
              if (!_short) ...[const SizedBox(height: 4), _hintLine(lesson, step)],
            ],
          ),
        ),
        Expanded(child: _stepArea(lesson, step)),
        ReadingWidth(
          child: _NavBar(
            first: i == 0,
            locked: locked,
            lockedHint: locked && !_short ? _lockedLine(step) : null,
            nextLabel: last ? tr('إنهاء', 'Finish') : tr('التالي', 'Next'),
            // في الخاتمة زر أساسي واحد: لقاء المريض (درس سريري) أو «الخطوة التالية» في الخاتمة
            // المشتركة. «إنهاء» ثانوي.
            quiet: last,
            onPrevious: () => _go(lesson, i - 1),
            onNext: last ? () => Navigator.of(context).maybePop() : () => _go(lesson, i + 1),
          ),
        ),
      ],
    );
  }

  /// نافذة قصيرة (هاتف صغير أو أفقي): سطر التوجيه يُمرَّر مع النص بدل أن يأخذ من مكانه.
  bool get _short => MediaQuery.sizeOf(context).height < 600;

  Widget? _lockedLine(PfStep step) {
    final hint = _lockedHint(step.kind);
    return hint == null
        ? null
        : Text(hint,
            key: const ValueKey('pf-locked-hint'),
            textAlign: _short ? TextAlign.start : TextAlign.center,
            style: const TextStyle(color: pMuted, fontSize: 13));
  }

  Widget _hintLine(PfLesson lesson, PfStep step) =>
      Text(_stageHint(lesson, step), key: const ValueKey('pf-stage-hint'), style: _hintStyle);

  String _stageLabel(PfStage stage) => switch (stage) {
        PfStage.puzzle => tr('اللغز', 'Puzzle'),
        PfStage.explore => tr('الاستكشاف', 'Explore'),
        PfStage.learn => tr('التعلّم', 'Learn'),
        PfStage.explain => tr('الشرح', 'Explain'),
        PfStage.compare => tr('المقارنة', 'Compare'),
        PfStage.practice => tr('التدريب', 'Practice'),
        PfStage.summary => tr('الخلاصة', 'Summary'),
      };

  /// سطر واحد يقول ما المطلوب في هذه الشاشة.
  String _stageHint(PfLesson lesson, PfStep step) => switch (step.kind) {
        PfStepKind.puzzle => tr('قراءة الحالة، ثم اختيار إجابة واحدة وتثبيتها.',
            'Read the case, then pick one answer and lock it in.'),
        PfStepKind.explore => _live(lesson)
            ? (lesson.explore.body != null
                ? tr('تنفيذ كل مهمة بالضغط على نموذج الجسم ثلاثي الأبعاد.', 'Do each task by tapping the 3D body.')
                : tr('إيجاد كل بنية بالضغط عليها في القلب ثلاثي الأبعاد.', 'Tap each structure on the 3D heart.'))
            : tr('إيجاد كل بنية في الرسم.', 'Find each structure on the diagram.'),
        PfStepKind.card => _modelFor(lesson, step) == null
            ? tr('قراءة الفكرة، ثم الانتقال إلى التالية.', 'Read the idea, then go to the next one.')
            : lesson.explore.body != null
                ? tr('قراءة الفكرة. الجزء المحدَّد في نموذج الجسم هو المقصود في النص.',
                    'Read the idea. The selected part of the body is the one in the text.')
                : tr('قراءة الفكرة. الجزء الأزرق في القلب هو المقصود في النص.',
                    'Read the idea. The blue part of the heart is the one in the text.'),
        PfStepKind.why => tr('كتابة السبب بكلمات خاصة، ثم مقارنته بالنقاط الأساسية.',
            'Write the reason in your own words, then compare it with the key points.'),
        PfStepKind.compare => tr('ملء الخانات الفارغة، ثم التحقق.', 'Fill the empty cells, then check them.'),
        PfStepKind.quiz =>
          tr('اختيار إجابة. الشرح يظهر بعدها مباشرة.', 'Pick an answer. The explanation follows right away.'),
        PfStepKind.finish =>
          tr('العودة إلى اللغز بما تعلّمه الدرس، ثم الإنهاء.', 'Look back at the puzzle, then finish.'),
      };

  String? _lockedHint(PfStepKind kind) => switch (kind) {
        PfStepKind.puzzle => tr('تثبيت إجابة يفتح الخطوة التالية.', 'Lock in an answer to continue.'),
        PfStepKind.explore => tr('إيجاد كل البنى يفتح الخطوة التالية.', 'Find every structure to continue.'),
        PfStepKind.why => tr('كتابة الشرح ثم مقارنته وتقييمه يفتح الخطوة التالية.',
            'Write your explanation, compare it, then rate it to continue.'),
        PfStepKind.compare =>
          tr('ملء الخانات الفارغة ثم التحقق يفتح الخطوة التالية.', 'Fill the empty cells, then check, to continue.'),
        PfStepKind.quiz => tr('الإجابة على السؤال تفتح الخطوة التالية.', 'Answer the question to continue.'),
        PfStepKind.card || PfStepKind.finish => null, // لا تُقفل
      };

  Widget _body(PfLesson lesson, PfStep step) => switch (step.kind) {
        PfStepKind.puzzle => _puzzle(lesson),
        PfStepKind.explore => _explore(lesson),
        PfStepKind.card => _card(lesson, step.index),
        PfStepKind.why => _whyStep(lesson),
        PfStepKind.compare => _compare(lesson),
        PfStepKind.quiz => _quiz(lesson, step),
        PfStepKind.finish => _finish(lesson),
      };

  /// عرض النص في خطوة بلا نموذج. المقارنة والخاتمة فيهما أعمدة.
  double _stepWidth(PfStepKind kind) => switch (kind) {
        PfStepKind.compare => 960,
        PfStepKind.finish => PageWidth.panes,
        PfStepKind.puzzle ||
        PfStepKind.explore ||
        PfStepKind.card ||
        PfStepKind.why ||
        PfStepKind.quiz =>
          PageWidth.text + 32,
      };

  // ── النموذج ثلاثي الأبعاد ──

  /// النموذج يعمل في هذا الدرس على هذا الجهاز (وإلا الرسم المعنون في الاستكشاف).
  bool _live(PfLesson lesson) =>
      lesson.explore.model3d && (widget.heartAvailable ?? heart3DAvailable) && !_heartDown;

  /// ما يعرضه النموذج في هذه الخطوة. null = خطوة بلا نموذج.
  Map<String, Object?>? _modelFor(PfLesson lesson, PfStep step) {
    if (!_live(lesson)) return null;
    final lit = switch (step.kind) {
      PfStepKind.explore => [?_lit],
      PfStepKind.card when lesson.cards[step.index].highlight.isNotEmpty => lesson.cards[step.index].highlight,
      PfStepKind.puzzle ||
      PfStepKind.card ||
      PfStepKind.why ||
      PfStepKind.compare ||
      PfStepKind.quiz ||
      PfStepKind.finish =>
        null,
    };
    if (lit == null) return null;
    final covering = step.kind == PfStepKind.explore && _selected == null
        ? pfExploreTask(lesson, _p)?.seeThrough ?? const <String>[]
        : const <String>[];
    // درس له «مسرح» على الجسم: المهمة الحالية تحدّد ما يُعرض وما يُقرَّب؛ غيرها = العرض الافتراضي.
    final stage = lesson.explore.body?.stage;
    return {
      'coronary': true, // يفعّل معرّفات الشرايين التاجية في الصفحة
      if (stage != null) 'stage': stage.payload(_stageView(lesson, step, lit)),
      'structureId': lit.firstOrNull,
      if (lit.length > 1) 'structureIds': lit,
      if (step.kind == PfStepKind.explore) 'markedNode': ?_wrongNode,
      if (covering.isNotEmpty) 'seeThrough': covering,
    };
  }

  /// عرض المسرح لهذه الخطوة: في الاستكشاف عرض المهمة المفتوحة (أو التي وُجدت للتوّ، ما دامت حقيقتها
  /// معروضة)، وفي بطاقة عرض المهمة التي تقبل الجزء المضاء. null = العرض الافتراضي.
  PfStageView? _stageView(PfLesson lesson, PfStep step, List<String> lit) {
    final structures = lesson.explore.structures;
    if (step.kind == PfStepKind.explore) {
      final just = structures.where((s) => s.id == _justFound).firstOrNull;
      return (just ?? pfExploreTask(lesson, _p))?.stage;
    }
    final id = lit.firstOrNull;
    return structures.where((s) => s.stage != null && s.accepts(id)).firstOrNull?.stage;
  }

  /// درس «بناء»: ما أخذ لونه حتى الآن يرافق كل حالة تُرسَل للنموذج (من التقدّم المحفوظ، لا من الخطوة).
  Map<String, Object?> _withBuild(PfLesson lesson, Map<String, Object?> state) {
    final done = pfBuildDone(lesson, _p);
    return done == null ? state : {...state, 'doneIds': done};
  }

  /// النص، ومعه لوحة (النموذج أو الرسم البديل) إن احتاجتها الخطوة: بجانبه على expanded وعلى
  /// هاتف أفقي قصير، وفوقه على ما دون ذلك. مواضع ثابتة في Stack: الدوران يغيّر المستطيلات
  /// فقط، فلا يُعاد تحميل النموذج ولا تضيع حالة الخطوة.
  Widget _stepArea(PfLesson lesson, PfStep step) => LayoutBuilder(builder: (context, box) {
        final state = _modelFor(lesson, step);
        final figure =
            step.kind == PfStepKind.explore && !_live(lesson) && lesson.explore.fallbackFigure != null;
        final pane = state != null || figure;
        if (state != null) _heartMounted = true;
        final heart = _live(lesson) && _heartMounted;

        final size = box.biggest;
        final side = WindowSize.forWidth(size.width) == WindowSize.expanded ||
            (size.width >= 560 && size.height < 420);
        final paneWidth = side ? (size.width - 48) * .52 : size.width - 32;
        final paneHeight =
            side ? math.max(0.0, size.height - 12) : math.min(math.max(size.height * .46, math.min(110.0, size.height)), 460.0);
        Widget atPane({Key? key, required Widget child}) => PositionedDirectional(
              key: key,
              top: 0,
              end: 16,
              width: paneWidth,
              height: paneHeight,
              child: child,
            );

        return Stack(
          children: [
            // تحت النص: في خطوة بلا نموذج يبقى محمَّلًا ومخفيًا، ولا يأخذ اللمس ولا قارئ الشاشة.
            if (heart)
              atPane(
                key: ValueKey('pf-heart-$_heartRound'),
                child: IgnorePointer(
                  ignoring: state == null,
                  child: ExcludeSemantics(
                    excluding: state == null,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: (widget.heartBuilder ??
                          (lesson.explore.body == null ? _defaultHeart : _bodyBuilder(lesson.explore.body!)))(
                        simulationState: _withBuild(lesson, state ?? const {'coronary': true, 'structureId': null}),
                        onPartTapped: (id, name) => _tapped(lesson, id, name),
                        onLoadFailed: _heartFailed,
                        visible: state != null,
                      ),
                    ),
                  ),
                ),
              ),
            if (figure)
              atPane(
                key: const ValueKey('pf-figure-pane'),
                child: _PfFigure(
                  key: const ValueKey('pf-fallback-figure'),
                  asset: '$pfFigureDir${lesson.explore.fallbackFigure}',
                  alt: lesson.explore.fallbackAlt ?? '',
                  bundle: widget.repository.bundle,
                ),
              ),
            PositionedDirectional(
              key: const ValueKey('pf-text'),
              top: pane && !side ? paneHeight + 10 : 0,
              bottom: 0,
              start: 0,
              end: pane && side ? paneWidth + 16 : 0,
              child: SingleChildScrollView(
                key: ValueKey('pf-step-${step.id}'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: ReadingWidth(
                  maxWidth: pane ? double.infinity : _stepWidth(step.kind),
                  child: _short
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _hintLine(lesson, step),
                            if (!pfStepDone(lesson, step, _p)) ?_lockedLine(step),
                            const SizedBox(height: 8),
                            _body(lesson, step),
                          ],
                        )
                      : _body(lesson, step),
                ),
              ),
            ),
          ],
        );
      });

  // ① اللغز: مريض بلا اسم وسؤال واحد. الإجابة تُثبَّت قبل المتابعة ولا تُصحَّح.
  Widget _puzzle(PfLesson lesson) {
    final puzzle = lesson.puzzle;
    final committed = pfPuzzleCommitted(_p);
    final chosen = committed ? _p.answers[pfPuzzleKey] : _pick;
    return _StepCard(
      key: const ValueKey('pf-puzzle'),
      icon: Icons.psychology_alt_outlined,
      title: tr('لغز المريض', 'Patient puzzle'),
      glow: true,
      trailing: lesson.minutes == null
          ? null
          : _Badge(tr('${lesson.minutes} دقيقة', '${lesson.minutes} min'), ltr: false, icon: Icons.schedule),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _PatientAvatar(),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('المريض', 'The patient'), style: _labelStyle),
                  const SizedBox(height: 4),
                  PrepContentText(puzzle.vignette, textKey: const ValueKey('pf-vignette'), style: _bodyStyle),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        PrepContentText(puzzle.question,
            style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700, height: 1.4)),
        const SizedBox(height: 10),
        for (var o = 0; o < puzzle.options.length; o++)
          _ChoiceTile(
            key: ValueKey('pf-puzzle-$o'),
            text: puzzle.options[o].text,
            selected: chosen == o,
            onTap: committed ? null : () => setState(() => _pick = o),
          ),
        const SizedBox(height: 6),
        if (!committed)
          ElevatedButton.icon(
            key: const ValueKey('pf-puzzle-commit'),
            onPressed: _pick == null
                ? null
                : () {
                    setState(() => _p.answers[pfPuzzleKey] = _pick!);
                    _save();
                  },
            style: _primaryButton,
            icon: const Icon(Icons.lock_outline, size: 18),
            label: Text(tr('تثبيت الإجابة', 'Lock in my answer'),
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
          )
        else
          _Note(
            key: const ValueKey('pf-puzzle-committed'),
            icon: Icons.lock_outline,
            text: tr('حُفظت الإجابة. لا تُصحَّح الآن: العودة إليها بعد الشرح.',
                'Answer saved. It is not graded now: the lesson comes back to it after the explanation.'),
          ),
        if (lesson.needsReview) const _ReviewLine(),
      ],
    );
  }

  // ② الاستكشاف: مهمة واحدة في كل مرة، بلا درجات. النموذج (أو الرسم) في اللوحة المجاورة.
  Widget _explore(PfLesson lesson) {
    final structures = lesson.explore.structures;
    final found = pfFoundCount(lesson, _p);
    final task = pfExploreTask(lesson, _p);
    final just = structures.where((s) => s.id == _justFound).firstOrNull;
    return _StepCard(
      key: const ValueKey('pf-explore'),
      icon: Icons.view_in_ar,
      title: just == null && task != null
          ? _taskTitle(task, found, structures.length, body: lesson.explore.body != null)
          : tr('الاستكشاف', 'Explore'),
      glow: true,
      trailing: _Badge('$found/${structures.length}', key: const ValueKey('pf-explore-count'), lit: found > 0),
      children: [
        if (just != null)
          ..._foundPart(just, last: task == null)
        else if (task != null)
          ..._task(lesson, task, first: found == 0),
        if (task == null) ..._allFound(lesson, just),
      ],
    );
  }

  /// "Find the circumflex artery (3 of 4)". في العربية يأتي اسم البنية (إنجليزي) في سطره.
  /// في دروس الجسم المهمة جملة كاملة ("a bone distal to the humerus")، فتأتي في سطرها دائمًا.
  String _taskTitle(PfStructure s, int found, int total, {bool body = false}) {
    if (body) return tr('المهمة ${found + 1} من $total', 'Task ${found + 1} of $total');
    final name = s.label.length > 1 && s.label[1] == s.label[1].toUpperCase()
        ? s.label
        : s.label[0].toLowerCase() + s.label.substring(1);
    return tr('المطلوب إيجاده (${found + 1} من $total)', 'Find the $name (${found + 1} of $total)');
  }

  List<Widget> _task(PfLesson lesson, PfStructure task, {required bool first}) {
    final live = _live(lesson);
    final wrong = _wrongName;
    final onBody = lesson.explore.body != null;
    final noFigure = lesson.explore.fallbackFigure == null;
    return [
      if (appTextDirection == TextDirection.rtl || onBody) ...[
        PrepContentText(task.label, style: _titleStyle),
        const SizedBox(height: 6),
      ],
      PrepContentText(task.hint, textKey: const ValueKey('pf-task-hint'), style: _bodyStyle),
      if (live && task.seeThrough.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
            tr('الأجزاء التي تغطّيه شفافة في هذه المهمة.', 'The parts that cover it are see-through for this task.'),
            key: const ValueKey('pf-see-through'),
            style: _hintStyle),
      ],
      if (wrong != null) ...[
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Container(
            key: const ValueKey('pf-explore-wrong'),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: _box(border: _amber.withValues(alpha: 0.6), fill: pField),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('الجزء المضغوط:', 'You tapped:'), style: _hintStyle),
                PrepContentText(wrong,
                    textKey: const ValueKey('pf-wrong-name'),
                    style: const TextStyle(color: _amber, fontSize: 15.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(tr('ليس المطلوب. محاولة أخرى؟', 'Not this one. Try again.'), style: _hintStyle),
              ],
            ),
          ),
        ),
      ],
      if (live && _tries >= pfTriesBeforeShow) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const ValueKey('pf-show-me'),
          onPressed: () => _markFound(task, shown: true),
          style: _outlineButton,
          icon: const Icon(Icons.visibility_outlined, size: 18),
          label: Text(tr('إظهار المكان', 'Show me')),
        ),
      ],
      if (live) ...[
        if (first) ...[
          const SizedBox(height: 12),
          PrepContentText(lesson.explore.intro, style: _hintStyle),
        ],
        // مخرج دائم: من لا يستطيع الضغط على النموذج (أو صفحة قديمة لا تردّ) لا يعلق هنا.
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const ValueKey('pf-use-figure'),
            onPressed: _heartFailed,
            style: TextButton.styleFrom(foregroundColor: pMuted, padding: EdgeInsets.zero),
            child: Text(noFigure
                ? tr('المتابعة بلا النموذج ثلاثي الأبعاد', 'Continue without the 3D model')
                : tr('استعمال رسم معنون بدل النموذج', 'Use a labelled diagram instead')),
          ),
        ),
      ] else ...[
        const SizedBox(height: 12),
        ElevatedButton.icon(
          key: const ValueKey('pf-figure-found'),
          onPressed: () => _markFound(task, shown: noFigure),
          style: _primaryButton,
          icon: Icon(noFigure ? Icons.visibility_outlined : Icons.check, size: 18),
          label: Text(
              noFigure ? tr('إظهار الجواب', 'Show the answer') : tr('وُجدت في الرسم', 'Found it on the diagram'),
              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 12),
        _Note(
          key: const ValueKey('pf-fallback-note'),
          icon: noFigure ? Icons.info_outline : Icons.image_outlined,
          text: lesson.explore.fallbackNote,
          content: true,
        ),
        if (_heartDown)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('pf-heart-retry'),
              onPressed: () => setState(() {
                _heartDown = false;
                _heartRound++;
              }),
              style: TextButton.styleFrom(foregroundColor: pTeal),
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(tr('إعادة محاولة النموذج ثلاثي الأبعاد', 'Try the 3D model again')),
            ),
          ),
      ],
    ];
  }

  List<Widget> _foundPart(PfStructure s, {required bool last}) => [
        Semantics(
          liveRegion: true,
          child: _Panel(
            key: const ValueKey('pf-found'),
            label: _shown ? tr('هذا مكانها', 'Here it is') : tr('صحيح', 'That is it'),
            icon: _shown ? Icons.visibility_outlined : Icons.check_circle,
            lit: true,
            children: [
              PrepContentText(s.label, style: _titleStyle),
              const SizedBox(height: 6),
              PrepContentText(s.fact, textKey: ValueKey('pf-fact-${s.id}'), style: _bodyStyle),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (!last)
          ElevatedButton.icon(
            key: const ValueKey('pf-explore-next'),
            onPressed: () => setState(_resetExplore),
            style: _primaryButton,
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.arrow_forward, size: 18),
            label: Text(tr('البنية التالية', 'Next structure'),
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
          ),
      ];

  List<Widget> _allFound(PfLesson lesson, PfStructure? just) {
    final structures = lesson.explore.structures;
    return [
      _Note(
        key: const ValueKey('pf-explore-done'),
        icon: Icons.check_circle_outline,
        text: _live(lesson)
            ? tr('وُجدت كل البنى (${structures.length}). الضغط على اسم يُظهر مكانه مرة أخرى.',
                'All ${structures.length} found. Tap a name to see it again.')
            : tr('وُجدت كل البنى (${structures.length}).', 'All ${structures.length} found.'),
      ),
      const SizedBox(height: 10),
      for (final s in structures)
        if (s.id != just?.id)
          _StructureTile(
            structure: s,
            selected: _selected == s.id,
            onTap: _live(lesson)
                ? () => setState(() {
                      _selected = s.id;
                      _lit = s.show;
                      _justFound = null;
                    })
                : null,
          ),
    ];
  }

  void _heartFailed() {
    if (!mounted || _heartDown) return;
    setState(() {
      _heartDown = true;
      _heartMounted = false;
      _selected = null;
      _lit = null;
      _clearWrong();
    });
  }

  /// ضغطة على النموذج. لا أثر لها خارج مهمة مفتوحة (بين مهمتين، أو في بطاقة شرح).
  void _tapped(PfLesson lesson, String? id, String name) {
    if (!mounted || _steps[_index].kind != PfStepKind.explore || _justFound != null) return;
    final task = pfExploreTask(lesson, _p);
    if (task == null) return;
    if (task.accepts(id)) {
      _markFound(task, lit: id);
      return;
    }
    final known = lesson.explore.structures.where((s) => s.id == id).firstOrNull;
    setState(() {
      _wrongName = known?.label ?? name[0].toUpperCase() + name.substring(1);
      _wrongNode = name;
      _tries++;
    });
  }

  /// [lit]: ما ضغطه الطالب (في الجسم يبقى هو المظلَّل، لا أول جواب في القائمة).
  void _markFound(PfStructure task, {bool shown = false, String? lit}) {
    setState(() {
      _clearWrong();
      _selected = task.id;
      _lit = lit ?? task.show;
      _justFound = task.id;
      _shown = shown;
      _p.checked.add(pfExploreKey(task.id));
    });
    _save();
  }

  // ③ التعلّم: بطاقة قصيرة بفكرة واحدة. بطاقة «العودة إلى اللغز» تعرض الجواب الأول.
  Widget _card(PfLesson lesson, int index) {
    final card = lesson.cards[index];
    final first = _p.answers[pfPuzzleKey];
    final option = first != null && first >= 0 && first < lesson.puzzle.options.length
        ? lesson.puzzle.options[first]
        : null;
    return _StepCard(
      key: ValueKey('pf-card-${card.id}'),
      icon: Icons.lightbulb_outline,
      title: tr('التعلّم', 'Learn'),
      trailing: _Badge('${index + 1}/${lesson.cards.length}'),
      children: [
        PrepContentText(card.title,
            style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800, height: 1.3)),
        const SizedBox(height: 10),
        PrepContentText(card.body, style: _bodyStyle),
        if (card.patientLink != null) ...[
          const SizedBox(height: 14),
          _Panel(
            key: const ValueKey('pf-patient-link'),
            label: tr('أهمية هذا للمريض', 'Why this matters for the patient'),
            icon: Icons.person_outline,
            children: [PrepContentText(card.patientLink!, style: _detailStyle)],
          ),
        ],
        if (card.returnsToPuzzle && option != null) ...[
          const SizedBox(height: 14),
          _Panel(
            key: const ValueKey('pf-first-answer'),
            label: tr('الإجابة الأولى عن اللغز', 'Your first answer to the puzzle'),
            icon: Icons.undo,
            lit: true,
            children: [
              PrepContentText(option.text,
                  style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.4)),
              const SizedBox(height: 6),
              PrepContentText(option.feedback, style: _detailStyle),
            ],
          ),
        ],
      ],
    );
  }

  // ④ لماذا؟ شرح مكتوب بكلمات الطالب، ثم مقارنة بالنقاط الأساسية وتقييم ذاتي.
  Widget _whyStep(PfLesson lesson) {
    final revealed = pfWhyRevealed(_p);
    final rating = _p.answers[pfWhyRatingKey];
    final length = _why.text.trim().length;
    void rate(VivaRating r) {
      setState(() => _p.answers[pfWhyRatingKey] = r.index);
      _save();
    }

    return _StepCard(
      key: const ValueKey('pf-why'),
      icon: Icons.edit_note,
      title: tr('الشرح: لماذا؟', 'Explain: why?'),
      glow: true,
      children: [
        PrepContentText(lesson.why.prompt,
            style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700, height: 1.4)),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('pf-why-input'),
          controller: _why,
          readOnly: revealed,
          minLines: 4,
          maxLines: 8,
          maxLength: 600,
          style: _bodyStyle,
          cursorColor: pTeal,
          onChanged: (v) => setState(() => _p.texts[pfWhyTextKey] = v),
          decoration: InputDecoration(
            filled: true,
            fillColor: pField,
            counterStyle: const TextStyle(color: pMuted, fontSize: 12),
            hintText: tr('بضع جمل بكلماتك الخاصة.', 'A few sentences in your own words.'),
            hintStyle: const TextStyle(color: pMuted, fontSize: 14),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: pCardBorder)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: pTeal)),
          ),
        ),
        if (!revealed) ...[
          Text(
            tr('الكتابة قبل رؤية النقاط تثبّت الفهم. لا تصحيح آلي هنا.',
                'Writing before seeing the key points makes it stick. Nothing here is marked automatically.'),
            style: _hintStyle,
          ),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            key: const ValueKey('pf-why-reveal'),
            onPressed: length < pfWhyMinChars
                ? null
                : () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    setState(() {
                      _p.texts[pfWhyTextKey] = _why.text;
                      _p.answers[pfWhyRevealedKey] = 1;
                    });
                    _save();
                  },
            style: _primaryButton,
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: Text(tr('مقارنة بالنقاط الأساسية', 'Compare with the key points'),
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
          ),
        ] else ...[
          const SizedBox(height: 4),
          _Panel(
            key: const ValueKey('pf-why-points'),
            label: tr('النقاط الأساسية', 'Key points'),
            icon: Icons.checklist,
            lit: true,
            children: [for (final k in lesson.why.keyPoints) _Bullet(k.text)],
          ),
          const SizedBox(height: 14),
          Text(tr('كم غطّى الشرح المكتوب من هذه النقاط؟', 'How much of this did your explanation cover?'),
              style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                  child: PrepRateButton(
                      rating: VivaRating.knew,
                      icon: Icons.check_circle,
                      color: learnGood,
                      label: tr('معظمها', 'Most of it'),
                      onTap: rate)),
              const SizedBox(width: 8),
              Expanded(
                  child: PrepRateButton(
                      rating: VivaRating.unsure,
                      icon: Icons.psychology_alt_outlined,
                      color: _amber,
                      label: tr('جزء منها', 'Part of it'),
                      onTap: rate)),
              const SizedBox(width: 8),
              Expanded(
                  child: PrepRateButton(
                      rating: VivaRating.missed,
                      icon: Icons.cancel,
                      color: learnBad,
                      label: tr('القليل', 'Very little'),
                      onTap: rate)),
            ],
          ),
          if (rating != null) ...[
            const SizedBox(height: 10),
            _Note(
              key: const ValueKey('pf-why-rated'),
              icon: Icons.bookmark_added_outlined,
              text: tr('حُفظ التقييم الذاتي: ${_ratingLabel(rating)}', 'Self-rating saved: ${_ratingLabel(rating)}'),
            ),
          ],
        ],
      ],
    );
  }

  String _ratingLabel(int rating) => switch (rating) {
        0 => tr('معظمها', 'most of it'),
        1 => tr('جزء منها', 'part of it'),
        _ => tr('القليل', 'very little'),
      };

  // ⑤ المقارنة: صورتان متشابهتان جنبًا إلى جنب. الخانات الفارغة تُملأ أولًا ثم «تحقق».
  Widget _compare(PfLesson lesson) {
    final compare = lesson.compare;
    final checked = pfCompareChecked(_p);
    final fill = compare.fillRows.toList();
    final total = fill.length * compare.columns.length;
    final right = [
      for (final r in fill)
        for (final c in compare.columns)
          if (_p.answers[pfCompareKey(r.id, c.id)] == r.answerFor(c.id)) 1,
    ].length;
    return _StepCard(
      key: const ValueKey('pf-compare'),
      icon: Icons.compare_arrows,
      title: tr('المقارنة', 'Compare'),
      glow: true,
      children: [
        PrepContentText(compare.intro, style: _bodyStyle),
        const SizedBox(height: 12),
        // المحتوى إنجليزي: العمودان بترتيب الملف من اليسار في الاتجاهين.
        Directionality(
          textDirection: prepContentDirection,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var c = 0; c < compare.columns.length; c++) ...[
                    if (c > 0) const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (compare.columns[c].figure != null) ...[
                            _PfFigure(
                              key: ValueKey('pf-compare-figure-${compare.columns[c].id}'),
                              asset: '$pfFigureDir${compare.columns[c].figure}',
                              alt: compare.columns[c].alt ?? '',
                              bundle: widget.repository.bundle,
                              height: modelHeight(context, 130, share: 0.24, max: 260),
                            ),
                            const SizedBox(height: 6),
                          ],
                          Text(compare.columns[c].title,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              for (final row in compare.rows) ...[
                const SizedBox(height: 12),
                Text(row.label, style: _labelStyle),
                const SizedBox(height: 6),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var c = 0; c < compare.columns.length; c++) ...[
                        if (c > 0) const SizedBox(width: 8),
                        Expanded(child: _cell(row, compare.columns[c], checked)),
                      ],
                    ],
                  ),
                ),
                if (checked && row.note != null) ...[
                  const SizedBox(height: 6),
                  Text(row.note!, key: ValueKey('pf-compare-note-${row.id}'), style: _hintStyle),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (!checked)
          ElevatedButton.icon(
            key: const ValueKey('pf-compare-check'),
            onPressed: pfCompareFilled(lesson, _p)
                ? () {
                    setState(() => _p.answers[pfCompareCheckedKey] = 1);
                    _save();
                  }
                : null,
            style: _primaryButton,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: Text(tr('تحقق', 'Check'), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
          )
        else
          _Note(
            key: const ValueKey('pf-compare-score'),
            icon: right == total ? Icons.check_circle_outline : Icons.info_outline,
            text: tr('الخانات الصحيحة: $right من $total', 'Cells correct: $right of $total'),
          ),
      ],
    );
  }

  Widget _cell(PfRow row, PfColumn column, bool checked) {
    final answer = row.cells[column.id]!;
    if (!row.fill) {
      return Container(
        padding: const EdgeInsets.all(10),
        decoration: _box(),
        child: Text(answer, style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.4)),
      );
    }
    final picked = _p.answers[pfCompareKey(row.id, column.id)];
    final text = picked == null || picked < 0 || picked >= row.choices.length ? null : row.choices[picked];
    final right = checked && text == answer;
    final Color border = !checked ? (text == null ? pTeal.withValues(alpha: 0.7) : pTeal) : (right ? learnGood : learnBad);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('pf-cell-${row.id}-${column.id}'),
        borderRadius: BorderRadius.circular(12),
        onTap: checked ? null : () => _choose(row, column),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: _box(border: border, fill: checked ? border.withValues(alpha: 0.10) : pField),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (text == null)
                Row(
                  children: [
                    const Icon(Icons.add_circle_outline, color: pTeal, size: 18),
                    const SizedBox(width: 6),
                    // عنوان واجهة داخل جدول محتوى: يتبع لغة التطبيق.
                    Flexible(
                      child: Text(tr('اختيار', 'Choose'),
                          textDirection: appTextDirection,
                          style: const TextStyle(color: pTeal, fontSize: 13.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                )
              else
                Text(text, style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.4)),
              if (checked) ...[
                const SizedBox(height: 6),
                Icon(right ? Icons.check_circle : Icons.cancel, color: border, size: 18),
                if (!right) ...[
                  const SizedBox(height: 4),
                  Text(answer,
                      key: ValueKey('pf-cell-answer-${row.id}-${column.id}'),
                      style: const TextStyle(color: learnGood, fontSize: 13, height: 1.4)),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _choose(PfRow row, PfColumn column) async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: pCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PrepContentText('${column.title}: ${row.label}',
                  style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              for (var i = 0; i < row.choices.length; i++)
                _ChoiceTile(
                  key: ValueKey('pf-choice-$i'),
                  text: row.choices[i],
                  selected: false,
                  onTap: () => Navigator.of(sheet).pop(i),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _p.answers[pfCompareKey(row.id, column.id)] = picked);
    _save();
  }

  // ⑥ كويز الخاتمة: سؤال في كل شاشة، مع الشرح فور الإجابة.
  Widget _quiz(PfLesson lesson, PfStep step) {
    final q = lesson.quiz[step.index];
    return _StepCard(
      key: ValueKey('pf-quiz-${q.id}'),
      icon: Icons.fact_check_outlined,
      title: tr('التدريب', 'Practice'),
      glow: true,
      trailing: _Badge('${step.index + 1}/${lesson.quiz.length}'),
      children: [
        PrepQuestionBlock(
          keyPrefix: 'pf-${step.id}',
          question: q,
          chosen: _p.answers[step.id],
          order: pfOptionOrder(q, _p.answers[pfOptionSeedKey]),
          onChoose: (o) {
            setState(() => _p.answers[step.id] = o);
            _save();
          },
        ),
      ],
    );
  }

  // الخاتمة: العودة إلى اللغز، النتيجة، أهم ثلاث نقاط، رابط محايد لمكتبة المحطات، والمصادر.
  Widget _finish(PfLesson lesson) {
    final correct = pfQuizCorrect(lesson, _p);
    final rating = _p.answers[pfWhyRatingKey];
    final library = lesson.stationLibrary;
    final openLibrary = widget.stationLibraryBuilder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _puzzleReview(lesson),
        const SizedBox(height: 12),
        AdaptiveGrid(maxColumns: 2, minItemWidth: 380, children: [
          _StepCard(
            key: const ValueKey('pf-result'),
            icon: Icons.emoji_events_outlined,
            title: tr('النتيجة', 'Your result'),
            trailing: _Badge(tr('مكتمل', 'Completed'), lit: true, ltr: false, icon: Icons.check_circle),
            children: [
              Text(
                tr('الكويز النهائي: $correct من ${lesson.quiz.length}', 'Final quiz: $correct of ${lesson.quiz.length}'),
                key: const ValueKey('pf-result-score'),
                style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              _Bar(lesson.quiz.isEmpty ? 0 : correct / lesson.quiz.length),
              const SizedBox(height: 14),
              for (var i = 0; i < lesson.quiz.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _NumberDot(i + 1),
                      const SizedBox(width: 10),
                      Expanded(child: PrepContentText(lesson.quiz[i].question.text, style: _detailStyle)),
                      const SizedBox(width: 8),
                      Icon(
                        _p.answers[pfQuizKey(lesson.quiz[i].id)] == lesson.quiz[i].answer
                            ? Icons.check_circle
                            : Icons.cancel,
                        color: _p.answers[pfQuizKey(lesson.quiz[i].id)] == lesson.quiz[i].answer ? learnGood : learnBad,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              if (rating != null)
                _Note(
                  icon: Icons.edit_note,
                  text: tr('«لماذا؟» تقييم ذاتي: ${_ratingLabel(rating)}', '"Why?" self-rating: ${_ratingLabel(rating)}'),
                ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const ValueKey('pf-restart'),
                onPressed: () => _restart(lesson),
                style: _outlineButton,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(tr('إعادة الدرس', 'Restart the lesson')),
              ),
            ],
          ),
          _StepCard(
            key: const ValueKey('pf-key-points'),
            icon: Icons.star_outline,
            title: tr('أهم النقاط', 'Key points'),
            children: [
              for (var k = 0; k < lesson.keyPoints.length; k++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _NumberDot(k + 1),
                      const SizedBox(width: 10),
                      Expanded(child: PrepContentText(lesson.keyPoints[k], style: _bodyStyle)),
                    ],
                  ),
                ),
            ],
          ),
        ]),
        if (library != null && !lesson.clinical && openLibrary != null)
          // سنة قبل سريرية: «إنهاء» هو الزر الأساسي، وهذا رابط صغير.
          Center(
            child: TextButton(
              key: const ValueKey('pf-station-optional'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: openLibrary)),
              style: TextButton.styleFrom(foregroundColor: pTeal),
              child: Text(tr('اختياري: لقاء مريض (وضع التدريب)', 'Optional: meet a patient (practice mode)'),
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5)),
            ),
          ),
        if (library != null && lesson.clinical) ...[
          const SizedBox(height: 12),
          _StepCard(
            key: const ValueKey('pf-station-card'),
            icon: Icons.assignment_outlined,
            title: tr('الخطوة التالية: لقاء مريض', 'Next step: meet a patient'),
            lit: openLibrary != null,
            children: [
              PrepContentText(library.invite, style: _bodyStyle),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                key: const ValueKey('pf-station-library'),
                onPressed: openLibrary == null
                    ? null
                    : () => Navigator.of(context).push(MaterialPageRoute(builder: openLibrary)),
                style: _primaryButton,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(tr('فتح مكتبة المحطات', 'Open the station library'),
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
              ),
              if (openLibrary == null) ...[
                const SizedBox(height: 6),
                Text(tr('المكتبة تحتاج تسجيل الدخول واتصالًا بالخادم.', 'The library needs a login and a server connection.'),
                    style: _hintStyle),
              ],
            ],
          ),
        ],
        const SizedBox(height: 12),
        _StepCard(
          key: const ValueKey('pf-sources'),
          icon: Icons.menu_book_outlined,
          title: tr('المصادر', 'Sources'),
          children: [
            for (final s in lesson.sources) _SourceRow(source: s, onOpen: () => _open(s.url)),
            if (lesson.needsReview) const _ReviewLine(),
          ],
        ),
        const SizedBox(height: 12),
        // الخاتمة المشتركة. النقاط الثلاث ورابط المحطة معروضة أعلاه كما كانت، فلا تتكرّر فيها.
        LessonEnding(
          lessonId: lesson.id,
          title: widget.lessonRef.title,
          stationIsMain: _stationFirst(lesson),
          store: _store,
          bundle: widget.repository.bundle,
        ),
      ],
    );
  }

  /// مكتبة المحطات هي الخطوة التالية الأساسية (سنة سريرية، والمكتبة متاحة).
  bool _stationFirst(PfLesson lesson) =>
      lesson.clinical && lesson.stationLibrary != null && widget.stationLibraryBuilder != null;

  /// اللغز مرة أخرى: الإجابة الأولى بجانب الأفضل، وجملة واحدة تقول لماذا.
  Widget _puzzleReview(PfLesson lesson) {
    final options = lesson.puzzle.options;
    final review = lesson.puzzleReview;
    final first = _p.answers[pfPuzzleKey];
    final hasFirst = first != null && first >= 0 && first < options.length;
    final same = first == review.bestOption;
    Widget answer(String key, String label, IconData icon, int option, {bool good = false}) => _Panel(
          key: ValueKey(key),
          label: label,
          icon: icon,
          lit: good,
          children: [PrepContentText(options[option].text, style: _bodyStyle)],
        );
    return _StepCard(
      key: const ValueKey('pf-puzzle-review'),
      icon: Icons.psychology_alt_outlined,
      title: tr('عودة إلى اللغز', 'Back to the puzzle'),
      lit: true,
      children: [
        PrepContentText(lesson.puzzle.question, style: _bodyStyle),
        const SizedBox(height: 12),
        AdaptiveGrid(maxColumns: 2, minItemWidth: 250, children: [
          if (hasFirst && !same)
            answer('pf-review-first', tr('الإجابة الأولى', 'Your first answer'), Icons.undo, first),
          answer(
              'pf-review-best',
              same
                  ? tr('الإجابة الأولى كانت الصحيحة', 'Your first answer was the correct one')
                  : tr('الإجابة الصحيحة', 'The correct answer'),
              Icons.check_circle_outline,
              review.bestOption,
              good: true),
        ]),
        const SizedBox(height: 12),
        PrepContentText(review.why, textKey: const ValueKey('pf-review-why'), style: _bodyStyle),
      ],
    );
  }

  Future<void> _open(Uri url) async {
    final ok = await (widget.opener ?? openInExternalBrowser)(url);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('تعذّر فتح الرابط.', 'Could not open the link.'))));
    }
  }
}

/// يفتح درس «المريض أولًا» بمعرّفه من الفهرس (رابط المنهج الحلزوني وخطة الدراسة).
/// معرّف غير موجود أو درس غير متاح ⇒ رسالة، بلا تعطّل.
class PatientFirstLessonByIdScreen extends StatefulWidget {
  const PatientFirstLessonByIdScreen({
    super.key,
    required this.lessonId,
    this.repository,
    this.progressStore,
    this.stationLibraryBuilder,
  });
  final String lessonId;
  final PfRepository? repository; // null = ملفات التطبيق (rootBundle)
  final PrepProgressStore? progressStore;
  final WidgetBuilder? stationLibraryBuilder;

  @override
  State<PatientFirstLessonByIdScreen> createState() => _PatientFirstLessonByIdScreenState();
}

class _PatientFirstLessonByIdScreenState extends State<PatientFirstLessonByIdScreen> {
  late final PfRepository _repo = widget.repository ?? PfRepository();
  late Future<PfLessonRef?> _future = _find();

  Future<PfLessonRef?> _find() async {
    if (!isPrepLessonId(widget.lessonId)) return null;
    final ref = (await _repo.catalog()).byId(widget.lessonId);
    return ref != null && ref.available ? ref : null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PfLessonRef?>(
      future: _future,
      builder: (context, snap) {
        final ref = snap.data;
        if (ref != null) {
          return PatientFirstLessonScreen(
            lessonRef: ref,
            repository: _repo,
            progressStore: widget.progressStore,
            stationLibraryBuilder: widget.stationLibraryBuilder,
          );
        }
        return PrepScaffold(
          title: tr('الدرس', 'Lesson'),
          child: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator(color: pTeal))
              : snap.hasError
                  ? ErrorRetry(
                      message: tr('تعذّر تحميل الدرس.', 'Could not load the lesson.'),
                      retryLabel: tr('إعادة المحاولة', 'Retry'),
                      onRetry: () => setState(() => _future = _find()),
                    )
                  : Center(
                      key: const ValueKey('pf-lesson-missing'),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          tr('هذا الدرس غير متاح حاليًا.', 'This lesson is not available yet.'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: pMuted, fontSize: 15),
                        ),
                      ),
                    ),
        );
      },
    );
  }
}

// ── عناصر صغيرة بأسلوب بطاقات Learn / OSCE Prep ─────────────────────────────

class _Bar extends StatelessWidget {
  const _Bar(this.value, {this.height = 4});
  final double value;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: LinearProgressIndicator(
          value: value,
          minHeight: height,
          backgroundColor: pTrack,
          valueColor: const AlwaysStoppedAnimation(pTeal),
        ),
      );
}

/// «السابق» و«التالي». [lockedHint]: سطر يشرح لماذا «التالي» مقفل ([locked]).
class _NavBar extends StatelessWidget {
  const _NavBar({
    required this.first,
    required this.nextLabel,
    required this.onPrevious,
    required this.onNext,
    this.locked = false,
    this.lockedHint,
    this.quiet = false,
  });
  final bool first;
  final bool quiet; // الزر الأساسي في مكان آخر من الشاشة
  final String nextLabel;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final bool locked;
  final Widget? lockedHint;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (lockedHint != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: lockedHint,
              ),
            Row(
              children: [
                if (!first) ...[
                  SizedBox(
                    height: 50,
                    child: OutlinedButton.icon(
                      key: const ValueKey('pf-prev'),
                      onPressed: onPrevious,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: pCardBorder),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.arrow_back, size: 18), // تنعكس تلقائيًا في RTL
                      label: Text(tr('السابق', 'Previous')),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: SizedBox(
                    height: 50,
                    child: ElevatedButton.icon(
                      key: const ValueKey('pf-next'),
                      onPressed: locked ? null : onNext,
                      style: quiet
                          ? _primaryButton.copyWith(
                              backgroundColor: const WidgetStatePropertyAll(pTrack),
                              foregroundColor: const WidgetStatePropertyAll(Colors.white))
                          : _primaryButton,
                      iconAlignment: IconAlignment.end,
                      icon: const Icon(Icons.arrow_forward, size: 18),
                      label: Text(nextLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
}

/// بطاقة الخطوة: رأس (أيقونة + عنوان واجهة + شارة) ثم المحتوى.
class _StepCard extends StatelessWidget {
  const _StepCard({
    super.key,
    required this.icon,
    required this.title,
    required this.children,
    this.trailing,
    this.glow = false,
    this.lit = false,
  });
  final IconData icon;
  final String title;
  final Widget? trailing;
  final bool glow;
  final bool lit;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: lit
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(
                    colors: [pTeal.withValues(alpha: 0.20), pCard],
                    begin: AlignmentDirectional.topStart,
                    end: AlignmentDirectional.bottomEnd),
                border: Border.all(color: pTeal.withValues(alpha: 0.55)),
                boxShadow: [BoxShadow(color: pTeal.withValues(alpha: 0.16), blurRadius: 22, spreadRadius: -4)],
              )
            : cardDecoration(glow: glow),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: pField,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: pCardBorder),
                  ),
                  child: Icon(icon, color: pTeal, size: 23),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: _titleStyle)),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
            const SizedBox(height: 14),
            ...children,
          ],
        ),
      );
}

/// شارة صغيرة. الأرقام تُقرأ من اليسار في الاتجاهين؛ [ltr] = false لنص بلغة الواجهة.
class _Badge extends StatelessWidget {
  const _Badge(this.label, {super.key, this.lit = false, this.ltr = true, this.icon});
  final String label;
  final bool lit;
  final bool ltr;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: lit ? pTeal.withValues(alpha: 0.16) : pField,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: lit ? pTeal.withValues(alpha: 0.6) : pCardBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: lit ? pTeal : pMuted),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(label,
                  textDirection: ltr ? TextDirection.ltr : null,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: lit ? pTeal : pMuted, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
}

class _NumberDot extends StatelessWidget {
  const _NumberDot(this.number);
  final int number;

  @override
  Widget build(BuildContext context) => Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: pTeal.withValues(alpha: 0.12),
          shape: BoxShape.circle,
          border: Border.all(color: pTeal.withValues(alpha: 0.5)),
        ),
        child: Text('$number', style: const TextStyle(color: pTeal, fontSize: 13, fontWeight: FontWeight.w700)),
      );
}

class _PatientAvatar extends StatelessWidget {
  const _PatientAvatar();

  @override
  Widget build(BuildContext context) => Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: pField,
          border: Border.all(color: pTeal.withValues(alpha: 0.7), width: 2),
        ),
        child: const Icon(Icons.person_outline, color: pTeal, size: 28),
      );
}

/// خيار يُضغط (اللغز، خيارات خانة المقارنة). بلا صح/خطأ: المختار يُبرز فقط.
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({super.key, required this.text, required this.selected, required this.onTap});
  final String text;
  final bool selected;
  final VoidCallback? onTap; // null = مقفل

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: _box(
                  border: selected ? pTeal : pCardBorder, fill: selected ? pTeal.withValues(alpha: 0.10) : null),
              child: Row(
                children: [
                  Expanded(
                      child: PrepContentText(text,
                          style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.4))),
                  if (selected) ...[
                    const SizedBox(width: 8),
                    const Icon(Icons.radio_button_checked, color: pTeal, size: 20),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
}

/// بنية وُجدت: الاسم والمعلومة. الضغط يُظهرها مرة أخرى في النموذج (null = لا نموذج).
class _StructureTile extends StatelessWidget {
  const _StructureTile({required this.structure, required this.selected, required this.onTap});
  final PfStructure structure;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('pf-structure-${structure.id}'),
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: _box(
                  border: selected ? pTeal : pTeal.withValues(alpha: 0.4),
                  fill: pTeal.withValues(alpha: selected ? 0.12 : 0.05)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.check_circle, color: pTeal, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PrepContentText(structure.label,
                            style: const TextStyle(color: pTeal, fontSize: 15.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        PrepContentText(structure.fact,
                            textKey: ValueKey('pf-fact-${structure.id}'),
                            style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.45)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// صندوق داخل البطاقة بعنوان صغير (عودة إلى المريض، الجواب الأول، النقاط الأساسية).
class _Panel extends StatelessWidget {
  const _Panel({super.key, required this.label, required this.icon, required this.children, this.lit = false});
  final String label;
  final IconData icon;
  final bool lit;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: _box(border: lit ? pTeal.withValues(alpha: 0.55) : pCardBorder, fill: pField),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: pTeal, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text(label, style: _labelStyle)),
              ],
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      );
}

/// سطر ملاحظة بأيقونة. [content] = نص من ملف الدرس (إنجليزي، من اليسار).
class _Note extends StatelessWidget {
  const _Note({super.key, required this.icon, required this.text, this.content = false});
  final IconData icon;
  final String text;
  final bool content;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        textDirection: content ? prepContentDirection : null,
        children: [
          Icon(icon, color: pMuted, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, textDirection: content ? prepContentDirection : null, style: _hintStyle),
          ),
        ],
      );
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          textDirection: prepContentDirection,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Container(
                  width: 6, height: 6, decoration: const BoxDecoration(color: pTeal, shape: BoxShape.circle)),
            ),
            const SizedBox(width: 10),
            Expanded(child: PrepContentText(text, style: _bodyStyle)),
          ],
        ),
      );
}

class _ReviewLine extends StatelessWidget {
  const _ReviewLine();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          tr('المحتوى بانتظار مراجعة طبيب.', 'Content is pending a doctor\'s review.'),
          key: const ValueKey('pf-needs-review'),
          style: const TextStyle(color: pMuted, fontSize: 12, height: 1.4),
        ),
      );
}

/// مصدر في شاشة المصادر: العنوان (يفتح الرابط)، ثم الرخصة وسطر النسبة إن وُجدا.
class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.source, required this.onOpen});
  final PfSource source;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('pf-source-${source.id}'),
            borderRadius: BorderRadius.circular(10),
            onTap: onOpen,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Directionality(
                textDirection: prepContentDirection,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(source.title,
                              style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.4)),
                          if (source.licence != null)
                            Text('Licence: ${source.licence}',
                                key: ValueKey('pf-licence-${source.id}'),
                                style: const TextStyle(color: pTeal, fontSize: 12, height: 1.4)),
                          if (source.attribution != null)
                            Text(source.attribution!,
                                key: ValueKey('pf-attribution-${source.id}'),
                                style: const TextStyle(color: pMuted, fontSize: 12, height: 1.4)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.open_in_new, color: pMuted, size: 16),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

/// رسم توضيحي (SVG من assets) مع وصف بديل. ملف غائب أو تالف ⇒ يُعرض الوصف نصًّا.
class _PfFigure extends StatefulWidget {
  const _PfFigure({super.key, required this.asset, required this.alt, required this.bundle, this.height});
  final String asset;
  final String alt;
  final AssetBundle bundle;
  final double? height; // null = يملأ المكان المتاح

  @override
  State<_PfFigure> createState() => _PfFigureState();
}

class _PfFigureState extends State<_PfFigure> {
  late final Future<String?> _svg = _read();

  Future<String?> _read() async {
    try {
      return await widget.bundle.loadString(widget.asset);
    } catch (_) {
      return null;
    }
  }

  Widget _altText() => Center(
        child: Text(widget.alt,
            textDirection: prepContentDirection, textAlign: TextAlign.center, style: _hintStyle),
      );

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
        future: _svg,
        builder: (context, snap) {
          final svg = snap.data;
          return Semantics(
            image: true,
            label: widget.alt,
            child: Container(
              width: double.infinity,
              height: widget.height,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: pField,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: pCardBorder),
              ),
              child: svg == null
                  ? (snap.connectionState == ConnectionState.done ? _altText() : const SizedBox.shrink())
                  : SvgPicture.string(svg, fit: BoxFit.contain, errorBuilder: (_, _, _) => _altText()),
            ),
          );
        },
      );
}
