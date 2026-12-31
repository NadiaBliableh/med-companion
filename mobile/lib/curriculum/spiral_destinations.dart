// وجهات المنهج الحلزوني: كل نوع رابط يفتح شاشة موجودة أصلًا في التطبيق.
import 'package:flutter/material.dart';

import '../abg_trainer/abg_screens.dart';
import '../ecg_trainer/ecg_screens.dart';
import '../l10n/app_language.dart';
import '../lab/lab_screen.dart';
import '../learn/heart_explorer_view.dart';
import '../learn/learn_models.dart';
import '../learn/learn_service.dart';
import '../learn/learn_widgets.dart';
import '../learn/lesson_detail_screen.dart';
import '../osce/osce_library_screen.dart';
import '../osce/osce_models.dart';
import '../osce/osce_service.dart';
import '../osce/osce_specialty_screen.dart';
import '../osce_prep/prep_lesson_link.dart';
import '../osce_prep/prep_screens.dart';
import '../patient_first/pf_lesson_screen.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import 'spiral_models.dart';

/// الشاشة التي يفتحها [link]. [title] للعرض أثناء التحميل.
/// [api] = null (لا جلسة): الوجهات التي تحتاج الخادم تعرض رسالة بدل التعطّل.
Widget spiralDestination(
  SpiralLink link, {
  required String title,
  ProfileApi? api,
  VoidCallback? onSignedOut,
}) {
  switch (link.kind) {
    case SpiralLinkKind.ecgTrainer:
      return const EcgExerciseListScreen();
    case SpiralLinkKind.abgTrainer:
      return const AbgHomeScreen();
    case SpiralLinkKind.heartExplorer:
      return SpiralHeartExplorerScreen(title: title);
    case SpiralLinkKind.prepLesson:
      return PrepLessonByIdScreen(
        lessonId: link.lessonId!,
        loadCases: api == null ? null : OsceService(api).getCases,
      );
    case SpiralLinkKind.patientFirstLesson:
      // الدرس نفسه لا يحتاج الخادم؛ رابط مكتبة المحطات في خاتمته يحتاج جلسة.
      return PatientFirstLessonByIdScreen(
        lessonId: link.lessonId!,
        stationLibraryBuilder:
            api == null ? null : (_) => OsceLibraryScreen(api: api, onSignedOut: onSignedOut),
      );
    case SpiralLinkKind.interactiveLab:
      // رابط مكتبة المحطات في خاتمة الدرس (إن طلبه الدرس) يحتاج جلسة، كدروس «المريض أولًا».
      return LabLessonScreen(
        lessonId: link.lessonId!,
        stationLibraryBuilder:
            api == null ? null : (_) => OsceLibraryScreen(api: api, onSignedOut: onSignedOut),
      );
    case SpiralLinkKind.lesson:
      if (api == null) return _SpiralMessageScreen(title: title);
      return SpiralLessonByKeyScreen(
          api: api, lessonKey: link.lessonKey!, title: title, onSignedOut: onSignedOut);
    case SpiralLinkKind.osceCases:
      if (api == null) return _SpiralMessageScreen(title: title);
      return SpiralOsceCasesScreen(
          api: api,
          specialties: link.specialties,
          caseKeys: link.caseKeys,
          title: title,
          onSignedOut: onSignedOut);
  }
}

Widget _message(String text, {Key? key}) => Center(
      key: key,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: pMuted, fontSize: 15, height: 1.5)),
      ),
    );

class _SpiralMessageScreen extends StatelessWidget {
  const _SpiralMessageScreen({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) => PrepScaffold(
        title: title,
        child: _message(tr('هذا المحتوى يحتاج تسجيل الدخول واتصالًا بالخادم.',
            'This content needs a login and a server connection.')),
      );
}

/// مستكشف القلب ثلاثي الأبعاد: نفس العارض المستعمل داخل الدروس (ويب فقط حاليًا؛
/// على غير الويب يعرض العارض نفسه رسالة «متاح على نسخة الويب»).
class SpiralHeartExplorerScreen extends StatelessWidget {
  const SpiralHeartExplorerScreen({super.key, required this.title});
  final String title;

  @override
  Widget build(BuildContext context) => PrepScaffold(
        maxWidth: double.infinity, // النموذج يأخذ كل المساحة المتاحة
        title: title,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: cardDecoration(glow: true),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: heartExplorerView(),
            ),
          ),
        ),
      );
}

/// يبحث عن درس الخادم بمفتاحه الثابت (lesson_key) في مواد Learn ثم يفتح شاشة الدرس
/// نفسها. رقم الـid لا يُفترض: يأتي من الخادم.
class SpiralLessonByKeyScreen extends StatefulWidget {
  const SpiralLessonByKeyScreen({
    super.key,
    required this.api,
    required this.lessonKey,
    required this.title,
    this.onSignedOut,
  });
  final ProfileApi api;
  final String lessonKey;
  final String title;
  final VoidCallback? onSignedOut;

  @override
  State<SpiralLessonByKeyScreen> createState() => _SpiralLessonByKeyScreenState();
}

class _SpiralLessonByKeyScreenState extends State<SpiralLessonByKeyScreen> {
  late final LearnService _service = LearnService(widget.api);
  late Future<Lesson?> _future = _find();

  void _signedOut() => (widget.onSignedOut ?? () => Navigator.of(context).popUntil((r) => r.isFirst))();

  Future<Lesson?> _find() async {
    try {
      for (final subject in await _service.getSubjects()) {
        final outline = await _service.getOutline(subject.id);
        for (final topic in outline.topics) {
          for (final lesson in topic.lessons) {
            if (lesson.lessonKey == widget.lessonKey) return lesson.isAvailable ? lesson : null;
          }
        }
      }
      return null;
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) _signedOut();
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Lesson?>(
      future: _future,
      builder: (context, snap) {
        final lesson = snap.data;
        if (lesson != null) {
          return LessonDetailScreen(
            api: widget.api,
            lessonId: lesson.id,
            lessonTitle: lesson.title,
            lessonKey: lesson.lessonKey,
            interactiveLessonNumber: interactiveLessonNumbers[lesson.lessonKey],
            onSignedOut: _signedOut,
          );
        }
        return PrepScaffold(
          title: widget.title,
          child: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator(color: pTeal))
              : snap.hasError
                  ? ErrorRetry(
                      message: tr('تعذّر تحميل الدرس.', 'Could not load the lesson.'),
                      retryLabel: tr('إعادة المحاولة', 'Retry'),
                      onRetry: () => setState(() => _future = _find()),
                    )
                  : _message(tr('هذا الدرس غير متاح حاليًا.', 'This lesson is not available yet.'),
                      key: const ValueKey('spiral-lesson-missing')),
        );
      },
    );
  }
}

/// محطات OSCE: نفس قائمة مكتبة OSCE (العناوين المعروضة هي الشكوى فقط، بلا تشخيص)،
/// مفلترة بالتخصّص، أو حالات محدّدة بمفاتيحها الثابتة (GET /osce/cases?case_key=...،
/// كما يفعل OSCE Prep). المفتاح لا يُعرض في الواجهة.
class SpiralOsceCasesScreen extends StatefulWidget {
  const SpiralOsceCasesScreen({
    super.key,
    required this.api,
    this.specialties = const [],
    this.caseKeys = const [],
    required this.title,
    this.onSignedOut,
  });
  final ProfileApi api;
  final List<String> specialties; // أحرف صغيرة
  final List<String> caseKeys; // بدل التخصّص: حالات بعينها
  final String title;
  final VoidCallback? onSignedOut;

  @override
  State<SpiralOsceCasesScreen> createState() => _SpiralOsceCasesScreenState();
}

class _SpiralOsceCasesScreenState extends State<SpiralOsceCasesScreen> {
  late Future<List<OsceCase>> _future = _load();

  Future<List<OsceCase>> _load() async {
    final service = OsceService(widget.api);
    if (widget.caseKeys.isNotEmpty) {
      // خادم أقدم يتجاهل ?case_key= ويُرجع القائمة بلا مفاتيح ⇒ لا تطابق ⇒ رسالة «لا محطات».
      return [
        for (final key in widget.caseKeys)
          for (final c in await service.getCases(caseKey: key))
            if (c.caseKey == key) c,
      ];
    }
    return [
      for (final c in await service.getCases())
        if (widget.specialties.contains(c.specialtyKey)) c,
    ];
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<OsceCase>>(
      future: _future,
      builder: (context, snap) {
        final cases = snap.data;
        if (cases != null && cases.isNotEmpty) {
          return OsceSpecialtyScreen(
            specialtyKey: cases.first.specialtyKey,
            cases: cases,
            api: widget.api,
            onSignedOut: widget.onSignedOut,
          );
        }
        return PrepScaffold(
          title: widget.title,
          child: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator(color: pTeal))
              : snap.hasError
                  ? ErrorRetry(
                      message: tr('تعذّر جلب الحالات. يرجى التأكد من تسجيل الدخول واتصال الخادم.',
                          'Could not load cases. Check your login and server connection.'),
                      retryLabel: tr('إعادة المحاولة', 'Retry'),
                      onRetry: () => setState(() => _future = _load()),
                    )
                  : _message(
                      tr('لا توجد محطات متاحة لهذا النظام على الخادم حاليًا.',
                          'No stations for this system are available on the server right now.'),
                      key: const ValueKey('spiral-cases-empty')),
        );
      },
    );
  }
}
