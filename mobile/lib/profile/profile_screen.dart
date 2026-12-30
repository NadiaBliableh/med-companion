import 'package:flutter/material.dart';

import '../city/city_card.dart';
import '../city/city_controller.dart';
import '../focus/focus_button.dart';
import '../focus/focus_controller.dart';
import '../l10n/app_language.dart';
import '../services/activity_reporter.dart';
import 'account_security_screen.dart';
import 'edit_profile_screen.dart';
import 'local_lessons.dart';
import 'profile_api.dart';
import 'profile_overview.dart';
import '../ui/adaptive.dart';
import 'profile_theme.dart';
import 'student_profile.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.api,
    required this.onSignedOut,
    this.onOpenLesson,
    this.localLessons,
  });

  final ProfileApi api;

  /// تُستدعى بعد تسجيل الخروج أو عند 401 (ارجعي فيها لشاشة تسجيل الدخول)
  final VoidCallback onSignedOut;

  /// افتحي فيها شاشة الدرس (lesson.lessonId). إذا null بنعرض رسالة "قريبًا".
  final void Function(ContinueLearning lesson)? onOpenLesson;

  /// عدّاد دروس «المريض أولًا» والمختبرات المحفوظ تقدّمها على الجهاز ([countLocalLessons] في التطبيق).
  /// null = رقم الخادم وحده.
  final LocalLessonCounter? localLessons;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final FocusController _focus = FocusController.of(widget.api);
  ProfileOverview? _overview;
  StudentProfile? _student; // للتعديل (الإيميل والجامعة)
  LocalLessonCount? _local; // دروس الجهاز (المريض أولًا + المختبرات)، تُضاف إلى «الدروس المكتملة»
  bool _loading = true;
  bool _loggingOut = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_onLanguageChanged);
    _focus.stored.addListener(_onFocusStored);
    _load();
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguageChanged);
    _focus.stored.removeListener(_onFocusStored);
    super.dispose();
  }

  void _onLanguageChanged() {
    if (mounted) setState(() {});
  }

  /// جلسة تركيز حُفظت والملف مفتوح: وقت الدراسة والـstreak من جديد.
  void _onFocusStored() {
    if (mounted && !_loading && !_loggingOut) _load();
  }

  Future<void> _loadLocalLessons() async {
    final counter = widget.localLessons;
    if (counter == null) return;
    try {
      final count = await counter();
      if (mounted) setState(() => _local = count);
    } catch (_) {}
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // أحداث معلّقة (بلا اتصال سابقًا) تُرسل أولًا ليظهر الـstreak محدّثًا. بحدّ 3 ثوانٍ.
    await _flushActivity();
    if (!mounted) return;
    CityController.of(widget.api).refresh().ignore(); // بطاقة «مدينتي»: لا ننتظرها
    _loadLocalLessons(); // دروس الجهاز: لا ننتظرها، ولا يوقف فشلها الملف
    try {
      final r = await Future.wait<Object>([
        widget.api.getOverview(),
        widget.api.getMe(),
      ]);
      if (!mounted) return;
      final overview = r[0] as ProfileOverview;
      changeAppLanguage(overview.preferredLanguage); // اللغة المحفوظة بالحساب
      setState(() {
        _overview = overview;
        _student = r[1] as StudentProfile;
      });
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

  Future<void> _edit() async {
    if (_student == null) return;
    final updated = await Navigator.of(context).push<StudentProfile>(
      MaterialPageRoute(
        builder: (_) => EditProfileScreen(
          api: widget.api,
          profile: _student!,
          onSessionExpired: widget.onSignedOut,
        ),
      ),
    );
    if (updated == null || !mounted) return;
    changeAppLanguage(updated.preferredLanguage);
    setState(() => _student = updated);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('تم حفظ التعديلات بنجاح', 'Changes saved successfully'))),
    );
    _load(); // الاسم/السنة/عناوين الدروس (حسب اللغة) تتحدّث من الباك
  }

  Future<void> _openAccount() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AccountSecurityScreen(
          api: widget.api,
          onSessionExpired: widget.onSignedOut,
        ),
      ),
    );
    if (changed == true && mounted) _load(); // الإيميل تغيّر
  }

  void _openLesson(ContinueLearning lesson) {
    if (widget.onOpenLesson != null) {
      widget.onOpenLesson!(lesson);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('شاشة الدرس قيد التطوير', 'Lesson screen is coming soon'))),
    );
  }

  Future<void> _flushActivity() async {
    try {
      await Future.wait([
        ?ActivityReporter.instance?.flush(),
        _focus.flush(),
        CityController.of(widget.api).flush(),
      ]).timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    _focus.end(showResult: false); // جلسة لم تنتهِ: وقتها يُحفظ لا يُحذف
    // ما لم يصل من أحداث هذا الحساب يُحذف بعد محاولة أخيرة (لا يُرسل باسم حساب آخر).
    await _flushActivity();
    if (_focus.pendingCount > 0 && !await _confirmLosingFocus()) {
      if (mounted) setState(() => _loggingOut = false);
      return;
    }
    await _focus.clearForSignOut();
    await ActivityReporter.instance?.clearPending();
    await widget.api.logout();
    if (mounted) widget.onSignedOut();
  }

  /// دقائق دراسة لم تصل الخادم (بلا اتصال): لا تُحذف بلا سؤال.
  Future<bool> _confirmLosingFocus() async {
    if (!mounted) return false;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialog) => Directionality(
        textDirection: appTextDirection,
        child: AlertDialog(
          key: const ValueKey('focus-logout-warning'),
          backgroundColor: pCard,
          content: Text(
            tr('جلسات تركيز لم تُرسل بعد بسبب انقطاع الاتصال. تسجيل الخروج الآن يحذفها من هذا الجهاز.',
                'Some focus sessions have not been sent yet because you are offline. Logging out now removes them from this device.'),
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(tr('تسجيل الخروج', 'Log out'), style: const TextStyle(color: Colors.redAccent)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(tr('البقاء', 'Stay'), style: const TextStyle(color: pTeal)),
            ),
          ],
        ),
      ),
    );
    return leave ?? false;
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
    if (_loading && _overview == null) {
      return const Center(child: CircularProgressIndicator(color: pTeal));
    }
    final o = _overview;
    if (o == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error ?? tr('تعذّر تحميل الملف الشخصي.', 'Could not load your profile.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 15)),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: _load, child: Text(tr('إعادة المحاولة', 'Retry'))),
            ],
          ),
        ),
      );
    }
    final stats = _StatsCard(overview: o, local: _local);
    final city = CityCard(api: widget.api, onSignedOut: widget.onSignedOut);
    final next = _ContinueCard(data: o.continueLearning, onContinue: _openLesson);
    final week = _WeekCard(days: o.weekly);
    final links = _LinksCard(
      language: o.preferredLanguage,
      savedCount: o.savedLessonsCount,
      onLanguageTap: _edit,
      onAccountTap: _openAccount,
    );
    // expanded: عمودان. دونه: نفس ترتيب الهاتف، في عمود لا يتجاوز عرض القراءة.
    final wide = WindowSize.of(context) == WindowSize.expanded;
    final side = wide
        ? 0.0
        : ((MediaQuery.sizeOf(context).width - PageWidth.text) / 2).clamp(0.0, double.infinity);
    return RefreshIndicator(
      color: pTeal,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16 + side, 8, 16 + side, 32),
        children: [
          _TopBar(),
          const SizedBox(height: 12),
          _Header(overview: o, onEdit: _edit),
          const SizedBox(height: 16),
          FocusEntryButton(api: widget.api, margin: const EdgeInsets.only(bottom: 16)),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [stats, const SizedBox(height: 16), city, const SizedBox(height: 16), links])),
                const SizedBox(width: 16),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [next, const SizedBox(height: 16), week])),
              ],
            )
          else
            for (final (i, card) in [stats, city, next, week, links].indexed) ...[
              if (i > 0) const SizedBox(height: 16),
              card,
            ],
          const SizedBox(height: 24),
          Center(
            child: SizedBox(
            height: 52,
            width: PageWidth.form,
            child: OutlinedButton.icon(
              onPressed: _loggingOut ? null : _logout,
              icon: _loggingOut
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.logout, color: Colors.redAccent),
              label: Text(tr('تسجيل الخروج', 'Log out'),
                  style: const TextStyle(color: Colors.redAccent, fontSize: 15)),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.redAccent),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
              ),
            ),
          ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- top bar

class _TopBar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return SizedBox(
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Text(tr('الملف الشخصي', 'Profile'),
              style: const TextStyle(
                  color: Colors.white, fontSize: 19, fontWeight: FontWeight.w600)),
          if (canPop)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back, color: Colors.white),
              ),
            ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------- header

String _initials(String name) {
  final parts =
      name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '؟';
  return parts.take(2).map((p) => String.fromCharCode(p.runes.first)).join().toUpperCase();
}

class _Header extends StatelessWidget {
  const _Header({required this.overview, required this.onEdit});
  final ProfileOverview overview;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final name = overview.fullName.trim();
    final role = tr('طالب طب', 'Medical Student');
    final subtitle = overview.studyYear == null
        ? role
        : '$role • ${studyYearLabel(overview.studyYear)}';
    return Row(
      children: [
        Container(
          width: 84,
          height: 84,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF2B9C99),
            boxShadow: tealGlow(opacity: 0.45, blur: 22, spread: 0),
          ),
          child: Text(_initials(name),
              style: const TextStyle(
                  color: Colors.white, fontSize: 30, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name.isEmpty ? unspecifiedLabel : name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(subtitle, style: const TextStyle(color: pMuted, fontSize: 14)),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 16, color: pTeal),
                label: Text(tr('تعديل الملف', 'Edit profile'),
                    style: const TextStyle(color: pTeal, fontSize: 14)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: pTeal),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  minimumSize: const Size(0, 44),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ stats

class _StatsCard extends StatelessWidget {
  const _StatsCard({required this.overview, this.local});
  final ProfileOverview overview;
  final LocalLessonCount? local;

  @override
  Widget build(BuildContext context) {
    // رقم الخادم (دروس «تعلّم») + دروس الجهاز («المريض أولًا» والمختبرات التفاعلية).
    final serverDone = overview.completedLessons, serverAll = overview.publishedLessons;
    final done = serverDone == null ? null : serverDone + (local?.done ?? 0);
    final all = serverAll == null ? null : serverAll + (local?.total ?? 0);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
      decoration: cardDecoration(),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Expanded(
              child: _Stat(
                icon: Icons.local_fire_department,
                color: const Color(0xFFFF6B4A),
                value: '${overview.streakDays}',
                label: tr('أيام متتالية', 'Day streak'),
                infoKey: 'streak-info',
                info: tr('أيام متتالية فيها أيّ نشاط دراسي: درس، أو 5 دقائق تركيز، أو محطة OSCE، أو تمرين.',
                    'Days in a row with any study activity: a lesson, 5 minutes of focus, an OSCE station or practice.'),
              ),
            ),
            const VerticalDivider(width: 1, color: pCardBorder),
            Expanded(
              child: _Stat(
                icon: Icons.schedule,
                color: pTeal,
                value: formatDuration(overview.totalStudySeconds),
                label: tr('وقت الدراسة', 'Studied'),
                infoKey: 'study-info',
                info: tr('مجموع وقت جلسات التركيز كلها، وبه تكبر المدينة.',
                    'The total time of all focus sessions; the city grows with it.'),
              ),
            ),
            const VerticalDivider(width: 1, color: pCardBorder),
            Expanded(
              child: _Stat(
                icon: Icons.bar_chart,
                color: pTeal,
                value: done == null || all == null
                    ? '${overview.overallProgress.round()}%'
                    : tr('$done من $all', '$done of $all'),
                label: tr('الدروس المكتملة', 'Lessons completed'),
                infoKey: 'lessons-info',
                info: tr(
                    'الدروس المكتملة من كل الدروس المتاحة في مواد «تعلّم»، ومعها دروس «المريض أولًا» '
                        'والمختبرات التفاعلية المنتهية على هذا الجهاز.',
                    'Lessons completed out of all the lessons available in the Learn subjects, including '
                        'the patient-first lessons and interactive labs finished on this device.'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
    required this.infoKey,
    required this.info,
  });
  final IconData icon;
  final Color color;
  final String value;
  final String label;
  final String infoKey;
  final String info; // جملة واحدة، تظهر بالضغط على الرقم

  @override
  Widget build(BuildContext context) {
    return _Info(
      infoKey: infoKey,
      text: info,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(label,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: pMuted, fontSize: 12.5)),
                ),
                const SizedBox(width: 3),
                const Icon(Icons.info_outline, color: pMuted, size: 14),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// رقم يُشرح بالضغط عليه.
class _Info extends StatelessWidget {
  const _Info({required this.infoKey, required this.text, required this.child});
  final String infoKey;
  final String text;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
        key: ValueKey(infoKey),
        message: text,
        triggerMode: TooltipTriggerMode.tap,
        showDuration: const Duration(seconds: 5),
        child: child,
      );
}

// ------------------------------------------------------- continue learning

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.data, required this.onContinue});
  final ContinueLearning? data;
  final void Function(ContinueLearning) onContinue;

  @override
  Widget build(BuildContext context) {
    final d = data;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('تابع التعلّم', 'Continue learning'),
              style: const TextStyle(
                  color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 14),
          if (d == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(tr('لا يوجد درس حالي', 'No current lesson'),
                  style: const TextStyle(color: pMuted, fontSize: 14)),
            )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // thumbnail_url دائمًا null حاليًا: أيقونة بديلة
                Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(
                    color: pField,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: pCardBorder),
                  ),
                  child: const Icon(Icons.favorite_border, color: pTeal, size: 38),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d.subjectTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: pMuted, fontSize: 13)),
                      const SizedBox(height: 2),
                      Text(d.lessonTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        tr('الدرس ${d.lessonOrder} من ${d.lessonsCount}',
                            'Lesson ${d.lessonOrder} of ${d.lessonsCount}'),
                        style: const TextStyle(color: pMuted, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: (d.topicProgress / 100).clamp(0.0, 1.0).toDouble(),
                                minHeight: 8,
                                backgroundColor: pTrack,
                                valueColor: const AlwaysStoppedAnimation<Color>(pTeal),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text('${d.topicProgress.round()}%',
                              style: const TextStyle(color: pMuted, fontSize: 13)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: () => onContinue(d),
                style: ElevatedButton.styleFrom(
                  backgroundColor: pTeal,
                  foregroundColor: const Color(0xFF04121A),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      d.status == 'not_started'
                          ? tr('ابدأ الدرس', 'Start lesson')
                          : tr('تابع الدرس', 'Continue lesson'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right, size: 22),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// -------------------------------------------------------------- this week

class _WeekCard extends StatelessWidget {
  const _WeekCard({required this.days});
  final List<DayActivity> days;

  static const _en = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  static const _ar = ['ن', 'ث', 'ر', 'خ', 'ج', 'س', 'ح'];

  String _letter(int weekday) {
    final i = (weekday - 1).clamp(0, 6);
    return tr(_ar[i], _en[i]);
  }

  @override
  Widget build(BuildContext context) {
    final total = days.fold<int>(0, (sum, d) => sum + d.studySeconds);
    final maxSec = days.fold<int>(0, (m, d) => d.studySeconds > m ? d.studySeconds : m);
    const barHeight = 80.0;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(tr('هذا الأسبوع', 'This week'),
                    style: const TextStyle(
                        color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
              ),
              Flexible(
                child: _Info(
                  infoKey: 'week-info',
                  text: tr('وقت جلسات التركيز في آخر 7 أيام، ومنها اليوم.',
                      'Focus session time in the last 7 days, today included.'),
                  child: Text.rich(
                    TextSpan(
                      text: formatDuration(total),
                      style: const TextStyle(
                          color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                      children: [
                        TextSpan(
                            text: tr(' تركيز', ' focused'),
                            style: const TextStyle(
                                color: pMuted, fontSize: 13, fontWeight: FontWeight.w400)),
                      ],
                    ),
                    textAlign: TextAlign.end,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              for (final d in days)
                Expanded(
                  child: Column(
                    children: [
                      Container(
                        width: 22,
                        height: barHeight,
                        alignment: Alignment.bottomCenter,
                        decoration: BoxDecoration(
                          color: pTrack,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: d.studySeconds > 0 && maxSec > 0
                            ? Container(
                                width: 22,
                                height: (barHeight * d.studySeconds / maxSec)
                                    .clamp(6.0, barHeight)
                                    .toDouble(),
                                decoration: BoxDecoration(
                                  color: pTeal,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(height: 8),
                      Text(_letter(d.weekday),
                          style: const TextStyle(color: pMuted, fontSize: 13)),
                      const SizedBox(height: 4),
                      // نقطة = يوم دراسة (أي نشاط، كما في الـstreak)؛ العمود = وقت التركيز.
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: d.studied ? pTeal : Colors.transparent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ links

class _LinksCard extends StatelessWidget {
  const _LinksCard({
    required this.language,
    required this.savedCount,
    required this.onLanguageTap,
    required this.onAccountTap,
  });
  final String language;
  final int savedCount;
  final VoidCallback onLanguageTap;
  final VoidCallback onAccountTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: cardDecoration(),
      child: Column(
        children: [
          _LinkRow(
            icon: Icons.language,
            title: tr('لغة الدراسة', 'Study language'),
            trailing: languageLabel(language),
            showChevron: true,
            onTap: onLanguageTap,
          ),
          const Divider(height: 1, color: pCardBorder),
          _LinkRow(
            icon: Icons.bookmark_border,
            title: tr('الدروس المحفوظة', 'Saved lessons'),
            trailing: '$savedCount',
          ),
          const Divider(height: 1, color: pCardBorder),
          _LinkRow(
            icon: Icons.lock_outline,
            title: tr('الحساب والأمان', 'Account & security'),
            trailing: '',
            showChevron: true,
            onTap: onAccountTap,
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.icon,
    required this.title,
    required this.trailing,
    this.showChevron = false,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final String trailing;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Icon(icon, color: pMuted, size: 24),
            const SizedBox(width: 14),
            Expanded(
              child: Text(title,
                  style: const TextStyle(color: Colors.white, fontSize: 16)),
            ),
            Text(trailing, style: const TextStyle(color: pMuted, fontSize: 14)),
            if (showChevron) ...[
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, color: pMuted, size: 22),
            ],
          ],
        ),
      ),
    );
  }
}
