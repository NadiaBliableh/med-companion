import 'package:flutter/material.dart';

import '../focus/focus_bar.dart';
import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import '../services/app_lock.dart';
import '../services/auth_service.dart';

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

enum _Start { checking, login, locked }

/// أول شاشة في التطبيق. القفل مفعّل وهناك توكن محفوظ ⇒ شاشة القفل، وبعد نجاح
/// البصمة يُقرأ التوكن ويُفتح التطبيق. غير ذلك ⇒ شاشة الدخول كما كانت.
class AppStartScreen extends StatefulWidget {
  const AppStartScreen({
    super.key,
    required this.loginBuilder,
    required this.homeBuilder,
  });

  final WidgetBuilder loginBuilder;

  /// الشاشة الرئيسية بعد الفتح (MainShell).
  final WidgetBuilder homeBuilder;

  @override
  State<AppStartScreen> createState() => _AppStartScreenState();
}

class _AppStartScreenState extends State<AppStartScreen> {
  _Start _state = _Start.checking;

  @override
  void initState() {
    super.initState();
    _check();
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
    if (mounted) setState(() => _state = next);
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
    switch (_state) {
      case _Start.checking:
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
