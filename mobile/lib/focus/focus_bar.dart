// شريط المؤقّت فوق التطبيق كله: صف في عمود فوق الـNavigator (MaterialApp.builder)، لا طبقة
// فوق الشاشات. فلا يغطّي شيئًا، ويبقى مع كل شاشة ونافذة، وأدواته تعمل على الويب حتى مع
// iframe (المتصفح يعطي الـiframe كل ضغطة فوقه).
// خارج الـNavigator لا يوجد Overlay: لا Tooltip ولا Slider هنا.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'focus_button.dart';
import 'focus_controller.dart';
import 'focus_models.dart';

/// شكل الشريط حسب الشاشة المفتوحة. الأكبر ترتيبًا يغلب.
enum FocusBarMode {
  full,

  /// 3D بكامل الشاشة: سطر رفيع.
  slim,

  /// سطر رفيع، وشاشة نهاية الجلسة تنتظر الخروج (محطة OSCE، المدينة).
  quiet,

  /// شاشة القفل: لا شريط ولا شاشة نهاية.
  hidden,
}

/// تلفّ شاشة تحتاج شكلًا آخر للشريط ما دامت مفتوحة.
class FocusBarZone extends StatefulWidget {
  const FocusBarZone({super.key, required this.mode, this.enabled = true, required this.child});
  final FocusBarMode mode;
  final bool enabled;
  final Widget child;

  static final ValueNotifier<FocusBarMode> current = ValueNotifier(FocusBarMode.full);
  static final Set<_FocusBarZoneState> _open = {};

  static void _update() => current.value = _open
      .where((z) => z.widget.enabled)
      .fold(FocusBarMode.full, (top, z) => z.widget.mode.index > top.index ? z.widget.mode : top);

  @override
  State<FocusBarZone> createState() => _FocusBarZoneState();
}

class _FocusBarZoneState extends State<FocusBarZone> {
  @override
  void initState() {
    super.initState();
    FocusBarZone._open.add(this);
    FocusBarZone._update();
  }

  @override
  void didUpdateWidget(covariant FocusBarZone oldWidget) {
    super.didUpdateWidget(oldWidget);
    FocusBarZone._update();
  }

  @override
  void dispose() {
    FocusBarZone._open.remove(this);
    FocusBarZone._update();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class FocusBarHost extends StatefulWidget {
  const FocusBarHost({super.key, required this.child});
  final Widget child;

  static const double slimHeight = 20;

  @override
  State<FocusBarHost> createState() => _FocusBarHostState();
}

class _FocusBarHostState extends State<FocusBarHost> with WidgetsBindingObserver {
  FocusController? _c;
  Timer? _timer;
  bool _open = false;
  bool _confirmEnd = false;

  /// I-755: «هدف آخر» مختار: العدّاد يبقى ظاهرًا حتى لو مرّت قيمته على 25 أو 50، فكل القيم
  /// من 5 إلى 180 ممكنة ولا يقفز السطر الذي تحته تحت الإصبع.
  bool _customGoal = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusController.current.addListener(_attach);
    FocusBarZone.current.addListener(_refresh);
    _attach();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusController.current.removeListener(_attach);
    FocusBarZone.current.removeListener(_refresh);
    _c?.removeListener(_refresh);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _c?.cameBack();
  }

  void _attach() {
    _c?.removeListener(_refresh);
    _c = FocusController.current.value;
    _c?.addListener(_refresh);
    _refresh();
  }

  /// قد تأتي أثناء بناء شاشة تحت الشريط أو إزالتها: التحديث بعدها مباشرة.
  void _refresh() => scheduleMicrotask(() {
        if (!mounted) return;
        setState(() {
          if (_c?.active == null) {
            _open = _confirmEnd = _customGoal = false;
            _timer?.cancel();
            _timer = null;
          } else {
            _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _c?.tick());
          }
        });
      });

  @override
  Widget build(BuildContext context) {
    final bar = _bar();
    // نفس الشجرة بالشريط وبدونه: الـNavigator (وأي iframe تحته) لا يُبنى من جديد.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bar ?? const SizedBox.shrink(),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                // الشريط أخذ الحافة العليا، والشاشات تحسب بارتفاعها الفعلي.
                data: bar == null ? media : media.removePadding(removeTop: true).copyWith(size: box.biggest),
                child: widget.child,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget? _bar() {
    final c = _c;
    final mode = FocusBarZone.current.value;
    if (c == null || mode == FocusBarMode.hidden) return null;
    final s = c.active;
    final waiting = mode == FocusBarMode.quiet ? c.result : null;
    if (s == null && waiting == null) return null;
    final slim = mode != FocusBarMode.full;
    return Material(
      key: const ValueKey('focus-bar'),
      color: pCard,
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (s == null)
              _slimRow(const Icon(Icons.check_circle_outline, size: 12, color: pTeal), [_small(_endedText(waiting!))])
            else
              Semantics(
                button: true,
                expanded: _open,
                label: tr('مؤقّت التركيز', 'Focus timer'),
                child: InkWell(
                  key: const ValueKey('focus-toggle'),
                  onTap: () => setState(() {
                    _open = !_open;
                    _confirmEnd = false;
                  }),
                  child: slim ? _slim(c, s) : _full(c, s),
                ),
              ),
            if (s != null && _open)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: PageWidth.form),
                    child: _confirmEnd ? _endQuestion(c, s) : _panel(c, s),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ── الصف ───────────────────────────────────────────────────────────────────

  Widget _icon(FocusController c, FocusSession s, double size) => Icon(
        c.onBreak
            ? Icons.free_breakfast_outlined
            : s.running
                ? Icons.timer_outlined
                : Icons.pause_circle_outline,
        color: pTeal,
        size: size,
      );

  Widget _clock(FocusController c, double size) => ValueListenableBuilder<int>(
        valueListenable: c.seconds,
        builder: (_, seconds, _) => Text(
          clockLabel(seconds),
          key: const ValueKey('focus-clock'),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          style: TextStyle(
            color: Colors.white,
            fontSize: size,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );

  /// الرسالة القصيرة إن وُجدت، وإلا الحالة (null = تعدّ).
  String? _text(FocusController c, FocusSession s) => switch (c.notice) {
        FocusNotice.goalReached =>
          tr('تحقّق الهدف: ${minutesLabel(s.goalMinutes!)}', 'Goal reached: ${minutesLabel(s.goalMinutes!)}'),
        FocusNotice.breakOver => tr('انتهت الاستراحة', 'Break is over'),
        null => c.onBreak
            ? tr('استراحة', 'Break')
            : s.running
                ? null
                : tr('إيقاف مؤقت', 'Paused'),
      };

  Widget _full(FocusController c, FocusSession s) {
    final text = _text(c, s);
    final goal = s.goalMinutes;
    return ReadingWidth(
      maxWidth: PageWidth.grid,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              _icon(c, s, 20),
              const SizedBox(width: 8),
              _clock(c, 16),
              const SizedBox(width: 12),
              Expanded(
                child: text == null && goal != null
                    ? _goalLine(c, goal)
                    : Semantics(
                        liveRegion: c.notice != null,
                        child: Text(
                          text ?? tr('تركيز', 'Focus'),
                          key: const ValueKey('focus-text'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.notice == null ? pMuted : pTeal, fontSize: 14, height: 1.2),
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              Icon(_open ? Icons.expand_less : Icons.expand_more, color: pMuted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _goalLine(FocusController c, int goal) => ValueListenableBuilder<int>(
        valueListenable: c.seconds,
        builder: (_, seconds, _) => ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              key: const ValueKey('focus-goal-line'),
              value: math.min(1, seconds / (goal * 60)),
              minHeight: 5,
              backgroundColor: pTrack,
              valueColor: const AlwaysStoppedAnimation(pTeal),
            ),
          ),
        ),
      );

  Widget _slim(FocusController c, FocusSession s) {
    final text = _text(c, s);
    return _slimRow(_icon(c, s, 12), [
      _clock(c, 12),
      if (text != null) ...[const SizedBox(width: 8), _small(text)],
    ]);
  }

  /// ارتفاع ثابت مهما كبر الخط: المساحة للمحطة أو النموذج.
  Widget _slimRow(Widget icon, List<Widget> children) => SizedBox(
        height: FocusBarHost.slimHeight,
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [icon, const SizedBox(width: 6), ...children]),
          ),
        ),
      );

  Widget _small(String text) => Text(text,
      key: const ValueKey('focus-text'), maxLines: 1, style: const TextStyle(color: pMuted, fontSize: 12));

  String _endedText(FocusResult r) => r.limitReached
      ? tr('توقّف المؤقّت عند 3 ساعات، وحُفظت كلها', 'The timer stopped at 3 hours. All of it is saved')
      : tr('انتهت الجلسة: ${minutesLabel(r.activeSeconds ~/ 60)}',
          'Session ended: ${minutesLabel(r.activeSeconds ~/ 60)}');

  // ── الأدوات ────────────────────────────────────────────────────────────────

  Widget _panel(FocusController c, FocusSession s) => Column(
        key: const ValueKey('focus-panel'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                key: const ValueKey('focus-pause'),
                onPressed: s.running ? c.pause : c.resume,
                style: focusPrimary,
                icon: Icon(s.running ? Icons.pause_rounded : Icons.play_arrow_rounded),
                label: Text(s.running ? tr('إيقاف مؤقت', 'Pause') : tr('متابعة', 'Resume')),
              ),
              if (!c.onBreak)
                OutlinedButton(
                  key: const ValueKey('focus-break'),
                  onPressed: c.startBreak,
                  style: focusOutline,
                  child: Text(tr('استراحة 5 دقائق', '5-minute break')),
                ),
              OutlinedButton(
                key: const ValueKey('focus-end'),
                onPressed: () => setState(() => _confirmEnd = true),
                style: focusOutline,
                child: Text(tr('إنهاء', 'End')),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(tr('هدف اختياري', 'Optional goal'), style: const TextStyle(color: pMuted, fontSize: 14)),
          _goals(c, s),
          SwitchListTile(
            key: const ValueKey('focus-alerts'),
            contentPadding: EdgeInsets.zero,
            activeThumbColor: pTeal,
            title: Text(tr('صوت واهتزاز عند بلوغ الهدف', 'Sound and vibration at the goal'),
                style: const TextStyle(color: Colors.white, fontSize: 14.5)),
            value: c.alerts,
            onChanged: c.setAlerts,
          ),
        ],
      );

  Widget _goals(FocusController c, FocusSession s) {
    final goal = s.goalMinutes;
    final custom = goal != null && (_customGoal || !FocusGoal.presets.contains(goal));
    void pick(int? minutes, {required bool other}) {
      setState(() => _customGoal = other);
      c.setGoal(minutes);
    }

    // أول هدف مخصّص: بعد الوقت الحالي.
    final next = math.max(30, (s.activeSeconds(c.now()) ~/ (FocusGoal.step * 60) + 1) * FocusGoal.step);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            _chip('focus-goal-none', tr('بلا هدف', 'None'), goal == null, () => pick(null, other: false)),
            for (final m in FocusGoal.presets)
              _chip('focus-goal-$m', minutesLabel(m), goal == m && !custom, () => pick(m, other: false)),
            _chip('focus-goal-custom', tr('هدف آخر', 'Custom'), custom,
                () => pick(custom ? goal : math.min(next, FocusGoal.max), other: true)),
          ],
        ),
        if (custom)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _step('focus-goal-less', Icons.remove, tr('أقل', 'Less'),
                  goal > FocusGoal.min ? () => c.setGoal(goal - FocusGoal.step) : null),
              Flexible(
                child: Text(minutesLabel(goal),
                    key: const ValueKey('focus-goal-label'),
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
              ),
              _step('focus-goal-more', Icons.add, tr('أكثر', 'More'),
                  goal < FocusGoal.max ? () => c.setGoal(goal + FocusGoal.step) : null),
            ],
          ),
      ],
    );
  }

  Widget _step(String key, IconData icon, String label, VoidCallback? onPressed) => IconButton(
        key: ValueKey(key),
        onPressed: onPressed,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        color: pTeal,
        disabledColor: pMuted,
        icon: Icon(icon, semanticLabel: label),
      );

  Widget _chip(String key, String label, bool selected, VoidCallback onTap) => ChoiceChip(
        key: ValueKey(key),
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        showCheckmark: false,
        backgroundColor: pField,
        selectedColor: pTeal.withValues(alpha: 0.25),
        side: BorderSide(color: selected ? pTeal : pCardBorder),
        labelStyle: TextStyle(color: selected ? pTeal : Colors.white, fontSize: 14.5),
      );

  Widget _endQuestion(FocusController c, FocusSession s) => ValueListenableBuilder<int>(
        valueListenable: c.seconds, // الدقيقة قد تكتمل والسؤال ظاهر
        builder: (_, _, _) => _endText(c, s.activeSeconds(c.now())),
      );

  Widget _endText(FocusController c, int seconds) {
    final done = minutesLabel(seconds ~/ 60);
    return Column(
      key: const ValueKey('focus-end-question'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          seconds < focusMinSavedSeconds
              ? tr('أقل من دقيقة حتى الآن، فلن تُحفظ الجلسة. إنهاء الآن؟',
                  "It's been less than a minute, so this session won't be saved. End now?")
              : tr('جهد جميل! وقت الدراسة حتى الآن: $done، وسيُحفظ. إنهاء الآن؟',
                  'Nice work! $done so far, and it will be saved. End now?'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.4),
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            ElevatedButton(
              key: const ValueKey('focus-end-no'),
              onPressed: () => setState(() => _open = _confirmEnd = false),
              style: focusPrimary,
              child: Text(tr('الاستمرار', 'Keep going')),
            ),
            OutlinedButton(
              key: const ValueKey('focus-end-yes'),
              onPressed: c.end,
              style: focusOutline,
              child: Text(tr('إنهاء', 'End')),
            ),
          ],
        ),
      ],
    );
  }
}
