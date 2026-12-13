import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../osce/osce_models.dart';
import '../profile/profile_theme.dart';
import 'prep_lesson_screen.dart';
import 'prep_models.dart';
import 'prep_repository.dart';

/// يجلب حالات OSCE المتاحة (لزر «تدرّب على محطة»). null = لا ربط بالمحطات.
typedef PrepCaseLoader = Future<List<OsceCase>> Function();

String get _soon => tr('قريبًا', 'Coming soon');

/// هيكل شاشات OSCE Prep: خلفية التطبيق + زر رجوع + عنوان.
class PrepScaffold extends StatelessWidget {
  const PrepScaffold({super.key, required this.title, required this.child, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final rtl = appTextDirection == TextDirection.rtl;
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 12, 16, 8),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: Icon(rtl ? Icons.arrow_forward : Icons.arrow_back,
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
class PrepCard extends StatelessWidget {
  const PrepCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.highlight = false,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap; // null = مقفلة
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final locked = onTap == null;
    final lit = highlight && !locked;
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
                      Text(subtitle, style: const TextStyle(color: pMuted, fontSize: 13.5)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                    locked
                        ? Icons.lock_outline
                        : (rtl ? Icons.chevron_left : Icons.chevron_right),
                    color: pMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _list(List<Widget> cards) => ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      itemCount: cards.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, i) => cards[i],
    );

String _lessonsLabel(int n) =>
    n == 1 ? tr('درس واحد متاح', '1 lesson available') : tr('$n دروس متاحة', '$n lessons available');

/// الشاشة الأولى: التخصصات (من الفهرس).
class PrepSpecialtiesScreen extends StatefulWidget {
  const PrepSpecialtiesScreen({super.key, this.repository, this.loadCases});
  final PrepRepository? repository; // null = ملفات التطبيق (rootBundle)
  final PrepCaseLoader? loadCases;

  @override
  State<PrepSpecialtiesScreen> createState() => _PrepSpecialtiesScreenState();
}

class _PrepSpecialtiesScreenState extends State<PrepSpecialtiesScreen> {
  late final PrepRepository _repo = widget.repository ?? PrepRepository();
  late Future<PrepCatalog> _future = _repo.catalog();

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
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
                    specialty: s, repository: _repo, loadCases: widget.loadCases),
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
  });
  final PrepSpecialty specialty;
  final PrepRepository repository;
  final PrepCaseLoader? loadCases;

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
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
                          system: s, repository: repository, loadCases: loadCases),
                    ))
                : null,
          ),
      ]),
    );
  }
}

/// الشاشة الثالثة: دروس النظام.
class PrepLessonsScreen extends StatelessWidget {
  const PrepLessonsScreen({
    super.key,
    required this.system,
    required this.repository,
    this.loadCases,
  });
  final PrepSystem system;
  final PrepRepository repository;
  final PrepCaseLoader? loadCases;

  @override
  Widget build(BuildContext context) {
    return PrepScaffold(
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
            onTap: l.available
                ? () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => PrepLessonScreen(
                          lessonRef: l, repository: repository, loadCases: loadCases),
                    ))
                : null,
          ),
      ]),
    );
  }
}
