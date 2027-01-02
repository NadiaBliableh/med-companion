import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../abg_trainer/abg_screens.dart';
import '../ecg_trainer/ecg_screens.dart';
import '../l10n/app_language.dart';
import '../learn/learn_cards.dart';
import '../learn/learn_widgets.dart';
import '../learn/lesson_ending.dart';
import '../osce/osce_models.dart';
import '../osce/patient_station_screen.dart';
import '../profile/profile_theme.dart';
import 'prep_activities.dart';
import 'prep_activity_widgets.dart';
import 'prep_journey.dart';
import 'prep_content_text.dart';
import 'prep_models.dart';
import 'prep_progress.dart';
import 'prep_repository.dart';
import 'prep_screens.dart';
import 'prep_values.dart';
import '../services/activity_reporter.dart';

const Color _good = learnGood;
const Color _bad = learnBad;

const TextStyle _titleStyle =
    TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700);
const TextStyle _bodyStyle = TextStyle(color: Colors.white, fontSize: 15, height: 1.45);
const TextStyle _detailStyle = TextStyle(color: pMuted, fontSize: 14, height: 1.45);
const TextStyle _hintStyle = TextStyle(color: pMuted, fontSize: 13.5, height: 1.4);

String _norm(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

IconData _sectionIcon(String id) => switch (id) {
      'objectives' => Icons.flag_outlined,
      'history' => Icons.forum_outlined,
      'examination' => Icons.accessibility_new_outlined,
      'investigations' => Icons.biotech_outlined,
      _ => Icons.warning_amber_outlined,
    };

String _sectionTitle(String id) => switch (id) {
      'objectives' => tr('أهداف التعلّم', 'Learning objectives'),
      'history' => tr('التاريخ المرضي المركّز', 'Focused history'),
      'examination' => tr('خطوات الفحص', 'Examination steps'),
      'investigations' => tr('الفحوصات', 'Investigations'),
      _ => tr('الأخطاء الشائعة', 'Common mistakes'),
    };

String get _reviewLabel => tr('مراجعة القسم', 'Review section');

/// شاشة الدرس كتحضير لغرفة الامتحان: فكرة واحدة في كل شاشة، «السابق»/«التالي»،
/// شريط تقدّم، وحفظ الموضع والإجابات على الجهاز (يُستأنف الدرس من حيث توقف).
class PrepLessonScreen extends StatefulWidget {
  const PrepLessonScreen({
    super.key,
    required this.lessonRef,
    required this.repository,
    this.loadCases,
    this.progressStore,
    this.opener,
  });
  final PrepLessonRef lessonRef;
  final PrepRepository repository;
  final PrepCaseLoader? loadCases;
  final PrepProgressStore? progressStore; // null = تخزين الجهاز
  final LinkOpener? opener; // فتح روابط «للتعمق» (يُستبدَل في الاختبارات)

  @override
  State<PrepLessonScreen> createState() => _PrepLessonScreenState();
}

class _PrepLessonScreenState extends State<PrepLessonScreen> {
  late final PrepProgressStore _store = widget.progressStore ?? SecurePrepProgressStore();
  late Future<PrepLesson> _future = _load();
  OsceCase? _practiceCase; // الحالة المرتبطة إن وُجدت على الخادم

  PrepProgress _all = PrepProgress();
  PrepLessonProgress _p = PrepLessonProgress(); // تقدّم هذا الدرس (الإجابات وخطوات الفحص)
  List<PrepJourneyStep> _steps = const [];
  int _index = 0;
  int? _returnTo; // الشاشة التي جاء منها رابط «مراجعة القسم»

  /// I-734: بعد تغيير الخطوة تُهمل ضغطة ثانية على «التالي» لهذه المدة (ضغطتان سريعتان كانتا
  /// تتخطّيان خطوة لم تُقرأ).
  static const nextHold = Duration(milliseconds: 300);
  Timer? _nextHeld;

  void _forward(int to) {
    if (_nextHeld?.isActive ?? false) return;
    _nextHeld = Timer(nextHold, () {});
    _go(to);
  }

  @override
  void dispose() {
    _nextHeld?.cancel();
    super.dispose();
  }
  final Set<String> _openAnswers = {}; // أسئلة الممتحنين المكشوفة إجاباتها

  // جلسات الأنشطة: تبقى ما دام الدرس مفتوحًا.
  SpotSession? _spot;
  OrderSession? _order;
  VivaSession? _viva;
  int _orderRound = 0;

  Future<PrepLesson> _load() async {
    final lesson = await widget.repository.lesson(widget.lessonRef);
    final all = await _store.load();
    _all = all;
    _p = all.of(lesson.id);
    // لبطاقة «المتابعة» في Learn. يُنتظر الحفظ هنا (والدرس ما زال يُحمَّل) فلا يبقى معلّقًا بعده.
    _p.markOpened();
    await _store.save(all);
    _steps = prepJourney(lesson);
    _newSessions(lesson);
    // الاستئناف من آخر شاشة. درس انتهى عند النتيجة يُفتح من أوله (والإجابات محفوظة).
    final at = _steps.indexWhere((s) => s.id == _p.lastStep);
    _index = at <= 0 || at == _steps.length - 1 ? 0 : at;
    _findPracticeCase(lesson); // لا ننتظرها: الدرس يظهر فورًا
    return lesson;
  }

  void _newSessions(PrepLesson lesson) {
    final spot = lesson.spot;
    _spot = spot == null
        ? null
        : SpotSession(segments: {for (final s in spot.segments) s.id: s.mistake});
    _newOrder(lesson);
    final examiner = lesson.examiner;
    _viva = examiner == null || examiner.questions.isEmpty
        ? null
        : VivaSession(
            questionIds: [for (final q in examiner.questions) q.id],
            totalSeconds: examiner.seconds);
  }

  void _newOrder(PrepLesson lesson) {
    _order = lesson.orderSteps.length > 1
        ? OrderSession(
            correct: lesson.orderSteps, seed: OrderSession.seedOf(lesson.id) + _orderRound)
        : null;
  }

  // فشل الجلب أو غياب الحالة ⇒ لا زر. الدرس نفسه لا يحتاج الخادم.
  // بالمفتاح الثابت أولًا (الخادم يُرجع case_key فقط عند البحث به)؛ خادم أقدم يتجاهل
  // ?case_key= ويُرجع القائمة بالعناوين الكاملة ⇒ احتياط بالعنوان كما كان.
  Future<void> _findPracticeCase(PrepLesson lesson) async {
    final practice = lesson.practice;
    final load = widget.loadCases;
    if (practice == null || load == null) return;
    try {
      final key = practice.caseKey.trim();
      final cases = await load(caseKey: key.isEmpty ? null : key);
      final want = _norm(practice.caseTitle);
      OsceCase? found;
      for (final c in cases) {
        if (key.isNotEmpty && c.caseKey == key) {
          found = c;
          break;
        }
        if (c.caseKey == null && _norm(c.title) == want) found ??= c;
      }
      if (found != null && mounted) setState(() => _practiceCase = found);
    } catch (_) {}
  }

  void _save() => _store.save(_all);

  /// نشاط (viva/spot/order) انتهى ⇒ حدث للـstreak. لا يُنتظر.
  void _activityDone(String activity) =>
      ActivityReporter.record(ActivityKind.oscePrepActivity, '${widget.lessonRef.id}:$activity');

  bool _right(PrepJourneyStep s) => _p.answers[s.id] == s.question?.answer;

  /// الانتقال إلى شاشة: يُحفظ الموضع وأبعد نقطة، والوصول للنتيجة يعني «مكتمل».
  void _go(int to) {
    final i = to.clamp(0, _steps.length - 1);
    setState(() {
      _index = i;
      if (_returnTo == i) _returnTo = null;
      _p.total = _steps.length;
      if (i > _p.furthest) _p.furthest = i;
      _p.lastStep = _steps[i].id;
      if (_steps[i].kind == PrepStepKind.result) {
        final quiz = _steps.where((s) => s.kind == PrepStepKind.quiz).toList();
        _p.completed = true;
        ActivityReporter.record(ActivityKind.oscePrepLesson, widget.lessonRef.id); // للـstreak
        _p.quizTotal = quiz.length;
        _p.quizCorrect = quiz.where(_right).length;
      }
    });
    _save();
  }

  /// رابط «مراجعة القسم ②»: يفتح أول شاشة في القسم ويتذكّر مكان العودة.
  void _review(String? section) {
    final start = prepSectionStart(_steps, section);
    if (start < 0) return;
    final from = _index;
    _go(start);
    setState(() => _returnTo = from);
  }

  void _restart(PrepLesson lesson) {
    setState(() {
      _p.restart();
      _openAnswers.clear();
      _returnTo = null;
      _orderRound = 0;
      _newSessions(lesson);
    });
    _go(0);
  }

  // انتهاء جولة «أسئلة الممتحن»: «لم أعرفها» تُحفظ للمراجعة لاحقًا، و«عرفتها» تُشطب منها.
  void _vivaFinished() {
    final viva = _viva;
    if (viva == null) return;
    setState(() {
      _p.reviewLater.addAll(viva.missedIds);
      _p.reviewLater.removeAll(viva.knewIds);
    });
    _activityDone('viva');
    _save();
  }

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      title: widget.lessonRef.title.text,
      child: FutureBuilder<PrepLesson>(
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

  Widget _player(PrepLesson lesson) {
    final steps = _steps;
    final i = _index.clamp(0, steps.length - 1);
    final step = steps[i];
    final locked = step.isQuestion && !_p.answers.containsKey(step.id);
    final last = i == steps.length - 1;
    final back = _returnTo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: _Progress(current: i + 1, total: steps.length, completed: _p.completed),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            child: SingleChildScrollView(
              key: ValueKey('prep-step-${step.id}'),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SizedBox(width: double.infinity, child: _body(lesson, step)),
            ),
          ),
        ),
        _NavBar(
          first: i == 0,
          locked: locked,
          returnLabel: back == null || back == i
              ? null
              : (steps[back].kind == PrepStepKind.result
                  ? tr('العودة إلى النتيجة', 'Back to the result')
                  : tr('العودة إلى السؤال', 'Back to the question')),
          onReturn: () => _go(back ?? i),
          nextLabel: i == 0
              ? tr('بدء الدرس', 'Start the lesson')
              : (last ? tr('إنهاء', 'Finish') : tr('التالي', 'Next')),
          // شاشة النتيجة: الزر الأساسي هو المحطة أو «الخطوة التالية» في الخاتمة المشتركة. «إنهاء» ثانوي.
          quiet: last,
          onPrevious: () => _go(i - 1),
          onNext: last ? () => Navigator.of(context).maybePop() : () => _forward(i + 1),
        ),
      ],
    );
  }

  Widget _body(PrepLesson lesson, PrepJourneyStep step) {
    switch (step.kind) {
      case PrepStepKind.scenario:
        return _scenario(lesson);
      case PrepStepKind.pre:
        return _StepCard(
          key: const ValueKey('prep-pre-question'),
          icon: Icons.lightbulb_outline,
          title: tr('سؤال قبل البدء', 'Before you start'),
          glow: true,
          children: [
            Text(
              tr('محاولة الإجابة قبل القراءة تساعد على تثبيت المعلومة.',
                  'Trying to answer before reading helps the lesson stick.'),
              style: _hintStyle,
            ),
            const SizedBox(height: 14),
            _question('prep-pre', step),
          ],
        );
      case PrepStepKind.objectives:
        return _StepCard(
          key: const ValueKey('prep-objectives'),
          icon: _sectionIcon('objectives'),
          title: _sectionTitle('objectives'),
          children: [
            _figure(lesson, 'objectives'),
            for (final o in lesson.objectives) _Bullet(o),
          ],
        );
      case PrepStepKind.content:
        return _content(lesson, step);
      case PrepStepKind.checkpoint:
        return _StepCard(
          key: ValueKey('prep-checkpoint-${step.section}'),
          icon: Icons.quiz_outlined,
          title: tr('سؤال تحقق', 'Checkpoint'),
          glow: true,
          trailing: _SectionTag(step.section!),
          children: [
            Text(
              tr('سؤال واحد عن قسم «${_sectionTitle(step.section!)}».',
                  'One question on "${_sectionTitle(step.section!)}".'),
              style: _hintStyle,
            ),
            const SizedBox(height: 14),
            _question(step.id, step),
            _reviewLink(step),
          ],
        );
      case PrepStepKind.order:
        final order = _order!;
        return _StepCard(
          key: const ValueKey('prep-order'),
          icon: Icons.swap_vert,
          title: tr('ترتيب الخطوات', 'Order the steps'),
          glow: true,
          trailing: _Badge(tr('نشاط', 'Activity'), lit: true, ltr: false),
          children: [
            PrepOrderView(
              key: ValueKey('prep-order-round-$_orderRound'),
              session: order,
              titleOf: (id) => lesson.examinationStep(id)?.title.text ?? id,
              onChanged: () {
                setState(() {});
                if (order.solved) _activityDone('order');
              },
              onReset: () => setState(() {
                _orderRound++;
                _newOrder(lesson);
              }),
            ),
          ],
        );
      case PrepStepKind.spot:
        return _StepCard(
          key: const ValueKey('prep-spot'),
          icon: Icons.search,
          title: tr('اكتشاف الخطأ', 'Spot the mistake'),
          glow: true,
          trailing: _Badge(tr('نشاط', 'Activity'), lit: true, ltr: false),
          children: [
            PrepSpotView(
                session: _spot!,
                spot: lesson.spot!,
                onChanged: () {
                  setState(() {});
                  if (_spot?.checked ?? false) _activityDone('spot');
                }),
            const SizedBox(height: 10),
            _reportsNote(),
          ],
        );
      case PrepStepKind.examiner:
        return _examiner(lesson, step);
      case PrepStepKind.mistakes:
        return _StepCard(
          key: const ValueKey('prep-examiner-mistakes'),
          icon: Icons.report_problem_outlined,
          title: tr('أخطاء حقيقية في غرف النجاح', 'Real mistakes in An-Najah rooms'),
          children: [
            Text(
              tr('أخطاء ذكرها طلاب من دفعات سابقة بعد امتحانهم.',
                  'Mistakes that students from past batches reported after their exam.'),
              style: _hintStyle,
            ),
            const SizedBox(height: 12),
            for (final m in step.texts) _Bullet(m, color: _bad),
            _reportsNote(),
          ],
        );
      case PrepStepKind.keyPoints:
        return _StepCard(
          key: const ValueKey('prep-key-points'),
          icon: Icons.star_outline,
          title: tr('أهم النقاط', 'Key points'),
          lit: true,
          children: [
            for (var p = 0; p < lesson.keyPoints.length; p++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _NumberDot(p + 1),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ValueText(
                          text: lesson.keyPoints[p].text,
                          source: lesson.keyPoints[p].source,
                          style: _bodyStyle),
                    ),
                  ],
                ),
              ),
          ],
        );
      case PrepStepKind.quiz:
        final quiz = _steps.where((s) => s.kind == PrepStepKind.quiz).toList();
        return _StepCard(
          key: ValueKey('prep-quiz-${step.question!.id}'),
          icon: Icons.fact_check_outlined,
          title: tr('الكويز النهائي', 'Final quiz'),
          glow: true,
          trailing: _Badge('${quiz.indexOf(step) + 1}/${quiz.length}'),
          children: [
            if (step.section != null) ...[
              Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _SectionTag(step.section!, named: true)),
              const SizedBox(height: 12),
            ],
            _question(step.id, step),
            _reviewLink(step),
          ],
        );
      case PrepStepKind.viva:
        return _StepCard(
          key: const ValueKey('prep-viva'),
          icon: Icons.timer_outlined,
          title: tr('أسئلة الممتحن', 'Examiner viva'),
          glow: true,
          trailing: _Badge(tr('نشاط', 'Activity'), lit: true, ltr: false),
          children: [
            PrepVivaView(
              session: _viva!,
              questions: lesson.examiner!.questions,
              onFinished: _vivaFinished,
            ),
          ],
        );
      case PrepStepKind.result:
        return _result(lesson);
    }
  }

  Widget _question(String keyPrefix, PrepJourneyStep step) => PrepQuestionBlock(
        keyPrefix: keyPrefix,
        question: step.question!,
        chosen: _p.answers[step.id],
        onChoose: (o) {
          setState(() => _p.answers[step.id] = o);
          _save();
        },
      );

  /// تحت سؤال أُجيب خطأ: رابط يعيد إلى قسمه.
  Widget _reviewLink(PrepJourneyStep step) {
    final number = prepSectionNumber(step.section);
    if (number == 0 || !_p.answers.containsKey(step.id) || _right(step)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LearnReviewLink(
        buttonKey: ValueKey('prep-review-${step.id}'),
        number: number,
        label: _reviewLabel,
        onPressed: () => _review(step.section),
      ),
    );
  }

  Widget _reportsNote() => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          tr('المصدر: تقارير OSCE السابقة في النجاح. المحتوى بانتظار مراجعة طبيب.',
              'Source: An-Najah past OSCE reports. Content is pending a doctor\'s review.'),
          style: const TextStyle(color: pMuted, fontSize: 12, height: 1.4),
        ),
      );

  Widget _figure(PrepLesson lesson, String section) {
    final figure = lesson.figureAsset(section);
    return figure == null
        ? const SizedBox.shrink()
        : _Figure(
            key: ValueKey('prep-figure-$section'), asset: figure, bundle: widget.repository.bundle);
  }

  /// بطاقة السيناريو: المريض، ما سيطلبه الممتحن، ووقت الغرفة.
  Widget _scenario(PrepLesson lesson) {
    final scenario = lesson.scenario;
    final minutes = scenario?.minutes;
    final questions = _steps.where((s) => s.isQuestion).length;
    final activities = _steps
        .where((s) =>
            s.kind == PrepStepKind.order ||
            s.kind == PrepStepKind.spot ||
            s.kind == PrepStepKind.viva)
        .length;
    return _StepCard(
      key: const ValueKey('prep-scenario-card'),
      icon: Icons.meeting_room_outlined,
      title: tr('غرفة الامتحان', 'The exam room'),
      glow: true,
      trailing: minutes == null
          ? null
          : _Badge(tr('$minutes دقائق', '$minutes min'),
              key: const ValueKey('prep-scenario-time'),
              lit: true,
              ltr: false,
              icon: Icons.timer_outlined),
      children: [
        PrepContentText(lesson.title.text,
            style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 14),
        if (scenario == null)
          PrepContentText(lesson.summary.text, textKey: const ValueKey('prep-scenario'), style: _detailStyle)
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _PatientAvatar(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Label(tr('المريض', 'The patient')),
                    PrepContentText(scenario.vignette.text,
                        textKey: const ValueKey('prep-scenario'), style: _bodyStyle),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _Label(tr('ما سيطلبه الممتحن', 'What the examiner will ask')),
          PrepContentText(scenario.task.text, textKey: const ValueKey('prep-scenario-task'), style: _bodyStyle),
          if (scenario.note != null) ...[
            const SizedBox(height: 14),
            Container(
              key: const ValueKey('prep-scenario-note'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: pField,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: pCardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PrepContentText(scenario.note!.text, style: _detailStyle),
                  if (scenario.source != null) ...[
                    const SizedBox(height: 4),
                    _LatinLine(scenario.source!, fontSize: 11.5),
                  ],
                ],
              ),
            ),
          ],
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _Badge(tr('${prepSectionIds.length} أقسام', '${prepSectionIds.length} sections'),
                ltr: false),
            _Badge(tr('$questions أسئلة', '$questions questions'), ltr: false),
            if (activities > 0)
              _Badge(tr('$activities أنشطة', '$activities activities'), ltr: false),
          ],
        ),
      ],
    );
  }

  /// شاشة من قسم مرقّم: خمس نقاط على الأكثر، وتحت آخر شاشة في القسم «للتعمق».
  Widget _content(PrepLesson lesson, PrepJourneyStep step) {
    final section = step.section!;
    final exam = lesson.examination;
    final examDone = exam.where((s) => _p.checked.contains(s.id)).length;
    final isExam = section == 'examination';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StepCard(
          key: ValueKey('prep-section-$section'),
          number: prepSectionNumber(section),
          icon: _sectionIcon(section),
          title: _sectionTitle(section),
          trailing: step.pages > 1
              ? _Badge('${step.page + 1}/${step.pages}', key: const ValueKey('prep-section-page'))
              : null,
          children: [
            if (isExam && exam.isNotEmpty) ...[
              Row(
                children: [
                  Expanded(child: _Bar(examDone / exam.length)),
                  const SizedBox(width: 10),
                  _Badge('$examDone/${exam.length}',
                      key: const ValueKey('prep-exam-progress'), lit: examDone > 0),
                ],
              ),
              const SizedBox(height: 14),
            ],
            if (step.page == 0) _figure(lesson, section),
            if (step.group != null) _SubTitle(step.group!.title.text),
            ...switch (section) {
              'history' => [for (final item in step.texts) _Bullet(item)],
              'examination' => [
                  for (final s in step.steps)
                    _CheckStep(
                      step: s,
                      checked: _p.checked.contains(s.id),
                      onToggle: () {
                        setState(() => _p.checked.contains(s.id)
                            ? _p.checked.remove(s.id)
                            : _p.checked.add(s.id));
                        _save();
                      },
                    ),
                ],
              'investigations' => [
                  for (var n = 0; n < step.steps.length; n++)
                    _NumberedStep(number: step.offset + n + 1, step: step.steps[n]),
                ],
              _ => [for (final p in step.texts) _Bullet(p, color: _bad)],
            },
          ],
        ),
        if (step.lastOfSection) ...[
          const SizedBox(height: 12),
          GoDeeperSection(resources: lesson.resources[section] ?? const [], opener: widget.opener),
          // روابط صغيرة للمدرّبات الموجودة (لا تُنقل؛ بطاقة «تفسير الفحوصات» تبقى كما هي).
          if (section == 'investigations' && lesson.trainers.isNotEmpty) ...[
            const SizedBox(height: 12),
            _TrainerLinks(trainers: lesson.trainers),
          ],
        ],
      ],
    );
  }

  /// «ماذا يسأل الممتحنون في النجاح»: السؤال ظاهر، والإجابة المختصرة تظهر بالضغط.
  Widget _examiner(PrepLesson lesson, PrepJourneyStep step) => _StepCard(
        key: ValueKey('prep-${step.id}'),
        icon: Icons.record_voice_over_outlined,
        title: tr('ماذا يسأل الممتحنون في النجاح', 'What examiners ask at An-Najah'),
        trailing: step.pages > 1 ? _Badge('${step.page + 1}/${step.pages}') : null,
        children: [
          Text(
            tr('الضغط على السؤال يُظهر إجابة مختصرة.', 'Tap a question to see a short answer.'),
            style: _hintStyle,
          ),
          const SizedBox(height: 12),
          for (final q in step.examiner) _examinerQuestion(q),
          _reportsNote(),
        ],
      );

  Widget _examinerQuestion(PrepExaminerQuestion q) {
    final open = _openAnswers.contains(q.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('prep-examiner-${q.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () =>
              setState(() => open ? _openAnswers.remove(q.id) : _openAnswers.add(q.id)),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: pTrack.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: open ? pTeal.withValues(alpha: 0.55) : pCardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: q.asked
                          ? _Badge(tr('سُئل في النجاح', 'Asked at An-Najah'),
                              key: ValueKey('prep-asked-${q.id}'),
                              lit: true,
                              ltr: false,
                              icon: Icons.verified_outlined)
                          : _Badge(tr('سؤال متوقع', 'Likely question'),
                              key: ValueKey('prep-likely-${q.id}'), ltr: false),
                    ),
                    const Spacer(),
                    Icon(open ? Icons.expand_less : Icons.expand_more, color: pMuted, size: 22),
                  ],
                ),
                const SizedBox(height: 8),
                PrepContentText(q.question.text,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        height: 1.4)),
                if (open) ...[
                  const SizedBox(height: 8),
                  KeyedSubtree(
                    key: ValueKey('prep-examiner-answer-${q.id}'),
                    child: _ValueText(text: q.answer.text, source: q.source, style: _detailStyle),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// النتيجة: الكويز النهائي (مع رابط مراجعة لكل خطأ)، أسئلة التحقق، الأنشطة،
  /// قائمة «للمراجعة لاحقًا»، زر المحطة إن وُجدت، والمصادر.
  Widget _result(PrepLesson lesson) {
    final quiz = _steps.where((s) => s.kind == PrepStepKind.quiz).toList();
    final checks = _steps.where((s) => s.kind == PrepStepKind.checkpoint).toList();
    final correct = quiz.where(_right).length;
    final checksRight = checks.where(_right).length;
    final exam = lesson.examination;
    final examDone = exam.where((s) => _p.checked.contains(s.id)).length;
    final practice = lesson.practice;
    final practiceCase = _practiceCase;
    final spot = _spot;
    final order = _order;
    final viva = _viva;
    final later = _p.reviewLater.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StepCard(
          key: const ValueKey('prep-result'),
          icon: Icons.emoji_events_outlined,
          title: tr('النتيجة النهائية', 'Final result'),
          lit: true,
          trailing: _Badge(tr('مكتمل', 'Completed'),
              key: const ValueKey('prep-completed'),
              lit: true,
              ltr: false,
              icon: Icons.check_circle),
          children: [
            if (quiz.isNotEmpty) ...[
              Text(
                tr('الكويز النهائي: $correct من ${quiz.length}',
                    'Final quiz: $correct of ${quiz.length}'),
                key: const ValueKey('prep-result-score'),
                style:
                    const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              _Bar(correct / quiz.length),
              const SizedBox(height: 14),
              for (var c = 0; c < quiz.length; c++) ...[
                _ResultRow(
                  number: c + 1,
                  text: quiz[c].question!.question.text,
                  right: _right(quiz[c]),
                ),
                if (!_right(quiz[c]) && prepSectionNumber(quiz[c].section) > 0)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 36),
                    child: LearnReviewLink(
                      buttonKey: ValueKey('prep-result-review-${quiz[c].question!.id}'),
                      number: prepSectionNumber(quiz[c].section),
                      label: _reviewLabel,
                      onPressed: () => _review(quiz[c].section),
                    ),
                  ),
              ],
            ],
            if (checks.isNotEmpty)
              _Line(
                  Icons.quiz_outlined,
                  tr('أسئلة التحقق: $checksRight من ${checks.length}',
                      'Checkpoints: $checksRight of ${checks.length}'),
                  key: const ValueKey('prep-result-checks')),
            if (exam.isNotEmpty)
              _Line(
                  Icons.checklist,
                  tr('خطوات الفحص المعلَّمة: $examDone من ${exam.length}',
                      'Examination steps ticked: $examDone of ${exam.length}')),
            if (order != null)
              _Line(
                  Icons.swap_vert,
                  order.solved
                      ? tr('ترتيب الخطوات: صحيح، عدد الحركات ${order.moves}',
                          'Order the steps: solved, moves: ${order.moves}')
                      : tr('ترتيب الخطوات: لم يكتمل', 'Order the steps: not finished'),
                  key: const ValueKey('prep-result-order')),
            if (spot != null)
              _Line(
                  Icons.search,
                  spot.checked
                      ? tr('اكتشاف الخطأ: ${spot.score} من ${spot.mistakeCount}',
                          'Spot the mistake: ${spot.score} of ${spot.mistakeCount}')
                      : tr('اكتشاف الخطأ: لم يكتمل', 'Spot the mistake: not finished'),
                  key: const ValueKey('prep-result-spot')),
            if (viva != null)
              _Line(
                  Icons.timer_outlined,
                  viva.phase == VivaPhase.finished
                      ? tr('أسئلة الممتحن: عُرف ${viva.count(VivaRating.knew)} من ${viva.questionIds.length}',
                          'Examiner viva: ${viva.count(VivaRating.knew)} of ${viva.questionIds.length} known')
                      : tr('أسئلة الممتحن: لم تكتمل', 'Examiner viva: not finished'),
                  key: const ValueKey('prep-result-viva')),
            if (later > 0)
              _Line(Icons.bookmark_added_outlined,
                  tr('للمراجعة لاحقاً: $later', 'Review later: $later'),
                  key: const ValueKey('prep-review-later'), lit: true),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('prep-restart'),
              onPressed: () => _restart(lesson),
              style: OutlinedButton.styleFrom(
                  foregroundColor: pTeal, side: const BorderSide(color: pTeal)),
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(tr('إعادة الدرس', 'Restart the lesson')),
            ),
          ],
        ),
        if (practice != null && practiceCase != null) ...[
          const SizedBox(height: 16),
          TealGlow(
            radius: 12,
            opacity: 0.30,
            blur: 22,
            child: SizedBox(
              height: 50,
              child: ElevatedButton.icon(
                key: const ValueKey('prep-practice'),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => PatientStationScreen(
                    caseId: practiceCase.id,
                    caseTitle: practice.stationTitle.isEmpty
                        ? tr('محطة تدريب', 'Practice station')
                        : practice.stationTitle.text,
                  ),
                )),
                style: _primaryButton,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(tr('التدرّب في المحطة', 'Practise in the station'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ],
        if (lesson.sources.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(tr('المصادر', 'Sources'),
              style: const TextStyle(color: pMuted, fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          for (final s in lesson.sources) _LatinLine(s, fontSize: 12.5),
        ],
        const SizedBox(height: 16),
        // الخاتمة المشتركة: زر المحطة أعلاه يبقى الزر الأساسي حين يوجد.
        LessonEnding(
          lessonId: lesson.id,
          title: widget.lessonRef.title.text,
          keyPoints: [for (final k in lesson.keyPoints) k.text],
          stationIsMain: practice != null && practiceCase != null,
          store: _store,
          bundle: widget.repository.bundle,
        ),
      ],
    );
  }
}

final ButtonStyle _primaryButton = ElevatedButton.styleFrom(
  backgroundColor: pTeal,
  foregroundColor: const Color(0xFF04121A),
  disabledBackgroundColor: pTrack,
  disabledForegroundColor: pMuted,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

/// شريط التقدّم أعلى الرحلة مع العدّاد (4/9)، وعلامة «مكتمل» بعد إنهاء الدرس مرة.
class _Progress extends StatelessWidget {
  const _Progress({required this.current, required this.total, this.completed = false});
  final int current;
  final int total;
  final bool completed;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: _Bar(current / total, height: 6)),
          const SizedBox(width: 10),
          if (completed) ...[
            const Icon(Icons.check_circle,
                key: ValueKey('prep-progress-done'), color: _good, size: 18),
            const SizedBox(width: 6),
          ],
          _Badge('$current/$total', key: const ValueKey('prep-progress'), lit: true),
        ],
      );
}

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

/// «السابق» و«التالي» أسفل الشاشة. «التالي» مقفل حتى يُجاب سؤال الخطوة.
class _NavBar extends StatelessWidget {
  const _NavBar({
    required this.first,
    required this.locked,
    required this.nextLabel,
    required this.onPrevious,
    required this.onNext,
    required this.onReturn,
    this.returnLabel,
    this.quiet = false,
  });
  final bool first;
  final bool locked;
  final bool quiet; // الزر الأساسي في مكان آخر من الشاشة
  final String nextLabel;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final String? returnLabel; // بعد «مراجعة القسم»: زر العودة إلى السؤال
  final VoidCallback onReturn;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (returnLabel != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('prep-return'),
                  onPressed: onReturn,
                  style: TextButton.styleFrom(foregroundColor: pTeal),
                  icon: const Icon(Icons.undo, size: 18),
                  label: Text(returnLabel!),
                ),
              ),
            if (locked)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  tr('الإجابة على السؤال تفتح الخطوة التالية.', 'Answer the question to continue.'),
                  key: const ValueKey('prep-locked-hint'),
                  style: const TextStyle(color: pMuted, fontSize: 13),
                ),
              ),
            Row(
              children: [
                if (!first) ...[
                  SizedBox(
                    height: 50,
                    child: OutlinedButton.icon(
                      key: const ValueKey('prep-prev'),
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
                      key: const ValueKey('prep-next'),
                      onPressed: locked ? null : onNext,
                      style: quiet
                          ? _primaryButton.copyWith(
                              backgroundColor: const WidgetStatePropertyAll(pTrack),
                              foregroundColor: const WidgetStatePropertyAll(Colors.white))
                          : _primaryButton,
                      iconAlignment: IconAlignment.end,
                      icon: const Icon(Icons.arrow_forward, size: 18),
                      label: Text(nextLabel,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
}

/// بطاقة الخطوة: رأس اختياري (أيقونة أو رقم القسم + عنوان + شارة) ثم المحتوى.
class _StepCard extends StatelessWidget {
  const _StepCard({
    super.key,
    required this.children,
    this.icon,
    this.title,
    this.trailing,
    this.number,
    this.glow = false,
    this.lit = false,
  });
  final IconData? icon;
  final String? title;
  final Widget? trailing;
  final int? number; // رقم القسم (①–④) بدل مربّع الأيقونة
  final bool glow;
  final bool lit; // بطاقة بارزة (أهم النقاط، النتيجة)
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
                boxShadow: [
                  BoxShadow(color: pTeal.withValues(alpha: 0.16), blurRadius: 22, spreadRadius: -4)
                ],
              )
            : cardDecoration(glow: glow),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (icon != null && title != null) ...[
              _CardHeader(icon: icon!, title: title!, trailing: trailing, number: number),
              const SizedBox(height: 14),
            ],
            ...children,
          ],
        ),
      );
}

/// صورة المريض في بطاقة السيناريو: دائرة مؤقتة إلى أن تُجهَّز الصور الثابتة.
class _PatientAvatar extends StatelessWidget {
  const _PatientAvatar();

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('prep-patient-avatar'),
        width: 60,
        height: 60,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: pField,
          border: Border.all(color: pTeal.withValues(alpha: 0.7), width: 2),
          boxShadow: [
            BoxShadow(color: pTeal.withValues(alpha: 0.22), blurRadius: 20, spreadRadius: -4)
          ],
        ),
        child: const Icon(Icons.person_outline, color: pTeal, size: 32),
      );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(text,
            style: const TextStyle(color: pTeal, fontSize: 13, fontWeight: FontWeight.w700)),
      );
}

/// صورة توضيحية للقسم (SVG من assets). ملف غائب أو تالف ⇒ لا شيء، والقسم يُعرض كما هو.
class _Figure extends StatefulWidget {
  const _Figure({super.key, required this.asset, required this.bundle});
  final String asset;
  final AssetBundle bundle;

  @override
  State<_Figure> createState() => _FigureState();
}

class _FigureState extends State<_Figure> {
  late final Future<String?> _svg = _read();

  Future<String?> _read() async {
    try {
      return await widget.bundle.loadString(widget.asset);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
        future: _svg,
        builder: (context, snap) {
          final svg = snap.data;
          if (svg == null) return const SizedBox.shrink();
          return Container(
            width: double.infinity,
            height: 220,
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: pField,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: pCardBorder),
            ),
            child: SvgPicture.string(svg,
                fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink()),
          );
        },
      );
}

/// سطر في النتيجة: رقم السؤال، نصّه، وعلامة صح أو خطأ.
class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.number, required this.text, required this.right});
  final int number;
  final String text;
  final bool right;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _NumberDot(number),
            const SizedBox(width: 10),
            Expanded(child: PrepContentText(text, style: _detailStyle)),
            const SizedBox(width: 8),
            Icon(right ? Icons.check_circle : Icons.cancel, color: right ? _good : _bad, size: 20),
          ],
        ),
      );
}

/// سطر ملخّص في النتيجة (أيقونة + نص).
class _Line extends StatelessWidget {
  const _Line(this.icon, this.text, {super.key, this.lit = false});
  final IconData icon;
  final String text;
  final bool lit;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: lit ? pTeal : pMuted, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text,
                  style: lit
                      ? const TextStyle(
                          color: pTeal, fontSize: 14, height: 1.3, fontWeight: FontWeight.w700)
                      : const TextStyle(color: pMuted, fontSize: 14, height: 1.3)),
            ),
          ],
        ),
      );
}

/// سطر بحروف لاتينية (اسم مصدر) يبقى مقروءًا من اليسار داخل صفحة عربية،
/// ويُحاذى إلى بداية السطر في الاتجاهين.
class _LatinLine extends StatelessWidget {
  const _LatinLine(this.text, {this.fontSize = 12});
  final String text;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(text,
            textDirection: TextDirection.ltr,
            style: TextStyle(color: pMuted, fontSize: fontSize, height: 1.5)),
      );
}

/// مربّع الأيقونة بأسلوب بطاقات Learn.
class _IconBox extends StatelessWidget {
  const _IconBox(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: pField,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: pCardBorder),
        ),
        child: Icon(icon, color: pTeal, size: 23),
      );
}

/// رقم القسم داخل دائرة ممتلئة (مرسومة، لا رمز ①: ليس في كل الخطوط).
class _SectionDot extends StatelessWidget {
  const _SectionDot(this.number, {this.size = 42});
  final int number;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: pTeal, shape: BoxShape.circle),
        child: Text('$number',
            style: TextStyle(
                color: const Color(0xFF04121A),
                fontSize: size * 0.45,
                fontWeight: FontWeight.w800)),
      );
}

/// شارة «القسم ②» (أو اسم القسم مع رقمه) فوق سؤال التحقق أو سؤال الكويز.
class _SectionTag extends StatelessWidget {
  const _SectionTag(this.section, {this.named = false});
  final String section;
  final bool named;

  @override
  Widget build(BuildContext context) => Container(
        key: ValueKey('prep-section-tag-$section'),
        padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 5, 4),
        decoration: BoxDecoration(
          color: pField,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: pCardBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(named ? _sectionTitle(section) : tr('القسم', 'Section'),
                  style:
                      const TextStyle(color: pMuted, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 6),
            _SectionDot(prepSectionNumber(section), size: 20),
          ],
        ),
      );
}

/// «تمارين التفسير» تحت قسم الفحوصات: روابط صغيرة لمدرّبَي ECG وABG الموجودين
/// (نفس شكل «للتعمق»). الشاشات نفسها كما تُفتح من «تفسير الفحوصات».
class _TrainerLinks extends StatelessWidget {
  const _TrainerLinks({required this.trainers});
  final List<String> trainers; // 'ecg' و/أو 'abg'

  @override
  Widget build(BuildContext context) {
    Widget link(String id) {
      final ecg = id == 'ecg';
      return InkWell(
        key: ValueKey('prep-trainer-$id'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ecg ? const EcgExerciseListScreen() : const AbgHomeScreen(),
        )),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Icon(ecg ? Icons.monitor_heart_outlined : Icons.science_outlined,
                  color: pTeal, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(ecg ? tr('تمارين ECG', 'Practice ECG') : tr('تمارين ABG', 'Practice ABG'),
                    style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w600)),
              ),
              Icon(Icons.chevron_right, color: pMuted, size: 20),
            ],
          ),
        ),
      );
    }

    return Container(
      key: const ValueKey('prep-trainers'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
        color: pField,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pCardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.fitness_center_outlined, color: pTeal, size: 20),
            const SizedBox(width: 6),
            Expanded(
              child: Text(tr('تمارين التفسير', 'Interpretation practice'),
                  style: const TextStyle(color: pTeal, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ]),
          for (final id in trainers) link(id),
        ],
      ),
    );
  }
}

/// شارة صغيرة (عدد البنود أو التقدّم). الأرقام تُقرأ من اليسار في الاتجاهين؛
/// [ltr] = false لنص بلغة الواجهة.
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
                  style: TextStyle(
                      color: lit ? pTeal : pMuted, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.icon, required this.title, this.trailing, this.number});
  final IconData icon;
  final String title;
  final Widget? trailing;
  final int? number;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          number == null ? _IconBox(icon) : _SectionDot(number!),
          const SizedBox(width: 12),
          Expanded(
            child: number == null
                ? Text(title, style: _titleStyle)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: _titleStyle),
                      Row(
                        children: [
                          Icon(icon, color: pMuted, size: 14),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                                tr('القسم $number من ${prepSectionIds.length}',
                                    'Section $number of ${prepSectionIds.length}'),
                                style: const TextStyle(color: pMuted, fontSize: 12.5)),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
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
        child: Text('$number',
            style: const TextStyle(color: pTeal, fontSize: 13, fontWeight: FontWeight.w700)),
      );
}

/// نص قد يحمل قيمًا رقمية لها مصدر: القيم تُبرز داخل النص، وتُعرض تحته
/// كبطاقات صغيرة ملوّنة مع اسم المصدر. بلا مصدر: نص عادي.
class _ValueText extends StatelessWidget {
  const _ValueText({required this.text, required this.source, required this.style});
  final String text;
  final String? source;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final src = source;
    // الأرقام المفردة بلا وحدة (type 2، 8 أسئلة) ليست قيمًا تستحق الإبراز.
    final values =
        src == null ? const <PrepValue>[] : prepValues(text).where((v) => v.chip).toList();
    if (values.isEmpty) return PrepContentText(text, style: style);

    final spans = <TextSpan>[];
    var at = 0;
    for (final v in values) {
      if (v.start > at) spans.add(TextSpan(text: text.substring(at, v.start)));
      spans.add(TextSpan(
          text: v.label, style: const TextStyle(color: pTeal, fontWeight: FontWeight.w700)));
      at = v.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));

    final chips = <String>[];
    for (final v in values) {
      if (!chips.contains(v.label)) chips.add(v.label);
    }
    return Directionality(
      textDirection: prepContentDirection, // المحتوى إنجليزي: القيم والمصدر من اليسار
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(children: spans), style: style),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final c in chips) _ValueChip(c)],
          ),
          const SizedBox(height: 4),
          _LatinLine(src!, fontSize: 11.5),
        ],
      ),
    );
  }
}

class _ValueChip extends StatelessWidget {
  const _ValueChip(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        key: ValueKey('prep-value-$label'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: pTeal.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: pTeal.withValues(alpha: 0.55)),
        ),
        child: Text(label,
            style:
                const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
      );
}

class _SubTitle extends StatelessWidget {
  const _SubTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: PrepContentText(text,
            textKey: const ValueKey('prep-group-title'),
            style: const TextStyle(color: pTeal, fontSize: 15.5, fontWeight: FontWeight.w700)),
      );
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.item, {this.color = pTeal});
  final PrepText item;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: _ValueText(text: item.text, source: item.source, style: _bodyStyle)),
          ],
        ),
      );
}

Widget _stepText(PrepStep step, {bool done = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PrepContentText(step.title.text,
            style: TextStyle(
                color: done ? pTeal : Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700)),
        if (!step.detail.isEmpty) ...[
          const SizedBox(height: 2),
          _ValueText(text: step.detail.text, source: step.source, style: _detailStyle),
        ],
      ],
    );

class _NumberedStep extends StatelessWidget {
  const _NumberedStep({required this.number, required this.step});
  final int number;
  final PrepStep step;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _NumberDot(number),
            const SizedBox(width: 10),
            Expanded(child: _stepText(step)),
          ],
        ),
      );
}

/// خطوة فحص مع مربّع تعليم: الضغط على الصف كله يعلّمها أو يلغي تعليمها.
class _CheckStep extends StatelessWidget {
  const _CheckStep({required this.step, required this.checked, required this.onToggle});
  final PrepStep step;
  final bool checked;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Semantics(
          checked: checked,
          child: InkWell(
            key: ValueKey('prep-check-${step.id}'),
            borderRadius: BorderRadius.circular(12),
            onTap: onToggle,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: checked ? pTeal.withValues(alpha: 0.08) : pTrack.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: checked ? pTeal.withValues(alpha: 0.55) : pCardBorder),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: checked ? pTeal : Colors.transparent,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: checked ? pTeal : pMuted, width: 1.6),
                    ),
                    child: checked
                        ? const Icon(Icons.check, size: 18, color: Color(0xFF04121A))
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: _stepText(step, done: checked)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// سؤال اختيار من متعدد: الخيارات، ثم التصحيح والشرح فور الاختيار.
/// يُستعمل للسؤال الافتتاحي، أسئلة التحقق، والكويز النهائي.
/// عام لتستعمله خطة الدراسة أيضًا (study_screens.dart).
class PrepQuestionBlock extends StatelessWidget {
  const PrepQuestionBlock({
    super.key,
    required this.keyPrefix,
    required this.question,
    required this.chosen,
    required this.onChoose,
    this.order,
  });
  final String keyPrefix;
  final PrepQuestion question;
  final int? chosen;
  final ValueChanged<int> onChoose;

  /// ترتيب عرض الخيارات (فهارسها الأصلية). null = ترتيب الملف. المفاتيح و[chosen] و[onChoose]
  /// تبقى بالفهرس الأصلي، فالتصحيح لا يتأثر بالترتيب.
  final List<int>? order;

  @override
  Widget build(BuildContext context) {
    final answered = chosen != null;
    final right = chosen == question.answer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PrepContentText(question.question.text,
            style: const TextStyle(
                color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700, height: 1.4)),
        const SizedBox(height: 10),
        for (final o in _order) _option(o),
        if (answered)
          Container(
            key: ValueKey('$keyPrefix-explanation'),
            width: double.infinity,
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: pField,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: (right ? _good : _bad).withValues(alpha: 0.6)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(right ? Icons.check_circle_outline : Icons.highlight_off,
                        color: right ? _good : _bad, size: 18),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        right ? tr('إجابة صحيحة', 'Correct') : tr('إجابة غير صحيحة', 'Not correct'),
                        style: TextStyle(
                            color: right ? _good : _bad, fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _ValueText(
                    text: question.explanation.text, source: question.source, style: _detailStyle),
              ],
            ),
          ),
      ],
    );
  }

  /// [order] إن كان تبديلًا صحيحًا لكل الخيارات، وإلا ترتيب الملف.
  List<int> get _order {
    final n = question.options.length;
    final o = order;
    if (o != null && o.length == n && o.toSet().length == n && o.every((i) => i >= 0 && i < n)) return o;
    return [for (var i = 0; i < n; i++) i];
  }

  Widget _option(int o) {
    final answered = chosen != null;
    final isAnswer = o == question.answer;
    final isChosen = o == chosen;
    // بعد الإجابة: الصحيح أخضر دائمًا، والمختار الخاطئ أحمر.
    final Color border =
        !answered ? pCardBorder : (isAnswer ? _good : (isChosen ? _bad : pCardBorder));
    final IconData? mark =
        !answered ? null : (isAnswer ? Icons.check_circle : (isChosen ? Icons.cancel : null));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('$keyPrefix-$o'),
          borderRadius: BorderRadius.circular(12),
          onTap: answered ? null : () => onChoose(o),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: answered && (isAnswer || isChosen)
                  ? border.withValues(alpha: 0.10)
                  : pTrack.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: PrepContentText(question.options[o].text,
                      style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.4)),
                ),
                if (mark != null) ...[
                  const SizedBox(width: 8),
                  Icon(mark, color: border, size: 20),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
