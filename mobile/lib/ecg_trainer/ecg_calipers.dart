// حسابات المسطرة (calipers): Dart صافٍ بلا widgets، فيُختبر وحده.
//
// السلسلة: بكسل الشاشة ← بكسل الصورة ← mm ← ثوانٍ ← نبضة/دقيقة.
// الورق القياسي: 25 mm/s و10 mm/mV، والصورة مرسومة بـ 8 بكسل/mm (export_exercises.py).
import 'dart:math' as math;

/// هندسة الورق والصورة. القيم الافتراضية هي قيم الشرائط المصدَّرة.
class EcgPaper {
  const EcgPaper({
    this.pxPerMm = 8,
    this.mmPerS = 25,
    this.mmPerMv = 10,
    this.t0Px = 40,
    this.widthPx = 2080,
    this.heightPx = 320,
  });

  final double pxPerMm;
  final double mmPerS;
  final double mmPerMv;
  final double t0Px; // عمود الصورة حيث t = 0 لمحور الزمن عند النظام
  final double widthPx;
  final double heightPx;

  static const double smallBoxMm = 1;
  static const double bigBoxMm = 5;

  factory EcgPaper.fromJson(Object? j) {
    final m = (j as Map?) ?? const {};
    double v(String k, double d) => (m[k] as num?)?.toDouble() ?? d;
    const p = EcgPaper();
    return EcgPaper(
      pxPerMm: v('px_per_mm', p.pxPerMm),
      mmPerS: v('mm_per_s', p.mmPerS),
      mmPerMv: v('mm_per_mv', p.mmPerMv),
      t0Px: v('t0_px', p.t0Px),
      widthPx: v('width_px', p.widthPx),
      heightPx: v('height_px', p.heightPx),
    );
  }

  double get pxPerSecond => mmPerS * pxPerMm;

  double mm(double imagePx) => imagePx / pxPerMm;
  double seconds(double imagePx) => mm(imagePx) / mmPerS;
  double millivolts(double imagePx) => mm(imagePx) / mmPerMv;

  /// موضع داخل الصورة المعروضة (بإحداثيات الصورة قبل التكبير) ← بكسل الصورة الأصلية.
  /// [shownWidth] عرض الصورة على الشاشة بلا تكبير؛ التكبير بإصبعين لا يغيّره لأن موضع
  /// اللمس داخل InteractiveViewer يصل بإحداثيات المحتوى قبل التحويل.
  double imagePx(double shownX, double shownWidth) => shownX * widthPx / shownWidth;
  double shownX(double imagePx, double shownWidth) => imagePx * shownWidth / widthPx;

  /// عمود الصورة لزمن t (ثوانٍ من t0) والعكس.
  double xForTime(double t) => t0Px + t * pxPerSecond;
  double timeForX(double x) => (x - t0Px) / pxPerSecond;

  double clampX(double x) => x.clamp(0.0, widthPx).toDouble();
}

/// المعدل من RR: 60 ÷ RR. null خارج المعقول (20–300 نبضة/دقيقة) أو لـ RR غير موجب.
double? bpmFromRr(double rrSeconds) {
  if (rrSeconds <= 0) return null;
  final bpm = 60 / rrSeconds;
  return (bpm < 20 || bpm > 300) ? null : bpm;
}

/// قراءة المسطرة بين خطّين في الصورة.
class CaliperReading {
  const CaliperReading._(this.imagePx, this.mm, this.seconds, this.bpm);

  factory CaliperReading.between(double xA, double xB, EcgPaper paper) {
    final px = (xB - xA).abs();
    final s = paper.seconds(px);
    return CaliperReading._(px, paper.mm(px), s, bpmFromRr(s));
  }

  final double imagePx;
  final double mm;
  final double seconds;
  final double? bpm;

  double get smallBoxes => mm / EcgPaper.smallBoxMm;
  double get bigBoxes => mm / EcgPaper.bigBoxMm;
}

/// قراءة النظام قرب المسطرة: أقرب قمّتَي R إلى الخطّين، ووسيط RR كله.
class SystemRr {
  const SystemRr._(this.peakA, this.peakB, this.medianRr);

  /// null إذا كانت القمم أقل من اثنتين.
  static SystemRr? near(List<double> peaksS, double tA, double tB) {
    if (peaksS.length < 2) return null;
    int nearest(double t) {
      var best = 0;
      for (var i = 1; i < peaksS.length; i++) {
        if ((peaksS[i] - t).abs() < (peaksS[best] - t).abs()) best = i;
      }
      return best;
    }

    final lo = math.min(tA, tB), hi = math.max(tA, tB);
    var a = nearest(lo), b = nearest(hi);
    if (a == b) {
      // الخطّان أقرب إلى القمة نفسها: نأخذ القمة المجاورة في جهة الخط الأبعد
      if (b < peaksS.length - 1 && (hi - peaksS[a]).abs() >= (lo - peaksS[a]).abs()) {
        b = a + 1;
      } else {
        a = a > 0 ? a - 1 : a;
        if (a == b) b = a + 1;
      }
    }
    final rr = <double>[for (var i = 1; i < peaksS.length; i++) peaksS[i] - peaksS[i - 1]]..sort();
    final mid = rr.length ~/ 2;
    final median = rr.length.isOdd ? rr[mid] : (rr[mid - 1] + rr[mid]) / 2;
    return SystemRr._(peaksS[a], peaksS[b], median);
  }

  final double peakA;
  final double peakB;
  final double medianRr;

  double get rr => peakB - peakA;
  double? get bpm => bpmFromRr(rr);
  double? get medianBpm => bpmFromRr(medianRr);
}
