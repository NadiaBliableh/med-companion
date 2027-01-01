// الافتتاحية عند بدء التطبيق: القلب «يولد» مع مرور الضوء (نحو 4 ثوانٍ)، ولمسة واحدة تتخطّاها.
// تُعرَض فوق شاشة البدء بينما تُفحَص الجلسة المحفوظة؛ من يعرضها يقرّر متى تُزال.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/app_language.dart';
import 'heartbeat_art.dart';
import 'heartbeat_style.dart';

class AppOpening extends StatefulWidget {
  const AppOpening({super.key, required this.onFinished});

  /// تُستدعى مرة واحدة: اكتملت الافتتاحية، أو تُخطّيت بلمسة، أو تعذّر عرضها.
  /// بعدها يبقى القلب ينبض في مكانه إلى أن تُزال.
  final VoidCallback onFinished;

  /// أقصى انتظار لتحميل الصور قبل ترك الافتتاحية (لا تؤخّر الدخول).
  static const Duration loadLimit = Duration(seconds: 1);

  @override
  State<AppOpening> createState() => AppOpeningState();
}

class AppOpeningState extends State<AppOpening> with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(vsync: this, duration: kOpeningLength);
  late final AnimationController _skip = AnimationController(vsync: this, duration: kOpeningSkipFade);
  late final AnimationController _loop =
      AnimationController(vsync: this, duration: kHeartbeatLoop, value: HeartbeatMath.restPhase);
  final ValueNotifier<HeartbeatFrame> _frame = ValueNotifier(HeartbeatFrame.opening(0));
  final GlobalKey _artKey = GlobalKey();
  HeartbeatRenderer? _renderer;
  bool _finished = false;

  /// مكان القلب على الشاشة الآن (null إن لم يُعرَض).
  Rect? get heartRect {
    final box = _artKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// موضع الدورة الآن، لتكمل صفحة الدخول منه.
  double get phase => _finished ? _loop.value : HeartbeatMath.restPhase;

  bool get finished => _finished;

  @override
  void initState() {
    super.initState();
    _intro
      ..addListener(_introFrame)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _finish();
      });
    _skip
      ..addListener(_introFrame)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _finish();
      });
    _loop.addListener(() => _frame.value = HeartbeatFrame.loop(_loop.value));
    final ready = HeartbeatAssets.ready;
    if (ready != null) {
      _start(ready);
    } else {
      HeartbeatAssets.load().timeout(AppOpening.loadLimit, onTimeout: () => null).then((assets) {
        if (!mounted) return;
        if (assets == null) {
          _finish();
        } else {
          setState(() => _start(assets));
        }
      });
    }
  }

  void _start(HeartbeatAssets assets) {
    _renderer = HeartbeatRenderer(assets);
    _intro.forward();
  }

  void _introFrame() => _frame.value = HeartbeatFrame.opening(_intro.value, fade: _skip.value);

  void _onTap() {
    if (_finished || _skip.isAnimating) return;
    if (_renderer == null) return _finish();
    _intro.stop();
    _skip.forward();
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    _intro.stop();
    if (_renderer != null) {
      _frame.value = HeartbeatFrame.rest;
      _loop.repeat();
    }
    widget.onFinished();
  }

  @override
  void dispose() {
    _intro.dispose();
    _skip.dispose();
    _loop.dispose();
    _renderer?.dispose();
    _frame.dispose();
    super.dispose();
  }

  /// مكان القلب في الافتتاحية: في وسط الشاشة تقريبًا، بعرض الهاتف، وبحدّ لعرض نماذج التابلت.
  static Rect heartRectFor(Size screen) {
    final width = math.min(math.min(screen.width * 381 / 390, 520.0), screen.height * .62 * HeartbeatAssets.aspect);
    final height = width / HeartbeatAssets.aspect;
    return Rect.fromCenter(center: Offset(screen.width / 2, screen.height * .447), width: width, height: height);
  }

  @override
  Widget build(BuildContext context) {
    final renderer = _renderer;
    return Semantics(
      button: true,
      label: tr('تخطّي الافتتاحية', 'Skip the opening'),
      onTap: _onTap,
      child: GestureDetector(
        key: const ValueKey('app-opening'),
        behavior: HitTestBehavior.opaque,
        onTap: _onTap,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF020914), Color(0xFF050608), Color(0xFF010306)],
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => Stack(
              children: [
                if (renderer != null)
                  Positioned.fromRect(
                    rect: heartRectFor(constraints.biggest),
                    child: RepaintBoundary(
                      child: CustomPaint(
                        key: _artKey,
                        painter: HeartbeatPainter(renderer: renderer, frame: _frame),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
