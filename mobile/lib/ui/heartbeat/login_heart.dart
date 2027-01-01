// القلب النابض في صفحة الدخول، ودخول الصفحة بعد الافتتاحية (القلب يصعد إلى مكانه،
// والنصوص والحقول تظهر بالتتابع). بلا افتتاحية: لا شيء من الدخول يعمل والصفحة كما هي.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'heartbeat_art.dart';
import 'heartbeat_style.dart';

/// القلب في صفحة الدخول. يتحرّك فقط والصفحة ظاهرة: يتوقف إن غُطّيت بصفحة أخرى أو خرج
/// التطبيق للخلفية، ولا يُعاد رسمه إن خرج من الشاشة (لوحة المفاتيح مفتوحة مثلًا).
/// مع «تقليل الحركة»: صورة ثابتة. [fallback] هي الصورة القديمة، تُعرَض إن تعذّر التحميل.
class LoginHeart extends StatefulWidget {
  const LoginHeart({super.key, required this.height, required this.fallback});

  final double height;
  final Widget fallback;

  @override
  State<LoginHeart> createState() => LoginHeartState();
}

@visibleForTesting
class LoginHeartState extends State<LoginHeart> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _loop;
  final ValueNotifier<HeartbeatFrame> _frame = ValueNotifier(HeartbeatFrame.rest);
  HeartbeatRenderer? _renderer;
  LoginEntrance? _entrance;
  bool _failed = false;
  bool _reduce = false;
  bool _routeCurrent = true;
  bool _resumed = true;
  bool _started = false;

  /// للاختبارات: هل الحركة تعمل الآن؟
  bool get isAnimating => _loop.isAnimating;

  /// للاختبارات: الإطار المرسوم الآن.
  HeartbeatFrame get frame => _frame.value;

  @override
  void initState() {
    super.initState();
    _loop = AnimationController(vsync: this, duration: kHeartbeatLoop, value: HeartbeatMath.restPhase)
      ..addListener(_tick);
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _resumed = state == null || state == AppLifecycleState.resumed;
    if (!HeartbeatMotion.enabled) return;
    final ready = HeartbeatAssets.ready;
    if (ready != null) {
      _renderer = HeartbeatRenderer(ready);
    } else {
      HeartbeatAssets.load().then((assets) {
        if (!mounted) return;
        setState(() {
          if (assets == null) {
            _failed = true;
          } else {
            _renderer = HeartbeatRenderer(assets);
          }
        });
        _sync();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _entrance = LoginEntrance.maybeOf(context);
    if (!_started) {
      // بعد الافتتاحية: الدورة تكمل من حيث وقفت هناك
      _started = true;
      final phase = _entrance?.startPhase;
      if (phase != null) _loop.value = phase;
      _frame.value = HeartbeatFrame.loop(_loop.value);
    }
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    final run = HeartbeatMotion.enabled && _renderer != null && !_reduce && _routeCurrent && _resumed;
    if (run && !_loop.isAnimating) {
      _loop.repeat();
    } else if (!run && _loop.isAnimating) {
      _loop.stop();
    }
    if (_reduce) _frame.value = HeartbeatFrame.still;
  }

  void _tick() {
    if (_onScreen()) _frame.value = HeartbeatFrame.loop(_loop.value);
  }

  bool _onScreen() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final top = box.localToGlobal(Offset.zero).dy;
    final view = View.of(context);
    return top + box.size.height > 0 && top < view.physicalSize.height / view.devicePixelRatio;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _loop.dispose();
    _renderer?.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!HeartbeatMotion.enabled || _failed) return widget.fallback;
    final renderer = _renderer;
    if (renderer == null) return SizedBox(height: widget.height); // تُحمَّل
    return SizedBox(
      height: widget.height,
      child: Center(
        child: AspectRatio(
          aspectRatio: HeartbeatAssets.aspect,
          child: _EntranceFly(
            entrance: _entrance,
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('login-heart-art'),
                painter: HeartbeatPainter(renderer: renderer, frame: _frame),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// دخول صفحة الدخول بعد الافتتاحية. يملكه من عرض الافتتاحية (AppStartScreen).
class LoginEntrance {
  LoginEntrance({required this.from, required this.startPhase, required TickerProvider vsync})
      : controller = AnimationController(vsync: vsync, duration: kEntranceDelays.last + kEntranceMove) {
    move = controller.drive(CurveTween(curve: _interval(Duration.zero, kEntranceMove, _ease)));
  }

  /// مكان القلب على الشاشة في آخر الافتتاحية: يبدأ قلب الصفحة منه.
  final Rect from;

  /// موضع الدورة في آخر الافتتاحية.
  final double startPhase;

  final AnimationController controller;
  late final Animation<double> move;

  static const Curve _ease = Cubic(.2, .8, .2, 1);

  /// ارتفاع انزلاق النصوص والحقول وهي تظهر.
  static const double slide = 26;

  Interval _interval(Duration delay, Duration length, Curve curve) {
    final total = controller.duration!.inMicroseconds;
    return Interval(delay.inMicroseconds / total, (delay + length).inMicroseconds / total, curve: curve);
  }

  Animation<double> fadeOf(int step) =>
      controller.drive(CurveTween(curve: _interval(_delay(step), kEntranceFade, Curves.ease)));

  Animation<double> slideOf(int step) =>
      controller.drive(CurveTween(curve: _interval(_delay(step), kEntranceMove, _ease)));

  Duration _delay(int step) => kEntranceDelays[step.clamp(0, kEntranceDelays.length - 1)];

  bool get running => controller.isAnimating;

  void start() => controller.forward();

  /// ينهي الدخول فورًا (بدء الكتابة في حقل مثلًا): كل شيء في مكانه.
  void finish() => controller.value = 1;

  void dispose() => controller.dispose();

  static LoginEntrance? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LoginEntranceScope>()?.entrance;
}

class LoginEntranceScope extends InheritedWidget {
  const LoginEntranceScope({super.key, required this.entrance, required super.child});

  final LoginEntrance? entrance;

  @override
  bool updateShouldNotify(LoginEntranceScope old) => old.entrance != entrance;
}

/// جزء من صفحة الدخول يظهر بالتتابع بعد الافتتاحية: [step] ترتيبه (0 الأول).
/// بلا افتتاحية يعيد [child] كما هو.
class LoginEntranceItem extends StatelessWidget {
  const LoginEntranceItem({super.key, required this.step, required this.child});

  final int step;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final entrance = LoginEntrance.maybeOf(context);
    if (entrance == null) return child;
    final slide = entrance.slideOf(step);
    return FadeTransition(
      opacity: entrance.fadeOf(step),
      child: AnimatedBuilder(
        animation: slide,
        builder: (context, child) =>
            Transform.translate(offset: Offset(0, LoginEntrance.slide * (1 - slide.value)), child: child),
        child: child,
      ),
    );
  }
}

/// يرسم القلب في مكان الافتتاحية ثم ينقله إلى مكانه. رسم فقط: مكانه في الصفحة لا يتغيّر.
class _EntranceFly extends SingleChildRenderObjectWidget {
  const _EntranceFly({required this.entrance, super.child});

  final LoginEntrance? entrance;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderEntranceFly(entrance);

  @override
  void updateRenderObject(BuildContext context, _RenderEntranceFly renderObject) =>
      renderObject.entrance = entrance;
}

class _RenderEntranceFly extends RenderProxyBox {
  _RenderEntranceFly(this._entrance);

  LoginEntrance? _entrance;
  set entrance(LoginEntrance? value) {
    if (value == _entrance) return;
    if (attached) _entrance?.move.removeListener(markNeedsPaint);
    _entrance = value;
    if (attached) _entrance?.move.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _entrance?.move.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _entrance?.move.removeListener(markNeedsPaint);
    super.detach();
  }

  /// التحويل من مكان القلب في الصفحة إلى مكانه الآن في الطريق، أو null إن وصل.
  Matrix4? _fly() {
    final entrance = _entrance;
    if (entrance == null || entrance.move.value >= 1 || !hasSize || size.isEmpty) return null;
    final own = localToGlobal(Offset.zero) & size;
    final now = Rect.lerp(entrance.from, own, entrance.move.value)!;
    final scale = now.width / own.width;
    return Matrix4.identity()
      ..translateByDouble(now.left - own.left, now.top - own.top, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final transform = _fly();
    if (transform == null) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushTransform(needsCompositing, offset, transform, super.paint,
        oldLayer: layer as TransformLayer?);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final fly = _fly();
    if (fly != null) transform.multiply(fly);
  }
}
