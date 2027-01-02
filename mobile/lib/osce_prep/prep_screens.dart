import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../osce/osce_models.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'prep_lesson_screen.dart';
import 'prep_models.dart';
import 'prep_progress.dart';
import 'prep_repository.dart';

/// يجلب حالات OSCE المتاحة (لزر «تدرّب على محطة»). null = لا ربط بالمحطات.
/// [caseKey]: البحث عن حالة الدرس بمفتاحها الثابت (GET /osce/cases?case_key=...).
typedef PrepCaseLoader = Future<List<OsceCase>> Function({String? caseKey});

String get _soon => tr('قريبًا', 'Coming soon');

/// هيكل شاشات OSCE Prep: خلفية التطبيق + زر رجوع + عنوان.
class PrepScaffold extends StatelessWidget {
  const PrepScaffold({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.maxWidth = PageWidth.text,
  });
  final String title;
  final String? subtitle;
  final Widget child;

  /// أقصى عرض للمحتوى: نص (الافتراضي) أو شبكة بطاقات أو لوحتان ([PageWidth]).
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 12, 16, 8),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: Icon(Icons.arrow_back,
                                color: Colors.white),
                            tooltip: tr('رجوع', 'Back'),
                          ),
                          const SizedBox(width: 2),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 24,
                                        fontWeight: FontWeight.w800)),
                                if (subtitle != null)
                                  Text(subtitle!,
                                      style: const TextStyle(color: pMuted, fontSize: 13.5)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: child),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// بطاقة صف: أيقونة + عنوان + سطر فرعي + سهم، أو قفل و«قريبًا» إن كانت مقفلة.
/// [progress] (اختياري) يضيف شريط تقدّم تحت السطر الفرعي، و[completed] شارة «مكتمل».
class PrepCard extends StatelessWidget {
  const PrepCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.highlight = false,
    this.progress,
    this.completed = false,
    this.info,
  });
  final IconData icon;
  final String title;
  final String subtitle;

  /// بدل السطر الفرعي النصّي (مثل سطر النوع والحالة في بطاقات «تعلّم»).
  final Widget? info;
  final VoidCallback? onTap; // null = مقفلة
  final bool highlight;
  final double? progress; // 0–1؛ null = بلا شريط
  final bool completed;

  @override
  Widget build(BuildContext context) {
    final locked = onTap == null;
    final lit = highlight && !locked;
    // I-735: كل بطاقة عقدة واحدة لقارئ الشاشة (كانت البطاقات المقفلة تندمج مع المفتوحة في زر واحد،
    // فيفتح الضغط على المقفلة البطاقة المفتوحة). المقفلة تُقرأ مع «قريبًا» زرًّا غير مفعّل.
    return MergeSemantics(
      child: Semantics(
        button: true,
        enabled: !locked,
        child: _card(locked: locked, lit: lit),
      ),
    );
  }

  Widget _card({required bool locked, required bool lit}) {
    return Opacity(
      opacity: locked ? 0.55 : 1,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: lit
                  ? LinearGradient(
                      colors: [pTeal.withValues(alpha: 0.22), pCard],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight)
                  : const LinearGradient(colors: [pCard, pCard]),
              border: Border.all(color: lit ? pTeal.withValues(alpha: 0.55) : pCardBorder),
              boxShadow: lit
                  ? [
                      BoxShadow(
                          color: pTeal.withValues(alpha: 0.18), blurRadius: 22, spreadRadius: -4)
                    ]
                  : null,
            ),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: pField,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: pCardBorder),
                  ),
                  child: Icon(icon, color: locked ? pMuted : pTeal, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      info ?? Text(subtitle, style: const TextStyle(color: pMuted, fontSize: 13.5)),
                      if (completed) ...[
                        const SizedBox(height: 6),
                        Row(
                          key: const ValueKey('prep-card-completed'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.check_circle, color: Color(0xFF34D399), size: 16),
                            const SizedBox(width: 4),
                            Text(tr('مكتمل', 'Completed'),
                                style: const TextStyle(
                                    color: Color(0xFF34D399),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ] else if (progress != null && progress! > 0) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            key: const ValueKey('prep-card-progress'),
                            value: progress!.clamp(0, 1).toDouble(),
                            minHeight: 4,
                            backgroundColor: pTrack,
                            valueColor: const AlwaysStoppedAnimation(pTeal),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                    locked
                        ? Icons.lock_outline
                        : Icons.chevron_right,
                    color: pMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _list(List<Widget> cards) => ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [AdaptiveGrid(children: cards)],
    );

String _lessonsLabel(int n) =>
    n == 1 ? tr('درس واحد متاح', '1 lesson available') : tr('$n دروس متاحة', '$n lessons available');

/// الشاشة الأولى: التخصصات (من الفهرس).
class PrepSpecialtiesScreen extends StatefulWidget {
  const PrepSpecialtiesScreen({super.key, this.repository, this.loadCases, this.progressStore});
  final PrepRepository? repository; // null = ملفات التطبيق (rootBundle)
  final PrepCaseLoader? loadCases;
  final PrepProgressStore? progressStore; // null = تخزين الجهاز

  @override
  State<PrepSpecialtiesScreen> createState() => _PrepSpecialtiesScreenState();
}

class _PrepSpecialtiesScreenState extends State<PrepSpecialtiesScreen> {
  late final PrepRepository _repo = widget.repository ?? PrepRepository();
  late final PrepProgressStore _progress = widget.progressStore ?? SecurePrepProgressStore();
  late Future<PrepCatalog> _future = _repo.catalog();

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      maxWidth: PageWidth.grid,
      title: tr('التحضير لـOSCE', 'OSCE Prep'),
      subtitle: tr('دروس قصيرة قبل الدخول للمحطة.', 'Short lessons before the station.'),
      child: FutureBuilder<PrepCatalog>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: pTeal));
          }
          if (snap.hasError || snap.data == null) {
            return ErrorRetry(
              message: tr('تعذّر تحميل الدروس.', 'Could not load the lessons.'),
              retryLabel: tr('إعادة المحاولة', 'Retry'),
              onRetry: () => setState(() => _future = _repo.catalog()),
            );
          }
          final specialties = snap.data!.specialties;
          return _list([
            for (var i = 0; i < specialties.length; i++)
              _specialtyCard(specialties[i], highlight: i == 0),
          ]);
        },
      ),
    );
  }

  Widget _specialtyCard(PrepSpecialty s, {required bool highlight}) {
    final open = s.systems.where((x) => x.available).length;
    return PrepCard(
      key: ValueKey('prep-card-${s.id}'),
      icon: prepIcon(s.iconName),
      title: s.title.text,
      subtitle: s.available
          ? (open == 1 ? tr('نظام واحد', '1 system') : tr('$open أنظمة', '$open systems'))
          : _soon,
      highlight: highlight,
      onTap: s.available
          ? () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => PrepSystemsScreen(
                    specialty: s,
                    repository: _repo,
                    loadCases: widget.loadCases,
                    progressStore: _progress),
              ))
          : null,
    );
  }
}

/// الشاشة الثانية: أنظمة التخصص.
class PrepSystemsScreen extends StatelessWidget {
  const PrepSystemsScreen({
    super.key,
    required this.specialty,
    required this.repository,
    this.loadCases,
    this.progressStore,
  });
  final PrepSpecialty specialty;
  final PrepRepository repository;
  final PrepCaseLoader? loadCases;
  final PrepProgressStore? progressStore;

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
      maxWidth: PageWidth.grid,
      title: specialty.title.text,
      subtitle: tr('اختيار النظام', 'Choose a system'),
      child: _list([
        for (final s in specialty.systems)
          PrepCard(
            key: ValueKey('prep-card-${s.id}'),
            icon: prepIcon(s.iconName),
            title: s.short == null ? s.title.text : '${s.title.text} · ${s.short}',
            subtitle: !s.available
                ? _soon
                : (s.availableLessons == 0
                    ? tr('الدروس قيد الإعداد', 'Lessons in preparation')
                    : _lessonsLabel(s.availableLessons)),
            onTap: s.available
                ? () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => PrepLessonsScreen(
                          system: s,
                          repository: repository,
                          loadCases: loadCases,
                          progressStore: progressStore),
                    ))
                : null,
          ),
      ]),
    );
  }
}

/// الشاشة الثالثة: دروس النظام، وعلى كل درس شريط تقدّمه أو «مكتمل».
class PrepLessonsScreen extends StatefulWidget {
  const PrepLessonsScreen({
    super.key,
    required this.system,
    required this.repository,
    this.loadCases,
    this.progressStore,
  });
  final PrepSystem system;
  final PrepRepository repository;
  final PrepCaseLoader? loadCases;
  final PrepProgressStore? progressStore; // null = تخزين الجهاز

  @override
  State<PrepLessonsScreen> createState() => _PrepLessonsScreenState();
}

class _PrepLessonsScreenState extends State<PrepLessonsScreen> {
  late final PrepProgressStore _store = widget.progressStore ?? SecurePrepProgressStore();
  PrepProgress _progress = PrepProgress();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  // القائمة تظهر فورًا؛ التقدّم يُضاف حين يُقرأ (وبعد العودة من درس).
  Future<void> _reload() async {
    final progress = await _store.load();
    if (mounted) setState(() => _progress = progress);
  }

  Future<void> _open(PrepLessonRef l) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PrepLessonScreen(
          lessonRef: l,
          repository: widget.repository,
          loadCases: widget.loadCases,
          progressStore: _store),
    ));
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final system = widget.system;
    return PrepScaffold(
      maxWidth: PageWidth.grid,
      title: system.title.text,
      subtitle: tr('الدروس', 'Lessons'),
      child: _list([
        for (final l in system.lessons)
          PrepCard(
            key: ValueKey('prep-card-${l.id}'),
            icon: Icons.menu_book_outlined,
            title: l.title.text,
            subtitle: !l.available
                ? _soon
                : (l.minutes == null
                    ? tr('درس وكويز', 'Lesson and quiz')
                    : tr('${l.minutes} دقيقة · درس وكويز', '${l.minutes} min · lesson and quiz')),
            highlight: l.available,
            progress: l.available ? _progress.peek(l.id)?.fraction : null,
            completed: l.available && (_progress.peek(l.id)?.completed ?? false),
            onTap: l.available ? () => _open(l) : null,
          ),
      ]),
    );
  }
}
