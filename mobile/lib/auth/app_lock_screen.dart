import 'package:flutter/material.dart';

import '../focus/focus_bar.dart';
import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import '../services/app_lock.dart';
import '../services/auth_service.dart';
import '../ui/heartbeat/app_opening.dart';
import '../ui/heartbeat/heartbeat_art.dart';
import '../ui/heartbeat/heartbeat_style.dart';
import '../ui/heartbeat/login_heart.dart';

/// شاشة القفل: الشعار وزر الفتح بالبصمة / Face ID، وتحته «الدخول بكلمة المرور».
/// لا تعرض أي بيانات من الحساب. تطلب البصمة تلقائيًا عند ظهورها.
class AppLockScreen extends StatefulWidget {
  const AppLockScreen({
    super.key,
    required this.onUnlocked,
    required this.onUsePassword,
    required this.onUnavailable,
  });

  /// نجحت البصمة.
  final VoidCallback onUnlocked;

  /// اختيار «تسجيل الدخول بكلمة المرور».
  final VoidCallback onUsePassword;

  /// لم تعد في الجهاز بصمة أو وجه مسجَّل.
  final VoidCallback onUnavailable;

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _unlock();
    });
  }

  Future<void> _unlock() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final result = await AppLock.authenticate();
    if (!mounted) return;
    setState(() => _busy = false);
    switch (result) {
      case AppLockResult.success:
        widget.onUnlocked();
      case AppLockResult.unavailable:
        widget.onUnavailable();
      case AppLockResult.lockedOut:
        setState(() => _message = tr(
            'محاولات كثيرة. يمكن المحاولة بعد قليل، أو تسجيل الدخول بكلمة المرور.',
            'Too many attempts. Try again shortly, or log in with your password.'));
      case AppLockResult.failed:
        setState(() => _message = tr('لم يتم التحقق. يمكن إعادة المحاولة.',
            'Not verified. You can try again.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: pBackground,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF020914), pBackground, Color(0xFF010306)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 30),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const AppLockLogo(),
                    const SizedBox(height: 12),
                    Text(
                      tr('التطبيق مقفل', 'The app is locked'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 16, color: Color(0xFFB9D4E4)),
                    ),
                    const SizedBox(height: 36),
                    SizedBox(
                      height: 58,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(32),
                          gradient: const LinearGradient(
                            colors: [Color(0xFF079ACB), Color(0xFF08A9C7)],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: pNeonBlue.withValues(alpha: 0.20),
                              blurRadius: 18,
                            ),
                          ],
                        ),
                        child: ElevatedButton.icon(
                          key: const ValueKey('app-lock-unlock'),
                          onPressed: _busy ? null : _unlock,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            disabledBackgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(32),
                            ),
                          ),
                          icon: const Icon(Icons.fingerprint,
                              color: Colors.white, size: 26),
                          label: Text(
                            tr('فتح بالبصمة', 'Unlock with fingerprint / Face ID'),
                            style: const TextStyle(
                                color: Colors.white, fontSize: 18),
                          ),
                        ),
                      ),
                    ),
                    if (_message != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        _message!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: pMuted, fontSize: 14),
                      ),
                    ],
                    const SizedBox(height: 20),
                    TextButton(
                      key: const ValueKey('app-lock-password'),
                      onPressed: widget.onUsePassword,
                      child: Text(
                        tr('تسجيل الدخول بكلمة المرور', 'Log in with password'),
                        style:
                            const TextStyle(color: pNeonCyan, fontSize: 14),
                      ),
                    ),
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

/// شعار التطبيق واسمه، كما في شاشة الدخول.
class AppLockLogo extends StatelessWidget {
  const AppLockLogo({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ShaderMask(
          shaderCallback: (bounds) => const RadialGradient(
            center: Alignment.center,
            radius: 0.75,
            colors: [Colors.white, Colors.transparent],
            stops: [0.55, 1.0],
          ).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: Image.asset('assets/heart.png', height: 190, fit: BoxFit.contain),
        ),
        const SizedBox(height: 8),
        const Text(
          'Med Companion',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w600,
            color: pNeonCyan,
            letterSpacing: 0.3,
            shadows: [Shadow(color: pNeonBlue, blurRadius: 20)],
          ),
        ),
      ],
    );
  }
}

enum _Start { checking, login, locked, home }

/// أول شاشة في التطبيق. القفل مفعّل وهناك توكن محفوظ ⇒ شاشة القفل، وبعد نجاح
/// البصمة يُقرأ التوكن ويُفتح التطبيق. غير ذلك ⇒ شاشة الدخول كما كانت.
///
/// الافتتاحية (القلب النابض) تُعرَض فوقها مرة واحدة عند بدء التطبيق، والجلسة المحفوظة
/// تُفحَص أثناءها، فلا انتظار زائد على مدتها. لا تُعرَض مع «تقليل الحركة» ولا عند
/// العودة من تطبيق آخر (هذه الشاشة تُبنى مرة واحدة في عمر التطبيق).
class AppStartScreen extends StatefulWidget {
  const AppStartScreen({
    super.key,
    required this.loginBuilder,
    required this.homeBuilder,
  });

  final WidgetBuilder loginBuilder;

  /// الشاشة الرئيسية بعد الفتح (MainShell).
  final WidgetBuilder homeBuilder;

  /// عُرضت الافتتاحية في هذا التشغيل؟ (مرة واحدة لكل بدء تطبيق.)
  static bool _openingPlayed = false;

  /// للاختبارات: كأن التطبيق بدأ من جديد.
  @visibleForTesting
  static void debugResetOpening() => _openingPlayed = false;

  @override
  State<AppStartScreen> createState() => _AppStartScreenState();
}

class _AppStartScreenState extends State<AppStartScreen> with TickerProviderStateMixin {
  _Start _state = _Start.checking;

  /// نتيجة فحص الجلسة المحفوظة، أو null ما دام يعمل.
  _Start? _checked;

  /// تُعرَض الافتتاحية في هذا البدء؟ يُقرَّر مع أول بناء (يحتاج إعداد «تقليل الحركة»).
  bool? _withOpening;

  /// انتهت الافتتاحية (اكتملت، أو تُخطّيت، أو لا تُعرَض).
  bool _openingOver = false;

  /// الافتتاحية ما زالت مرسومة فوق الشاشة.
  bool _openingShown = false;

  final GlobalKey<AppOpeningState> _openingKey = GlobalKey<AppOpeningState>();
  late final AnimationController _openingFade =
      AnimationController(vsync: this, duration: kOpeningFadeOut, value: 1);
  LoginEntrance? _entrance;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_withOpening != null) return;
    final play = HeartbeatMotion.enabled &&
        !AppStartScreen._openingPlayed &&
        !MediaQuery.disableAnimationsOf(context);
    _withOpening = play;
    if (play) {
      AppStartScreen._openingPlayed = true;
      _openingShown = true;
    } else {
      _openingOver = true;
      // صور قلب صفحة الدخول تُحمَّل من الآن (الافتتاحية تحمّلها بنفسها).
      if (HeartbeatMotion.enabled) HeartbeatAssets.load();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChanged);
    _entrance?.dispose();
    _openingFade.dispose();
    super.dispose();
  }

  void _onOpeningFinished() {
    _openingOver = true;
    _advance();
  }

  /// ينتقل إلى الشاشة التالية حين تنتهي الافتتاحية ويُعرَف حال الجلسة معًا.
  void _advance() {
    final next = _checked;
    if (!mounted || next == null || !_openingOver || _state != _Start.checking) return;
    if (_openingShown) {
      final opening = _openingKey.currentState;
      final from = opening?.heartRect;
      if (next == _Start.login && opening != null && from != null) {
        // صفحة الدخول: القلب يصعد من مكانه في الافتتاحية، والصفحة تظهر بالتتابع.
        _entrance = LoginEntrance(from: from, startPhase: opening.phase, vsync: this)..start();
        FocusManager.instance.addListener(_onFocusChanged);
        _openingShown = false;
      } else if (opening != null && from != null) {
        // شاشة القفل: الافتتاحية تختفي فوقها، وطلب البصمة يظهر كما كان.
        _openingFade.reverse().whenCompleteOrCancel(() {
          if (mounted) setState(() => _openingShown = false);
        });
      } else {
        _openingShown = false;
      }
    }
    if (next == _Start.home) {
      // جلسة هذا التبويب ما زالت صالحة (ويب، إعادة تحميل): إلى التطبيق مباشرة.
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: widget.homeBuilder));
      return;
    }
    setState(() => _state = next);
  }

  /// بدء الكتابة في حقل أثناء دخول الصفحة: كل شيء يأخذ مكانه فورًا.
  void _onFocusChanged() {
    final entrance = _entrance;
    if (entrance == null || !entrance.running) return;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return;
    if (focused.widget is EditableText || focused.findAncestorWidgetOfExactType<EditableText>() != null) {
      entrance.finish();
    }
  }

  Future<void> _check() async {
    var next = _Start.login;
    if (await AppLock.isEnabled() && await AppLock.storedToken() != null) {
      if (await AppLock.hasBiometrics()) {
        next = _Start.locked;
      } else {
        // لا بصمة في الجهاز بعد الآن: القفل يُعطَّل بصمت، والدخول بكلمة المرور.
        await AppLock.disable(keepToken: true);
      }
    }
    if (next == _Start.login && await AuthService.restoreTabSession()) next = _Start.home;
    _checked = next;
    _advance();
  }

  Future<void> _unlocked() async {
    final token = await AppLock.storedToken();
    if (!mounted) return;
    if (token == null) {
      setState(() => _state = _Start.login);
      return;
    }
    AuthService.accessToken = token;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: widget.homeBuilder));
  }

  Future<void> _usePassword() async {
    await AppLock.onSignedOut();
    if (mounted) setState(() => _state = _Start.login);
  }

  Future<void> _unavailable() async {
    await AppLock.disable(keepToken: true);
    if (mounted) setState(() => _state = _Start.login);
  }

  @override
  Widget build(BuildContext context) {
    final screen = _screen(context);
    // بلا افتتاحية: الشجرة كما كانت تمامًا.
    if (_withOpening != true) return screen;
    return Stack(
      fit: StackFit.expand,
      children: [
        KeyedSubtree(
          key: ValueKey(_state),
          child: LoginEntranceScope(entrance: _entrance, child: screen),
        ),
        if (_openingShown)
          IgnorePointer(
            ignoring: _state != _Start.checking,
            child: FadeTransition(
              opacity: _openingFade,
              child: AppOpening(key: _openingKey, onFinished: _onOpeningFinished),
            ),
          ),
      ],
    );
  }

  Widget _screen(BuildContext context) {
    switch (_state) {
      case _Start.checking:
      case _Start.home:
        return const Scaffold(backgroundColor: pBackground);
      case _Start.login:
        return widget.loginBuilder(context);
      case _Start.locked:
        return AppLockScreen(
          onUnlocked: _unlocked,
          onUsePassword: _usePassword,
          onUnavailable: _unavailable,
        );
    }
  }
}

/// يراقب خروج التطبيق للخلفية: بعد أكثر من [AppLock.relockAfter] والقفل مفعّل،
/// تُغطّى الشاشة الحالية بشاشة القفل قبل عرض أي شيء.
class AppLockGuard extends StatefulWidget {
  const AppLockGuard({
    super.key,
    required this.navigatorKey,
    required this.loginBuilder,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final WidgetBuilder loginBuilder;
  final Widget child;

  @override
  State<AppLockGuard> createState() => _AppLockGuardState();
}

class _AppLockGuardState extends State<AppLockGuard>
    with WidgetsBindingObserver {
  DateTime? _leftAt;
  Route<void>? _lockRoute;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // نافذة البصمة نفسها تجعل التطبيق inactive فقط، فلا تُحسَب خروجًا.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _leftAt ??= AppLock.now();
    } else if (state == AppLifecycleState.resumed) {
      final leftAt = _leftAt;
      _leftAt = null;
      if (leftAt != null &&
          AppLock.now().difference(leftAt) > AppLock.relockAfter) {
        _lock();
      }
    }
  }

  void _lock() {
    final navigator = widget.navigatorKey.currentState;
    // لا جلسة مفتوحة (شاشة الدخول أو القفل عند البدء): لا شيء يُقفَل.
    if (navigator == null ||
        _lockRoute != null ||
        AuthService.accessToken == null ||
        !AppLock.enabledNow) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final route = PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => PopScope(
        canPop: false,
        child: FocusBarZone(
          mode: FocusBarMode.hidden,
          child: AppLockScreen(
            onUnlocked: _unlocked,
            onUsePassword: _toLogin,
            onUnavailable: () async {
              await AppLock.disable(keepToken: true);
              _toLogin(keepToken: true);
            },
          ),
        ),
      ),
    );
    _lockRoute = route;
    navigator.push(route).whenComplete(() {
      if (_lockRoute == route) _lockRoute = null;
    });
  }

  void _unlocked() {
    final route = _lockRoute;
    if (route != null && route.isActive) {
      widget.navigatorKey.currentState?.removeRoute(route);
    }
    _lockRoute = null;
  }

  Future<void> _toLogin({bool keepToken = false}) async {
    AuthService.accessToken = null;
    if (!keepToken) await AppLock.onSignedOut();
    _lockRoute = null;
    widget.navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: widget.loginBuilder),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
