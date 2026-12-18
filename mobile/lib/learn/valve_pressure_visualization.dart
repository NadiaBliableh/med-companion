import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../profile/profile_theme.dart';
import 'anatomy/valve_lesson_model.dart';
import 'valve_lesson_content.dart';

class ValvePressureVisualization extends StatelessWidget {
  const ValvePressureVisualization({
    super.key,
    required this.valve,
    required this.flow,
    required this.condition,
  });
  final LessonValve valve;
  final ValveFlow flow;
  final ValveCondition condition;

  @override
  Widget build(BuildContext context) {
    final gap = lessonValveOpening(flow, condition);
    final state = switch (flow) {
      ValveFlow.forward => tr('فتح · جريان أمامي', 'Open · forward flow'),
      ValveFlow.restricted => tr(
        'تضيق · جريان أمامي مقيد',
        'Stenosis · restricted forward flow',
      ),
      ValveFlow.backward => tr(
        'إغلاق غير كامل · تسرب عكسي',
        'Incomplete closure · reverse leakage',
      ),
      ValveFlow.none =>
        condition == ValveCondition.regurgitation
            ? tr('إغلاق غير كامل · لا جريان', 'Incomplete closure · no flow')
            : tr('مغلق · لا جريان', 'Closed · no flow'),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: pBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pCardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          spacing: 8,
          children: [
            Text(
              tr('مقطع تعليمي مبسط للصمام', 'Educational valve cross-section'),
            ),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      valveName(valve.upstream),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      valveName(valve.downstream),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 106,
              width: double.infinity,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: gap),
                duration: const Duration(milliseconds: 240),
                builder: (context, opening, _) => CustomPaint(
                  painter: _ValveSectionPainter(
                    opening,
                    flow,
                    valve.oxygenRich,
                  ),
                ),
              ),
            ),
            Text(
              state,
              textAlign: TextAlign.center,
              style: const TextStyle(color: pTeal, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class _ValveSectionPainter extends CustomPainter {
  const _ValveSectionPainter(this.opening, this.flow, this.oxygenRich);
  final double opening;
  final ValveFlow flow;
  final bool oxygenRich;

  @override
  void paint(Canvas canvas, Size size) {
    final tunnel = Rect.fromLTWH(3, 12, size.width - 6, size.height - 24);
    final middle = tunnel.center;
    final blood = oxygenRich
        ? const Color(0xfffc596f)
        : const Color(0xff63adff);
    final frame = RRect.fromRectAndRadius(tunnel, const Radius.circular(12));
    canvas.drawRRect(frame, Paint()..color = blood.withValues(alpha: .10));
    canvas.drawRRect(
      frame,
      Paint()
        ..color = pMuted
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final separation = tunnel.height * opening / 2;
    final edge = middle.dx + 16 * opening;
    final tissue = Paint()
      ..color = pTeal
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    for (final sign in [-1, 1]) {
      final hinge = middle.dy + sign * tunnel.height / 2;
      final tip = middle.dy + sign * separation;
      canvas.drawPath(
        Path()
          ..moveTo(middle.dx - 16, hinge)
          ..quadraticBezierTo(middle.dx + 9, hinge, edge, tip),
        tissue,
      );
    }
    if (flow == ValveFlow.none) return;
    final direction = flow == ValveFlow.backward ? -1.0 : 1.0;
    final length = tunnel.width * (flow == ValveFlow.restricted ? .12 : .18);
    final paint = Paint()
      ..color = blood
      ..strokeWidth = flow == ValveFlow.backward ? 2 : 3
      ..strokeCap = StrokeCap.round;
    for (final x in [
      tunnel.left + tunnel.width * .22,
      tunnel.left + tunnel.width * .78,
    ]) {
      final tip = Offset(x + length * direction / 2, middle.dy);
      canvas.drawLine(
        Offset(x - length * direction / 2, middle.dy),
        tip,
        paint,
      );
      canvas.drawPath(
        Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(tip.dx - direction * 7, tip.dy - 5)
          ..lineTo(tip.dx - direction * 7, tip.dy + 5)
          ..close(),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ValveSectionPainter oldDelegate) =>
      opening != oldDelegate.opening ||
      flow != oldDelegate.flow ||
      oxygenRich != oldDelegate.oxygenRich;
}
