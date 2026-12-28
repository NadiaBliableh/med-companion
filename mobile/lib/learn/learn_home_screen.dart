import 'package:flutter/material.dart';

import '../curriculum/spiral_screens.dart';
import '../ecg_trainer/ecg_screens.dart';
import '../focus/focus_sheet.dart';
import '../l10n/app_language.dart';
import '../osce/osce_service.dart';
import '../osce_prep/prep_screens.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../study/study_screens.dart';
import '../ui/adaptive.dart';
import 'learn_models.dart';
import 'learn_service.dart';
import 'learn_widgets.dart';
import 'lesson_detail_screen.dart';
import 'subject_outline_screen.dart';

/// شاشة Learn الرئيسية: GET /learning/subjects
class LearnHomeScreen extends StatefulWidget {
  const LearnHomeScreen({super.key, required this.api, required this.onSignedOut});

  final ProfileApi api;
  final VoidCallback onSignedOut;

  @override
  State<LearnHomeScreen> createState() => _LearnHomeScreenState();
}

class _LearnHomeScreenState extends State<LearnHomeScreen> {
  late final LearnService _service = LearnService(widget.api);
  late final StudyServices _study = StudyServices.forApi(widget.api, onSignedOut: widget.onSignedOut);
  List<Subject>? _subjects;
  bool _loading = true;
  String? _error;
  int _studyRound = 0; // بعد جلسة تركيز: أرقام «مراجعة اليوم» تُقرأ من جديد

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_onLanguageChanged);
    _load();
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguageChanged);
    super.dispose();
  }

  void _onLanguageChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final subjects = await _service.getSubjects();
      if (mounted) setState(() => _subjects = subjects);
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) widget.onSignedOut();
      return;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _open(Subject s) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SubjectOutlineScreen(
          api: widget.api,
          subjectId: s.id,
          subjectTitle: s.title,
          onSignedOut: widget.onSignedOut,
          onOpenLesson: (lesson) {
            // الربط بمفتاح الدرس الثابت (lesson_key)، لا بالعنوان ولا برقم الـid.
            final interactiveLessonNumber =
                interactiveLessonNumbers[lesson.lessonKey];
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => LessonDetailScreen(
                  api: widget.api,
                  lessonId: lesson.id,
                  lessonTitle: lesson.title,
                  lessonKey: lesson.lessonKey,
                  interactiveLessonNumber: interactiveLessonNumber,
                  onSignedOut: widget.onSignedOut,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: PageWidth.grid),
                child: _body(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading && _subjects == null) {
      return const Center(child: CircularProgressIndicator(color: pTeal));
    }
    final subjects = _subjects;
    if (subjects == null) {
      return ErrorRetry(
        message: _error ?? tr('تعذّر تحميل المواد.', 'Could not load subjects.'),
        retryLabel: tr('إعادة المحاولة', 'Retry'),
        onRetry: _load,
      );
    }
    return RefreshIndicator(
      color: pTeal,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
        children: [
          const Text('MED COMPANION',
              style: TextStyle(color: pMuted, fontSize: 12, letterSpacing: 2)),
          const SizedBox(height: 6),
          Text(tr('تعلّم', 'Learn'),
              style: const TextStyle(
                  color: Colors.white, fontSize: 36, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
            tr('ابنِ فهمك درسًا بعد درس.', 'Build your understanding, one lesson at a time.'),
            style: const TextStyle(color: pMuted, fontSize: 15),
          ),
          const SizedBox(height: 16),
          FocusEntryButton(
            api: widget.api,
            onSignedOut: widget.onSignedOut,
            onClosed: () => setState(() => _studyRound++),
          ),
          const SizedBox(height: 16),
          // مدخل «مراجعة اليوم»: خطة دراسة متباعدة ومتداخلة من المحتوى الموجود (على الجهاز).
          AdaptiveGrid(maxColumns: 2, children: [
            KeyedSubtree(
              key: ValueKey('study-round-$_studyRound'),
              child: StudyPlanEntryCard(key: const ValueKey('study-plan-entry'), services: _study),
            ),
            // مدخل قسم OSCE Prep (دروس من ملفات assets، لا تحتاج الخادم).
            PrepCard(
              key: const ValueKey('osce-prep-entry'),
              icon: Icons.fact_check_outlined,
              title: tr('التحضير لـOSCE', 'OSCE Prep'),
              subtitle: tr('تحضير غرفة الامتحان، أسئلة الممتحنين، وviva',
                  'Exam-room prep, examiner questions and a viva'),
              highlight: true,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => PrepSpecialtiesScreen(
                    loadCases: OsceService(widget.api).getCases),
              )),
            ),
            // مدخل «تفسير الفحوصات»: تمارين ECG من assets، وحالات ABG مولَّدة.
            PrepCard(
              key: const ValueKey('interpretation-entry'),
              icon: Icons.monitor_heart_outlined,
              title: tr('تفسير الفحوصات', 'Test interpretation'),
              subtitle: tr('ECG وABG خطوة بخطوة', 'ECG and ABG, step by step'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const InterpretationHubScreen(),
              )),
            ),
            // مدخل «المنهج الحلزوني»: خريطة تنقّل (سنة × نظام) فوق المحتوى الموجود.
            PrepCard(
              key: const ValueKey('spiral-entry'),
              icon: Icons.all_inclusive,
              title: tr('المنهج الحلزوني', 'Spiral curriculum'),
              subtitle: tr('المحتوى حسب السنة والنظام', 'Content by year and system'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SpiralCurriculumScreen(
                    api: widget.api, onSignedOut: widget.onSignedOut),
              )),
            ),
          ]),
          const SizedBox(height: 28),
          Text(tr('المواد', 'Your subjects'),
              style: const TextStyle(
                  color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          if (subjects.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: cardDecoration(),
              child: Text(
                tr('لا توجد مواد حاليًا.', 'No subjects yet.'),
                style: const TextStyle(color: pMuted, fontSize: 15),
              ),
            )
          else
            LayoutBuilder(builder: (context, box) {
              final columns = gridColumns(box.maxWidth,
                  count: subjects.length, spacing: 16, textScale: textScaleOf(context));
              return AdaptiveGrid(spacing: 16, children: [
                for (final s in subjects)
                  _SubjectCard(
                      subject: s,
                      onOpen: () => _open(s),
                      // مادة واحدة في صف عريض: الصورة بجانب النص بدل بطاقة ممطوطة.
                      wide: columns == 1 && box.maxWidth >= 560),
              ]);
            }),
        ],
      ),
    );
  }
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({required this.subject, required this.onOpen, this.wide = false});
  final Subject subject;
  final VoidCallback onOpen;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final hasDescription = (subject.description ?? '').trim().isNotEmpty;
    // thumbnail_url دائمًا null حاليًا: خلفية بديلة
    final cover = Container(
            height: 140,
            width: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF0F2A33), pCard],
              ),
            ),
            child: Center(
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: tealGlow(opacity: 0.35, blur: 42, spread: -2),
                ),
                child: Icon(Icons.favorite, size: 64, color: pTeal.withValues(alpha: 0.85)),
              ),
            ),
          );
    final details = Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(subject.title,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700)),
                if (hasDescription) ...[
                  const SizedBox(height: 4),
                  Text(subject.description!,
                      style: const TextStyle(color: pMuted, fontSize: 14)),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                   InfoChip(label: tr('الوحدات: ${subject.topicsCount}',
    subject.topicsCount == 1 ? '1 unit' : '${subject.topicsCount} units')),
InfoChip(label: tr('الدروس: ${subject.lessonsCount}',
    subject.lessonsCount == 1 ? '1 lesson' : '${subject.lessonsCount} lessons')),
     subject.availableLessonsCount > 0
                        ? InfoChip(
                            highlight: true,
                            label: tr('${subject.availableLessonsCount} دروس متاحة',
                                '${subject.availableLessonsCount} lessons available'))
                        : InfoChip(label: tr('قريبًا', 'Coming soon')),
                  ],
                ),
                const SizedBox(height: 16),
                TealGlow(
                  radius: 12,
                  opacity: 0.30,
                  blur: 22,
                  child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: onOpen,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: pTeal,
                      foregroundColor: const Color(0xFF04121A),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(tr('تصفّح الوحدات', 'Browse units'),
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.arrow_forward, size: 20),
                      ],
                    ),
                  ),
                ),
                ),
              ],
            ),
          );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: cardDecoration(),
      child: wide
          ? IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [Expanded(flex: 2, child: cover), Expanded(flex: 3, child: details)],
              ),
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [cover, details]),
    );
  }
}
