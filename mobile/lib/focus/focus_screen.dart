// شاشة جلسة التركيز فوق التطبيق كله (فلا شريط سفلي ولا زر المدرّس): مؤقّت دائري كبير
// للدراسة خارج التطبيق، أو المحتوى بكامل الشاشة وفوقه شريط مؤقّت صغير. ثم النهاية
// والاستراحة. أدوات التحكّم داخل الصفحة لا فوقها: على الويب، ضغطات نافذة مرسومة فوق
// iframe (الجسم، القلب) تذهب إلى الـiframe.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../city/city_screen.dart';
import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../study/study_screens.dart' show StudyServices;
import '../ui/adaptive.dart';
import 'focus_content.dart';
import 'focus_controller.dart';
import 'focus_models.dart';
import 'focus_sheet.dart';

Future<void> openFocusScreen(
  BuildContext context, {
  required FocusController controller,
  required ProfileApi api,
  required VoidCallback onSignedOut,
}) =>
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (context) => FocusScreen(
          controller: controller,
          api: api,
          onSignedOut: onSignedOut,
          // المدينة تنتظر وصول الجلسة التي انتهت الآن، فتظهر ساعاتها.
          onOpenCity: () => openCityScreen(context, api: api, onSignedOut: onSignedOut, after: controller.flush()),
        ),
      ),
    );

class FocusScreen extends StatefulWidget {
  const FocusScreen({
    super.key,
    required this.controller,
    required this.api,
    required this.onSignedOut,
    this.contentBuilder,
    this.study,
    this.onOpenCity,
  });
  final FocusController controller;
  final ProfileApi api;
  final VoidCallback onSignedOut;
  final FocusContentBuilder? contentBuilder;
  final StudyServices? study;

  /// يفتح «مدينتي» من شاشة النهاية. null ⇒ لا زر.
  final VoidCallback? onOpenCity;

  @override
  State<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends State<FocusScreen> with WidgetsBindingObserver {
  late final StudyServices _study = widget.study ?? focusStudyServices(widget.api);
  GlobalKey<NavigatorState> _inner = GlobalKey<NavigatorState>();
  late final Timer _timer;
  FocusActivity? _content; // المحتوى المركَّب: يبقى بعد النهاية لجلسة أخرى من نفس النوع
  bool _panelOpen = false;
  bool _confirmEnd = false;
  int? _cards; // بطاقات روجعت في الجلسة المعروضة
  String? _countedFor;
  bool _closing = false; // تبقى الشاشة كما هي أثناء حركة الإغلاق

  FocusController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    appLanguage.addListener(_rebuild);
    _c.addListener(_onChange);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _c.tick());
    _sync();
  }

  @override
  void dispose() {
    _timer.cancel();
    _c.removeListener(_onChange);
    appLanguage.removeListener(_rebuild);
    WidgetsBinding.instance.removeObserver(this);
    _c.screenClosed();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // inactive (نافذة النظام، split view) ليس خروجًا.
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _c.wentToBackground();
    } else if (state == AppLifecycleState.resumed) {
      _c.cameBack();
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _onChange() {
    if (mounted && !_closing) setState(_sync);
  }

  void _sync() {
    final s = _c.active;
    if (s == null) {
      _panelOpen = _confirmEnd = false;
      _countCards();
      return;
    }
    if (!s.activity.inApp) {
      _content = null;
    } else if (_content != s.activity) {
      _content = s.activity;
      _inner = GlobalKey<NavigatorState>();
    }
  }

  /// كم بطاقة روجعت أثناء الجلسة (من سجل المراجعات على الجهاز، بالوقت).
  Future<void> _countCards() async {
    final r = _c.result;
    if (r == null || !r.session.activity.inApp || _countedFor == r.session.id) return;
    _countedFor = r.session.id;
    _cards = null;
    try {
      final log = (await _study.store.load()).log;
      final n = log.where((x) => !x.at.isBefore(r.session.startedAt) && !x.at.isAfter(r.endedAt)).length;
      if (mounted && _countedFor == r.session.id) setState(() => _cards = n);
    } catch (_) {}
  }

  void _askEnd() => setState(() => _panelOpen = _confirmEnd = true);

  void _back() {
    switch (_c.phase) {
      case FocusPhase.session:
        final inner = _inner.currentState;
        if (_content != null && inner != null) {
          inner.maybePop(); // الشاشة الأولى تسأل عن الإنهاء (انظر _base)
        } else {
          _askEnd();
        }
      case FocusPhase.done || FocusPhase.breakTime || FocusPhase.idle:
        _close();
    }
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
    _c.close();
  }

  Future<void> _another() async {
    final choice = await showFocusSheet(context, _c);
    if (choice != null) await _c.start(choice);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Directionality(
          textDirection: appTextDirection,
          child: Scaffold(backgroundColor: pBackground, body: _body()),
        ),
      );

  Widget _body() {
    final session = _c.active;
    final content = _content;
    final studying = session != null && content != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // المحتوى يبقى مركَّبًا تحت شاشة النهاية: الاستمرار من نفس المكان في جلسة أخرى.
        if (content != null)
          Visibility(
            key: ValueKey(_inner),
            visible: studying,
            maintainState: true,
            child: Column(
              children: [
                if (session != null) _bar(session),
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: AbsorbPointer(absorbing: session?.askContinue ?? false, child: _navigator(content)),
                  ),
                ),
              ],
            ),
          ),
        if (!studying)
          GradientBackground(
            child: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: PageWidth.form),
                    child: switch (_c.phase) {
                      FocusPhase.session => _outside(session!),
                      FocusPhase.breakTime => _break(),
                      FocusPhase.done => _done(_c.result!),
                      FocusPhase.idle => const SizedBox.shrink(),
                    },
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _navigator(FocusActivity activity) => Navigator(
        key: _inner,
        onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => _base(activity)),
      );

  /// أول شاشة في المحتوى: سهم الرجوع فيها يسأل عن إنهاء الجلسة بدل أن لا يفعل شيئًا.
  Widget _base(FocusActivity activity) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _askEnd();
        },
        child: ListenableBuilder(
          listenable: _c,
          builder: (_, _) {
            final visible = _c.active != null;
            final builder = widget.contentBuilder;
            return builder != null
                ? builder(activity, visible: visible)
                : focusContent(
                    activity,
                    api: widget.api,
                    study: _study,
                    onSignedOut: widget.onSignedOut,
                    onLessonOpened: _c.lessonOpened,
                    visible: visible,
                  );
          },
        ),
      );

  // ── داخل التطبيق: الشريط الصغير ─────────────────────────────────────────────

  Widget _bar(FocusSession s) {
    final open = _panelOpen || s.askContinue;
    return Material(
      color: pCard,
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              expanded: open,
              label: tr('أدوات الجلسة', 'Session controls'),
              child: InkWell(
                key: const ValueKey('focus-bar'),
                onTap: () => setState(() {
                  _panelOpen = !_panelOpen;
                  _confirmEnd = false;
                }),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Icon(s.running ? Icons.timer_outlined : Icons.pause_circle_outline, color: pTeal, size: 20),
                        const SizedBox(width: 8),
                        _clock(18),
                        const SizedBox(width: 12),
                        Expanded(child: _line(s)),
                        const SizedBox(width: 8),
                        Icon(open ? Icons.expand_less : Icons.expand_more, color: pMuted),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (open)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: PageWidth.form),
                    child: _controls(s),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _clock(double size) => ValueListenableBuilder<int>(
        valueListenable: _c.remaining,
        builder: (_, seconds, _) => Text(
          clockLabel(seconds),
          key: const ValueKey('focus-clock'),
          textDirection: TextDirection.ltr,
          style: TextStyle(
            color: Colors.white,
            fontSize: size,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );

  Widget _line(FocusSession s) => ValueListenableBuilder<int>(
        valueListenable: _c.remaining,
        builder: (_, seconds, _) => ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: 1 - seconds / s.plannedSeconds,
              minHeight: 5,
              backgroundColor: pTrack,
              valueColor: const AlwaysStoppedAnimation(pTeal),
            ),
          ),
        ),
      );

  // ── أدوات التحكّم (نفسها في الحالتين) ───────────────────────────────────────

  Widget _controls(FocusSession s) {
    if (_confirmEnd) return _endQuestion(s);
    if (s.askContinue) {
      return _question(
        key: 'focus-continue-question',
        text: tr('الجلسة متوقفة مؤقتًا منذ الخروج من التطبيق. ما دُرس محفوظ.',
            'The session was paused while the app was closed or in the background. The time so far is kept.'),
        yes: ('focus-continue', tr('متابعة', 'Continue'), _c.resume),
        no: ('focus-continue-end', tr('إنهاء', 'End'), _askEnd),
      );
    }
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 10,
      runSpacing: 10,
      children: [
        ElevatedButton.icon(
          key: const ValueKey('focus-pause'),
          onPressed: s.running ? _c.pause : _c.resume,
          style: focusPrimary,
          icon: Icon(s.running ? Icons.pause_rounded : Icons.play_arrow_rounded),
          label: Text(s.running ? tr('إيقاف مؤقت', 'Pause') : tr('متابعة', 'Resume')),
        ),
        OutlinedButton(
          key: const ValueKey('focus-extend'),
          onPressed: s.canExtend ? _c.addFive : null,
          style: focusOutline,
          child: Text(tr('\u200E+5 دقائق', '+5 minutes')), // LRM: الإشارة قبل الرقم في RTL
        ),
        OutlinedButton(
          key: const ValueKey('focus-end'),
          onPressed: _askEnd,
          style: focusOutline,
          child: Text(tr('إنهاء', 'End')),
        ),
      ],
    );
  }

  Widget _endQuestion(FocusSession s) => ValueListenableBuilder<int>(
        valueListenable: _c.remaining,
        builder: (_, _, _) {
          final seconds = s.activeSeconds(_c.now());
          final done = minutesLabel(seconds ~/ 60);
          return _question(
            key: 'focus-end-question',
            text: seconds < focusMinSavedSeconds
                ? tr('أقل من دقيقة حتى الآن، فلن تُحفظ الجلسة. إنهاء الآن؟',
                    "It's been less than a minute, so this session won't be saved. End now?")
                : tr('جهد جميل! وقت الدراسة حتى الآن: $done، وسيُحفظ. إنهاء الآن؟',
                    'Nice work! $done so far, and it will be saved. End now?'),
            yes: ('focus-end-no', tr('الاستمرار', 'Keep going'), () => setState(() => _panelOpen = _confirmEnd = false)),
            no: ('focus-end-yes', tr('إنهاء', 'End'), _c.end),
          );
        },
      );

  Widget _question({
    required String key,
    required String text,
    required (String, String, VoidCallback) yes,
    required (String, String, VoidCallback) no,
  }) =>
      Column(
        key: ValueKey(key),
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text,
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.4)),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              ElevatedButton(
                  key: ValueKey(yes.$1), onPressed: yes.$3, style: focusPrimary, child: Text(yes.$2)),
              OutlinedButton(key: ValueKey(no.$1), onPressed: no.$3, style: focusOutline, child: Text(no.$2)),
            ],
          ),
        ],
      );

  // ── خارج التطبيق: المؤقّت الكبير ─────────────────────────────────────────────

  Widget _ring(int total) {
    final size = MediaQuery.sizeOf(context);
    final side = math.min(300.0, math.max(180.0, math.min(size.width * 0.75, size.height * 0.45)));
    return SizedBox.square(
      dimension: side,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ValueListenableBuilder<int>(
            valueListenable: _c.remaining,
            builder: (_, seconds, _) => ExcludeSemantics(
              child: CircularProgressIndicator(
                value: (seconds / total).clamp(0.0, 1.0),
                strokeWidth: 12,
                strokeCap: StrokeCap.round,
                backgroundColor: pTrack,
                valueColor: const AlwaysStoppedAnimation(pTeal),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(side * 0.16),
            child: FittedBox(fit: BoxFit.scaleDown, child: _clock(56)),
          ),
        ],
      ),
    );
  }

  Widget _heading(String text) => Text(text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800));

  Widget _muted(String text, {String? key}) => Text(text,
      key: key == null ? null : ValueKey(key),
      textAlign: TextAlign.center,
      style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4));

  Widget _outside(FocusSession s) => Column(
        key: const ValueKey('focus-outside'),
        mainAxisSize: MainAxisSize.min,
        children: [
          _heading(s.running ? tr('وقت الدراسة', 'Study time') : tr('إيقاف مؤقت', 'Paused')),
          const SizedBox(height: 20),
          _ring(s.plannedSeconds),
          const SizedBox(height: 20),
          _muted(tr('المؤقّت يكمل حتى لو أُغلق التطبيق، وينتهي وحده.',
              'The timer keeps going even if the app is closed, and ends by itself.')),
          const SizedBox(height: 20),
          _controls(s),
        ],
      );

  // ── النهاية والاستراحة ──────────────────────────────────────────────────────

  Widget _wide(Widget button) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: SizedBox(width: double.infinity, child: button),
      );

  Widget _anotherButton({required bool primary}) {
    final label = Text(tr('جلسة أخرى', 'Another session'), textAlign: TextAlign.center);
    const key = ValueKey('focus-another');
    return _wide(primary
        ? ElevatedButton(key: key, onPressed: _another, style: focusPrimary, child: label)
        : OutlinedButton(key: key, onPressed: _another, style: focusOutline, child: label));
  }

  Widget _closeButton() => _wide(TextButton(
        key: const ValueKey('focus-close'),
        onPressed: _close,
        style: TextButton.styleFrom(foregroundColor: pMuted, minimumSize: const Size(64, 48)),
        child: Text(tr('إغلاق', 'Close')),
      ));

  Widget _done(FocusResult r) {
    final short = r.status == FocusSaveStatus.tooShort;
    final total = r.totalSeconds;
    return Column(
      key: const ValueKey('focus-done'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(short ? Icons.self_improvement : Icons.check_circle_outline, color: pTeal, size: 64),
        const SizedBox(height: 12),
        _heading(short
            ? tr('لا بأس', "That's fine")
            : tr('عمل رائع! ${minutesLabel(r.activeSeconds ~/ 60)}', 'Well done! ${minutesLabel(r.activeSeconds ~/ 60)}')),
        const SizedBox(height: 8),
        _muted(
          switch (r.status) {
            FocusSaveStatus.tooShort =>
              tr('الجلسة أقل من دقيقة، فلم تُحفظ.', 'The session was under a minute, so it was not saved.'),
            FocusSaveStatus.sending => tr('جارٍ الحفظ…', 'Saving…'),
            FocusSaveStatus.saved => total == null
                ? tr('تم الحفظ.', 'Saved.')
                : tr('تم الحفظ. مجموع وقت الدراسة: ${formatDuration(total)}',
                    'Saved. Total study time: ${formatDuration(total)}'),
            FocusSaveStatus.queued => tr('محفوظة على هذا الجهاز، وتُرسل عند عودة الاتصال.',
                'Saved on this device. It will be sent when you are back online.'),
            FocusSaveStatus.refused => r.refusal ?? tr('لم يقبل الخادم هذه الجلسة.', 'The server did not accept this session.'),
          },
          key: 'focus-status',
        ),
        if (!short) ...[
          const SizedBox(height: 16),
          _summary(r),
          _wide(ElevatedButton(
            key: const ValueKey('focus-break'),
            onPressed: _c.startBreak,
            style: focusPrimary,
            child: Text(tr('استراحة 5 دقائق', 'Take a 5-minute break'), textAlign: TextAlign.center),
          )),
        ],
        _anotherButton(primary: short),
        if (!short && widget.onOpenCity != null)
          _wide(OutlinedButton(
            key: const ValueKey('focus-city'),
            onPressed: widget.onOpenCity,
            style: focusOutline,
            child: Text(tr('فتح مدينتي', 'Open my city'), textAlign: TextAlign.center),
          )),
        _closeButton(),
      ],
    );
  }

  Widget _summary(FocusResult r) {
    final cards = _cards ?? 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _row(Icons.done_all, r.session.activity.label),
          if (cards > 0) _row(Icons.style_outlined, tr('بطاقات تمت مراجعتها: $cards', 'Cards reviewed: $cards')),
          for (final l in r.session.lessons) _row(Icons.menu_book_outlined, l),
          for (final c in r.newCities)
            _row(Icons.location_city, tr('مدينة جديدة: ${c.text}', 'New city: ${c.text}'), key: 'focus-new-city'),
          if (r.newItems.isNotEmpty)
            _row(
              Icons.auto_awesome,
              tr('جديد في المدينة: ${r.newItems.map((i) => i.text).join('، ')}',
                  'New in your city: ${r.newItems.map((i) => i.text).join(', ')}'),
              key: 'focus-new-items',
            ),
        ],
      ),
    );
  }

  Widget _row(IconData icon, String text, {String? key}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: pTeal, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  key: key == null ? null : ValueKey(key),
                  style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.35)),
            ),
          ],
        ),
      );

  Widget _break() {
    final over = _c.breakOver;
    return Column(
      key: const ValueKey('focus-break-view'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _heading(over ? tr('انتهت الاستراحة', 'Break is over') : tr('وقت الاستراحة', 'Break time')),
        const SizedBox(height: 20),
        _ring(focusBreakLength.inSeconds),
        const SizedBox(height: 20),
        _muted(over
            ? tr('جلسة أخرى، أو يكفي لليوم؟ الخياران جيدان.', 'Another session, or enough for today? Both are fine.')
            : tr('ماء، حركة خفيفة، وراحة للعينين.', 'Some water, a little movement, and a rest for the eyes.')),
        const SizedBox(height: 10),
        if (over)
          _anotherButton(primary: true)
        else
          _wide(OutlinedButton(
            key: const ValueKey('focus-break-skip'),
            onPressed: _another,
            style: focusOutline,
            child: Text(tr('تخطّي الاستراحة', 'Skip the break')),
          )),
        _closeButton(),
      ],
    );
  }
}
