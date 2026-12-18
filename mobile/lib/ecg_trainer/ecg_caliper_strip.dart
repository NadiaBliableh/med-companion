import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import 'ecg_calipers.dart';
import 'ecg_models.dart';

const Color _caliper = Color(0xFF1D4ED8); // أزرق واضح فوق الورق الأحمر والخط الأسود
const Color _systemMark = Color(0xFFDC2626);

String _f(double v, int digits) => v.toStringAsFixed(digits);

/// الشريط مع تكبير بإصبعين ومسطرة (calipers) اختيارية فوقه.
///
/// الخطّان والعلامات داخل محتوى InteractiveViewer نفسه، فيتبعان التكبير والتحريك تلقائيًا،
/// ومواضعهما تُحفظ ببكسل الصورة الأصلية (2080 عرضًا)، فالتحويل إلى mm وثوانٍ لا يتأثر
/// بحجم الشاشة ولا بالتكبير. سُمك الخطوط ومقابض السحب مقسومة على التكبير حتى تبقى بحجم
/// ثابت على الشاشة.
class EcgCaliperStrip extends StatefulWidget {
  const EcgCaliperStrip({
    super.key,
    required this.exercise,
    required this.guide,
    this.compareEnabled = false,
    this.below,
  });

  final EcgExercise exercise;
  final EcgGuide guide;

  /// «قارن مع النظام» يكشف قراءة النظام للمعدل، فيُفتح بعد التحقق من الإجابة فقط.
  final bool compareEnabled;

  /// يوضع تحت الشريط مباشرة (سطر التكبير وملء الشاشة في شاشة التمرين).
  final Widget? below;

  @override
  State<EcgCaliperStrip> createState() => EcgCaliperStripState();
}

class EcgCaliperStripState extends State<EcgCaliperStrip> {
  final _view = TransformationController();
  bool _on = false;
  bool _together = false;
  bool _compare = false;
  late double _a; // بكسل الصورة
  late double _b;

  EcgPaper get _paper => widget.exercise.paper;

  /// للاختبارات: موضعا الخطّين ببكسل الصورة.
  (double, double) get positions => (_a, _b);

  @override
  void initState() {
    super.initState();
    // بداية معقولة: ثانية بعد t0 وعرض 0.8 ثانية (4 مربعات كبيرة)
    _a = _paper.clampX(_paper.xForTime(1.0));
    _b = _paper.clampX(_a + 0.8 * _paper.pxPerSecond);
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  void _drag(bool first, double dImagePx) {
    setState(() {
      if (_together) {
        // نفس الإزاحة للخطّين، دون أن يخرج أيٌّ منهما من الصورة
        final lo = -[_a, _b].reduce((x, y) => x < y ? x : y);
        final hi = _paper.widthPx - [_a, _b].reduce((x, y) => x > y ? x : y);
        final d = dImagePx.clamp(lo, hi).toDouble();
        _a += d;
        _b += d;
      } else if (first) {
        _a = _paper.clampX(_a + dImagePx);
      } else {
        _b = _paper.clampX(_b + dImagePx);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.exercise;
    final cal = widget.guide.calipers;
    final reading = CaliperReading.between(_a, _b, _paper);
    final canCompare = widget.compareEnabled && e.rPeaksS.length >= 2;
    final showSystem = _on && _compare && canCompare;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: Colors.white,
            child: AspectRatio(
              aspectRatio: e.aspect(e.strip),
              child: LayoutBuilder(builder: (context, box) => _viewer(box.maxWidth, box.maxHeight, showSystem)),
            ),
          ),
        ),
        if (widget.below != null) widget.below!,
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _chip(
              key: const ValueKey('ecg-calipers-toggle'),
              icon: Icons.straighten,
              label: tr('المسطرة', 'Calipers'),
              selected: _on,
              onSelected: (v) => setState(() => _on = v),
            ),
            if (_on)
              _chip(
                key: const ValueKey('ecg-calipers-together'),
                icon: Icons.swap_horiz,
                label: tr('تحريك معًا', 'Move together'),
                selected: _together,
                onSelected: (v) => setState(() => _together = v),
              ),
            if (_on)
              _chip(
                key: const ValueKey('ecg-calipers-compare'),
                icon: Icons.compare_arrows,
                label: tr('قارن مع النظام', 'Compare with the system'),
                selected: showSystem,
                onSelected: canCompare ? (v) => setState(() => _compare = v) : null,
              ),
          ],
        ),
        if (_on) ...[
          const SizedBox(height: 8),
          _readout(reading),
          if (showSystem) ...[const SizedBox(height: 8), _systemRow(reading)],
          const SizedBox(height: 6),
          _note(cal.help),
          if (_together) _note(cal.together),
          if (showSystem) _note(cal.compare),
          if (!canCompare && widget.exercise.rPeaksS.length >= 2)
            _note(EcgText('المقارنة مع النظام متاحة بعد التحقق من الإجابة.',
                'Comparing with the system opens after the answer is checked.')),
        ],
      ],
    );
  }

  Widget _viewer(double w, double h, bool showSystem) {
    return InteractiveViewer(
      transformationController: _view,
      minScale: 1,
      maxScale: 8,
      child: SizedBox(
        width: w,
        height: h,
        child: AnimatedBuilder(
          animation: _view,
          builder: (context, _) {
            final scale = _view.value.getMaxScaleOnAxis();
            final xa = _paper.shownX(_a, w), xb = _paper.shownX(_b, w);
            final handle = 36 / scale; // ≈ 36 بكسل على الشاشة مهما كان التكبير
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: Image.asset(
                    widget.exercise.stripAsset,
                    fit: BoxFit.fill, // الصندوق بنسبة الصورة نفسها
                    errorBuilder: (_, _, _) => const Center(
                      child: Icon(Icons.broken_image_outlined, color: Colors.black38, size: 40),
                    ),
                  ),
                ),
                if (showSystem)
                  for (var i = 0; i < widget.exercise.rPeaksS.length; i++)
                    _systemPeak(i, _paper.shownX(_paper.xForTime(widget.exercise.rPeaksS[i]), w), scale),
                if (_on) ...[
                  Positioned.fill(
                    child: IgnorePointer(child: CustomPaint(painter: _CaliperPainter(xa, xb, scale))),
                  ),
                  _handle(const ValueKey('ecg-caliper-a'), true, xa, handle, w),
                  _handle(const ValueKey('ecg-caliper-b'), false, xb, handle, w),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _handle(Key key, bool first, double x, double width, double shownWidth) => Positioned(
        left: x - width / 2,
        top: 0,
        bottom: 0,
        width: width,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down, // الخط يتبع الإصبع من أول لمسة
          // delta بإحداثيات المحتوى قبل التكبير: نحوّلها إلى بكسل الصورة مباشرة
          onHorizontalDragUpdate: (d) => _drag(first, _paper.imagePx(d.delta.dx, shownWidth)),
          child: const SizedBox.expand(),
        ),
      );

  Widget _systemPeak(int i, double x, double scale) {
    final size = 16 / scale;
    return Positioned(
      key: ValueKey('ecg-system-peak-$i'),
      left: x - size / 2,
      top: 0,
      width: size,
      height: size,
      child: IgnorePointer(child: CustomPaint(painter: _TrianglePainter())),
    );
  }

  Widget _chip({
    required Key key,
    required IconData icon,
    required String label,
    required bool selected,
    required ValueChanged<bool>? onSelected,
  }) =>
      FilterChip(
        key: key,
        avatar: Icon(icon, size: 18, color: selected ? pTeal : pMuted),
        label: Text(label),
        selected: selected,
        onSelected: onSelected,
        showCheckmark: false,
        backgroundColor: pField,
        selectedColor: pTeal.withValues(alpha: 0.22),
        disabledColor: pField,
        side: BorderSide(color: selected ? pTeal : pCardBorder),
        labelStyle: TextStyle(
            color: onSelected == null ? pMuted : (selected ? pTeal : Colors.white), fontSize: 13.5),
      );

  Widget _tile(Key key, String value, String label) => Container(
        key: key,
        constraints: const BoxConstraints(minWidth: 92),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: pField,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: pCardBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(value,
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            Text(label, style: const TextStyle(color: pMuted, fontSize: 12)),
          ],
        ),
      );

  Widget _readout(CaliperReading r) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _tile(const ValueKey('ecg-readout-big'), _f(r.bigBoxes, 1), tr('مربعات كبيرة', 'large squares')),
          _tile(const ValueKey('ecg-readout-small'), _f(r.smallBoxes, 1), tr('مربعات صغيرة', 'small squares')),
          _tile(const ValueKey('ecg-readout-s'), _f(r.seconds, 2), tr('ثانية', 'seconds')),
          _tile(const ValueKey('ecg-readout-bpm'), r.bpm == null ? '—' : _f(r.bpm!, 0),
              tr('نبضة/دقيقة = 60 ÷ RR', 'bpm = 60 ÷ RR')),
        ],
      );

  Widget _systemRow(CaliperReading r) {
    final e = widget.exercise;
    final sys = SystemRr.near(e.rPeaksS, _paper.timeForX(_a), _paper.timeForX(_b));
    if (sys == null) return const SizedBox.shrink();
    String bpm(double? v) => v == null ? '—' : _f(v, 0);
    return Container(
      key: const ValueKey('ecg-system-rr'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _systemMark.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _systemMark.withValues(alpha: 0.45)),
      ),
      child: Text(
        tr(
          'المسطرة: ${_f(r.seconds, 2)} ث ← ${bpm(r.bpm)} نبضة/دقيقة\n'
              'النظام (أقرب قمّتين): ${_f(sys.rr, 2)} ث ← ${bpm(sys.bpm)} نبضة/دقيقة\n'
              'وسيط RR عند النظام: ${_f(sys.medianRr, 2)} ث ← ${bpm(sys.medianBpm)} نبضة/دقيقة',
          'Calipers: ${_f(r.seconds, 2)} s → ${bpm(r.bpm)} bpm\n'
              'System (nearest two peaks): ${_f(sys.rr, 2)} s → ${bpm(sys.bpm)} bpm\n'
              'System median RR: ${_f(sys.medianRr, 2)} s → ${bpm(sys.medianBpm)} bpm',
        ),
        style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.5),
      ),
    );
  }

  Widget _note(EcgText t) => t.ar.isEmpty && t.en.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(t.text, style: const TextStyle(color: pMuted, fontSize: 12.5, height: 1.45)),
        );
}

class _CaliperPainter extends CustomPainter {
  _CaliperPainter(this.xa, this.xb, this.scale);
  final double xa;
  final double xb;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final lo = xa < xb ? xa : xb, hi = xa < xb ? xb : xa;
    canvas.drawRect(Rect.fromLTRB(lo, 0, hi, size.height), Paint()..color = _caliper.withValues(alpha: 0.08));
    final line = Paint()
      ..color = _caliper
      ..strokeWidth = 2 / scale;
    final knob = Paint()..color = _caliper;
    for (final x in [xa, xb]) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      canvas.drawCircle(Offset(x, 6 / scale), 5 / scale, knob);
      canvas.drawCircle(Offset(x, size.height - 6 / scale), 5 / scale, knob);
    }
    // الخط الأفقي بين الخطّين يربطهما بصريًا
    canvas.drawLine(Offset(lo, 6 / scale), Offset(hi, 6 / scale), line);
  }

  @override
  bool shouldRepaint(_CaliperPainter old) => old.xa != xa || old.xb != xb || old.scale != scale;
}

class _TrianglePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = _systemMark);
  }

  @override
  bool shouldRepaint(_TrianglePainter old) => false;
}
