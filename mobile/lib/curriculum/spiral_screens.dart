// شاشة «كل المواد» (المنهج الحلزوني): حسب السنة (السنة ← موادها) أو حسب النظام (مواد النظام عبر
// السنين). المادة المتاحة تفتح وجهتها، ومادة «قريبًا» تفتح ورقة قصيرة تشرح المحتوى المخطَّط.
import 'package:flutter/material.dart';

import '../abg_trainer/abg_repository.dart';
import '../ecg_trainer/ecg_repository.dart';
import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../osce_prep/prep_models.dart';
import '../osce_prep/prep_progress.dart';
import '../osce_prep/prep_repository.dart';
import '../osce_prep/prep_screens.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'learn_kind.dart';
import 'spiral_destinations.dart';
import 'spiral_models.dart';

const Color _good = Color(0xFF34D399); // نفس أخضر المدرّبين

String get _soon => tr('قريبًا', 'Coming soon');

/// يفتح وجهة رابط. يُستبدَل في الاختبارات.
typedef SpiralLinkOpener = Future<void> Function(BuildContext context, SpiralLink link, String title);

enum SpiralMode { byYear, bySystem }

class _Loaded {
  _Loaded(this.curriculum, this.catalog);
  final SpiralCurriculum curriculum;
  final PrepCatalog catalog;
}

/// عنوان الرابط: من الملف، ولدروس OSCE Prep من الفهرس.
String spiralLinkTitle(SpiralLink link, PrepCatalog catalog) =>
    link.title?.text ?? catalog.lessonById(link.lessonId ?? '')?.title.text ?? link.lessonId ?? '';

class SpiralCurriculumScreen extends StatefulWidget {
  const SpiralCurriculumScreen({
    super.key,
    this.api,
    this.onSignedOut,
    this.repository,
    this.prepRepository,
    this.ecgStore,
    this.abgStore,
    this.prepStore,
    this.openLink,
    this.initialYear,
  });

  /// id سنة (y1..y6): تُفتح الشاشة على «حسب السنة» عندها. null = كما كانت (حسب النظام).
  final String? initialYear;

  final ProfileApi? api; // لدروس الخادم ومحطات OSCE
  final VoidCallback? onSignedOut;
  final SpiralRepository? repository; // null = ملفات التطبيق
  final PrepRepository? prepRepository;
  final EcgProgressStore? ecgStore; // null = تخزين الجهاز
  final AbgProgressStore? abgStore;
  final PrepProgressStore? prepStore;
  final SpiralLinkOpener? openLink; // للاختبارات

  @override
  State<SpiralCurriculumScreen> createState() => _SpiralCurriculumScreenState();
}

class _SpiralCurriculumScreenState extends State<SpiralCurriculumScreen> {
  late final SpiralRepository _repo = widget.repository ?? SpiralRepository();
  late final PrepRepository _prepRepo = widget.prepRepository ?? PrepRepository();
  late Future<_Loaded> _future = _load();
  SpiralLocalProgress _progress = const SpiralLocalProgress();
  late SpiralMode _mode =
      widget.initialYear == null ? SpiralMode.bySystem : SpiralMode.byYear; // يبدأ بالنظام: هكذا تظهر فكرة الحلزون
  late int _year = widget.initialYear == null ? 0 : (int.tryParse(widget.initialYear!.substring(1)) ?? 1) - 1;
  int _system = 0;

  @override
  void initState() {
    super.initState();
    _reloadProgress();
  }

  Future<_Loaded> _load() async => _Loaded(await _repo.load(), await _prepRepo.catalog());

  // الشاشة تظهر فورًا؛ علامات ✓ تُضاف حين يُقرأ التقدّم (وبعد العودة من وجهة).
  Future<void> _reloadProgress() async {
    final p = await SpiralLocalProgress.load(
        ecgStore: widget.ecgStore, abgStore: widget.abgStore, prepStore: widget.prepStore);
    if (mounted) setState(() => _progress = p);
  }

  Future<void> _openLink(BuildContext context, SpiralLink link, String title) async {
    final open = widget.openLink;
    if (open != null) {
      await open(context, link, title);
    } else {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            spiralDestination(link, title: title, api: widget.api, onSignedOut: widget.onSignedOut),
      ));
    }
    await _reloadProgress();
  }

  Future<void> _openSubject(_Loaded d, SpiralSubject subject) async {
    if (!subject.available) {
      await showSpiralComingSoonSheet(context, subject);
      return;
    }
    if (subject.links.length == 1) {
      await _openLink(context, subject.links.single, spiralLinkTitle(subject.links.single, d.catalog));
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SpiralSubjectScreen(
        subject: subject,
        catalog: d.catalog,
        openLink: _openLink,
        loadProgress: () => SpiralLocalProgress.load(
            ecgStore: widget.ecgStore, abgStore: widget.abgStore, prepStore: widget.prepStore),
      ),
    ));
    await _reloadProgress();
  }

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      maxWidth: PageWidth.grid,
      title: tr('كل المواد', 'All subjects'),
      subtitle: tr('مواد كل سنة، وكل نظام عبر السنين.', 'The subjects of each year, and each system across the years.'),
      child: FutureBuilder<_Loaded>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: pTeal));
          }
          final d = snap.data;
          if (snap.hasError || d == null) {
            return ErrorRetry(
              message: tr('تعذّر تحميل المنهج.', 'Could not load the curriculum.'),
              retryLabel: tr('إعادة المحاولة', 'Retry'),
              onRetry: () => setState(() => _future = _load()),
            );
          }
          return _content(d);
        },
      ),
    );
  }

  Widget _chip({required String key, required String label, required bool selected, required VoidCallback onTap}) =>
      ChoiceChip(
        key: ValueKey(key),
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        showCheckmark: false,
        backgroundColor: pField,
        selectedColor: pTeal.withValues(alpha: 0.25),
        side: BorderSide(color: selected ? pTeal : pCardBorder),
        labelStyle: TextStyle(color: selected ? pTeal : Colors.white, fontSize: 13.5),
      );

  Widget _content(_Loaded d) {
    final c = d.curriculum;
    final byYear = _mode == SpiralMode.byYear;
    final year = c.years[_year.clamp(0, c.years.length - 1)];
    final system = c.systems[_system.clamp(0, c.systems.length - 1)];
    final subjects = byYear ? c.subjectsOf(year) : c.subjectsFor(system);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        // وسيلة الإيضاح: فكرة الحلزون في جملة واحدة.
        Container(
          key: const ValueKey('spiral-legend'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: pField,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: pCardBorder),
          ),
          child: Row(
            children: [
              const Icon(Icons.all_inclusive, color: pTeal, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(c.legend.text,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.45)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: [
          _chip(
            key: 'spiral-mode-year',
            label: tr('حسب السنة', 'By year'),
            selected: byYear,
            onTap: () => setState(() => _mode = SpiralMode.byYear),
          ),
          _chip(
            key: 'spiral-mode-system',
            label: tr('حسب النظام', 'By system'),
            selected: !byYear,
            onTap: () => setState(() => _mode = SpiralMode.bySystem),
          ),
        ]),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Divider(color: pCardBorder, height: 1),
        ),
        Wrap(spacing: 6, runSpacing: 6, children: [
          if (byYear)
            for (var i = 0; i < c.years.length; i++)
              _chip(
                key: 'spiral-pick-${c.years[i].id}',
                label: c.years[i].short,
                selected: c.years[i] == year,
                onTap: () => setState(() => _year = i),
              )
          else
            for (var i = 0; i < c.systems.length; i++)
              _chip(
                key: 'spiral-pick-${c.systems[i].id}',
                label: c.systems[i].title.text,
                selected: c.systems[i] == system,
                onTap: () => setState(() => _system = i),
              ),
        ]),
        const SizedBox(height: 14),
        Text(byYear ? year.label.text : system.title.text,
            key: const ValueKey('spiral-heading'),
            style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(
          byYear
              ? year.level.text
              : tr('من السنة الأولى إلى السادسة، بعمق أكبر كل سنة.', 'From Year 1 to Year 6, deeper every year.'),
          style: const TextStyle(color: pMuted, fontSize: 13.5),
        ),
        if (byYear && year.needsReview) ...[
          const SizedBox(height: 8),
          SpiralConfirmBadge(key: ValueKey('spiral-confirm-${year.id}')),
        ],
        const SizedBox(height: 12),
        AdaptiveGrid(spacing: 10, children: [
          for (final subject in subjects)
            _SpiralSubjectCard(
              key: ValueKey('spiral-subject-${subject.id}'),
              subject: subject,
              byYear: byYear,
              done: _progress.hasSubject(subject),
              onTap: () => _openSubject(d, subject),
            ),
        ]),
        const SizedBox(height: 16),
        // المرجع: من أين جاءت قائمة المواد، وأن الترتيب قد يختلف بين الجامعات.
        Row(
          key: const ValueKey('spiral-reference'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline, color: pMuted, size: 16),
            const SizedBox(width: 6),
            Expanded(
              child: Text(c.reference.text, style: const TextStyle(color: pMuted, fontSize: 12.5, height: 1.45)),
            ),
          ],
        ),
      ],
    );
  }
}

/// شارة «بحاجة إلى تأكيد»: سنة غير موجودة في المرجع (الرابعة والسادسة).
class SpiralConfirmBadge extends StatelessWidget {
  const SpiralConfirmBadge({super.key});

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: pTrack,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: pCardBorder),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.help_outline, color: pMuted, size: 14),
            const SizedBox(width: 4),
            Text(tr('بحاجة إلى تأكيد', 'To be confirmed'),
                style: const TextStyle(color: pMuted, fontSize: 12, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
}

/// شارة «قريبًا».
class SpiralSoonBadge extends StatelessWidget {
  const SpiralSoonBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: pTrack,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: pCardBorder),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.schedule, color: pMuted, size: 14),
          const SizedBox(width: 4),
          Flexible(
            child: Text(_soon,
                style: const TextStyle(color: pMuted, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}

/// بطاقة مادة بنفس شكل بطاقات Learn: مربّع (أيقونة أول نظام، أو السنة في عرض النظام)
/// + عنوان + سطر فرعي، ثم سهم (متاحة، مع ✓ إن وُجد تقدّم) أو شارة «قريبًا».
class _SpiralSubjectCard extends StatelessWidget {
  const _SpiralSubjectCard({
    super.key,
    required this.subject,
    required this.byYear,
    required this.done,
    required this.onTap,
  });
  final SpiralSubject subject;
  final bool byYear;
  final bool done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final on = subject.available;
    final id = subject.id;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: on
                ? LinearGradient(
                    colors: [pTeal.withValues(alpha: 0.16), pCard],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight)
                : const LinearGradient(colors: [pCard, pCard]),
            border: Border.all(color: on ? pTeal.withValues(alpha: 0.45) : pCardBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: pField,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: pCardBorder),
                ),
                child: byYear
                    ? Icon(subject.systems.first.icon, color: on ? pTeal : pMuted, size: 26)
                    : Text(subject.year.short,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                            color: on ? pTeal : pMuted, fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(subject.title.text,
                        style: TextStyle(
                            color: on ? Colors.white : pMuted, fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(
                      byYear ? subject.systemsText : '${subject.year.label.text} · ${subject.year.level.text}',
                      style: const TextStyle(color: pMuted, fontSize: 13),
                    ),
                    if (!on) ...[
                      const SizedBox(height: 8),
                      SpiralSoonBadge(key: ValueKey('spiral-soon-$id')),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (on && done) ...[
                Tooltip(
                  message: tr('لديك تقدّم هنا', 'You have progress here'),
                  child: Icon(Icons.check_circle, key: ValueKey('spiral-done-$id'), color: _good, size: 20),
                ),
                const SizedBox(width: 4),
              ],
              Icon(
                  on ? Icons.chevron_right : Icons.info_outline,
                  color: pMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// ورقة «قريبًا»: ما المخطَّط لهذه المادة، بوضوح أنه غير متاح بعد.
Future<void> showSpiralComingSoonSheet(BuildContext context, SpiralSubject subject) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: pCard,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      side: BorderSide(color: pCardBorder),
    ),
    builder: (ctx) => Directionality(
      textDirection: appTextDirection,
      child: SafeArea(
        child: Padding(
          key: const ValueKey('spiral-soon-sheet'),
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SpiralSoonBadge(),
              const SizedBox(height: 10),
              Text(subject.title.text,
                  style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text('${subject.year.label.text} · ${subject.systemsText}',
                  key: const ValueKey('spiral-soon-where'),
                  style: const TextStyle(color: pMuted, fontSize: 13.5)),
              const SizedBox(height: 14),
              Text(tr('المحتوى المخطَّط', 'Planned content'),
                  style: const TextStyle(color: pTeal, fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(subject.plan?.text ?? '',
                  key: const ValueKey('spiral-soon-plan'),
                  style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.5)),
              const SizedBox(height: 10),
              Text(
                tr('هذا القسم غير متاح بعد. سيظهر هنا عند جاهزيته ومراجعته.',
                    'This section is not available yet. It will appear here once it is ready and reviewed.'),
                style: const TextStyle(color: pMuted, fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 14),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const ValueKey('spiral-soon-close'),
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: TextButton.styleFrom(foregroundColor: pTeal),
                  child: Text(tr('حسنًا', 'OK')),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// مادة فيها أكثر من وجهة: قائمة الوجهات ببطاقات Learn نفسها.
class SpiralSubjectScreen extends StatefulWidget {
  const SpiralSubjectScreen({
    super.key,
    required this.subject,
    required this.catalog,
    required this.openLink,
    required this.loadProgress,
  });
  final SpiralSubject subject;
  final PrepCatalog catalog;
  final SpiralLinkOpener openLink;
  final Future<SpiralLocalProgress> Function() loadProgress;

  @override
  State<SpiralSubjectScreen> createState() => _SpiralSubjectScreenState();
}

class _SpiralSubjectScreenState extends State<SpiralSubjectScreen> {
  SpiralLocalProgress _progress = const SpiralLocalProgress();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final p = await widget.loadProgress();
    if (mounted) setState(() => _progress = p);
  }

  Future<void> _open(SpiralLink link, String title) async {
    await widget.openLink(context, link, title);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final subject = widget.subject;
    final links = subject.links;
    return PrepScaffold(
      maxWidth: PageWidth.grid,
      title: subject.title.text,
      subtitle: '${subject.year.label.text} · ${subject.systemsText}',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: [
          AdaptiveGrid(children: [for (var i = 0; i < links.length; i++) _linkCard(i, links[i])]),
        ],
      ),
    );
  }

  Widget _linkCard(int i, SpiralLink link) {
    final title = spiralLinkTitle(link, widget.catalog);
    return PrepCard(
      key: ValueKey('spiral-link-$i'),
      icon: link.icon,
      title: title,
      subtitle: link.kindLabel,
      // النوع بأيقونته وكلمته، ثم الحالة: جديد، تم البدء، مكتمل.
      info: LearnKindLine(key: ValueKey('spiral-link-kind-$i'), kind: link.learnKind, state: _progress.stateOf(link)),
      onTap: () => _open(link, title),
    );
  }
}
