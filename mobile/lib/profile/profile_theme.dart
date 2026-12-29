import 'package:flutter/material.dart';

import '../focus/focus_models.dart' show minutesLabel;
import '../l10n/app_language.dart';

// نفس ألوان شاشة Create account
const Color pBackground = Color(0xFF050608);
const Color pField = Color(0xFF031725);
const Color pNeonBlue = Color(0xFF00BFFF);
const Color pNeonCyan = Color(0xFF32DFFF);
const Color pMuted = Color(0xFF9DB8CB);
const Color pDivider = Color(0xFF07536B);

// ألوان تصميم البروفايل الجديد
const Color pTeal = Color(0xFF4FD1C5);
const Color pCard = Color(0xFF0D1520);
const Color pCardBorder = Color(0xFF1C2A38);
const Color pTrack = Color(0xFF1E2A36);

String get unspecifiedLabel => tr('غير محدد', 'Not specified');

/// قيم السنة الدراسية كما يخزّنها الخادم (year_1 … year_6, intern).
const List<String> studyYearValues = [
  'year_1', 'year_2', 'year_3', 'year_4', 'year_5', 'year_6', 'intern',
];

const _years = ['الأولى', 'الثانية', 'الثالثة', 'الرابعة', 'الخامسة', 'السادسة'];

/// يقبل قيمة الخادم الجديدة (نص)، والقديمة (رقم 1–6) من خادم لم يُحدَّث بعد.
String? parseStudyYear(Object? raw) {
  if (raw is num && raw >= 1 && raw <= 6) return 'year_${raw.toInt()}';
  if (raw is String && studyYearValues.contains(raw)) return raw;
  return null;
}

String studyYearLabel(String? year) {
  if (year == 'intern') return tr('امتياز', 'Intern');
  final index = year == null ? -1 : studyYearValues.indexOf(year);
  if (index < 0) return unspecifiedLabel;
  return tr('السنة ${_years[index]}', 'Year ${index + 1}');
}

String languageLabel(String code) => code == 'en' ? 'English' : 'العربية';

/// توهّج تركوازي ناعم (ambient) للأزرار/الصور/النقاط — بلا حركة (reduced-motion آمن).
List<BoxShadow> tealGlow({
  Color color = pTeal,
  double opacity = 0.30,
  double blur = 26,
  double spread = -4,
}) =>
    [BoxShadow(color: color.withValues(alpha: opacity), blurRadius: blur, spreadRadius: spread)];

/// بطاقة بثيم التطبيق: تدرّج خفيف بدل اللون المسطّح + عمق ناعم.
/// glow=true يضيف هالة تركوازية خفيفة (خلف صورة القلب/البطاقة المميّزة).
BoxDecoration cardDecoration({bool glow = false}) => BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF121F2E), pCard],
      ),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: pCardBorder, width: 1),
      boxShadow: glow
          ? [
              BoxShadow(color: pTeal.withValues(alpha: 0.13), blurRadius: 30, spreadRadius: -6),
              const BoxShadow(color: Color(0x40000000), blurRadius: 16, offset: Offset(0, 8)),
            ]
          : const [BoxShadow(color: Color(0x33000000), blurRadius: 14, offset: Offset(0, 6))],
    );

/// غلاف يضع توهّجًا تركوازيًا خلف طفله (زر/صورة). الطفل يُرسم فوق التوهّج.
class TealGlow extends StatelessWidget {
  const TealGlow({
    super.key,
    required this.child,
    this.radius = 14,
    this.opacity = 0.30,
    this.blur = 26,
    this.spread = -4,
    this.color = pTeal,
  });
  final Widget child;
  final double radius;
  final double opacity;
  final double blur;
  final double spread;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: tealGlow(color: color, opacity: opacity, blur: blur, spread: spread),
        ),
        child: child,
      );
}

/// ثواني -> «2 h 10 min»، «45 min» / «ساعتان و10 دقائق»، «45 دقيقة».
String formatDuration(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  if (h == 0) return tr(minutesLabel(m), '$m min');
  final hours = switch (h) {
    1 => 'ساعة',
    2 => 'ساعتان',
    >= 3 && <= 10 => '$h ساعات',
    _ => '$h ساعة',
  };
  return m == 0 ? tr(hours, '$h h') : tr('$hours و${minutesLabel(m)}', '$h h $m min');
}

class GradientBackground extends StatelessWidget {
  const GradientBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF020914), pBackground, Color(0xFF010306)],
          ),
        ),
        child: Stack(
          children: [
            // هالة تركوازية خافتة أعلى الشاشة (ثابتة، بلا حركة)
            Positioned(
              top: -140,
              left: -60,
              right: -60,
              child: IgnorePointer(
                child: Container(
                  height: 340,
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.topCenter,
                      radius: 0.9,
                      colors: [pTeal.withValues(alpha: 0.10), Colors.transparent],
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(child: child),
          ],
        ),
      );
}
