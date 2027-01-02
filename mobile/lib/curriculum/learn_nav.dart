// التنقّل داخل «تعلّم»: فتح رابط من المنهج، مادة، أو «كل المواد»، ومن أين جاء الطالب إلى الدرس
// (لزر «الخطوة التالية» ورابط العودة إلى المادة في خاتمة الدرس).
import 'package:flutter/material.dart';

import '../abg_trainer/abg_repository.dart';
import '../ecg_trainer/ecg_repository.dart';
import '../osce_prep/prep_models.dart';
import '../osce_prep/prep_progress.dart';
import '../osce_prep/prep_repository.dart';
import '../profile/profile_api.dart';
import '../study/study_screens.dart' show StudyServices;
import 'spiral_destinations.dart';
import 'spiral_models.dart';
import 'spiral_screens.dart';

/// ما تحتاجه الوجهات: جلسة الخادم (للدروس والمحطات) ومخازن التقدّم على الجهاز.
class LearnNav {
  const LearnNav({
    this.api,
    this.onSignedOut,
    this.bundle,
    this.prepStore,
    this.ecgStore,
    this.abgStore,
    this.openLink,
  });

  /// جلسة آخر صفحة Learn فُتحت: لدرس فُتح من باب آخر (OSCE Prep، خطة الدراسة).
  static LearnNav fallback = const LearnNav();

  final ProfileApi? api;
  final VoidCallback? onSignedOut;
  final AssetBundle? bundle; // null = ملفات التطبيق
  final PrepProgressStore? prepStore; // null = تخزين الجهاز
  final EcgProgressStore? ecgStore;
  final AbgProgressStore? abgStore;
  final SpiralLinkOpener? openLink; // للاختبارات: بدل فتح الشاشة

  PrepProgressStore get prep => prepStore ?? StudyServices.defaultPrepStore();

  Future<SpiralLocalProgress> progress() => SpiralLocalProgress.load(
        ecgStore: ecgStore ?? StudyServices.defaultEcgStore(),
        abgStore: abgStore ?? StudyServices.defaultAbgStore(),
        prepStore: prep,
      );
}

/// يحيط بالوجهة المفتوحة من «تعلّم»: من أي مادة فُتحت، وهل فُتحت من شاشة المادة نفسها.
class LearnOrigin extends InheritedWidget {
  const LearnOrigin({
    super.key,
    required this.nav,
    required this.subjectId,
    this.fromSubject = false,
    required super.child,
  });

  final LearnNav nav;
  final String subjectId;
  final bool fromSubject; // تحت هذا الدرس شاشة مادته: «العودة إلى المادة» رجوع فقط

  static LearnOrigin? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<LearnOrigin>();

  @override
  bool updateShouldNotify(LearnOrigin old) =>
      nav != old.nav || subjectId != old.subjectId || fromSubject != old.fromSubject;
}

Future<void> _go(BuildContext context, Widget screen, bool replace) {
  final route = MaterialPageRoute<void>(builder: (_) => screen);
  return replace ? Navigator.of(context).pushReplacement(route) : Navigator.of(context).push(route);
}

/// النموذج والمحطات لا تحفظ تقدّمًا: يُسجَّل فتحها هنا لعلامة «تم البدء».
Future<void> _markOpened(LearnNav nav, SpiralLink link) async {
  final id = link.progressId;
  if (link.finishable || id == null) return; // الدروس تسجّل فتحها بنفسها، والمدرّبان لهما مخزنهما
  try {
    final store = nav.prep;
    final all = await store.load();
    all.of(id).markOpened();
    await store.save(all);
  } catch (_) {} // علامة فقط: لا توقف الفتح
}

/// يفتح رابطًا من مادته. [replace]: مكان الشاشة الحالية (بعد خاتمة درس).
Future<void> openLearnLink(
  BuildContext context, {
  required LearnNav nav,
  required SpiralSubject subject,
  required SpiralLink link,
  required String title,
  bool fromSubject = false,
  bool replace = false,
}) async {
  await _markOpened(nav, link);
  if (!context.mounted) return;
  final open = nav.openLink;
  if (open != null) return open(context, link, title);
  await _go(
    context,
    LearnOrigin(
      nav: nav,
      subjectId: subject.id,
      fromSubject: fromSubject,
      child: spiralDestination(link, title: title, api: nav.api, onSignedOut: nav.onSignedOut),
    ),
    replace,
  );
}

/// يفتح مادة متاحة: وجهتها مباشرة إن كانت واحدة، وإلا قائمة وجهاتها.
Future<void> openLearnSubject(
  BuildContext context, {
  required LearnNav nav,
  required SpiralSubject subject,
  required PrepCatalog catalog,
  bool replace = false,
}) {
  if (subject.links.length == 1) {
    final link = subject.links.single;
    return openLearnLink(context,
        nav: nav, subject: subject, link: link, title: spiralLinkTitle(link, catalog), replace: replace);
  }
  return _go(
    context,
    SpiralSubjectScreen(
      subject: subject,
      catalog: catalog,
      openLink: (context, link, title) =>
          openLearnLink(context, nav: nav, subject: subject, link: link, title: title, fromSubject: true),
      loadProgress: nav.progress,
    ),
    replace,
  );
}

/// «كل المواد»: شاشة المنهج بفلترَيها. [year]: تُفتح على «حسب السنة» عند هذه السنة.
Future<void> openAllSubjects(BuildContext context, {required LearnNav nav, SpiralYear? year, bool replace = false}) =>
    _go(
      context,
      SpiralCurriculumScreen(
        api: nav.api,
        onSignedOut: nav.onSignedOut,
        repository: nav.bundle == null ? null : SpiralRepository(bundle: nav.bundle),
        prepRepository: nav.bundle == null ? null : PrepRepository(bundle: nav.bundle),
        ecgStore: nav.ecgStore ?? StudyServices.defaultEcgStore(),
        abgStore: nav.abgStore ?? StudyServices.defaultAbgStore(),
        prepStore: nav.prep,
        openLink: nav.openLink,
        initialYear: year?.id,
      ),
      replace,
    );
