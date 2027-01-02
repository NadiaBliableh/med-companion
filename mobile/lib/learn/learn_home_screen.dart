import 'package:flutter/material.dart';

import '../abg_trainer/abg_screens.dart';
import '../curriculum/learn_kind.dart';
import '../curriculum/learn_nav.dart';
import '../curriculum/learn_path.dart';
import '../curriculum/spiral_models.dart';
import '../curriculum/spiral_screens.dart' show spiralLinkTitle;
import '../ecg_trainer/ecg_screens.dart';
import '../focus/focus_button.dart';
import '../l10n/app_language.dart';
import '../osce/osce_service.dart';
import '../osce_prep/prep_models.dart';
import '../osce_prep/prep_repository.dart';
import '../osce_prep/prep_screens.dart';
import '../profile/edit_profile_screen.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../profile/student_profile.dart';
import '../study/study_screens.dart';
import '../ui/adaptive.dart';
import 'learn_widgets.dart';
import 'learn_year_store.dart';

class _Loaded {
  const _Loaded(this.curriculum, this.catalog);
  final SpiralCurriculum curriculum;
  final PrepCatalog catalog;
}

/// «3 مواد»، «12 مادة».
String _subjectsCount(int n) => tr(
      switch (n) {
        1 => 'مادة واحدة',
        2 => 'مادتان',
        >= 3 && <= 10 => '$n مواد',
        _ => '$n مادة',
      },
      n == 1 ? '1 subject' : '$n subjects',
    );

/// شاشة Learn الرئيسية: تبدأ من سنة الطالب (study_year في الملف الشخصي). المحتوى كله من ملف
/// المنهج والتقدّم المحفوظ على الجهاز، فتفتح بلا إنترنت؛ الخادم يُسأل عن السنة فقط.
class LearnHomeScreen extends StatefulWidget {
  const LearnHomeScreen({
    super.key,
    required this.api,
    required this.onSignedOut,
    this.yearStore,
    this.nav,
  });

  final ProfileApi api;
  final VoidCallback onSignedOut;
  final LearnYearStore? yearStore; // null = تخزين الجهاز
  final LearnNav? nav; // للاختبارات: ملفات ومخازن وفتح الروابط

  /// التخزين الآمن لا يعمل في بيئة الاختبار: يضع test/flutter_test_config.dart بديلًا في الذاكرة.
  static LearnYearStore Function() defaultYearStore = SecureLearnYearStore.new;

  @override
  State<LearnHomeScreen> createState() => _LearnHomeScreenState();
}

class _LearnHomeScreenState extends State<LearnHomeScreen> {
  late final StudyServices _study = StudyServices.forApi(widget.api, onSignedOut: widget.onSignedOut);
  late final LearnYearStore _yearStore = widget.yearStore ?? LearnHomeScreen.defaultYearStore();
  late final LearnNav _nav = LearnNav(
    api: widget.api,
    onSignedOut: widget.onSignedOut,
    bundle: widget.nav?.bundle,
    prepStore: widget.nav?.prepStore ?? _study.prepStore,
    ecgStore: widget.nav?.ecgStore ?? _study.ecgStore,
    abgStore: widget.nav?.abgStore ?? _study.abgStore,
    openLink: widget.nav?.openLink,
  );

  _Loaded? _data;
  bool _failed = false;
  SpiralLocalProgress _progress = const SpiralLocalProgress();
  String? _studyYear; // year_1 … year_6 | intern
  StudentProfile? _profile;
  bool _profileTried = false; // انتهت محاولة قراءة الملف الشخصي (نجحت أو لا)

  @override
  void initState() {
    super.initState();
    LearnNav.fallback = _nav;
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

  /// من الجهاز أولًا (المنهج، آخر سنة معروفة، التقدّم)، ثم السنة من الخادم إن وُجد اتصال.
  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final data = _Loaded(
        await SpiralRepository(bundle: _nav.bundle).load(),
        await PrepRepository(bundle: _nav.bundle).catalog(),
      );
      final year = await _yearStore.load();
      final progress = await _nav.progress();
      if (!mounted) return;
      setState(() {
        _data = data;
        _studyYear ??= year;
        _progress = progress;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    await _refreshProfile();
  }

  Future<bool> _refreshProfile() async {
    try {
      final profile = await widget.api.getMe();
      if (!mounted) return false;
      setState(() {
        _profile = profile;
        _studyYear = profile.studyYear;
        _profileTried = true;
      });
      await _yearStore.save(profile.studyYear);
      return true;
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) widget.onSignedOut();
    } catch (_) {
      // بلا اتصال: تبقى آخر سنة معروفة على الجهاز.
      if (mounted) setState(() => _profileTried = true);
    }
    return false;
  }

  Future<void> _reloadProgress() async {
    final progress = await _nav.progress();
    if (mounted) setState(() => _progress = progress);
  }

  Future<void> _chooseYear() async {
    if (_profile == null && !await _refreshProfile()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('اختيار السنة يحتاج اتصالًا بالخادم.', 'Choosing your year needs a connection.'))));
      }
      return;
    }
    if (!mounted) return;
    final updated = await Navigator.of(context).push<StudentProfile>(MaterialPageRoute(
      builder: (_) =>
          EditProfileScreen(api: widget.api, profile: _profile!, onSessionExpired: widget.onSignedOut),
    ));
    if (updated == null || !mounted) return;
    changeAppLanguage(updated.preferredLanguage);
    setState(() {
      _profile = updated;
      _studyYear = updated.studyYear;
    });
    await _yearStore.save(updated.studyYear);
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    await _reloadProgress();
  }

  Future<void> _openItem(LearnItem item) async {
    await openLearnLink(context,
        nav: _nav, subject: item.subject, link: item.link, title: spiralLinkTitle(item.link, _data!.catalog));
    await _reloadProgress();
  }

  Future<void> _openSubject(SpiralSubject subject) async {
    await openLearnSubject(context, nav: _nav, subject: subject, catalog: _data!.catalog);
    await _reloadProgress();
  }

  Future<void> _openAll({SpiralYear? year}) async {
    await openAllSubjects(context, nav: _nav, year: year);
    await _reloadProgress();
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

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 28, bottom: 12),
        child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
      );

  Widget _body() {
    final data = _data;
    if (data == null) {
      if (!_failed) return const Center(child: CircularProgressIndicator(color: pTeal));
      return ErrorRetry(
        message: tr('تعذّر تحميل المواد.', 'Could not load subjects.'),
        retryLabel: tr('إعادة المحاولة', 'Retry'),
        onRetry: _load,
      );
    }
    final c = data.curriculum;
    final year = learnYearFor(c, _studyYear);
    final open = year == null ? const <SpiralSubject>[] : learnOpenSubjects(c, year);
    final soon = year == null ? 0 : learnSoonCount(c, year);
    final next = learnContinue(c, year, _progress);
    final prepIds = [for (final l in data.catalog.allLessons) if (l.available) l.id];

    return RefreshIndicator(
      color: pTeal,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
        children: [
          const Text('MED COMPANION', style: TextStyle(color: pMuted, fontSize: 12, letterSpacing: 2)),
          const SizedBox(height: 6),
          // ① العنوان: سنة الطالب وسطرها من ملف المنهج.
          Text(year == null ? tr('تعلّم', 'Learn') : studyYearLabel(_studyYear),
              key: const ValueKey('learn-title'),
              style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
            year?.aim?.text ?? tr('ابنِ فهمك درسًا بعد درس.', 'Build your understanding, one lesson at a time.'),
            key: const ValueKey('learn-aim'),
            style: const TextStyle(color: pMuted, fontSize: 15),
          ),
          if (year == null && _profileTried) ...[
            const SizedBox(height: 8),
            _ChooseYearRow(onTap: _chooseYear),
          ],
          const SizedBox(height: 16),
          // ② زر التركيز كما هو.
          FocusEntryButton(api: widget.api, margin: EdgeInsets.zero),
          // ③ المتابعة من حيث توقفت.
          if (next.kind != LearnContinueKind.none) ...[
            _heading(switch (next.kind) {
              LearnContinueKind.resume => tr('المتابعة من حيث توقفت', 'Continue where you stopped'),
              LearnContinueKind.start when open.any((s) => s.links.any(_progress.isFinished)) =>
                tr('التالي في سنتك', 'Next in your year'),
              LearnContinueKind.start => tr('البداية من هنا', 'Start here'),
              _ => tr('سنتك مكتملة', 'Your year is done'),
            }),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: PageWidth.text),
                child: _continueCard(data, next),
              ),
            ),
          ],
          // ④ مواد سنتك.
          if (year != null) ...[
            _heading(tr('مواد سنتك', 'Subjects of your year')),
            AdaptiveGrid(children: [
              for (final s in open)
                _YearSubjectCard(
                  key: ValueKey('learn-subject-${s.id}'),
                  subject: s,
                  progress: _progress,
                  onTap: () => _openSubject(s),
                ),
            ]),
            if (soon > 0)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  key: const ValueKey('learn-soon'),
                  children: [
                    const Icon(Icons.schedule, color: pMuted, size: 16),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr('قريبًا: ${_subjectsCount(soon)} أخرى', 'Coming soon: ${_subjectsCount(soon)} more'),
                        style: const TextStyle(color: pMuted, fontSize: 13.5),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          // ⑤ تدريب: ECG وABG وOSCE Prep.
          _heading(tr('تدريب', 'Practise')),
          AdaptiveGrid(children: [
            PrepCard(
              key: const ValueKey('practise-ecg'),
              icon: Icons.monitor_heart_outlined,
              title: 'ECG',
              subtitle: LearnKind.practice.label,
              info: LearnKindLine(
                  kind: LearnKind.practice, state: _progress.ecg ? LearnState.started : LearnState.fresh),
              onTap: () => _push(EcgExerciseListScreen(store: _nav.ecgStore)),
            ),
            PrepCard(
              key: const ValueKey('practise-abg'),
              icon: Icons.science_outlined,
              title: 'ABG',
              subtitle: LearnKind.practice.label,
              info: LearnKindLine(
                  kind: LearnKind.practice, state: _progress.abg ? LearnState.started : LearnState.fresh),
              onTap: () => _push(AbgHomeScreen(store: _nav.abgStore)),
            ),
            // دروس من ملفات assets، لا تحتاج الخادم.
            PrepCard(
              key: const ValueKey('osce-prep-entry'),
              icon: Icons.fact_check_outlined,
              title: tr('التحضير لـOSCE', 'OSCE Prep'),
              subtitle: LearnKind.oscePrep.label,
              info: LearnKindLine(
                kind: LearnKind.oscePrep,
                state: prepIds.isNotEmpty && prepIds.every(_progress.finished.contains)
                    ? LearnState.finished
                    : (prepIds.any(_progress.opened.containsKey) ? LearnState.started : LearnState.fresh),
              ),
              onTap: () => _push(PrepSpecialtiesScreen(
                  loadCases: OsceService(widget.api).getCases, progressStore: _nav.prepStore)),
            ),
          ]),
          // ⑥ مراجعة اليوم، ثم ⑦ كل المواد.
          _heading(tr('المراجعة', 'Review')),
          AdaptiveGrid(maxColumns: 2, children: [
            StudyPlanEntryCard(key: const ValueKey('study-plan-entry'), services: _study),
            PrepCard(
              key: const ValueKey('spiral-entry'),
              icon: Icons.grid_view_outlined,
              title: tr('كل المواد', 'All subjects'),
              subtitle: tr('حسب السنة أو حسب النظام', 'By year or by system'),
              onTap: _openAll,
            ),
          ]),
        ],
      ),
    );
  }

  Widget _continueCard(_Loaded data, LearnContinue next) {
    final item = next.item;
    final String buttonLabel;
    final VoidCallback onPressed;
    final List<Widget> lines;
    if (item != null) {
      final state = _progress.stateOf(item.link);
      buttonLabel = state == LearnState.fresh ? tr('بدء', 'Start') : tr('متابعة', 'Continue');
      onPressed = () => _openItem(item);
      lines = [
        LearnKindLine(kind: item.link.learnKind, state: state),
        const SizedBox(height: 8),
        Text(spiralLinkTitle(item.link, data.catalog),
            key: const ValueKey('learn-continue-title'),
            style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text('${item.subject.title.text} · ${item.subject.year.label.text}',
            style: const TextStyle(color: pMuted, fontSize: 13.5)),
      ];
    } else {
      final done = next.year!, after = next.nextYear;
      buttonLabel = after == null ? tr('كل المواد', 'All subjects') : tr('عرض ${after.label.text}', 'See ${after.label.text}');
      onPressed = () => _openAll(year: after);
      lines = [
        const LearnStateMark(LearnState.finished),
        const SizedBox(height: 8),
        Text(tr('أنهيت دروس ${done.label.text}.', 'You finished the lessons of ${done.label.text}.'),
            key: const ValueKey('learn-continue-title'),
            style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
        if (after != null) ...[
          const SizedBox(height: 3),
          Text(tr('التالي: ${after.label.text}، ${after.aim?.text ?? after.level.text}.',
                  'Next: ${after.label.text}, ${after.aim?.text ?? after.level.text}.'),
              style: const TextStyle(color: pMuted, fontSize: 13.5)),
        ],
      ];
    }
    return Container(
      key: const ValueKey('learn-continue'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(glow: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...lines,
          const SizedBox(height: 14),
          TealGlow(
            radius: 12,
            opacity: 0.30,
            blur: 22,
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                key: const ValueKey('learn-continue-button'),
                onPressed: onPressed,
                style: ElevatedButton.styleFrom(
                  backgroundColor: pTeal,
                  foregroundColor: const Color(0xFF04121A),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(buttonLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// السنة غير معروفة: صف صغير يفتح تعديل الملف الشخصي. بقية الصفحة تعمل كما هي.
class _ChooseYearRow extends StatelessWidget {
  const _ChooseYearRow({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey('learn-choose-year'),
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: pField,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: pCardBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.school_outlined, color: pTeal, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr('اختيار السنة الدراسية، لتظهر مواد سنتك هنا', 'Choose your year to see its subjects here'),
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: pMuted),
                ],
              ),
            ),
          ),
        ),
      );
}

/// بطاقة مادة من سنة الطالب: أنواع ما فيها (بالأيقونة والكلمة نفسيهما)، وحالتها.
class _YearSubjectCard extends StatelessWidget {
  const _YearSubjectCard({super.key, required this.subject, required this.progress, required this.onTap});
  final SpiralSubject subject;
  final SpiralLocalProgress progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final kinds = <LearnKind>[];
    for (final l in subject.links) {
      if (!kinds.contains(l.learnKind)) kinds.add(l.learnKind);
    }
    final lessons = subject.links.where((l) => l.finishable).toList();
    final done = lessons.where(progress.isFinished).length;
    final state = learnSubjectFinished(subject, progress)
        ? LearnState.finished
        : (subject.links.any((l) => progress.stateOf(l) != LearnState.fresh) ? LearnState.started : LearnState.fresh);
    return PrepCard(
      icon: subject.systems.first.icon,
      title: subject.title.text,
      subtitle: subject.systemsText,
      info: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subject.systemsText, style: const TextStyle(color: pMuted, fontSize: 13.5)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final k in kinds) LearnKindBadge(k),
              LearnStateMark(state, key: ValueKey('learn-subject-state-${subject.id}')),
              if (lessons.length > 1)
                Text(tr('$done من ${lessons.length}', '$done of ${lessons.length}'),
                    textDirection: appTextDirection, style: const TextStyle(color: pMuted, fontSize: 12.5)),
            ],
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}
