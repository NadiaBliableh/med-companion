// القلب النابض: تحميل الصور والـ shader، وحساب الإطار، والرسم.
// الصور في assets/login_heart/ مبنية على صورة التطبيق assets/heart.png بمقاسها (720×480 مع الهامش)،
// والخرائط (متى يصل الضوء، أين يضيء، سطوع الصورة) في صورة واحدة maps.png.
// اللون والتوقيت في heartbeat_style.dart.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'heartbeat_style.dart';

/// مفتاح الحركة. الاختبارات تطفئه في flutter_test_config.dart (حركة بلا نهاية تعلّق
/// pumpAndSettle)، فتبقى الصورة الثابتة القديمة ولا تُعرَض الافتتاحية.
abstract final class HeartbeatMotion {
  static bool enabled = true;
}

/// الصور الثلاث وبرنامج الـ shader. تُحمَّل مرة واحدة وتبقى.
class HeartbeatAssets {
  HeartbeatAssets._(this.base, this.heart, this.maps, this.program);

  /// الخلفية (بلا قلب ولا خط نبض)، أطرافها تذوب في الصفحة.
  final ui.Image base;

  /// القلب وحده، ليكبر مع النبضة.
  final ui.Image heart;

  /// r: وقت وصول الضوء، g: قوة الإضاءة داخل القلب، b: سطوع الصورة.
  final ui.Image maps;

  final ui.FragmentProgram program;

  /// مقاس لوحة الرسم بوحدات الصور.
  static const Size canvas = Size(720, 480);
  static const double aspect = 720 / 480;

  static const _folder = 'assets/login_heart';
  static const _shader = 'shaders/heart_light.frag';

  static HeartbeatAssets? _ready;
  static Future<HeartbeatAssets?>? _pending;

  /// المحمَّل الآن، أو null (لم يُحمَّل بعد أو تعذّر).
  static HeartbeatAssets? get ready => _ready;

  /// يعيد null إن تعذّر التحميل (منصّة بلا shader مثلًا): تبقى الصورة الثابتة القديمة.
  static Future<HeartbeatAssets?> load() => _pending ??= _load();

  static Future<HeartbeatAssets?> _load() async {
    try {
      final images = await Future.wait([
        _image('$_folder/base.png'),
        _image('$_folder/heart.png'),
        _image('$_folder/maps.png'),
      ]);
      final program = await ui.FragmentProgram.fromAsset(_shader);
      return _ready = HeartbeatAssets._(images[0], images[1], images[2], program);
    } catch (_) {
      return null;
    }
  }

  static Future<ui.Image> _image(String key) async {
    final data = await rootBundle.load(key);
    final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }
}

/// حساب الحركة (منقول من ملف المعاينة، بالأرقام نفسها).
abstract final class HeartbeatMath {
  /// موضع خط النبض في الصورة الأصلية: الدورة تبدأ وتُعرَض ثابتةً من هنا.
  static const double restPhase = .867;

  /// موضع الضوء عند الجزء [q] من الدورة (0..1).
  static double lightAt(double q) => q * 1.45 - .03;

  /// آخر موضع للضوء في الافتتاحية = موضعه عند [restPhase]، فلا قفزة بينهما.
  static final double openingEnd = lightAt(restPhase);

  /// موضع الضوء في الافتتاحية عند الجزء [t] من مدتها (0..1).
  static double openingLightAt(double t) => t.clamp(0.0, 1.0) * openingEnd;

  /// النبضتان (lub ثم dub): كم يكبر القلب عند موضع الضوء [p]. 0 = لا نبضة.
  static double beat(double p) => _bump(p, .36, .045) * .05 + _bump(p, .50, .05) * .03;

  static double _bump(double p, double c, double w) {
    final d = (p - c) / w;
    return math.exp(-d * d);
  }

  /// المسافة بين نبضتين على الخط، بوحدات صورة المعاينة.
  static const double lineGap = 252;

  /// إزاحة خط النبض إلى اليمين عند الجزء [q] من الدورة: تكبر مع الوقت (من اليسار إلى
  /// اليمين) وتعود إلى الصفر عند [restPhase].
  static double lineShift(double q) => lineGap * ((q - restPhase + 2) % 1);

  /// قوة الضوء على خط النبض عند فرق الوقت [dt] (قبل الوصول: 0، ثم يخفت).
  static double lineLight(double dt) => dt < -.035
      ? 0
      : dt < .07
          ? math.min(1, 1 + dt / .035)
          : math.exp(-(dt - .07) / .085);
}

/// إطار واحد: أين خط النبض، أين الضوء، وهل الصورة ما زالت «تولد» (الافتتاحية).
@immutable
class HeartbeatFrame {
  const HeartbeatFrame._(this.q, this.p, this.birth, this.fade);

  /// إطار من الدورة المستمرة في صفحة الدخول.
  HeartbeatFrame.loop(double q) : this._(q, HeartbeatMath.lightAt(q), false, 0);

  /// إطار من الافتتاحية عند الجزء [t] من مدتها. [fade] من 0 إلى 1 بعد لمسة التخطّي:
  /// الصورة تكتمل والضوء يختفي، وعند 1 يساوي الإطار [rest] تمامًا.
  HeartbeatFrame.opening(double t, {double fade = 0})
      : this._(HeartbeatMath.restPhase, HeartbeatMath.openingLightAt(t), true, fade);

  /// الصورة الثابتة (تقليل الحركة): بلا ضوء، والخط في مكانه.
  static const HeartbeatFrame still = HeartbeatFrame._(HeartbeatMath.restPhase, 9, false, 0);

  /// أول إطار من الدورة بعد الافتتاحية.
  static final HeartbeatFrame rest = HeartbeatFrame.loop(HeartbeatMath.restPhase);

  final double q;
  final double p;
  final bool birth;
  final double fade;

  @override
  bool operator ==(Object other) =>
      other is HeartbeatFrame && other.q == q && other.p == p && other.birth == birth && other.fade == fade;

  @override
  int get hashCode => Object.hash(q, p, birth, fade);
}

/// يرسم إطارًا. يملك نسختي الـ shader (الضوء، وقناع الولادة) ويعيد استعمالهما كل إطار.
class HeartbeatRenderer {
  HeartbeatRenderer(this.assets)
      : _light = assets.program.fragmentShader(),
        _mask = assets.program.fragmentShader() {
    for (final shader in [_light, _mask]) {
      shader
        ..setFloat(0, HeartbeatAssets.canvas.width)
        ..setFloat(1, HeartbeatAssets.canvas.height);
    }
    _mask.setFloat(3, 1);
  }

  /// يربط صورة الخرائط بالـ shader. يُستدعى قبل كل رسم لا مرة واحدة: على الويب يحرّر
  /// المحرّك الصورة المربوطة بعد قليل إن لم تُربَط من جديد، فيختفي الضوء.
  void _bindMaps(ui.FragmentShader shader) =>
      shader.setImageSampler(0, assets.maps, filterQuality: FilterQuality.low);

  final HeartbeatAssets assets;
  final ui.FragmentShader _light;
  final ui.FragmentShader _mask;

  // صور المعاينة (580×387) هي صورة التطبيق مصغّرة بـ _s ومزاحة (_dx, _dy)، وصورة التطبيق
  // في اللوحة عند (_ox, _oy). خط النبض يُرسَم بإحداثيات المعاينة كما هي.
  static const double _s = .80545, _dx = 21.79, _dy = 16.0, _ox = 27, _oy = 20;

  /// مركز تكبير القلب (50% و52% من صورة المعاينة) بإحداثيات اللوحة.
  static const Offset _beatOrigin = Offset(360, 250);

  /// الضوء داخل القلب يصل بين .264 و .72، ثم يخفت: خارج هذا المجال لا يُرسَم.
  static const double _lightFrom = .2, _lightTo = 1.32;

  /// في الافتتاحية: من هذا الموضع الصورة ظاهرة كلها (القناع = 1 في الـ shader: .85 + .35).
  static const double _wholeAt = 1.2;

  static const _rect = Rect.fromLTWH(0, 0, 720, 480);
  static const _lineBlueFar = Color.fromARGB(255, 14, 160, 190);
  static const _lineBlueNear = Color.fromARGB(255, 30, 200, 255);
  static const _glowBlue = Color.fromARGB(255, 0, 110, 255);
  static const _white = Color(0xFFFFFFFF);

  final Paint _image = Paint()..filterQuality = FilterQuality.medium;
  final Paint _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;

  void dispose() {
    _light.dispose();
    _mask.dispose();
  }

  void paint(Canvas canvas, Size size, HeartbeatFrame frame, Color color) {
    if (size.isEmpty) return;
    final fade = frame.fade.clamp(0.0, 1.0);
    final beat = HeartbeatMath.beat(frame.p) * (1 - fade);
    final bright = 1 + beat * 5;

    final filter = beat > .0005
        ? ColorFilter.matrix(<double>[
            bright, 0, 0, 0, 0, //
            0, bright, 0, 0, 0, //
            0, 0, bright, 0, 0, //
            0, 0, 0, 1, 0,
          ])
        : null;
    // الافتتاحية: الصورة تظهر حيث مرّ الضوء أولًا ثم تكتمل. بعد اكتمالها تُرسَم كالعادة.
    final born = frame.birth && fade < 1 && frame.p < _wholeAt;
    if (born) {
      _bindMaps(_mask);
      _mask
        ..setFloat(2, frame.p)
        ..setFloat(5, fade);
    }

    canvas.save();
    canvas.scale(size.width / _rect.width, size.height / _rect.height);

    // الخلفية
    if (born) {
      canvas.save();
      _beatTransform(canvas, beat);
      _image.colorFilter = filter;
      _drawBorn(canvas, assets.base);
      canvas.restore();
    } else {
      _image.colorFilter = null;
      canvas.drawImage(assets.base, Offset.zero, _image);
    }

    // خط النبض، فوق الخلفية وتحت القلب
    canvas.save();
    canvas.translate(_ox - _dx / _s, _oy - _dy / _s);
    canvas.scale(1 / _s);
    if (frame.birth) {
      _line(canvas, frame.q, frame.p, color, reveal: true, opacity: 1 - fade);
      if (fade > 0) _line(canvas, frame.q, HeartbeatMath.openingEnd, color, opacity: fade);
    } else {
      _line(canvas, frame.q, frame.p, color);
    }
    canvas.restore();

    // القلب: يكبر ويسطع مع النبضة، والضوء فوقه
    canvas.save();
    _beatTransform(canvas, beat);
    _image.colorFilter = filter;
    if (born) {
      _drawBorn(canvas, assets.heart);
    } else {
      canvas.drawImage(assets.heart, Offset.zero, _image);
    }
    _image.colorFilter = null;

    if (frame.p > _lightFrom && frame.p < _lightTo && fade < 1) {
      _bindMaps(_light);
      _light
        ..setFloat(2, frame.p)
        ..setFloat(3, 0)
        ..setFloat(4, bright)
        ..setFloat(5, fade)
        ..setFloat(6, color.r)
        ..setFloat(7, color.g)
        ..setFloat(8, color.b);
      canvas.drawRect(_rect, Paint()..shader = _light);
    }
    canvas.restore();
    canvas.restore();
  }

  void _beatTransform(Canvas canvas, double beat) {
    canvas.translate(_beatOrigin.dx, _beatOrigin.dy);
    canvas.scale(1 + beat);
    canvas.translate(-_beatOrigin.dx, -_beatOrigin.dy);
  }

  /// يرسم [image] بقدر ما «وُلد» منها (قناع من الـ shader).
  void _drawBorn(Canvas canvas, ui.Image image) {
    canvas.saveLayer(_rect, Paint());
    canvas.drawImage(image, Offset.zero, _image);
    canvas.drawRect(
        _rect,
        Paint()
          ..shader = _mask
          ..blendMode = BlendMode.dstIn);
    canvas.restore();
  }

  // ---- خط النبض (بإحداثيات المعاينة) ----

  /// نبضة واحدة من الخط: (إزاحة أفقية عن قمة R، ارتفاع).
  static const List<(double, double)> _wave = [
    (-36, 0), (-28, -10), (-17, 11), (0, -53), (14.5, 35), //
    (25, 0), (29, 1), (34, -6), (40, 2), (43, 0),
  ];
  static const double _gap = HeartbeatMath.lineGap, _lineY = 219;

  /// وقت وصول الضوء إلى أول الخط الأيمن (من خريطة المعاينة عند 384×219).
  static const double _rightStart = .62;

  /// الجزءان الظاهران من الخط: (من، إلى، موضع قمة R في الصورة الأصلية، يسار القلب؟).
  static const List<(double, double, double, bool)> _segments = [
    (22, 214, 108, true),
    (368, 556, 472, false),
  ];

  void _line(Canvas canvas, double q, double p, Color light, {bool reveal = false, double opacity = 1}) {
    if (opacity <= 0) return;
    for (final (a, b, peak, left) in _segments) {
      final colors = <Color>[], glow = <Color>[], stops = <double>[];
      for (var i = 0; i <= 32; i++) {
        final k = i / 32;
        final x = a + (b - a) * k;
        final t = left ? .26 * (x - 26) / 166 : _rightStart + (1 - _rightStart) * (x - 384) / 168;
        final dt = p - t;
        final v = HeartbeatMath.lineLight(dt);
        final edge = math.max(0.0, math.min(1.0, left ? (x - 22) / 70 : (556 - x) / 70));
        final hot = math.exp(-math.pow(math.max(dt, 0) / .03, 2)) * v * .45;
        final alpha = edge * (reveal ? (dt / .05 + .5).clamp(0.0, 1.0) : 1.0) * opacity;
        final blue = Color.lerp(_lineBlueFar, _lineBlueNear, left ? k : 1 - k)!;
        stops.add(k);
        colors.add(Color.lerp(blue, Color.lerp(light, _white, hot), v)!.withValues(alpha: alpha));
        glow.add(Color.lerp(_glowBlue, light, v)!.withValues(alpha: alpha));
      }
      final from = Offset(a, 0), to = Offset(b, 0);
      final lineShader = ui.Gradient.linear(from, to, colors, stops);
      final glowShader = ui.Gradient.linear(from, to, glow, stops);

      // النبضة تتحرّك من اليسار إلى اليمين؛ عند q = restPhase تقف حيث كانت في الصورة
      final start = peak + HeartbeatMath.lineShift(q) - 2 * _gap;
      final path = Path()..moveTo(a - 60, _lineY);
      for (var n = 0; n < 4; n++) {
        for (final (u, v) in _wave) {
          final x = start + n * _gap + u;
          if (x > a - 60) path.lineTo(x, _lineY + v);
        }
      }
      path.lineTo(b + 60, _lineY);

      canvas.save();
      canvas.clipRect(Rect.fromLTRB(a, 0, b, 387));
      _stroke.shader = glowShader;
      for (final (width, alpha) in const [(20.0, .06), (13.0, .10), (7.0, .22)]) {
        _stroke
          ..strokeWidth = width
          ..color = _white.withValues(alpha: alpha);
        canvas.drawPath(path, _stroke);
      }
      _stroke
        ..shader = lineShader
        ..strokeWidth = 2.7
        ..color = _white;
      canvas.drawPath(path, _stroke);
      canvas.restore();
      _stroke.shader = null;
      lineShader.dispose();
      glowShader.dispose();
    }
  }
}

/// يعيد الرسم مع كل إطار جديد من [frame]، بلا إعادة بناء الـ widgets.
class HeartbeatPainter extends CustomPainter {
  HeartbeatPainter({required this.renderer, required this.frame, this.color = kHeartbeatLightColor})
      : super(repaint: frame);

  final HeartbeatRenderer renderer;
  final ValueListenable<HeartbeatFrame> frame;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => renderer.paint(canvas, size, frame.value, color);

  @override
  bool shouldRepaint(HeartbeatPainter old) =>
      old.renderer != renderer || old.frame != frame || old.color != color;
}
