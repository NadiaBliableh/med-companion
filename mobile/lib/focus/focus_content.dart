// محتوى جلسة داخل التطبيق: شاشات التطبيق نفسها، داخل Navigator خاص تحت شريط المؤقّت.
// بلا محطات OSCE: StudyServices بلا api (يخفي أزرار المحطات)، ودروس بلا loadCases.
import 'package:flutter/material.dart';

import '../body_explorer/body_explorer_screen.dart';
import '../ecg_trainer/ecg_screens.dart' show InterpretationHubScreen;
import '../l10n/app_language.dart';
import '../learn/learn_models.dart';
import '../learn/learn_service.dart';
import '../learn/learn_widgets.dart';
import '../learn/lesson_detail_screen.dart';
import '../learn/subject_outline_screen.dart';
import '../osce_prep/prep_screens.dart' show PrepCard, PrepScaffold, PrepSpecialtiesScreen;
import '../patient_first/pf_lesson_screen.dart' show PatientFirstLessonByIdScreen;
import '../patient_first/pf_models.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../study/quiz_builder.dart';
import '../study/study_screens.dart';
import '../ui/adaptive.dart';
import 'focus_models.dart';

/// يبني محتوى النشاط. يُستبدَل في الاختبارات.
typedef FocusContentBuilder = Widget Function(FocusActivity activity, {required bool visible});

StudyServices focusStudyServices(ProfileApi api) => StudyServices(
      fetchWeak: (days) async {
        final j = await api.getJson('/students/me/weak-areas?days=$days');
        return ((j as Map)['items'] as List?) ?? const [];
      },
    );

Widget focusContent(
  FocusActivity activity, {
  required ProfileApi api,
  required StudyServices study,
  required VoidCallback onSignedOut,
  required ValueChanged<String> onLessonOpened,
  required bool visible,
}) =>
    switch (activity) {
      FocusActivity.plan => StudyPlanScreen(services: study),
      FocusActivity.cards => FocusQuizScreen(services: study, dueOnly: true),
      FocusActivity.quiz => FocusQuizScreen(services: study, dueOnly: false),
      FocusActivity.body => BodyExplorerScreen(active: visible),
      FocusActivity.lesson =>
        FocusLessonsScreen(api: api, onSignedOut: onSignedOut, onLessonOpened: onLessonOpened),
      FocusActivity.outside => const SizedBox.shrink(),
    };

/// يفتح جولة بطاقات مباشرة، ثم يعرض جولة أخرى عند الرجوع. الحالة تُقرأ من جديد في كل
/// جولة، فلا تُكتب نسخة قديمة فوق مراجعات أحدث.
class FocusQuizScreen extends StatefulWidget {
  const FocusQuizScreen({super.key, required this.services, required this.dueOnly});
  final StudyServices services;

  /// المستحق فقط؛ وإن لم يوجد مستحق فجولة عادية.
  final bool dueOnly;

  @override
  State<FocusQuizScreen> createState() => _FocusQuizScreenState();
}

class _FocusQuizScreenState extends State<FocusQuizScreen> {
  bool _busy = false;
  bool _failed = false;
  bool _empty = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _failed = _empty = false;
    });
    try {
      final ctx = await widget.services.load();
      final due = widget.dueOnly ? interleave(ctx.plan.due, ctx.seed) : const <Never>[];
      final cards = due.isNotEmpty ? due : buildQuiz(ctx.bank, ctx.state.leitner, ctx.plan.params, ctx.seed);
      if (!mounted) return;
      if (cards.isEmpty) {
        setState(() => _empty = true);
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => StudyQuizScreen(context: ctx, cards: cards, seed: ctx.seed)),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PrepScaffold(
        title: widget.dueOnly ? FocusActivity.cards.label : FocusActivity.quiz.label,
        child: _busy
            ? const Center(child: CircularProgressIndicator(color: pTeal))
            : ErrorRetry(
                message: _failed
                    ? tr('تعذّر تحميل البطاقات.', 'Could not load the cards.')
                    : _empty
                        ? tr('لا توجد بطاقات ضمن هذا النطاق حاليًا.', 'No cards in this scope right now.')
                        : tr('جولة أخرى؟', 'Another round?'),
                retryLabel: _failed || _empty
                    ? tr('إعادة المحاولة', 'Retry')
                    : tr('بدء جولة أخرى', 'Start another round'),
                onRetry: _open,
              ),
      );
}

/// اختيار الدرس: مواد Learn من الخادم، والدروس المحفوظة في التطبيق (تعمل بلا اتصال).
class FocusLessonsScreen extends StatefulWidget {
  const FocusLessonsScreen({super.key, required this.api, required this.onSignedOut, required this.onLessonOpened});
  final ProfileApi api;
  final VoidCallback onSignedOut;
  final ValueChanged<String> onLessonOpened;

  @override
  State<FocusLessonsScreen> createState() => _FocusLessonsScreenState();
}

class _FocusLessonsScreenState extends State<FocusLessonsScreen> {
  List<Subject> _subjects = const [];
  List<PfLessonRef> _patientFirst = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    PfRepository().catalog().then((c) {
      if (mounted) setState(() => _patientFirst = [for (final l in c.lessons) if (l.available) l]);
    }).catchError((_) {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final subjects = await LearnService(widget.api).getSubjects();
      if (mounted) setState(() => _subjects = subjects);
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) widget.onSignedOut();
      return;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = tr('تعذّر تحميل المواد.', 'Could not load subjects.'));
    }
    if (mounted) setState(() => _loading = false);
  }

  void _push(Widget Function() screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen()));

  void _openSubject(Subject s) => _push(
        () => SubjectOutlineScreen(
          api: widget.api,
          subjectId: s.id,
          subjectTitle: s.title,
          onSignedOut: widget.onSignedOut,
          onOpenLesson: (lesson) {
            widget.onLessonOpened(lesson.title);
            _push(
              () => LessonDetailScreen(
                api: widget.api,
                lessonId: lesson.id,
                lessonTitle: lesson.title,
                lessonKey: lesson.lessonKey,
                interactiveLessonNumber: interactiveLessonNumbers[lesson.lessonKey],
                onSignedOut: widget.onSignedOut,
              ),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) => PrepScaffold(
        maxWidth: PageWidth.grid,
        title: tr('اختيار الدرس', 'Pick a lesson'),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            AdaptiveGrid(
              maxColumns: 2,
              children: [
                for (final s in _subjects)
                  PrepCard(
                    key: ValueKey('focus-subject-${s.id}'),
                    icon: Icons.menu_book_outlined,
                    title: s.title,
                    subtitle: tr('الدروس المتاحة: ${s.availableLessonsCount}',
                        'Lessons available: ${s.availableLessonsCount}'),
                    onTap: () => _openSubject(s),
                  ),
                for (final l in _patientFirst)
                  PrepCard(
                    key: ValueKey('focus-lesson-${l.id}'),
                    icon: Icons.favorite_border,
                    title: l.title,
                    subtitle: tr('درس يبدأ من مريض', 'A lesson that starts with a patient'),
                    onTap: () {
                      widget.onLessonOpened(l.title);
                      _push(() => PatientFirstLessonByIdScreen(lessonId: l.id));
                    },
                  ),
                PrepCard(
                  key: const ValueKey('focus-prep'),
                  icon: Icons.fact_check_outlined,
                  title: tr('دروس OSCE Prep', 'OSCE Prep lessons'),
                  subtitle: tr('دروس فقط، بلا محطات', 'Lessons only, no stations'),
                  onTap: () => _push(() => const PrepSpecialtiesScreen()),
                ),
                PrepCard(
                  key: const ValueKey('focus-interpretation'),
                  icon: Icons.monitor_heart_outlined,
                  title: tr('تفسير الفحوصات', 'Test interpretation'),
                  subtitle: tr('ECG وABG خطوة بخطوة', 'ECG and ABG, step by step'),
                  onTap: () => _push(() => const InterpretationHubScreen()),
                ),
              ],
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator(color: pTeal)),
              )
            else if (_error != null)
              ErrorRetry(message: _error!, retryLabel: tr('إعادة المحاولة', 'Retry'), onRetry: _load),
          ],
        ),
      );
}
