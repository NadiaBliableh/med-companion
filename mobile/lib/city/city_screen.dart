// شاشة «مدينتي»: صفحة 3D واحدة تُحمَّل عند الفتح وتُحرَّر عند الخروج. لا شيء فيها يُمرَّر،
// والنصوص (النصائح، حالة الحفظ) فوق الصفحة لا عليها: على الويب اللمس يصل الـiframe دائمًا.
import 'dart:async';

import 'package:flutter/material.dart';

import '../focus/focus_bar.dart';
import '../l10n/app_language.dart';
import '../learn/learn_widgets.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'city_bridge.dart';
import 'city_controller.dart';
import 'city_surface.dart';
import 'city_url.dart';

Future<void> openCityScreen(
  BuildContext context, {
  required ProfileApi api,
  required VoidCallback onSignedOut,
  Future<void>? after,
}) =>
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => CityScreen(api: api, onSignedOut: onSignedOut, after: after)),
    );

enum _Failure { network, timeout, viewer, state, unsupported }

class CityScreen extends StatefulWidget {
  const CityScreen({
    super.key,
    required this.api,
    required this.onSignedOut,
    this.after,
    this.controller,
    this.surfaceFactory = createCitySurface,
  });
  final ProfileApi api;
  final VoidCallback onSignedOut;

  /// يُنتظر قبل طلب الحالة (إرسال الجلسة التي انتهت الآن)، بحد [afterTimeout].
  final Future<void>? after;
  final CityController? controller; // للاختبارات
  final CitySurfaceFactory surfaceFactory;

  static const loadTimeout = Duration(seconds: 45); // نحو 700 KB على شبكة الموبايل
  static const afterTimeout = Duration(seconds: 5);

  /// الصفحة ترسل آخر تغيير بعد 0.4 ثانية منه؛ الخروج ينتظره.
  static const leaveWait = Duration(milliseconds: 450);
  static const snapshotTimeout = Duration(seconds: 2);
  static const retryEvery = Duration(seconds: 20);

  @override
  State<CityScreen> createState() => _CityScreenState();
}

class _CityScreenState extends State<CityScreen> with WidgetsBindingObserver {
  late final CityController _c = widget.controller ?? CityController.of(widget.api);
  CitySurface? _surface;
  Timer? _timeout;
  Timer? _resend;
  _Failure? _failure;
  String? _language;
  int _attempt = 0;
  bool _pageReady = false;
  bool _stateReady = false;
  bool _fresh = false; // الحالة من الخادم في هذه المحاولة
  bool _shown = false; // أُرسلت الحالة: المدينة ظاهرة
  bool _leaving = false;
  int? _tip;
  Completer<void>? _snapshot;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c.addListener(_rebuild);
    _c.onReset = _onReset;
    _resend = Timer.periodic(CityScreen.retryEvery, (_) {
      if (_c.waiting) unawaited(_c.flush());
    });
    appLanguage.addListener(_onLanguage);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_attempt > 0) return;
    _surface = widget.surfaceFactory(
      onMessage: _onMessage,
      onLoadError: () => _fail(_Failure.network),
      background: Theme.of(context).scaffoldBackgroundColor,
    );
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    appLanguage.removeListener(_onLanguage);
    _c.removeListener(_rebuild);
    if (_c.onReset == _onReset) _c.onReset = null;
    _timeout?.cancel();
    _resend?.cancel();
    _surface?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _c.waiting) unawaited(_c.flush());
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// الصفحة تقرأ اللغة من العنوان فقط.
  void _onLanguage() {
    if (mounted && appLanguage.value != _language) setState(_load);
  }

  // ── التحميل ───────────────────────────────────────────────────────────────

  void _load() {
    _attempt++;
    _failure = null;
    _pageReady = _stateReady = _shown = false;
    _language = appLanguage.value;
    final surface = _surface;
    if (surface == null) {
      _failure = _Failure.unsupported;
      return;
    }
    surface
      ..setInteractive(false)
      ..load(cityQuery(context, _language!));
    _timeout?.cancel();
    _timeout = Timer(CityScreen.loadTimeout, () => _fail(_Failure.timeout));
    unawaited(_fetch(_attempt));
  }

  Future<void> _fetch(int attempt) async {
    try {
      await widget.after?.timeout(CityScreen.afterTimeout);
    } catch (_) {}
    final bool fresh;
    try {
      fresh = await _c.refresh();
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (mounted) widget.onSignedOut();
      return;
    }
    if (!mounted || attempt != _attempt) return;
    if (_c.state == null) return _fail(_Failure.state);
    _fresh = fresh;
    _stateReady = true;
    _show();
  }

  void _show() {
    if (!_pageReady || !_stateReady || _failure != null) return;
    _surface!
      ..send('state.set', _c.statePayload(first: true, fresh: _fresh))
      ..setInteractive(!_leaving);
    setState(() {
      _shown = true;
      if (!_c.tipsSeen) {
        _tip = 0;
        _c.markTipsSeen(); // عند ظهورها: تُعرض مرة واحدة حتى لو خرج الطالب أثناءها
      }
    });
  }

  void _fail(_Failure failure) {
    if (!mounted || _failure != null) return;
    _timeout?.cancel();
    _surface?.setInteractive(false);
    setState(() {
      _failure = failure;
      _shown = false;
    });
  }

  // ── الرسائل ───────────────────────────────────────────────────────────────

  void _onMessage(CityMessage message) {
    if (!mounted || _failure != null) return;
    switch (message.type) {
      case 'journey.ready':
        _timeout?.cancel();
        _pageReady = true;
        _show(); // وإن أعاد المتصفح تحميل الـiframe: الحالة من جديد
      case 'journey.error':
        _fail(_Failure.viewer);
      case 'layout.changed':
        final layout = cityLayoutFrom(message);
        // قبل وصول الحالة تكون الصفحة فارغة: لا يُحفَظ منها شيء.
        if (_shown && layout != null) unawaited(_c.layoutChanged(layout.$1, layout.$2));
      case citySnapshotType:
        final picture = citySnapshotFrom(message);
        if (_shown && picture != null) unawaited(_c.savePicture(picture.$1, picture.$2));
        final waiting = _snapshot;
        if (waiting != null && !waiting.isCompleted) waiting.complete();
    }
  }

  /// رفض الخادم التخطيط: الصفحة ترجع إلى حالته، وتبقى على المدينة نفسها.
  void _onReset() {
    if (mounted && _shown) _surface?.send('state.set', _c.statePayload());
  }

  // ── الخروج ────────────────────────────────────────────────────────────────

  Future<void> _leave() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    if (_shown) {
      final snapshot = _snapshot = Completer<void>();
      _surface!
        ..setInteractive(false)
        ..send('snapshot.get', const {});
      await Future.wait([
        snapshot.future.timeout(CityScreen.snapshotTimeout, onTimeout: () {}),
        Future<void>.delayed(CityScreen.leaveWait),
      ]);
    }
    if (mounted) Navigator.of(context).pop();
  }

  // ── الواجهة ───────────────────────────────────────────────────────────────

  String get _message => switch (_failure!) {
        _Failure.network || _Failure.state => tr(
            'تعذّر الوصول إلى المدينة. يرجى التأكد من الاتصال ثم إعادة المحاولة.',
            'Your city could not be reached. Please check the connection and try again.'),
        _Failure.timeout => tr(
            'استغرق تحميل المدينة وقتًا طويلًا. يرجى التأكد من الاتصال ثم إعادة المحاولة.',
            'Your city took too long to load. Please check the connection and try again.'),
        _Failure.viewer => tr('تعذّر تشغيل المدينة ثلاثية الأبعاد.', 'The 3D city could not start.'),
        _Failure.unsupported => tr('المدينة ثلاثية الأبعاد متاحة على الويب وأندرويد وiOS.',
            'The 3D city is available on web, Android and iOS.'),
      };

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false, // يوقف أيضًا سحب الرجوع في iOS: السحب للمدينة
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_leave());
        },
        child: FocusBarZone(
          mode: FocusBarMode.quiet,
          child: Directionality(
            textDirection: appTextDirection,
            child: Scaffold(
              appBar: AppBar(
                backgroundColor: pBackground,
                surfaceTintColor: Colors.transparent,
                leading: IconButton(
                  key: const ValueKey('city-back'),
                  tooltip: tr('رجوع', 'Back'),
                  onPressed: _leave,
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                ),
                title: Text(tr('مدينتي', 'My city'),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              ),
              body: SafeArea(
                top: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_shown)
                      _strip([
                        if (_tip != null) _tips(_tip!),
                        if (_c.rejected || _c.waiting) _notice(),
                      ]),
                    Expanded(child: _page()),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _page() {
    final surface = _surface;
    final background = Theme.of(context).scaffoldBackgroundColor;
    final failed = _failure != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (surface != null) KeyedSubtree(key: const ValueKey('city-page'), child: surface.build()),
        if (!failed && (!_shown || _leaving))
          ColoredBox(
            key: const ValueKey('city-loading'),
            color: background,
            child: Center(
              child: CircularProgressIndicator(color: pTeal, semanticsLabel: tr('جارٍ التحميل', 'Loading')),
            ),
          ),
        if (failed)
          ColoredBox(
            color: background,
            child: Center(
              child: SingleChildScrollView(
                child: Semantics(
                  liveRegion: true,
                  child: _failure == _Failure.unsupported
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_message,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4)),
                        )
                      : ErrorRetry(
                          message: _message,
                          retryLabel: tr('إعادة المحاولة', 'Retry'),
                          onRetry: () => setState(_load),
                        ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// شريط فوق الصفحة، بعرض القراءة. لا يأخذ أكثر من ثلث الارتفاع مهما كبر الخط.
  Widget _strip(List<Widget> lines) => lines.isEmpty
      ? const SizedBox.shrink()
      : ColoredBox(
          color: pCard,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height / 3),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: ReadingWidth(
                maxWidth: PageWidth.text,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lines),
              ),
            ),
          ),
        );

  Widget _notice() => Padding(
        key: const ValueKey('city-notice'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Semantics(
          liveRegion: true,
          child: Text(
            _c.rejected
                ? tr('لم يُقبل آخر تغيير، فعادت المدينة إلى آخر نسخة محفوظة.',
                    'The last change was not accepted, so the city is back to its last saved version.')
                : tr('محفوظة على هذا الجهاز، وتُرسل عند عودة الاتصال.',
                    'Saved on this device. It will be sent when you are back online.'),
            style: const TextStyle(color: pMuted, fontSize: 14, height: 1.35),
          ),
        ),
      );

  List<String> get _tipTexts => [
        tr('اختيار عنصر من القائمة في الأسفل.', 'Choose an item from the list below.'),
        tr('الضغط على الأرض يضع العنصر.', 'Tap the ground to place it.'),
        tr('الضغط على عنصر في المدينة لنقله أو إزالته.', 'Tap an item in the city to move or remove it.'),
      ];

  Widget _tips(int index) {
    final texts = _tipTexts;
    final last = index == texts.length - 1;
    final style = TextButton.styleFrom(minimumSize: const Size(64, 44), foregroundColor: pTeal);
    return Wrap(
      key: const ValueKey('city-tips'),
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        Semantics(
          liveRegion: true,
          child: Text('${index + 1}/${texts.length}  ${texts[index]}',
              style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.35)),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!last)
              TextButton(
                key: const ValueKey('city-tips-skip'),
                onPressed: () => setState(() => _tip = null),
                style: style.copyWith(foregroundColor: const WidgetStatePropertyAll(pMuted)),
                child: Text(tr('تخطّي', 'Skip')),
              ),
            TextButton(
              key: const ValueKey('city-tips-next'),
              onPressed: () => setState(() => _tip = last ? null : index + 1),
              style: style,
              child: Text(last ? tr('تم', 'Done') : tr('التالي', 'Next')),
            ),
          ],
        ),
      ],
    );
  }
}
