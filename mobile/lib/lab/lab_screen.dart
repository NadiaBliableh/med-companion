// شاشة درس المختبر التفاعلي: صفحة واحدة تعرض الدرس كله. التطبيق يحفظ أين وصل الطالب ومتى أنهى
// الدرس فقط؛ التوقّعات ونتائج التحدّي تبقى في الصفحة ولا تُحفظ ولا تُقيَّم.
import 'dart:async';

import 'package:flutter/material.dart';

import '../focus/focus_bar.dart';
import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../learn/lesson_ending.dart';
import '../osce_prep/prep_progress.dart';
import '../osce_prep/prep_screens.dart' show PrepScaffold;
import '../profile/profile_theme.dart';
import '../services/activity_reporter.dart';
import '../ui/adaptive.dart';
import 'lab_bridge.dart';
import 'lab_models.dart';
import 'lab_surface.dart';
import 'lab_url.dart';

enum _Failure { missing, content, network, timeout, page, unsupported }

class LabLessonScreen extends StatefulWidget {
  const LabLessonScreen({
    super.key,
    required this.lessonId,
    this.repository,
    this.progressStore,
    this.surfaceFactory = createLabSurface,
    this.stationLibraryBuilder,
  });
  final String lessonId;
  final LabRepository? repository; // null = ملفات التطبيق
  final PrepProgressStore? progressStore; // null = تخزين الجهاز (نفس مخزن OSCE Prep)
  final LabSurfaceFactory surfaceFactory;

  /// مكتبة المحطات لرابط «التدريب في المحطة» في خاتمة درس يطلبه (station_link). null = لا رابط.
  final WidgetBuilder? stationLibraryBuilder;

  static const loadTimeout = Duration(seconds: 30); // الصفحة نحو 30 KB

  @override
  State<LabLessonScreen> createState() => _LabLessonScreenState();
}

class _LabLessonScreenState extends State<LabLessonScreen> with WidgetsBindingObserver {
  late final LabRepository _repo = widget.repository ?? LabRepository();
  late final PrepProgressStore _store = widget.progressStore ?? SecurePrepProgressStore();
  LabSurface? _surface;
  Timer? _timeout;
  _Failure? _failure;

  LabLessonRef? _ref;
  LabLesson? _lesson;
  PrepProgress _all = PrepProgress();
  Future<void> _saving = Future.value();
  int _step = 0;
  String? _language;
  bool _opened = false;
  bool _ready = false;
  bool _finished = false;
  bool _saved = false; // حُفظ الإنهاء: تظهر الخاتمة
  bool _onTop = true; // لا شاشة ولا نافذة فوق الدرس

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_onLanguage);
    WidgetsBinding.instance.addObserver(this);
  }

  /// قفل الشاشة أو مغادرة التطبيق: الصوت يتوقف، ولا يعود إلا بضغطة داخل الصفحة.
  /// ليس عند inactive: على الويب يحدث عند كل ضغطة داخل الـiframe (يأخذ التركيز من Flutter).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) _surface?.stopSound();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (_onTop && !onTop) _surface?.stopSound(); // شاشة أو نافذة فُتحت فوق الدرس
    _onTop = onTop;
    if (!_opened) {
      _opened = true;
      unawaited(_open());
    }
    _syncTouch();
  }

  @override
  void dispose() {
    appLanguage.removeListener(_onLanguage);
    WidgetsBinding.instance.removeObserver(this);
    _timeout?.cancel();
    _surface?.dispose();
    super.dispose();
  }

  // ── التحميل ───────────────────────────────────────────────────────────────

  Future<void> _open() async {
    try {
      final ref = (await _repo.catalog()).byId(widget.lessonId);
      if (ref == null || !ref.available) return _fail(_Failure.missing);
      final lesson = await _repo.lesson(ref);
      _all = await _store.load();
      _ref = ref;
      _lesson = lesson;
      _all.of(lesson.id).markOpened(); // لبطاقة «المتابعة» في Learn
      await _save();
    } catch (_) {
      return _fail(_Failure.content);
    }
    if (!mounted) return;
    // الاستئناف من آخر خطوة. درس أُنهي يُفتح من أوله (الإنهاء يمسح lastStep).
    final at = _lesson!.stepIds.indexOf(_all.of(_lesson!.id).lastStep ?? '');
    _step = at < 0 ? 0 : at;
    _surface = widget.surfaceFactory(
      onMessage: _onMessage,
      onLoadError: () => _fail(_Failure.network),
      background: Theme.of(context).scaffoldBackgroundColor,
    );
    if (_surface == null) return _fail(_Failure.unsupported);
    setState(_load);
  }

  /// الصفحة تقرأ الخطوة واللغة والألوان من العنوان، فإعادة التحميل تكمل من الخطوة نفسها.
  void _load() {
    _failure = null;
    _ready = false;
    _language = appLanguage.value;
    _surface!.load(
      _lesson!.engine,
      labQuery(
        context,
        lesson: _ref!.page,
        language: _language!,
        step: _step,
        station: _lesson!.stationLink && widget.stationLibraryBuilder != null,
      ),
    );
    _syncTouch();
    _timeout?.cancel();
    _timeout = Timer(LabLessonScreen.loadTimeout, () => _fail(_Failure.timeout));
  }

  void _retry() {
    if (_surface != null) return setState(_load);
    setState(() => _failure = null);
    unawaited(_open());
  }

  void _onLanguage() {
    if (mounted && _surface != null && !_finished && appLanguage.value != _language) setState(_load);
  }

  void _fail(_Failure failure) {
    if (!mounted || _failure != null || _finished) return;
    _timeout?.cancel();
    setState(() {
      _failure = failure;
      _ready = false;
    });
    _syncTouch();
  }

  void _syncTouch() => _surface?.setInteractive(_ready && _onTop && !_finished);

  // ── الرسائل ───────────────────────────────────────────────────────────────

  void _onMessage(LabMessage message) {
    final lesson = _lesson;
    if (!mounted || lesson == null || _failure != null || _finished) return;
    switch (message.type) {
      case 'lab.ready':
        if (message.id != lesson.id) return _fail(_Failure.page);
        _timeout?.cancel();
        setState(() => _ready = true);
        _syncTouch();
      case 'lab.step':
        _onStep(message.id, message.number('index'), message.number('total'));
      case 'lab.completed':
        if (_ready && message.id == lesson.id) unawaited(_finish());
      case 'lab.open':
        _openStation(message.payload['target']);
      case 'lab.error':
        _fail(_Failure.page);
    }
  }

  /// رابط اختياري في خاتمة الدرس: مكتبة المحطات كما هي، بلا اسم مرض ولا حالة بعينها.
  void _openStation(Object? target) {
    final library = widget.stationLibraryBuilder;
    if (target != 'station' || library == null || !_lesson!.stationLink || !_ready || !_onTop) return;
    _surface?.stopSound();
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: library)));
  }

  void _onStep(String? id, int? index, int? total) {
    if (id == null || index == null || total == null || index < 0 || index >= total) return;
    _step = index;
    final p = _all.of(_lesson!.id);
    p.total = total;
    if (index > p.furthest) p.furthest = index;
    p.lastStep = id;
    unawaited(_save());
  }

  /// بالترتيب: حفظ خطوة أقدم لا يصل بعد حفظ الإنهاء.
  Future<void> _save() => _saving = _saving.then((_) => _store.save(_all)).catchError((Object _) {});

  Future<void> _finish() async {
    setState(() => _finished = true);
    _syncTouch();
    final p = _all.of(_lesson!.id);
    p.completed = true;
    p.lastStep = null;
    ActivityReporter.record('lesson', _lesson!.id); // للـstreak، لا يُنتظر
    await _save(); // قبل الخاتمة: خطة الدراسة تقرأ الإنهاء لتفتح البطاقات
    // الصفحة أنهت عملها: تتوقف وتخرج من الشاشة، والخاتمة المشتركة تأخذ مكانها.
    _surface?.stopSound();
    if (mounted) setState(() => _saved = true);
  }

  // ── الواجهة ───────────────────────────────────────────────────────────────

  String get _message => switch (_failure!) {
        _Failure.missing => tr('هذا الدرس غير متاح حاليًا.', 'This lesson is not available yet.'),
        _Failure.content || _Failure.page => tr('تعذّر تحميل الدرس.', 'Could not load the lesson.'),
        _Failure.network => tr('تعذّر الوصول إلى الدرس. يرجى التأكد من الاتصال ثم إعادة المحاولة.',
            'The lesson could not be reached. Please check the connection and try again.'),
        _Failure.timeout => tr(
            'استغرق تحميل الدرس وقتًا طويلًا. يرجى التأكد من الاتصال ثم إعادة المحاولة.',
            'The lesson took too long to load. Please check the connection and try again.'),
        _Failure.unsupported => tr('المختبر التفاعلي متاح على الويب وأندرويد وiOS.',
            'The interactive lab is available on web, Android and iOS.'),
      };

  @override
  Widget build(BuildContext context) => FocusBarZone(
        mode: FocusBarMode.slim,
        child: PrepScaffold(
          maxWidth: double.infinity, // الصفحة ترتّب نفسها حسب العرض
          title: tr('مختبر تفاعلي', 'Interactive lab'),
          child: _page(),
        ),
      );

  Widget _page() {
    final surface = _surface;
    final background = Theme.of(context).scaffoldBackgroundColor;
    final failure = _failure;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (surface != null && !_saved) KeyedSubtree(key: const ValueKey('lab-page'), child: surface.build()),
        if (_saved)
          // نقاط الدرس عرضتها الصفحة في خطوة الخلاصة قبل «إنهاء»، فلا تتكرّر هنا.
          ColoredBox(
            key: const ValueKey('lab-ending'),
            color: background,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: ReadingWidth(
                child: LessonEnding(lessonId: _lesson!.id, title: _lesson!.title, store: _store),
              ),
            ),
          ),
        if (failure == null && !_ready)
          ColoredBox(
            key: const ValueKey('lab-loading'),
            color: background,
            child: Center(
              child: CircularProgressIndicator(color: pTeal, semanticsLabel: tr('جارٍ التحميل', 'Loading')),
            ),
          ),
        if (failure != null)
          ColoredBox(
            key: const ValueKey('lab-error'),
            color: background,
            child: Center(
              child: SingleChildScrollView(
                child: Semantics(
                  liveRegion: true,
                  child: failure == _Failure.missing || failure == _Failure.unsupported
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_message,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4)),
                        )
                      : ErrorRetry(
                          message: _message,
                          retryLabel: tr('إعادة المحاولة', 'Retry'),
                          onRetry: _retry,
                        ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
